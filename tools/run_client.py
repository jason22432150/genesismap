"""Build and launch the actual native Godot client. Uses only Python stdlib."""
import argparse
import filecmp
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
import platform
import shutil
import subprocess
import tempfile
import threading
import urllib.request
import zipfile
from pathlib import Path

from valley_probe import exercise_valley
from chronicle_probe import exercise_chronicle
from battle_probe import exercise_battle
from wizard_probe import exercise_wizard
from local_ai_preset_probe import exercise_preset, exercise_remembered, exercise_multi_env, exercise_env_unlimited, exercise_env_sync
from thinking_settings_fixture import exercise_thinking_settings
from transcript_window_probe import exercise_transcript
from resident_ai_activity_probe import run_resident_ai_activity_probe
from pacing_wire_probe import exercise_pacing_wire
from settings_ux_probe import exercise_settings_ux
from performance_wire_probe import exercise_performance_wire
from dialogue_wire_probe import exercise_dialogue_wire

ROOT = Path(__file__).resolve().parents[1]
CLIENT = ROOT / "client"
RELEASE = "4.4.1-stable"
# From godotengine/godot-builds release SHA512-SUMS.txt (not fetched at runtime).
HOSTS = {
    "Linux": ("linux.x86_64", "libgenesis_bridge.so", "ef4e76880a514257175544952c61191106fdef3095b909bafed9fcbeb230c3e5533920a0f3012882dd4bbde83028a67549825794e2d2c3cf76eba7918b71370e"),
    "Darwin": ("macos.universal", "libgenesis_bridge.dylib", "e72933ed15db495a29c918b27adc83596b6a4dc59ec72c927e1591333df14f0eb57c515a94f9f5a0ed8a13053d55f6aedf56f2a2d828add2ef3f79c698db714b"),
    "Windows": ("win64.exe", "genesis_bridge.dll", "266978b803f7532edc69bdd5d8c4fdced0ea97aef1224a8879616398a2559e135520e186add06b532aa92bdfeecf6ac024634024de4b3abd69f6c34e6d6d0563"),
}


def fetch_engine(tmp, host):
    suffix, _, checksum = HOSTS[host]
    name = f"Godot_v{RELEASE}_{suffix}"
    url = f"https://github.com/godotengine/godot-builds/releases/download/{RELEASE}/{name}.zip"
    archive = tmp / "engine.zip"
    urllib.request.urlretrieve(url, archive)
    digest = hashlib.sha512()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != checksum:
        raise RuntimeError("Godot download failed SHA-512 verification")
    if host == "Darwin":
        # Apple's ditto preserves executable modes and app bundle symlinks.
        subprocess.run(["ditto", "-x", "-k", str(archive), str(tmp)], check=True)
        return str(tmp / "Godot.app/Contents/MacOS/Godot")
    with zipfile.ZipFile(archive) as package:
        path = Path(package.extract(name, tmp))
    path.chmod(0o755)
    return str(path)


def mock_provider_process(check, *, llama_cpp=False, unlimited=False):
    received = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            return

        def do_POST(self):
            try:
                size = int(self.headers["Content-Length"])
                if not 0 < size <= 32_768:
                    raise ValueError("oversized request")
                payload = json.loads(self.rfile.read(size))
                if (
                    self.path != "/v1/chat/completions"
                    or self.headers.get("Authorization") is not None
                    or any(k in payload for k in ("tool_calls", "tools", "functions", "function_call"))
                    or [m["role"] for m in payload["messages"]] != ["system", "user"]
                ):
                    raise ValueError("unexpected request contract")
                model = payload["model"]
                if llama_cpp:
                    scope = json.loads(payload["messages"][1]["content"])["scope"]
                    validate_mock_llama(payload, scope)
                    expected_models = ("llama-unlimited", "llama-finite") if unlimited else ("llama-resident", "llama-tribe", "llama-truncated")
                    if model not in expected_models or scope != ("tribe" if model == "llama-tribe" else "resident"):
                        raise ValueError("wrong scoped integration fixture")
                    available = json.loads(payload["messages"][1]["content"])["available_actions"]
                    if model == "llama-resident" and {"action":"rest"} not in available:
                        raise ValueError("real Rest is not a native candidate")
                    received.append(model)
                    action = '{"action":"rest"}' if scope == "resident" and not unlimited else '{"action":"wait"}'
                    finish = "length" if model == "llama-truncated" else "stop"
                else:
                    if model != "fixture-model" or any(field in payload for field in (
                        "response_format", "chat_template_kwargs",
                    )) or payload.get("temperature") != 0 or payload.get("max_tokens") != 256:
                        raise ValueError("default model provider received compatibility fields")
                    available = json.loads(payload["messages"][1]["content"])["available_actions"]
                    if {"action": "build", "building": "settlement"} not in available or {"action": "build", "building": "warehouse"} in available:
                        raise ValueError("fixture did not expose the exact available action list")
                    received.append("ok")
                    action, finish = '{"action":"build","building":"warehouse"}', "stop"
                message = {"role": "assistant", "content": action}
                if finish == "length":
                    message = {"role": "assistant", "content": "", "reasoning_content": "fixture-reasoning-must-not-leak"}
                body = json.dumps({
                    "id": "fixture-response",
                    "choices": [{"message": message, "finish_reason": finish}],
                    "usage": {"prompt_tokens": 12, "completion_tokens": 3, "total_tokens": 15},
                }).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except (ValueError, KeyError, TypeError):
                received.append("unexpected")
                self.send_error(400)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        background = threading.Thread(target=server.serve_forever, daemon=True)
        background.start()
        try:
            check(server.server_address[1])
        finally:
            server.shutdown()
            background.join(timeout=5)
        expected = ["llama-finite"] + ["llama-unlimited"] * 104 if unlimited else (["llama-resident", "llama-tribe", "llama-truncated"] if llama_cpp else ["ok"])
        if sorted(received) != expected:
            raise RuntimeError("scoped loopback provider requests did not match their bounded fixtures")


def validate_mock_llama(payload, scope):
    expected_cap = 128
    if (payload.get("chat_template_kwargs") != {"enable_thinking": False}
            or payload.get("temperature") != 0 or payload.get("max_tokens") != expected_cap
            or payload.get("stream") is not False or payload.get("n") != 1):
        raise ValueError("llama.cpp options changed")
    fmt = payload["response_format"]
    schema = fmt["json_schema"]
    if fmt.get("type") != "json_schema" or schema.get("strict") is not True or not schema.get("name"):
        raise ValueError("not a strict named JSON schema")
    exact = set()
    allowed = {
        "resident": {"wait": None, "rest": None, "social": ("choice", {"befriend", "betray", "court", "care", "guard", "flee"})},
        "tribe": {"wait": None, "build": ("building", {"settlement", "warehouse", "workshop"}),
                  "craft": ("batches", {1, 2, 3, 4}), "set_policy": ("policy", {"subsistence", "craft", "territorial"})},
    }[scope]
    seen = set()
    for branch in schema["schema"]["anyOf"]:
        fields = branch["properties"]
        action, = fields["action"]["enum"]
        if (action in seen or action not in allowed or branch.get("type") != "object" or branch.get("additionalProperties") is not False
                or set(branch["required"]) != set(fields)):
            raise ValueError("schema has invalid, duplicate or extra fields")
        seen.add(action)
        arg = allowed[action]
        if arg is None:
            if set(fields) != {"action"}:
                raise ValueError("unexpected action arguments")
            exact.add(json.dumps({"action": action}, sort_keys=True))
        else:
            key, values = arg
            field = fields[key]
            if set(fields) != {"action", key} or not field["enum"] or not set(field["enum"]) <= values:
                raise ValueError("invalid exact argument enum")
            exact.update(json.dumps({"action": action, key: value}, sort_keys=True) for value in field["enum"])
    observation = json.loads(payload["messages"][1]["content"])
    expected = {json.dumps(value, sort_keys=True) for value in observation["available_actions"]}
    if exact != expected or len(exact) < 2 or json.dumps({"action": "wait"}, sort_keys=True) not in exact:
        raise ValueError("wire grammar differs from actual native action mask")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--godot", default="godot", help="installed Godot executable")
    group.add_argument("--fetch-engine", action="store_true", help="download the pinned CI engine into a temporary directory")
    parser.add_argument("--smoke", action="store_true", help="headless entry-point test with isolated saves")
    args = parser.parse_args()
    host = platform.system()
    if host not in HOSTS:
        parser.error(f"unsupported OS: {host}")
    subprocess.run(["cargo", "build", "--locked", "-p", "genesis-bridge"], cwd=ROOT, check=True)
    metadata = json.loads(subprocess.check_output(["cargo", "metadata", "--locked", "--no-deps", "--format-version", "1"], cwd=ROOT))
    library = HOSTS[host][1]
    out = CLIENT / "bin"
    out.mkdir(exist_ok=True)
    source, installed = Path(metadata["target_directory"]) / "debug" / library, out / library
    # Never truncate a library already mapped by another launcher. Windows
    # might keep the old DLL locked, so unchanged builds skip replacement.
    if not installed.exists() or not filecmp.cmp(source, installed, shallow=False):
        with tempfile.NamedTemporaryFile(prefix=".bridge-", dir=out, delete=False) as staging:
            temp_native = Path(staging.name)
        try:
            shutil.copy2(source, temp_native)
            os.replace(temp_native, installed)
        except PermissionError as error:
            raise RuntimeError("Close the running GenesisMap window before replacing its native library.") from error
        finally:
            temp_native.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(prefix="genesismap-") as folder:
        tmp = Path(folder)
        engine = fetch_engine(tmp, host) if args.fetch_engine else args.godot
        env = os.environ.copy()
        if args.smoke:
            # Godot normally uses per-platform app data for user://.
            for var in ("HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "APPDATA", "LOCALAPPDATA"):
                env[var] = str(tmp)
            env["GENESIS_WINDOW_TYPOGRAPHY_PROFILE"] = str(tmp)
            env["GENESIS_STARTUP_PROFILE"] = str(tmp)
        base = [engine, "--path", str(CLIENT)]
        subprocess.run(base + ["--headless", "--editor", "--import"], env=env, check=True, timeout=120)
        if not args.smoke:
            subprocess.run(base, env=env, check=True)
            return
        def assert_process(arguments, marker, *, additional_markers=()):
            try:
                result = subprocess.run(base + arguments, env=env, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, text=True, errors="replace", timeout=90)
            except subprocess.TimeoutExpired as error:
                # Preserve markers already observed during a genuine timeout.
                partial = error.stdout or ""
                print(partial.decode(errors="replace") if isinstance(partial, bytes) else partial, end="")
                raise
            print(result.stdout, end="")
            result.check_returncode()
            lines = set(result.stdout.splitlines())
            missing = [expected for expected in (marker, *additional_markers) if expected not in lines]
            if missing or "SCRIPT ERROR:" in result.stdout:
                raise RuntimeError(f"Godot did not complete the real entry-point assertions: {missing or [marker]}")

        assert_process(["--headless", "--", "--genesis-smoke"], "GENESIS_SMOKE_OK",
                       additional_markers=("GENESIS_CIVILIZATION_UI_OK", "GENESIS_BATTLE_VISUAL_OK", "GENESIS_CLEAR_HUD_UI_OK", "GENESIS_ARTICULATED_RESIDENTS_UI_OK",
                                           "GENESIS_NATIVE_DISPLAY_UI_OK", "GENESIS_FULLSCREEN_TYPOGRAPHY_UI_OK",
                                           "GENESIS_RESIDENTIAL_EXPANSION_UI_OK", "GENESIS_MODE_CONTINUITY_UI_OK",
                                           "GENESIS_BUILDING_SCALE_UI_OK", "GENESIS_TAILNET_PROFILE_UI_OK",
                                           "GENESIS_CAMERA_MOTION_UI_OK", "GENESIS_DISPLAY_DENSITY_UI_OK",
                                           "GENESIS_RESIDENT_INDOOR_UI_OK", "GENESIS_LLAMA_CPP_PROFILE_UI_OK",
                                           "GENESIS_RESIDENT_AI_STATUS_UI_OK"))
        assert_process(["--headless", "--script", str(ROOT / "tools" / "resident_full_motion_probe.gd")], "GENESIS_FULL_MOTION_EVENTS_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "resident_native_motion_probe.gd")], "GENESIS_NATIVE_T36_ACTIONS_OK attack hit rest actual-death")
        probe = ["--headless", "--script", str(ROOT / "tools" / "roundtrip_probe.gd"), "--"]
        database = str(tmp / "two-process-test.sqlite")
        assert_process(probe + ["write", database], "GENESIS_EDIT_WRITE_OK")
        assert_process(probe + ["read", database], "GENESIS_EDIT_REOPEN_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "survival_probe.gd")], "GENESIS_SURVIVAL_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "tribes_probe.gd"), "--",
                        str(tmp / "tribal-test.sqlite")], "GENESIS_TRIBES_OK")
        mock_provider_process(lambda port: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "ai_probe.gd"), "--", str(port)],
            "GENESIS_AI_TRANSPORT_OK",
        ))
        mock_provider_process(lambda port: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "llama_compat_probe.gd"), "--", str(port)],
            "GENESIS_LLAMA_CPP_RUNTIME_OK",
        ), llama_cpp=True)
        mock_provider_process(lambda port: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "unlimited_runtime_probe.gd"), "--", str(port)],
            "GENESIS_LOCAL_UNLIMITED_RUNTIME_OK",
        ), llama_cpp=True, unlimited=True)
        exercise_valley(lambda ports: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "valley_probe.gd"), "--", *ports],
            "GENESIS_VALLEY_TWO_MODEL_HANDOFF_OK",
        ))
        exercise_valley(lambda ports: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "journal_story_ux_probe.gd"), "--", *ports],
            "GENESIS_JOURNAL_NATIVE_MODEL_STORY_OK",
        ))
        exercise_chronicle(lambda ports: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "chronicle_game.gd"), "--", *ports],
            "GENESIS_CHRONICLE_REAL_MODELS_OK",
        ))
        exercise_battle(lambda ports: assert_process(
            ["--headless", "--script", str(ROOT / "tools" / "battle_game.gd"), "--", *ports],
            "GENESIS_BATTLE_REAL_MODELS_OK",
        ))
        assert_process(["--headless", "--script", str(ROOT / "tools" / "layout_probe.gd")], "GENESIS_HUD_LAYOUT_STABILITY_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "tutorial_welcome_probe.gd")], "GENESIS_WELCOME_LAYOUT_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "tutorial_welcome_probe.gd"), "--", "--max32"], "GENESIS_MAX_FONT_WELCOME_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "settings_center_probe.gd")], "GENESIS_SETTINGS_CENTER_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "settings_layout_probe.gd")], "GENESIS_SETTINGS_LAYOUT_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "unlimited_ui_probe.gd")], "GENESIS_LOCAL_UNLIMITED_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "chronicle_batch_profile_probe.gd")], "GENESIS_CHRONICLE_BATCH_PROFILE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "wildlife_visual_probe.gd")], "GENESIS_WILDLIFE_VISUAL_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "wildlife_native_probe.gd")], "GENESIS_WILDLIFE_NATIVE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "valley_journal_probe.gd")], "GENESIS_VALLEY_JOURNAL_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "valley_crisis_probe.gd")], "GENESIS_VALLEY_CRISIS_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "civ_dispute_probe.gd")], "GENESIS_CIV_DISPUTE_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "journal_readability_probe.gd")], "GENESIS_JOURNAL_READABILITY_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "journal_readability_probe.gd"), "--", "--default22"], "GENESIS_JOURNAL_DEFAULT22_READABILITY_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "journal_readability_probe.gd"), "--", "--max32"], "GENESIS_JOURNAL_MAX32_READABILITY_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "default_display_probe.gd"), "--", "fresh"], "GENESIS_STARTUP_DEFAULTS_OK fresh")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "default_mode_probe.gd")], "GENESIS_DEFAULT_MODE_OK")
        pref_probe = ["--headless", "--script", str(ROOT / "tools" / "player_mode_preference_probe.gd"), "--", str(tmp / "p06-t18-hud.cfg")]
        for state in (("god","fresh","observer"),("observer","readonly","observer"),("observer","write","editor"),
                      ("editor","readonly","editor"),("editor","write","god"),("god","readonly","god"),
                      ("god","failure","observer"),("god","invalid","god"),("god","fresh","observer"),
                      ("observer","deferred","god")):
            assert_process(pref_probe + list(state), "GENESIS_PLAYER_MODE_PREFERENCE_OK")

        assert_process(["--headless", "--script", str(ROOT / "tools" / "default_display_probe.gd"), "--", "legacy"], "GENESIS_STARTUP_DEFAULTS_OK legacy")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "window_typography_probe.gd")], "GENESIS_WINDOW_TYPOGRAPHY_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "font_range_probe.gd")], "GENESIS_FONT_RANGE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "max_font_layout_probe.gd")], "GENESIS_MAX_FONT_LAYOUT_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "world_atmosphere_probe.gd")], "GENESIS_WORLD_ATMOSPHERE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "world_atmosphere_integration_probe.gd")], "GENESIS_WORLD_ATMOSPHERE_INTEGRATION_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "three_pane_probe.gd")], "GENESIS_THREE_PANE_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "workspace_layout_probe.gd")], "GENESIS_WORKSPACE_LAYOUT_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "workspace_redesign_probe.gd")], "GENESIS_WORKSPACE_REDESIGN_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "workspace_ux_probe.gd")], "GENESIS_WORKSPACE_UX_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "journal_story_ux_probe.gd")], "GENESIS_JOURNAL_STORY_UX_OK")
        exercise_settings_ux(engine, CLIENT)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "settings_workspace_probe.gd")], "GENESIS_SETTINGS_WORKSPACE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "settings_workspace_probe.gd"), "--", "en"], "GENESIS_SETTINGS_WORKSPACE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "pacing_clock_probe.gd")], "GENESIS_PACING_CLOCK_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "pacing_ui_probe.gd"), "--", str(tmp / "pacing-test.cfg")], "GENESIS_PACING_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "pacing_ui_probe.gd"), "--", str(tmp / "pacing-test.cfg"), "read"], "GENESIS_PACING_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "thinking_settings_probe.gd")], "GENESIS_THINKING_SETTINGS_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "thinking_settings_probe.gd"), "--", "en"], "GENESIS_THINKING_SETTINGS_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "observation_timeline_probe.gd")], "GENESIS_OBSERVATION_TIMELINE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "design_system_probe.gd")], "GENESIS_DESIGN_SYSTEM_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "control_window_probe.gd")], "GENESIS_CONTROL_WINDOW_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "world_setup_wizard_probe.gd")], "GENESIS_WORLD_SETUP_WIZARD_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "economic_development_probe.gd")], "GENESIS_ECONOMIC_DEVELOPMENT_PASS")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "economic_infrastructure_probe.gd")], "GENESIS_ECONOMIC_INFRASTRUCTURE_UI_PASS")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "economic_buildings_probe.gd")], "GENESIS_ECONOMIC_BUILDINGS_UI_PASS")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "economic_organizations_probe.gd")], "GENESIS_ECONOMIC_ORGANIZATIONS_UI_PASS")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "wizard_flow_probe.gd")], "GENESIS_WIZARD_FLOW_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "event_flow_probe.gd")], "GENESIS_EVENT_FLOW_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "player_flow_probe.gd")], "GENESIS_PLAYER_FLOW_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "model_status_flow_probe.gd")], "GENESIS_MODEL_STATUS_FLOW_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "performance_runtime_probe.gd")], "GENESIS_PERFORMANCE_RUNTIME_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "performance_ui_probe.gd")], "GENESIS_PERFORMANCE_UI_OK")
        exercise_performance_wire(engine, CLIENT)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "dialogue_runtime_probe.gd")], "GENESIS_DIALOGUE_RUNTIME_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "ai_env_startup_probe.gd")], "GENESIS_AI_ENV_STARTUP_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "dialogue_ui_probe.gd")], "GENESIS_DIALOGUE_UI_OK")
        exercise_dialogue_wire(engine, CLIENT, tmp)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "ai_learning_ui_probe.gd")], "LEARNING_UI_PASS")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "ai_learning_native_probe.gd")], "GENESIS_LEARNING_NATIVE_UI_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "natural_terrain_probe.gd")], "GENESIS_NATURAL_TERRAIN_UI_OK")
        exercise_wizard(engine, CLIENT)
        exercise_preset(engine, CLIENT, tmp)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "multi_ai_preset_parser_probe.gd")], "GENESIS_MULTI_AI_PARSER_OK")
        exercise_multi_env(engine, CLIENT, tmp)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "profile_remove_storage_probe.gd")], "PROFILE_REMOVE_STORAGE failures=0")
        exercise_env_sync(engine, CLIENT, tmp)
        exercise_remembered(engine, CLIENT, tmp)
        exercise_thinking_settings(engine, CLIENT, tmp)
        meeting_prefs = str(tmp / "meeting-limit.cfg")
        for phase in ("write", "read", "invalid"):
            assert_process(["--headless", "--script", str(ROOT / "tools" / "meeting_limit_probe.gd"), "--", phase, meeting_prefs],
                           "GENESIS_MEETING_LIMIT_" + phase.upper() + "_OK")
        exercise_env_unlimited(engine, CLIENT, tmp)
        exercise_transcript(engine, CLIENT, tmp)
        run_resident_ai_activity_probe(engine, CLIENT)
        exercise_pacing_wire(engine, CLIENT)
        assert_process(["--headless", "--script", str(ROOT / "tools" / "playable_probe.gd"), "--",
                        str(tmp / "playable-test.sqlite")], "GENESIS_PLAYABLE_NATIVE_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "tutorial_isolation_probe.gd"), "--",
                        str(tmp / "tutorial-isolation.sqlite3")], "GENESIS_TUTORIAL_ISOLATION_OK")
        assert_process(["--headless", "--script", str(ROOT / "tools" / "overview_probe.gd"), "--",
                        str(tmp / "overview-probe.sqlite3")], "GENESIS_OVERVIEW_RESET_OK")


if __name__ == "__main__":
    main()
