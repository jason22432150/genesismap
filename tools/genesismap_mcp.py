"""GenesisMap local MCP stdio bridge. Python 3.9+. No game launch, shell or remote hosts."""
import json
import os
import re
import socket
import sys

PAIR = re.compile(r"([1-9][0-9]{0,4}):([0-9a-f]{64})\Z")
MAX_LINE = 65536
MAX_REPLY = 3145728
VERSIONS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
ID = {"type":"string","maxLength":80}
INTEGER = {"type":"integer","minimum":0,"maximum":4095}
TOOLS = {}


def tool(name, description, props=None, required=None):
    props = props or {}
    TOOLS[name] = {"name":name,"description":description,
                   "inputSchema":{"type":"object","properties":props,"required":list(props) if required is None else required,
                                  "additionalProperties":False}}


tool("inventory","List reviewed game control IDs, types, labels, permissions and visibility. Navigate via Tab* controls.")
tool("get","Read one option, including choices and limits.",{"id":ID})
tool("set","Edit one visible field using its native UI path; choices use zero-based integer indices.",{"id":ID,"value":{"type":["integer","boolean","string"]}})
tool("invoke","Press one visible allowlisted game action. Risky actions return an in-game approval request.",{"id":ID})
tool("state","Read current mode, world, tick, paused state, camera selection and entity counts.")
tool("map","Operate a tile using real game controls. edit applies current editor brush; select never paints.",{"action":{"enum":["select","focus","spawn","edit","rectangle"]},"x":INTEGER,"y":INTEGER,"x2":INTEGER,"y2":INTEGER,"species":{"enum":["Human","Elf","Dwarf","Orc"]}},["action","x","y"])
tool("diagnostics","Read bounded game events, resident/AI decisions, connection counters or local MCP operation audit.",{"kind":{"enum":["events","resident","ai","audit"]},"resident_id":{"type":"integer","minimum":1}},["kind"])
tool("screenshot","Capture only the game's rendered viewport; refused on protected screens.")
tool("save_slots","Inspect fixed save slots (never arbitrary paths). Use Save/Load/Previous/AutoLoad/AutoPrevious via invoke.")
tool("backup","Create/rotate or restore a separate fixed game backup. Paused game + local confirmation required.",{"action":{"enum":["create","restore","restore_previous"]}})
tool("approval_status","Read outcome of a user decision; cannot approve it.",{"ticket":ID})


def call(name, arguments):
    def error(reason):
        return {"isError":True,"content":[{"type":"text","text":reason}]}
    if name not in TOOLS or not isinstance(arguments, dict):
        return error("Unknown tool or invalid arguments.")
    pair = PAIR.fullmatch(os.environ.get("GENESIS_MCP_PAIR",""))
    if not pair or int(pair[1]) > 65535:
        return error("Pair in game Settings and set GENESIS_MCP_PAIR for this client; restart the MCP server.")
    try:
        req = json.dumps({"token":pair[2],"tool":name,"arguments":arguments},allow_nan=False,separators=(",",":")).encode()+b"\n"
    except (TypeError, ValueError, RecursionError):
        return error("Invalid JSON arguments.")
    if len(req) > 8192:
        return error("Request too large.")
    try:
        with socket.create_connection(("127.0.0.1",int(pair[1])),timeout=5) as conn:
            conn.settimeout(12)
            conn.sendall(req)
            with conn.makefile("rb") as pipe:
                line = pipe.readline(MAX_REPLY+1)
        if not line.endswith(b"\n") or len(line) > MAX_REPLY:
            return error("Incomplete or oversized game response.")
        answer = json.loads(line)
        if not answer.get("ok"):
            return error(str(answer.get("error","Operation rejected."))[:256])
        result = answer["result"]
        if name == "screenshot":
            return {"content":[{"type":"image","mimeType":"image/png","data":result["png"]}]}
        return {"content":[{"type":"text","text":json.dumps(result,ensure_ascii=False,separators=(",",":"))}]}
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return error("Game unavailable, pairing expired, or invalid response. Check Settings in the running game.")


def main():
    initialized = False
    for raw in iter(lambda:sys.stdin.buffer.readline(MAX_LINE+1),b""):
        if len(raw)>MAX_LINE:
            return
        ident = None
        def reply(**payload):
            print(json.dumps({"jsonrpc":"2.0","id":ident,**payload},separators=(",",":")),flush=True)
        try:
            msg = json.loads(raw)
        except (ValueError,RecursionError):
            reply(error={"code":-32700,"message":"Parse error"})
            continue
        if not isinstance(msg,dict) or msg.get("jsonrpc")!="2.0" or not isinstance(msg.get("method"),str):
            reply(error={"code":-32600,"message":"Invalid request"})
            continue
        if "id" not in msg:
            continue
        ident = msg["id"]
        if type(ident) not in (str,int):
            ident = None
            reply(error={"code":-32600,"message":"Invalid id"})
            continue
        method = msg["method"]
        p = msg.get("params",{})
        if not isinstance(p,dict):
            reply(error={"code":-32602,"message":"Invalid parameters"})
        elif method == "initialize":
            ver = p.get("protocolVersion")
            initialized=True
            reply(result={"protocolVersion":ver if ver in VERSIONS else VERSIONS[0],"capabilities":{"tools":{}},
                          "serverInfo":{"name":"genesismap-debug","version":"1.0.0"}})
        elif method == "ping":
            reply(result={})
        elif not initialized:
            reply(error={"code":-32002,"message":"Initialize first"})
        elif method == "tools/list":
            reply(result={"tools":list(TOOLS.values())})
        elif method == "tools/call" and isinstance(p.get("name"),str):
            reply(result=call(p["name"],p.get("arguments",{})))
        else:
            reply(error={"code":-32601,"message":"Unknown method"})


if __name__ == "__main__":
    main()
