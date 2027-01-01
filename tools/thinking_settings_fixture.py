"""Manual thinking-capability probe in a loopback test; no real model calls."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import tempfile
from threading import Thread

def exercise_thinking_settings(engine, client, scratch):
    requests = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            requests.append(("GET", None))
            self.send_error(403)
        def do_POST(self):
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length))
            requests.append(("POST", body))
            payload = {"choices": [{"message": {"content": '{"action":"wait"}', "reasoning_content": "SYNTHETIC_PRIVATE_CANARY"}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 9, "completion_tokens": 12}}
            data = json.dumps(payload).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(dir=scratch, prefix="thinking-ui-") as home:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env = dict(os.environ, **{name: home for name in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        path = str(Path(home) / "thinking.cfg")
        script = str(Path(__file__).with_name("thinking_settings_native_probe.gd"))
        try:
            for mode in ("write", "read"):
                result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", script, "--", mode, path, str(server.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
                print(result.stdout, end="")
                result.check_returncode()
                assert "GENESIS_THINKING_NATIVE_" + mode.upper() + "_OK" in result.stdout and "SCRIPT ERROR:" not in result.stdout
                assert len(requests)==1 and requests[0][0]=="POST", "only explicit confirmation may send one synthetic request"
                assert "SYNTHETIC_PRIVATE_CANARY" not in result.stdout
            assert requests[0][1].get("chat_template_kwargs", {}).get("enable_thinking") is True
            print("GENESIS_THINKING_FIXTURE_ONE_REQUEST_OK")
        finally:
            server.shutdown()
            thread.join(timeout=5)
