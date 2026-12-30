"""Actual Godot preset UI, synthetic localhost service must receive zero requests."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import tempfile
from threading import Thread


def exercise_preset(engine, client, scratch):
    requests = []

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            requests.append("GET")
            self.send_error(403)

        def do_POST(self):
            requests.append("POST")
            self.send_error(403)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(dir=scratch, prefix="preset-") as home:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env = dict(os.environ, **{name: home for name in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        try:
            result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", str(Path(__file__).with_suffix(".gd")), "--", str(server.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
            print(result.stdout, end="")
            result.check_returncode()
            if "GENESIS_LOCAL_AI_PRESET_OK" not in result.stdout or "SCRIPT ERROR:" in result.stdout or requests:
                raise RuntimeError("Preset UI failed or contacted synthetic provider without permission")
            print("GENESIS_LOCAL_AI_PRESET_NO_REQUEST_OK")
        finally:
            server.shutdown()
            thread.join(timeout=5)
