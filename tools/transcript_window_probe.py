"""P07-T20 actual game transcript UI and loopback-only native model wire fixture."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import tempfile
from threading import Lock, Thread

VALID = "fixture-transcript-valid"
INVALID = "fixture-transcript-invalid"
RESPONSES = {
    VALID: '{"action":"civilization","choice":"pact"}',
    INVALID: '{"action":"fixture_invalid"}',
}
REASONING = "fixture-reasoning-must-not-leak"
WITHHELD = "[withheld: not a valid public game proposal]"


def exercise_transcript(engine, client, scratch=None, *, render=False, shot_dir=None):
    """Run a real scene against two synthetic finite agents; never a live provider."""
    received = {}
    errors = []
    received_lock = Lock()

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            errors.append("unexpected catalog request")
            self.send_error(403)

        def do_POST(self):
            try:
                if self.path != "/v1/chat/completions" or self.headers.get("Authorization"):
                    raise ValueError("unexpected path or authorization header")
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size < 256 * 1024:
                    raise ValueError("fixture request size invalid")
                data = json.loads(self.rfile.read(size))
                model = data["model"]
                if model not in RESPONSES:
                    raise ValueError("unexpected/duplicate fixture model request")
                messages = data["messages"]
                if [m["role"] for m in messages] != ["system", "user"]:
                    raise ValueError("unexpected chat role sequence")
                observed = json.loads(messages[1]["content"])
                if observed["scope"] != ("tribe" if model == VALID else "resident"):
                    raise ValueError("native fixture observation has wrong scope")
                if model == VALID and json.loads(RESPONSES[VALID]) not in observed["available_actions"]:
                    raise ValueError("valid fixture must select native eligible pact")
                with received_lock:
                    if model in received:
                        raise ValueError("duplicate fixture model request")
                    received[model] = (messages[0]["content"], messages[1]["content"])
                body = json.dumps({
                    "choices": [{"message": {
                        "role": "assistant", "content": RESPONSES[model],
                        "reasoning_content": REASONING,
                    }, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 12, "completion_tokens": 3, "total_tokens": 15},
                }).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except (KeyError, ValueError, TypeError, OSError):
                errors.append("fixture request validation or transport failed")
                self.send_error(400)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(
        dir=scratch, prefix="transcript-ui-"
    ) as home:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        env = dict(os.environ, **{name: home for name in (
            "HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA"
        )})
        evidence = Path(home) / "synthetic-wire-projection.json"
        command = [str(engine)]
        if not render:
            command.append("--headless")
        else:
            # The real rendering probe should not interact with an existing
            # user window. All pointer events are injected into its own
            # viewport only; dummy audio and offscreen main window.
            command.extend(["--position", "-9000,-9000", "--audio-driver", "Dummy",
                            "--rendering-method", "gl_compatibility", "--resolution", "1600x1000"])
        command.extend(["--path", str(client), "--script", str(Path(__file__).with_suffix(".gd")),
                        "--", str(server.server_port), str(evidence)])
        if shot_dir is not None:
            if not render:
                raise ValueError("native framebuffer requires render=True")
            destination = Path(shot_dir)
            destination.mkdir(parents=True, exist_ok=True)
            command.append(str(destination / "AI-transcript-native.png"))
        try:
            result = subprocess.run(command, env=env, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, timeout=120)
            print(result.stdout, end="")
            result.check_returncode()
            if "GENESIS_AI_TRANSCRIPT_WINDOW_OK" not in result.stdout or "SCRIPT ERROR:" in result.stdout:
                raise RuntimeError("Actual transcript UI probe failed")
            if errors or set(received) != set(RESPONSES):
                raise RuntimeError("Expected exactly two synthetic scope-specific requests, no catalog or duplicate calls")
            # Only the synthetic test world and fixture wire are compared.
            # Never print raw prompts, even though this fixture owns them.
            rows = json.loads(evidence.read_text(encoding="utf-8"))
            for model, expected in RESPONSES.items():
                public_response = expected if model == VALID else WITHHELD
                matches = [row for row in rows if row.get("model") == model and row.get("response") == public_response]
                if len(matches) != 1:
                    raise RuntimeError("Missing distinct fixture model transcript")
                system, observed = received[model]
                row = matches[0]
                expected_status = "diplomacy_proposed" if model == VALID else "rejected"
                if row.get("status") != expected_status:
                    raise RuntimeError("Public transcript confused a proposed intent with a settled result")
                rendered_observation = row["observation"]
                if isinstance(rendered_observation, str):
                    rendered_observation = json.loads(rendered_observation)
                if row["system"] != system or rendered_observation != json.loads(observed):
                    raise RuntimeError("Transcribed observation/system differs from actual fixture request")
            if REASONING in json.dumps(rows) or "fixture_invalid" in json.dumps(rows):
                raise RuntimeError("Hidden reasoning or malformed model content appeared in transcript")
            print("GENESIS_AI_TRANSCRIPT_WIRE_OK requests=2")
        finally:
            server.shutdown()
            worker.join(timeout=5)
