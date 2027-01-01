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

def exercise_remembered(engine, client, scratch):
    """Three distinct Godot processes; none may contact the local fixture."""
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

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(dir=scratch, prefix="remembered-ai-") as home:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env = dict(os.environ, **{name: home for name in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        path = str(Path(home) / "remembered.json")
        script = str(Path(__file__).with_name("remembered_ai_profile_probe.gd"))
        try:
            for mode in ("write", "read", "restart"):
                result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", script, "--", mode, path, str(server.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
                print(result.stdout, end="")
                result.check_returncode()
                if "GENESIS_REMEMBERED_AI_" + mode.upper() + "_OK" not in result.stdout or "SCRIPT ERROR:" in result.stdout or requests:
                    raise RuntimeError("Remembered AI profile failed or contacted provider")
            transaction = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", str(Path(__file__).with_name("profile_remove_storage_probe.gd")), "--", str(server.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
            print(transaction.stdout, end="")
            transaction.check_returncode()
            if "PROFILE_REMOVE_STORAGE failures=0" not in transaction.stdout or "SCRIPT ERROR:" in transaction.stdout or requests:
                raise RuntimeError("Persisted-only removal transaction failed or contacted provider")
            print("GENESIS_REMEMBERED_AI_ZERO_REQUEST_OK")
        finally:
            server.shutdown()
            thread.join(timeout=5)


def exercise_multi_env(engine, client, scratch):
    """Two isolated local services; selecting/saving .env sources must not contact either."""
    requests = []

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            requests.append((self.server.server_port, "GET"))
            self.send_error(403)
        def do_POST(self):
            requests.append((self.server.server_port, "POST"))
            self.send_error(403)

    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as a, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as b:
        workers = [Thread(target=server.serve_forever, daemon=True) for server in (a,b)]
        for worker in workers: worker.start()
        try:
            for name, marker in [("multi_ai_preset_advanced_probe.gd", "GENESIS_MULTI_AI_ADVANCED_OK"),
                                 ("multi_ai_preset_wizard_probe.gd", "GENESIS_MULTI_ENV_WIZARD_OK")]:
                with tempfile.TemporaryDirectory(dir=scratch, prefix="multiple-env-") as home:
                    env = dict(os.environ, **{key: home for key in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
                    script = str(Path(__file__).with_name(name))
                    result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", script, "--", str(a.server_port), str(b.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
                    print(result.stdout, end="")
                    result.check_returncode()
                    if marker not in result.stdout or "SCRIPT ERROR:" in result.stdout or requests:
                        raise RuntimeError(f"Multi-source UI failed or contacted provider: {requests}")
            print("GENESIS_MULTI_AI_ZERO_HTTP_OK")
        finally:
            for server in (a,b): server.shutdown()
            for worker in workers: worker.join(timeout=5)


def exercise_env_unlimited(engine, client, scratch):
    """Independent startup and identity-edit modes; both local HTTP fixtures must remain idle."""
    requests = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            requests.append("GET")
            self.send_error(403)
        def do_POST(self):
            requests.append("POST")
            self.send_error(403)
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as a, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as b, tempfile.TemporaryDirectory(dir=scratch, prefix="env-unlimited-") as home:
        workers = [Thread(target=server.serve_forever, daemon=True) for server in (a, b)]
        for worker in workers: worker.start()
        env = dict(os.environ, **{name: home for name in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        script = str(Path(__file__).with_name("env_unlimited_profile_probe.gd"))
        try:
            preferences = Path(home) / "remembered.json"
            for mode in ("write", "read", "changed", "disabled", "changed_wizard", "replace", "revoke", "revoked"):
                path = Path(home) / (mode + ".json") if mode in ("changed", "disabled", "changed_wizard", "replace") else preferences
                if path != preferences:
                    path.write_bytes(preferences.read_bytes())
                result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", script, "--", mode, str(path), str(a.server_port), str(b.server_port)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
                print(result.stdout, end="")
                result.check_returncode()
                if "GENESIS_ENV_UNLIMITED_" + mode.upper() + "_OK" not in result.stdout or "SCRIPT ERROR:" in result.stdout or requests:
                    raise RuntimeError("Persistent unlimited preferences failed or contacted provider")
            print("GENESIS_ENV_UNLIMITED_ZERO_HTTP_OK")
        finally:
            for server in (a, b): server.shutdown()
            for worker in workers: worker.join(timeout=5)

def exercise_env_sync(engine, client, scratch):
    """Two processes and an instrumented HTTP listener: source writes and
    exact native reconfiguration never submit metadata or inference."""
    requests = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            requests.append("GET")
            self.send_error(403)
        def do_POST(self):
            requests.append("POST")
            self.send_error(403)
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory(dir=scratch, prefix="env-sync-") as home:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        env = dict(os.environ, **{key: home for key in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA")})
        script = str(Path(__file__).with_name("env_sync_management_probe.gd"))
        try:
            for phase, marker in (("exercise", "ENV_SYNC_MANAGEMENT failures=0"), ("restart", "ENV_SYNC_RESTART failures=0")):
                result = subprocess.run([str(engine), "--headless", "--path", str(client), "--script", script, "--", str(server.server_port), phase], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
                print(result.stdout, end="")
                result.check_returncode()
                if marker not in result.stdout or "SCRIPT ERROR:" in result.stdout or requests:
                    raise RuntimeError(f"Source sync failed or contacted provider: {requests}")
            print("GENESIS_ENV_SYNC_ZERO_HTTP_OK")
        finally:
            server.shutdown()
            worker.join(timeout=5)
