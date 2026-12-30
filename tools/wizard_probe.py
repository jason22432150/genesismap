"""Actual Godot scene integration (headless) against a synthetic loopback model list."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
import subprocess
import threading
import tempfile
import time
from pathlib import Path

def exercise_wizard(engine, client):
    received = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_args): pass
        def do_GET(self):
            received.append(self.path)
            if self.path != "/v1/models" or self.headers.get("Authorization"):
                self.send_error(403)
                return
            if len(received) > 1:
                time.sleep(0.25)
            body = b'{"data":[{"id":"wizard-fixture-a"},{"id":"wizard-fixture-b"}]}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def do_POST(self):
            received.append("unexpected-post")
            self.send_error(403)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(prefix="genesis-wizard-smoke-") as home:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        env = os.environ.copy()
        for var in ("HOME","XDG_DATA_HOME","XDG_CONFIG_HOME","XDG_CACHE_HOME","APPDATA","LOCALAPPDATA"):
            env[var] = home
        try:
            probe = Path(__file__).with_suffix(".gd")
            result = subprocess.run([str(engine),"--headless","--path",str(client),"--script",str(probe),"--",str(server.server_port)],
                                    capture_output=True,text=True,env=env,timeout=90)
            print(result.stdout, result.stderr, end="")
            if result.returncode or "GENESIS_AI_WORLD_WIZARD_OK" not in result.stdout or "ERROR:" in result.stdout+result.stderr:
                raise RuntimeError("Wizard scene integration regression failed")
            if received != ["/v1/models"] * 4:
                raise RuntimeError("Unexpected request: "+str(received))
        finally:
            server.shutdown()
            worker.join(timeout=5)
