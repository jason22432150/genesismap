"""Launch two distinct, loopback-only models; the western service then goes offline."""
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from threading import Thread


def exercise_valley(check):
    def make_handler(model, choice):
        class Mock(BaseHTTPRequestHandler):
            seen = []

            def log_message(self, *_):
                pass

            def do_POST(self):
                if self.path != "/v1/chat/completions":
                    return self.send_error(404)
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                observation = json.loads(data["messages"][1]["content"])
                if data["model"] != model or observation["scope"] != "tribe":
                    return self.send_error(400)
                round_no = observation["valley"]["round"]
                self.seen.append((observation["id"], round_no))
                forecast = observation["valley"]["forecast"]
                assert forecast["donor"] == observation["id"] == (round_no - 1) % 2 + 1
                assert forecast["settle_tick"] == round_no * 60 and 0 <= forecast["gift_if_share"] <= 6
                assert observation["valley"]["goal"] in ("cooperative_resilience", "reciprocal_resilience")
                assert "Return exactly one strict JSON object from native available_actions only" in data["messages"][0]["content"]
                assert {"action": "granary", "choice": choice} in observation["available_actions"]
                assert "native maximum transfers, not obligations" in data["messages"][0]["content"]
                if model == "granary-west" and round_no >= 2:
                    return self.send_error(400)
                content = json.dumps({"action": "granary", "choice": choice})
                body = json.dumps({"choices": [{"message": {"role": "assistant", "content": content},
                                                "finish_reason": "stop"}]}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        return Mock

    with ExitStack() as resources:
        handlers = [make_handler("granary-west", "share"), make_handler("granary-east", "keep")]
        ports = []
        for handler in handlers:
            server = resources.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), handler))
            thread = Thread(target=server.serve_forever, daemon=True)
            thread.start()
            resources.callback(thread.join, 5)
            resources.callback(server.shutdown)
            ports.append(str(server.server_port))
        check(ports)
        for actor, handler in enumerate(handlers, 1):
            if not handler.seen or any(source != actor or source != (round_no - 1) % 2 + 1 for source, round_no in handler.seen):
                raise AssertionError("provider received wrong scoped resident or tribe")
