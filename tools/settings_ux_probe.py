"""Real Godot settings/cross-page catalog probe with a local synthetic provider."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
import subprocess
import tempfile
import threading
import time
from pathlib import Path

def exercise_settings_ux(engine, client):
    received = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_args): pass
        def do_GET(self):
            auth = self.headers.get("Authorization", "")
            received.append((self.path, auth))
            if self.path != "/v1/models" or auth not in ("", "Bearer fixture-only-catalog-key"):
                self.send_error(403)
                return
            if len(received) in (2, 5): time.sleep(0.40)
            body = b'{"data":[{"id":"settings-fixture-a"},{"id":"settings-fixture-b"}]}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try: self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError): pass
        def do_POST(self):
            received.append(("unexpected-post", ""))
            self.send_error(403)
    # Use project target, not the user's personal game preferences or saves.
    base = Path(__file__).resolve().parents[1] / "target"
    base.mkdir(exist_ok=True)
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(prefix="genesis-settings-ux-", dir=base) as home:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        env = os.environ.copy()
        for var in ("HOME","XDG_DATA_HOME","XDG_CONFIG_HOME","XDG_CACHE_HOME","APPDATA","LOCALAPPDATA"):
            env[var] = home
        try:
            result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", str(Path(__file__).with_suffix(".gd")), "--", str(server.server_port)], env=env, capture_output=True, text=True, timeout=90)
            print(result.stdout, result.stderr, end="")
            if result.returncode or "GENESIS_SETTINGS_UX_OK" not in result.stdout or "ERROR:" in result.stdout+result.stderr:
                raise RuntimeError("Settings UX probe failed")
            expected = [("/v1/models", ""),("/v1/models", ""),("/v1/models", ""),("/v1/models", "Bearer fixture-only-catalog-key"),("/v1/models", "")]
            if received != expected:
                raise RuntimeError("Catalog request count, target or authorization mismatch")
            print("GENESIS_SETTINGS_CATALOG_WIRE_OK get=5 post=0")
        finally:
            server.shutdown()
            worker.join(timeout=5)

if __name__ == "__main__":
    import sys
    exercise_settings_ux(Path(sys.argv[1]),Path(sys.argv[2]))
