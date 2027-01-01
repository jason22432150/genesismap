"""Verify real GenesisMap resident AI activity against a gated loopback mock."""
import argparse
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
MARKER = "GENESIS_RESIDENT_AI_ACTIVITY_RUNTIME_OK"
FIXTURES = {
    "activity-rest": ("resident", '{"action":"rest"}'),
    "activity-rejected": (
        "resident",
        '{"action":"rest","extra":"T25_RAW_NEVER_DISPLAY"}',
    ),
    "activity-tribe": ("tribe", '{"action":"wait"}'),
}


def run_resident_ai_activity_probe(godot, client=ROOT / "client", *, capture=None):
    """Open real game, but send only synthetic in-memory game state to loopback."""
    if capture is not None:
        capture = Path(capture).resolve()
        if not capture.is_dir() or any(capture.iterdir()):
            raise ValueError("capture path must be an existing empty scratch directory")
    with tempfile.TemporaryDirectory(prefix="genesis-resident-ai-activity-") as temp:
        scratch = Path(temp)
        requests = Counter()
        failures = []
        lock = threading.Lock()
        stopped = threading.Event()

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                # Never print raw provider requests or replies.
                pass

            def do_POST(self):
                try:
                    self.connection.settimeout(5)
                    if self.path != "/v1/chat/completions" or any(
                        self.headers.get(name) is not None
                        for name in ("Authorization", "Cookie", "Proxy-Authorization")
                    ):
                        raise ValueError("unexpected HTTP contract")
                    size = int(self.headers["Content-Length"])
                    if not 0 < size <= 32_768:
                        raise ValueError("request body limit")
                    body = json.loads(self.rfile.read(size))
                    model = body["model"]
                    scope, response = FIXTURES[model]
                    if (
                        [message["role"] for message in body["messages"]] != ["system", "user"]
                        or json.loads(body["messages"][1]["content"])["scope"] != scope
                        or body.get("stream") is not False
                        or body.get("n") != 1
                        or any(key in body for key in ("tools", "functions", "tool_choice"))
                    ):
                        raise ValueError("unexpected model scope or options")
                    available = json.loads(body["messages"][1]["content"])["available_actions"]
                    if scope == "resident" and {"action": "rest"} not in available:
                        raise ValueError("resident fixture did not carry genuinely available Rest")
                    if scope == "tribe" and len(available) <= 1:
                        raise ValueError("tribe fixture had no genuinely available action")
                    with lock:
                        requests[model] += 1
                        if requests[model] != 1:
                            raise ValueError("duplicate request for fixture")
                    (scratch / f"{model}.received").touch()
                    until = time.monotonic() + 7
                    while not (scratch / f"{model}.release").is_file():
                        if stopped.wait(0.02) or time.monotonic() >= until:
                            raise ValueError("game never acknowledged the visible pending request")
                    reply = json.dumps({"choices": [{
                        "message": {
                            "role": "assistant",
                            "content": response,
                            "reasoning_content": "T25_RAW_NEVER_DISPLAY",
                        },
                        "finish_reason": "stop",
                    }]}).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(reply)))
                    self.end_headers()
                    self.wfile.write(reply)
                    self.wfile.flush()
                    (scratch / f"{model}.sent").touch()
                except (KeyError, TypeError, ValueError, OSError):
                    with lock:
                        failures.append("loopback fixture contract or wait failed")
                    try:
                        self.send_error(400)
                    except OSError:
                        pass

        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                env = os.environ.copy()
                for var in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA"):
                    env[var] = temp
                args = [str(godot), "--path", str(client)]
                if capture is None:
                    args.append("--headless")
                args += ["--script", str(ROOT / "tools" / "resident_ai_activity_probe.gd"),
                         "--", str(server.server_address[1]), temp]
                if capture is not None:
                    args.append(str(capture))
                result = subprocess.run(args, env=env, text=True, encoding="utf-8", errors="replace",
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=45, check=False)
            finally:
                stopped.set()
                server.shutdown()
                thread.join(timeout=5)
            print(result.stdout.strip())
            if result.returncode != 0 or MARKER not in result.stdout:
                raise RuntimeError("resident AI activity native UI fixture did not pass")
            if failures or requests != Counter({model: 1 for model in FIXTURES}):
                raise RuntimeError("unexpected number or shape of synthetic resident AI requests")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", required=True, help="Godot executable")
    parser.add_argument("--project", type=Path, default=ROOT / "client")
    parser.add_argument("--capture", type=Path, help="optional existing empty directory for native rendered frames")
    args = parser.parse_args()
    run_resident_ai_activity_probe(args.engine, args.project, capture=args.capture)


if __name__ == "__main__":
    main()
