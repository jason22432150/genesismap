"""Real Godot timer/native scheduler against one isolated, controlled provider."""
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
MARKER = "GENESIS_PACING_WIRE_OK"


def exercise_pacing_wire(engine, client):
    with tempfile.TemporaryDirectory(prefix="genesis-pacing-wire-") as temp:
        scratch = Path(temp)
        seen = Counter()
        errors = []
        lock = threading.Lock()
        stop = threading.Event()

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                try:
                    self.connection.settimeout(5)
                    if self.path != "/v1/chat/completions" or self.headers.get("Authorization") is not None:
                        raise ValueError("unexpected fixture path or auth")
                    size = int(self.headers["Content-Length"])
                    if not 0 < size <= 65536:
                        raise ValueError("invalid fixture size")
                    data = json.loads(self.rfile.read(size))
                    obs = json.loads(data["messages"][1]["content"])
                    if data["model"] != "pacing-policy" or obs["scope"] != "tribe" or data.get("stream") is not False:
                        raise ValueError("incorrect real provider observation")
                    if not any(p.get("action") == "set_policy" or (p.get("action") == "civilization" and p.get("choice") in ("defend", "withdraw")) for p in obs["available_actions"]):
                        raise ValueError("no genuinely viable strategic action in fixture")
                    with lock:
                        seen[data["model"]] += 1
                        if seen[data["model"]] != 1:
                            raise ValueError("pacing dispatched an extra model request")
                    (scratch / "received").touch()
                    end = time.monotonic() + 9
                    while not (scratch / "release").is_file():
                        if stop.wait(0.02) or time.monotonic() >= end:
                            raise ValueError("fixture did not release real worker")
                    reply = json.dumps({"choices": [{"message": {"role": "assistant", "content": '{"action":"wait"}'}, "finish_reason": "stop"}]}).encode()
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(reply)))
                    self.end_headers()
                    self.wfile.write(reply)
                except (KeyError, TypeError, ValueError, OSError):
                    with lock:
                        errors.append("pacing fixture request failed contract")
                    try:
                        self.send_error(400)
                    except OSError:
                        pass

        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                env = os.environ.copy()
                for var in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA", "GENESIS_WINDOW_TYPOGRAPHY_PROFILE", "GENESIS_STARTUP_PROFILE"):
                    env[var] = temp
                result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", str(ROOT / "tools" / "pacing_wire_probe.gd"), "--", str(server.server_port), temp], env=env, text=True, encoding="utf-8", errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=55)
            finally:
                stop.set()
                server.shutdown()
                thread.join(timeout=5)
            print(result.stdout, end="")
            if result.returncode or MARKER not in result.stdout.splitlines() or "SCRIPT ERROR:" in result.stdout or errors or seen != Counter({"pacing-policy": 1}):
                raise RuntimeError(f"real adaptive pacing fixture failed; request counts={dict(seen)}, errors={errors}")


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", required=True)
    args = parser.parse_args()
    exercise_pacing_wire(args.engine, ROOT / "client")
