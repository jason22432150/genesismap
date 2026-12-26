"""Loopback-only test models for a fictional civilization battle."""
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import json


def exercise_battle(check):
    def handler(index):
        class Fixture(BaseHTTPRequestHandler):
            seen = {}
            choices = []
            errors = 0
            def log_message(self, *_):
                pass
            def do_POST(self):
                if self.path != "/v1/chat/completions":
                    return self.send_error(404)
                try:
                    data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                    obs = json.loads(data["messages"][1]["content"])
                    scope = obs["scope"]
                    if data["model"] != f"battle-model-{index}" or scope not in ("tribe", "resident"):
                        raise ValueError("invalid fixture scope")
                    battle = obs["civilization"]["battle"]
                    key = scope, obs["id"]
                    n = self.seen.get(key, 0)
                    self.seen[key] = n + 1
                    if index == 2 and n >= 2:
                        type(self).errors += 1
                        return self.send_error(503)
                    if scope == "resident":
                        action = "social"
                        choice = "flee" if index == 1 and n >= 3 else ("guard" if index in (0, 1) else "befriend")
                    else:
                        action = "civilization"
                        if index == 0:
                            choice = "declare_war" if n < 2 else ("defend" if n < 4 else ("withdraw" if n < 6 else "peace"))
                        elif index == 1:
                            choice = "defend" if n < 6 else "peace"
                        else:
                            choice = "trade" if n == 0 else "faith"
                    if not isinstance(battle, dict):
                        raise ValueError("missing real battle observations")
                    self.choices.append((scope, choice))
                    content = json.dumps({"action": action, "choice": choice})
                    body = json.dumps({"choices": [{"message": {"role": "assistant", "content": content},
                                                  "finish_reason": "stop"}]}).encode()
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                except (KeyError, TypeError, ValueError):
                    self.send_error(400)
        return Fixture
    with ExitStack() as stack:
        handlers = [handler(i) for i in range(3)]
        ports = []
        for h in handlers:
            server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), h))
            worker = Thread(target=server.serve_forever, daemon=True)
            worker.start()
            stack.callback(worker.join, 5)
            stack.callback(server.shutdown)
            ports.append(str(server.server_port))
        check(ports)
        if not handlers[2].errors:
            raise AssertionError("Expected an independent model outage during the game")
        for h in handlers:
            if {scope for scope, _ in h.seen} != {"resident", "tribe"}:
                raise AssertionError("Expected both resident and council decisions for each model")
        if ("tribe", "declare_war") not in handlers[0].choices or ("tribe", "defend") not in handlers[1].choices:
            raise AssertionError("Expected opposing autonomous decisions")
