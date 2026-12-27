"""Protocol/connection unit tests; no installed service or credentials required."""
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("genesismap_mcp.py")


def run(*messages):
    env = os.environ.copy()
    env.pop("GENESIS_MCP_PAIR", None)
    p = subprocess.run([sys.executable, str(SCRIPT)], input="".join(json.dumps(x)+"\n" for x in messages),
                       capture_output=True, text=True, env=env, check=True, timeout=6)
    return [json.loads(line) for line in p.stdout.splitlines()]


class Protocol(unittest.TestCase):
    def test_lifecycle(self):
        out = run({"jsonrpc":"2.0","method":"initialize","id":1,"params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}},
                  {"jsonrpc":"2.0","method":"notifications/initialized"},
                  {"jsonrpc":"2.0","method":"tools/list","id":2},
                  {"jsonrpc":"2.0","method":"tools/call","id":3,"params":{"name":"state","arguments":{}}})
        self.assertEqual([x["id"] for x in out], [1,2,3])
        self.assertEqual(out[0]["result"]["protocolVersion"],"2025-06-18")
        names = {t["name"] for t in out[1]["result"]["tools"]}
        self.assertTrue({"inventory","state","get","set","invoke","map","diagnostics","screenshot","save_slots","approval_status"} <= names)
        self.assertTrue(out[2]["result"]["isError"])
        self.assertIn("pair",out[2]["result"]["content"][0]["text"].lower())


if __name__ == "__main__":
    unittest.main()
