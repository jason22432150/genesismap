"""Native Godot -> Rust scheduler -> real, isolated loopback HTTP fixture."""
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import subprocess
import tempfile
import threading
import time


def exercise_performance_wire(engine, client):
    active = Counter()
    peak = Counter()
    received = Counter()
    probes = Counter()
    errors = []
    lock = threading.Lock()
    # Thinking strength is independent of worker capacity; all five cases use fixed Fast.
    limits = {name: 128 for name in ("fixture-low", "fixture-balanced", "fixture-high",
                                     "fixture-switch", "fixture-down")}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            if self.path != "/slots" or self.headers.get("Authorization") is not None:
                with lock: errors.append("unexpected capacity probe path or auth")
                self.send_error(400)
                return
            with lock: probes["slots"] += 1
            body = json.dumps([{"id":i,"is_processing":False} for i in range(4)]).encode()
            self.send_response(200)
            self.send_header("Content-Type","application/json")
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def do_POST(self):
            model = None
            counted = False
            try:
                size = int(self.headers["Content-Length"])
                if not 0 < size <= 65536: raise ValueError("oversized request")
                data = json.loads(self.rfile.read(size))
                model = data["model"]
                maximum = data["max_tokens"]
                if self.path != "/v1/chat/completions" or self.headers.get("Authorization") is not None:
                    raise ValueError("unexpected path or authorization")
                if model not in limits or maximum != limits[model] or data.get("temperature") != 0:
                    raise ValueError("incorrect preset output limit")
                if [m["role"] for m in data["messages"]] != ["system", "user"] or any(k in data for k in ("tools", "tool_calls", "functions")):
                    raise ValueError("unapproved request fields")
                obs = json.loads(data["messages"][1]["content"])
                if obs["scope"] not in ("tribe", "resident") or "id" not in obs or {"action":"wait"} not in obs["available_actions"] or len(obs["available_actions"]) <= 1:
                    raise ValueError("missing actual observation")
                with lock:
                    active[model] += 1
                    counted = True
                    peak[model] = max(peak[model], active[model])
                    received[model] += 1
                time.sleep(0.30)
                if model == "fixture-down":
                    self.send_error(503)
                    return
                body = json.dumps({"choices":[{"message":{"role":"assistant","content":"{\"action\":\"wait\"}"},"finish_reason":"stop"}]}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
            except Exception as exc:
                with lock: errors.append(str(exc))
                self.send_error(400)
            finally:
                if counted:
                    with lock: active[model] -= 1
    base=Path(__file__).resolve().parents[1]/"target"
    base.mkdir(exist_ok=True)
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server, tempfile.TemporaryDirectory(prefix="genesis-performance-wire-",dir=base) as home:
        thread=threading.Thread(target=server.serve_forever,daemon=True)
        thread.start()
        env=os.environ.copy()
        for name in ("HOME","XDG_DATA_HOME","XDG_CONFIG_HOME","XDG_CACHE_HOME","APPDATA","LOCALAPPDATA","GENESIS_WINDOW_TYPOGRAPHY_PROFILE","GENESIS_STARTUP_PROFILE"):
            env[name]=home
        try:
            proc=subprocess.run([str(engine),"--headless","--path",str(client),"--script",str(Path(__file__).with_suffix(".gd")),"--",str(server.server_port)],env=env,capture_output=True,text=True,timeout=90)
            print(proc.stdout,proc.stderr,end="")
            if proc.returncode or "GENESIS_PERFORMANCE_WIRE_OK" not in proc.stdout or "SCRIPT ERROR:" in proc.stdout+proc.stderr:
                raise RuntimeError("Native performance wire probe failed")
            expected={"fixture-low":6,"fixture-balanced":6,"fixture-high":6,"fixture-switch":6,"fixture-down":1}
            if dict(received)!=expected or probes["slots"]!=5 or errors or any(peak[m]>n for m,n in {"fixture-low":1,"fixture-balanced":2,"fixture-high":4,"fixture-switch":4,"fixture-down":1}.items()):
                raise RuntimeError(f"Wire contract counts={received}, peaks={peak}, probes={probes}, errors={errors}")
            print(f"GENESIS_PERFORMANCE_WIRE_HTTP_OK requests={sum(received.values())} capacity_get={probes['slots']} peaks={dict(peak)}")
        finally:
            server.shutdown()
            thread.join(timeout=5)

if __name__=="__main__":
    import sys
    exercise_performance_wire(sys.argv[1],sys.argv[2])
