"""Real loopback provider verifies scoped dialogue turns without an actual model."""
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import subprocess
import tempfile
import threading
import time


def exercise_dialogue_wire(engine, client, scratch, shot=None):
    seen = Counter()
    errors = []
    lock = threading.Lock()
    replies = {
        "dialogue-off": {"action": "wait"},
        "dialogue-west": {"action": "civilization", "choice": "pact", "speech_intent": "reassure", "speech": "我們希望先與你們合作。"},
        "dialogue-native-pact": {"action": "civilization", "choice": "pact", "speech_intent": "reassure", "speech": "我們希望先與你們合作。"},
        "dialogue-east": {"action": "civilization", "choice": "faith", "speech_intent": "accept", "speech": "我明白了，讓我們維持友好。"},
        "dialogue-invalid": {"action": "civilization", "choice": "pact", "speech_intent": "reassure", "speech": "https://forbidden.example"},
        "dialogue-revoked": {"action": "civilization", "choice": "pact", "speech_intent": "reassure", "speech": "這是已取消的對話。"},
        "resident-native": {"action": "wait", "speech_intent": "request_help", "speech": "今天你有空幫忙嗎？"},
        "resident-first": {"action": "wait", "speech_intent": "greet", "speech": "你今天還好嗎？"},
        "resident-peer": {"action": "wait", "speech_intent": "argue", "speech": "我不同意，我有自己的安排。"},
        "resident-missing-first": {"action": "social", "choice": "flee"},
        "resident-missing-opener": {"action": "wait", "speech_intent": "greet", "speech": "今天忙完了嗎？"},
        "resident-missing-peer": {"action": "wait"},
    }

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_POST(self):
            try:
                length = int(self.headers["Content-Length"])
                assert 0 < length <= 65536 and self.path == "/v1/chat/completions"
                assert self.headers.get("Authorization") is None
                data = json.loads(self.rfile.read(length))
                model = data["model"]
                assert model in replies and data["max_tokens"] == 128 and data["stream"] is False
                observation = json.loads(data["messages"][1]["content"])
                schema = data["response_format"]["json_schema"]["schema"]
                schema_text = json.dumps(schema)
                if model.startswith("resident-"):
                    with lock:
                        ordinal = seen[model]
                    if model in ("resident-first", "resident-missing-opener") and ordinal == 1:
                        assert "dialogue_context" not in observation and "speech_intent" not in schema_text, "same speaker must not speak before the peer"
                    else:
                        assert "speech_intent" in schema_text and "speech" in schema_text
                        if not schema["anyOf"] or not all({"speech_intent", "speech"} <= set(branch["required"]) for branch in schema["anyOf"]):
                            # Record protocol failure while still delivering the fixture response;
                            # independently prove missing-speech handling in the native receipt.
                            with lock: errors.append("claimed resident schema still permits action-only")
                        ctx = observation["dialogue_context"]
                        assert ctx["group_id"].startswith("resident:") and ctx["actor"]["id"] == observation["id"]
                        assert ctx["actor"]["id"] != ctx["peer"]["id"]
                        for turn in ctx["previous_turns"]:
                            assert set(turn) == {"speaker_kind", "speaker_id", "tick", "intent"}, turn
                        if model in ("resident-peer", "resident-missing-peer"):
                            assert any(t["speaker_id"] == ctx["peer"]["id"] and t["intent"] == "greet" for t in ctx["previous_turns"]), ctx
                            assert "argue" in schema_text
                            latest = ctx.get("latest_peer_speech", {})
                            expect = "你今天還好嗎？" if model == "resident-peer" else "今天忙完了嗎？"
                            if not (set(latest) == {"speaker_kind", "speaker_id", "tick", "intent", "speech"} and latest["speaker_kind"] == "resident" and latest["speaker_id"] == ctx["peer"]["id"] and latest["intent"] == "greet" and latest["speech"] == expect):
                                with lock: errors.append("actual same-generation previous sentence missing or wrong")
                        else:
                            assert "latest_peer_speech" not in ctx, "new conversation leaked earlier speech"
                elif model == "dialogue-off":
                    assert "dialogue_context" not in observation and "speech_intent" not in schema_text
                else:
                    assert "speech_intent" in schema_text and "speech" in schema_text
                    ctx = observation["dialogue_context"]
                    assert ctx["group_id"] == "tribe:1:2"
                    assert len(ctx["previous_turns"]) <= 4
                    for turn in ctx["previous_turns"]:
                        assert set(turn) == {"speaker_kind", "speaker_id", "tick", "intent"}
                    assert "我們希望先與你們合作。" not in json.dumps(ctx, ensure_ascii=False)
                    assert ctx["actor"]["id"] == observation["id"] and ctx["peer"]["id"] != observation["id"]
                    if model == "dialogue-east":
                        assert any(t["speaker_id"] == 1 and t["intent"] == "reassure" for t in ctx["previous_turns"]), ctx
                    if model == "dialogue-west" and seen[model] == 1:
                        assert any(t["speaker_id"] == 2 and t["intent"] == "accept" for t in ctx["previous_turns"]), ctx
                    assert "public spoken sentence" in data["messages"][0]["content"]
                    assert "reply to the latest peer intent" in data["messages"][0]["content"], "missing contextual reply instruction"
                    assert "avoid repeated greetings" in data["messages"][0]["content"], "missing conversational variety instruction"
                with lock:
                    seen[model] += 1
                    reply = replies[model]
                    if model in ("resident-first", "resident-missing-opener") and seen[model] == 2:
                        reply = {"action": "wait"}
                    if model == "dialogue-west" and seen[model] == 2:
                        reply = {"action":"civilization","choice":"peace","speech_intent":"accept","speech":"好，我們繼續照顧居民。"}
                chosen = {key: value for key, value in reply.items() if key not in ("speech", "speech_intent")}
                if model == "dialogue-west" and seen[model] == 2:
                    # Peace requires a hostile relation. It remains unavailable even
                    # though an unconfirmed Pact must not consume civic cooldown.
                    # Verify exact dispatch rejection, not a guessed cooldown.
                    assert chosen not in observation["available_actions"]
                else:
                    assert chosen in observation["available_actions"], (model, chosen, observation["available_actions"])
                if model == "dialogue-revoked": time.sleep(0.20)
                body = json.dumps({"choices": [{"message": {"role": "assistant", "content": json.dumps(reply, ensure_ascii=False)}, "finish_reason": "stop"}]}, ensure_ascii=False).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except Exception as exc:
                with lock: errors.append(repr(exc))
                self.send_error(400)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(dir=scratch) as home:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        env = dict(os.environ, **{k: home for k in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        try:
            script = Path(__file__).with_suffix(".gd")
            mode = ["--rendering-method", "gl_compatibility"] if shot else ["--headless"]
            args = [str(engine), *mode, "--path", str(client), "--script", str(script), "--", str(server.server_port)]
            if shot: args.append(str(shot))
            result = subprocess.run(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
            print(result.stdout, end="")
            assert not errors, (seen, errors)
            result.check_returncode()
            assert "GENESIS_DIALOGUE_WIRE_OK" in result.stdout and "SCRIPT ERROR:" not in result.stdout
            assert not errors and seen == Counter({key: (2 if key in ("dialogue-west", "resident-first", "resident-missing-opener") else 1) for key in replies}), (seen, errors)
            print("GENESIS_DIALOGUE_WIRE_HTTP_OK requests=15 native_pact_rejection_reciprocity_and_missing_speech=verified")
        finally:
            server.shutdown()
            worker.join(timeout=5)

if __name__ == "__main__":
    import sys
    exercise_dialogue_wire(sys.argv[1],sys.argv[2],sys.argv[3],sys.argv[4] if len(sys.argv)>4 else None)
