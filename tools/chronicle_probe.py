"""QA-only loopback providers with different decisions. No internet inference."""
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from threading import Thread


def exercise_chronicle(check):
    def make_handler(model_index):
        class Mock(BaseHTTPRequestHandler):
            seen = {}
            def log_message(self, *_):
                pass

            def do_POST(self):
                if self.path != "/v1/chat/completions":
                    return self.send_error(404)
                try:
                    data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                    observation = json.loads(data["messages"][1]["content"])
                    if data["model"] != f"chronicle-model-{model_index}" or not observation.get("civilization"):
                        raise ValueError("wrong model or missing context")
                    scope = observation["scope"]
                    actor = observation["id"]
                    if scope not in ("resident", "tribe"):
                        raise ValueError("wrong scope")
                    key = (scope, actor)
                    n = self.seen.get(key, 0)
                    self.seen[key] = n + 1
                    if model_index == 2 and n >= 3:
                        return self.send_error(503)
                    if scope == "resident":
                        action = "social"
                        choices = (["befriend", "court", "care"],
                                   ["befriend", "betray", "care"],
                                   ["care", "befriend", "court"])[model_index]
                    else:
                        action = "civilization"
                        choices = (["pact", "trade", "faith", "found_nation"],
                                   ["faith", "betray", "peace", "trade"],
                                   ["trade", "faith", "pact"])[model_index]
                    content = json.dumps({"action": action, "choice": choices[n % len(choices)]})
                    body = json.dumps({"choices": [{"message":{"role":"assistant","content": content},
                                                  "finish_reason":"stop"}]}).encode()
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                except (KeyError, TypeError, ValueError):
                    return self.send_error(400)
        return Mock

    with ExitStack() as stack:
        handlers = [make_handler(i) for i in range(3)]
        ports = []
        for handler in handlers:
            server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), handler))
            worker = Thread(target=server.serve_forever, daemon=True)
            worker.start()
            stack.callback(worker.join, 5)
            stack.callback(server.shutdown)
            ports.append(str(server.server_port))
        check(ports)
        for handler in handlers:
            scopes = {scope for scope, _ in handler.seen}
            if scopes != {"resident", "tribe"} or min(handler.seen.values()) < 2:
                raise AssertionError("Expected independent residents and chiefs to make multiple model decisions")
        model_actors = [set(handler.seen) for handler in handlers]
        if any(model_actors[i] & model_actors[j] for i in range(3) for j in range(i + 1, 3)):
            raise AssertionError("One actor used more than one assigned model")
