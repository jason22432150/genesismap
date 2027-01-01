"""Real stdio client -> loopback bridge -> Godot scene + Rust. No external model."""
import argparse
import base64
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def wait_file(p, game):
    limit = time.monotonic()+45
    while time.monotonic()<limit:
        if p.is_file(): return p.read_text()
        if game.poll() is not None: raise RuntimeError("Game exited")
        time.sleep(.03)
    raise TimeoutError(p.name)


def exercise(godot, render=False, shot=None, project=None, bridge=None):
    with tempfile.TemporaryDirectory() as d:
        temp = Path(d)
        env = os.environ.copy()
        for name in ("HOME","XDG_DATA_HOME","XDG_CONFIG_HOME","XDG_CACHE_HOME","APPDATA","LOCALAPPDATA","GENESIS_TEST_FIXTURE"):
            env[name] = str(temp)
        env["GODOT_AUDIO_DRIVER"]="Dummy"
        with (temp/"native.log").open("w+",encoding="utf-8",errors="replace") as log:
            game = subprocess.Popen([godot,"--path",str(project or ROOT/"client"),"--rendering-method","gl_compatibility",
                                     *(["--headless"] if not render else []),"--script",str(ROOT/"tools/debug_mcp_fixture.gd")],
                                    env=env,stdout=log,stderr=log)
            class Mock(BaseHTTPRequestHandler):
                calls=0
                def do_POST(self):
                    Mock.calls+=1
                    self.send_response(503);self.end_headers()
                def log_message(self,*args): pass
            provider=ThreadingHTTPServer(("127.0.0.1",0),Mock)
            server=threading.Thread(target=provider.serve_forever,daemon=True);server.start()
            client = None
            seq = 0
            try:
                pair=wait_file(temp/"pair", game)
                port,token=pair.split(":")
                def raw(obj):
                    with socket.create_connection(("127.0.0.1",int(port)),timeout=5) as conn:
                        conn.settimeout(10)
                        conn.sendall(json.dumps(obj).encode()+b"\n")
                        return json.loads(conn.makefile("rb").readline())
                assert not raw({"token":"0"*64,"tool":"state","arguments":{}})["ok"]
                client=subprocess.Popen([sys.executable,str(bridge or ROOT/"tools/genesismap_mcp.py")],env=dict(env,GENESIS_MCP_PAIR=pair),
                                        stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding="utf-8")
                counter=0
                def rpc(method,params):
                    nonlocal counter
                    counter+=1
                    client.stdin.write(json.dumps(dict(jsonrpc="2.0",id=counter,method=method,params=params))+"\n");client.stdin.flush()
                    r=json.loads(client.stdout.readline());assert r["id"]==counter and "result" in r,r
                    return r["result"]
                def action(tool, expect=True, **args):
                    r=rpc("tools/call",{"name":tool,"arguments":args})
                    assert not r.get("isError") if expect else r.get("isError"), (tool,args,r)
                    if not expect: return r["content"][0]["text"]
                    if tool=="screenshot":return r["content"][0]["data"]
                    return json.loads(r["content"][0]["text"])
                def human(cmd):
                    nonlocal seq
                    p=temp/("cmd-"+str(seq))
                    src=temp/"cmd.new";src.write_text(cmd);src.replace(p)
                    wait_file(temp/("ack-"+str(seq)),game)
                    seq+=1
                def button(id):return action("invoke",id=id)
                def edit(id,value):return action("set",id=id,value=value)
                def decision(r,cmd):
                    tid=r["ticket"];assert r["status"]=="pending"
                    assert action("approval_status",ticket=tid)["status"]=="pending"
                    human(cmd)
                    return action("approval_status",ticket=tid)
                rpc("initialize",{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"game-test","version":"1"}})
                client.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');client.stdin.flush()
                assert len(rpc("tools/list",{})["tools"])==11
                rows=action("inventory")
                ids=[x["id"] for x in rows]
                assert len(ids)==len(set(ids)) and len(ids)>=210
                for ident in ("AIWorkspaceConnection","AIWorkspaceAssignment","AIWorkspaceLearning","AIWorkspaceStatus",
                              "ObservationTabJournal","ObservationTabChronicle","ObservationTabAI","ObservationAIClose","ObservationAITranscript"):
                    assert next(x for x in rows if x["id"]==ident)["type"]=="button"
                workspace = next(x for x in rows if x["id"]=="WorkspacePreset")
                assert workspace["type"]=="choice" and workspace["available"]
                edit("WorkspacePreset",1); edit("WorkspacePreset",0)
                action("set",False,id="WorkspacePreset",value=3)
                for name in ("AILearningLimit","AILearningLimitApply","AILearningToggle1","AILearningRollback1","AILearningToggle2","AILearningRollback2"):
                    assert next(x for x in rows if x["id"]==name)["type"]=="human_only"
                action("set",False,id="AILearningToggle1",value=True)
                assert not [x["id"] for x in rows if not x["available"] and x["type"]!="human_only"], [x["id"] for x in rows if not x["available"]]
                assert all(next(x for x in rows if x["id"]==name)["type"]=="button" for name in ("AITranscriptToggle","AITranscriptClose","ControlWindowToggle","ControlWindowDock","ControlWindowControls","ControlWindowJournal","ControlWindowChronicle"))
                button("WorkspaceToolsToggle")
                assert action("get",id="AITranscriptToggle")["visible"]
                assert action("get",id="ControlWindowToggle")["visible"]
                for ident in ("AIWorkspaceThinking", "AIThinkingOpen", "AIThinkingMode", "AIThinkingPreset", "AIThinkingTokens", "AIThinkingTimeout", "AIThinkingTemperature", "AIThinkingHistory", "AIThinkingEnabled", "AIThinkingReasoningBudget", "AIThinkingApply", "AIThinkingReset", "AIThinkingProfile", "AIThinkingProfileMode", "AIThinkingProfileApply", "AIThinkingActor", "AIThinkingActorMode", "AIThinkingActorApply", "AIThinkingProbe", "AIThinkingProbeConfirm", "AIThinkingProbeCancel", "AICapacityProbe", "AIMeetingPeer", "AIMeetingStart", "AIMeetingLimit", "AIProfileSelection", "AIProfileEdit", "AIProfileForget", "AIProfileRemoveConfirm", "AIProfileRemoveCancel", "AIProfileEditConfirm", "AIProfileEditCancel", "AIProfileRefreshSources", "AIProfileRefreshConfirm", "AIProfileRefreshCancel", "AIEnvSource", "WizardEnvSource", "AIDialogueMode", "AIPerformancePreset", "AIModelProbe", "AIModelCatalog", "ContinueLastWorld", "RestoreLatestSave", "EventLocationReturn", "ChronicleLatestModelLocate", "ValleyJournalLocate0", "ChronicleEventLocate0", "ChronicleWildlifeLocate0", "ChronicleMemoryLocate0", "ChronicleBattleLocate0"):
                    assert next(x for x in rows if x["id"]==ident)["type"]=="human_only"
                    action("get",False,id=ident);action("invoke",False,id=ident)
                action("set",False,id="AIPerformancePreset",value=2)
                action("set",False,id="AIThinkingMode",value=3)
                action("set",False,id="AIThinkingTokens",value=512)
                action("set",False,id="AIThinkingProfileMode",value=4)
                action("set",False,id="AIDialogueMode",value=True)
                action("set",False,id="AIMeetingPeer",value=1)
                action("set",False,id="AIMeetingLimit",value=48)
                action("set",False,id="AIProfileSelection",value=1)
                action("set",False,id="AIEnvSource",value=2)
                action("set",False,id="WizardEnvSource",value=2)
                transcript_toggle = next(x for x in action("inventory") if x["id"]=="AITranscriptToggle")
                if not render:
                    assert not transcript_toggle["enabled"]
                elif transcript_toggle["enabled"]:
                    button("AITranscriptToggle")
                    shown={x["id"]:x for x in action("inventory")}
                    assert shown["AITranscriptClose"]["visible"]
                    assert set(k for k in shown if k.startswith("AITranscript"))=={"AITranscriptToggle","AITranscriptClose"}
                    button("AITranscriptClose")
                    assert not next(x for x in action("inventory") if x["id"]=="AITranscriptClose")["visible"]
                native_toggle = next(x for x in rows if x["id"]=="ControlWindowToggle")
                if not render:
                    assert not native_toggle["enabled"]
                elif native_toggle["enabled"]:
                    button("ControlWindowToggle")
                    detached = {x["id"]:x for x in action("inventory")}
                    if detached["ControlWindowDock"]["visible"]:
                        assert detached["RunPause"]["visible"]
                        button("ControlWindowControls")
                        button("ControlWindowDock")
                        docked = {x["id"]:x for x in action("inventory")}
                        assert not docked["ControlWindowDock"]["visible"] and docked["RunPause"]["visible"]
                assert action("state")["paused"]
                human("wizard")
                wizard_rows = action("inventory")
                assert not [x["id"] for x in wizard_rows if x["type"]=="unreviewed"]
                wizard_ids = {x["id"]:x for x in wizard_rows if x["id"].startswith("Wizard")}
                assert all(wizard_ids[f"WizardRole{i}"]["type"]=="human_only" for i in range(6))
                assert wizard_ids["WizardBudget"]["type"]=="human_only"
                assert wizard_ids["WizardUnlimitedLocal"]["type"]=="human_only"
                for ident in ("WizardQuickStart", "WizardExistingProfile", "WizardReuseProfile", "WizardBatchScope", "WizardBatchProfile", "WizardBatchApply"):
                    assert wizard_ids[ident]["type"]=="human_only"
                    action("get",False,id=ident);action("invoke",False,id=ident);action("set",False,id=ident,value=0)
                setup_ids = ['WizardMapPreset', 'WizardMapSize', 'WizardMapSeed', 'WizardMapReroll', 'WizardVillageSpecies0', 'WizardVillageSpecies1', 'WizardVillageSpecies2', 'WizardVillagePopulation0', 'WizardVillagePopulation1', 'WizardVillagePopulation2']
                assert all(wizard_ids[ident]["type"]=="human_only" for ident in setup_ids)
                for ident in setup_ids:
                    action("get",False,id=ident)
                    action("invoke",False,id=ident)
                    action("set",False,id=ident,value=0)
                assert next(x for x in rows if x["id"]=="AIUnlimitedLocal")["type"]=="human_only"
                for i in range(12):
                    assert next(x for x in rows if x["id"]==f"ValleyJournalRow{i}")["type"]=="human_only"
                for name in ("Toggle","Close","Dock","Wide","All","Model","Local","Aid","Follow","Latest","MapToggle"):
                    assert next(x for x in rows if x["id"]=="ValleyJournal"+name)["type"]=="button"
                action("set",False,id="WizardUnlimitedLocal",value=True)
                action("set",False,id="AIUnlimitedLocal",value=True)
                for ident in ["WizardKey","WizardProbe","WizardFinish","WizardRole0","StartAIWorld"]:
                    action("get",False,id=ident)
                    action("invoke",False,id=ident)
                action("invoke",False,id="Step")
                action("screenshot",False)
                human("wizard_close")
                for ident in ("HudCollapse", "HudExpand"):
                    assert next(x for x in rows if x["id"]==ident)["type"]=="button"
                button("HudCollapse")
                assert action("get",id="HudExpand")["visible"] and not action("get",id="TabObserve")["visible"]
                button("HudExpand")
                assert not action("get",id="HudExpand")["visible"] and action("get",id="TabObserve")["visible"]
                action("get",False,id="AICredential");action("invoke",False,id="DebugMcpPair")
                action("invoke",False,id="os.execute");action("set",False,id="Mode",value=True)
                assert action("get",id="Mode")["value"]==2
                action("set",False,id="Mode",value=1)
                assert action("get",id="Mode")["value"]==2
                human("human_editor")
                assert action("get",id="Mode")["value"]==1
                button("TabMap");edit("Tool",2);edit("Terrain",1)
                action("map",action="edit",x=4,y=3)
                assert action("map",action="focus",x=4,y=3)["terrain"]==1
                edit("Radius",2)
                assert decision(action("map",action="edit",x=6,y=6),"decline")["status"]=="declined"
                edit("Radius",0);edit("Tool",1)
                action("map",action="rectangle",x=1,y=1,x2=2,y2=2)
                edit("Tool",2);assert decision(button("ApplySelection"),"decline")["status"]=="declined"
                action("map",False,action="select",x=4,y=3)
                edit("Tool",0);assert action("map",action="select",x=4,y=3)["state"]["selection"]==[4,3]
                action("map",False,action="edit",x=-1,y=0)
                action("set",False,id="Mode",value=2)
                human("human_god")
                assert action("get",id="Mode")["value"]==2
                r=action("map",action="spawn",x=4,y=3,species="Human")
                assert r["state"]["residents"]>=1
                t=action("state")["tick"];button("Step");assert action("state")["tick"]==t+1
                speed_choices=action("get",id="Speed")["choices"]
                assert [c["value"] for c in speed_choices]==[7,8,4,5,0,1,2,3,6],speed_choices
                for ident,rate in [(0,1),(1,2),(2,4),(3,8),(4,.25),(5,.5),(7,.0625),(8,.125)]:
                    edit("Speed",ident); snapshot=action("state")
                    assert action("get",id="Speed")["value"]==ident and snapshot["speed"]==rate
                    assert snapshot["displayed_speed"]==rate*4 and snapshot["target_ticks_per_second"]==0
                action("set",False,id="Speed",value=9)
                edit("Speed",2);assert action("state")["speed"]==4
                assert action("diagnostics",kind="resident",resident_id=1)["id"]==1
                assert isinstance(action("diagnostics",kind="events"),list)
                button("TabMore");button("MoreSave")
                assert not action("save_slots")["manual"]["exists"]
                r=button("Save");action("invoke",False,id="Step")
                assert decision(r,"decline")["status"]=="declined"
                assert not action("save_slots")["manual"]["exists"]
                assert decision(button("Save"),"allow")["status"]=="dispatched"
                assert action("save_slots")["manual"]["exists"]
                saved_tick=action("state")["tick"];button("Step")
                assert decision(button("Load"),"allow")["status"]=="dispatched"
                assert action("state")["tick"]==saved_tick
                button("MoreWorld");edit("Seed","43");edit("WorldWidth",32);edit("WorldHeight",32)
                r=button("Generate");human("change_seed");assert decision(r,"allow")["status"]=="stale"
                edit("Seed","43");assert decision(button("Generate"),"allow")["status"]=="dispatched"
                assert action("state")["seed"]=="43" and action("state")["width"]==32
                assert decision(action("backup",action="create"),"allow")["status"]=="dispatched"
                assert action("save_slots")["debug_backup"]["exists"]
                button("Step");assert decision(action("backup",action="restore"),"allow")["outcome"]["ok"]
                assert action("state")["tick"]==0
                button("MoreAI");edit("AIToggle",True);button("AIWorkspaceConnection");edit("AIProfileID","debug");edit("AIModel","offline-fixture")
                action("set",False,id="AIEndpoint",value="https://user:secret@example.org/v1/chat/completions")
                edit("AIEndpoint",f"http://127.0.0.1:{provider.server_port}/v1/chat/completions");edit("AIRequiresKey",False)
                assert decision(button("AIProfileSave"),"allow")["status"]=="dispatched"
                status=action("diagnostics",kind="ai")
                assert any(p["id"]=="debug" and p["requests"]==0 for p in status["profiles"]),status
                action("screenshot",False);edit("AIToggle",False);button("MoreWorld")
                assert decision(button("TribalDemo"),"allow")["status"]=="dispatched"
                button("MoreAI");edit("AIToggle",True);button("AIWorkspaceAssignment");edit("AIActorType",0);edit("AIActor",0)
                edit("AIAgentProfile",1);edit("AIPeriod",3600);edit("AIBudget",1)
                assert decision(button("AIAssign"),"allow")["status"]=="dispatched"
                assert any(x["external"] and x["attempt_budget"]==1 for x in action("diagnostics",kind="ai")["agents"])
                button("AIWorkspaceStatus"); assert not action("get",id="AIActorType")["visible"]
                button("AIWorkspaceLearning"); assert not action("get",id="AIEndpoint")["visible"]
                button("AIWorkspaceAssignment"); assert action("get",id="AIActorType")["visible"]
                for ident in ["AITrigger","Step","RunPause"]:
                    assert decision(button(ident),"decline")["status"]=="declined"
                assert Mock.calls==0 and all(p["requests"]==0 for p in action("diagnostics",kind="ai")["profiles"])
                assert decision(button("RunPause"),"allow")["status"]=="dispatched"
                assert not action("state")["paused"] and action("state")["speed"]==4
                assert decision(edit("Speed",3),"decline")["status"]=="declined"
                assert action("state")["speed"]==4
                assert decision(edit("Speed",3),"allow")["status"]=="dispatched"
                assert action("state")["speed"]==8
                # Moving from a manual minimum pace to Auto can later accelerate
                # even if the current model is still thinking. It requires consent.
                edit("Speed",7);assert action("state")["speed"]==0.0625
                assert decision(edit("Speed",6),"decline")["status"]=="declined"
                assert action("state")["speed"]==0.0625
                assert decision(edit("Speed",6),"allow")["status"]=="dispatched"
                assert action("state")["speed"] in (0.0625,0.125,0.25)
                button("RunPause");edit("Speed",0)
                assert all(p["requests"]<=1 for p in action("diagnostics",kind="ai")["profiles"])
                assert Mock.calls<=1  # permitted single local fixture attempt after approving RunPause
                action("screenshot",False);edit("AIToggle",False);button("TabObserve")
                assert all(token not in json.dumps(v) for v in (rows,status,action("diagnostics",kind="audit")))
                if render:
                    # Protected panels must be absent for two freshly rendered frames.
                    time.sleep(.4)
                    png=base64.b64decode(action("screenshot"),validate=True)
                    assert png.startswith(b"\x89PNG\r\n\x1a\n")
                    if shot: Path(shot).write_bytes(png)
                else: action("screenshot",False)
                human("off");action("state",False);human("on");assert (temp/"pair").read_text()!=pair;action("state",False)
                human("end");assert game.wait(timeout=15)==0
                print("GENESIS_MCP_E2E_OK registered=%d rendered=%s"%(len(rows),render))
            finally:
                provider.shutdown();provider.server_close();server.join(timeout=2)
                if client is not None: client.kill();client.wait()
                if game.poll() is None: game.kill();game.wait()
                log.seek(0);output=log.read()
                if "SCRIPT ERROR:" in output or "Parse Error:" in output: raise RuntimeError(output[-6000:])


if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("--godot",required=True);p.add_argument("--render",action="store_true");p.add_argument("--shot");args=p.parse_args()
    exercise(args.godot,args.render,args.shot)
