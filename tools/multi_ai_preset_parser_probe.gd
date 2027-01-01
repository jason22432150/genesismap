extends SceneTree

const Preset = preload("res://local_ai_preset.gd")
var checks := 0
var failures := 0

class Bilingual extends Control:
	var english := false
	func _tr(zh: String, en: String) -> String: return en if english else zh

func _initialize() -> void:
	call_deferred("_run")

func _check(value: bool, label: String) -> void:
	checks += 1
	if value: print("PASS ", label)
	else:
		failures += 1
		push_error("FAIL " + label)

func _row(suffix: String, alias: String, base: String = "http://127.0.0.1:8080", model: String = "fixture/model", llama: String = "true") -> String:
	return "GENESIS_AI_PROFILE%s=%s\nGENESIS_AI_BASE_URL%s=%s\nGENESIS_AI_MODEL%s=%s\nGENESIS_AI_LLAMA_CPP%s=%s\n" % [suffix, alias, suffix, base, suffix, model, suffix, llama]

func _run() -> void:
	var legacy := Preset.parse(_row("", "first"))
	_check(legacy.status == "loaded" and legacy.profile == "first", "legacy top-level")
	_check(legacy.get("settings", {}) == {"dialogue_enabled":true,"learning_enabled":false,"learning_limit":12}, "legacy global defaults")
	var settings_text := "GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_LIMIT=48\n"
	var settings_only := Preset.parse(settings_text)
	_check(settings_only.status == "loaded" and settings_only.get("settings", {}) == {"dialogue_enabled":false,"learning_enabled":true,"learning_limit":48} and Preset.sources(settings_only).is_empty(), "valid settings-only file no model source")
	var changed := Preset.parse(_row("", "first") + settings_text)
	_check(Preset.sources(changed) == Preset.sources(legacy), "global setting changes preserve exact source identity")
	_check(Preset.source_identity(changed) == Preset.source_identity(legacy), "global settings do not stale source removal fingerprint")
	_check(Preset.source_identity(settings_only) == Preset.source_identity({"status":"missing"}), "settings-only and missing share empty source identity")
	_check(Preset.source_identity(Preset.parse(_row("", "changed"))) != Preset.source_identity(legacy), "actual source change changes fingerprint")
	_check(Preset.startup_settings({"status":"invalid"}) == {"dialogue_enabled":false,"learning_enabled":false,"learning_limit":12}, "invalid startup fail closed")
	_check(changed.get("settings",{}).get("learning_limit") == 48, "explicit learning limit in model file")
	for invalid_setting in ["GENESIS_AI_DIALOGUE_MODE=True\n", "GENESIS_AI_LEARNING_MODE=yes\n", "GENESIS_AI_LEARNING_LIMIT=048\n", "GENESIS_AI_LEARNING_LIMIT=13\n", "GENESIS_AI_LEARNING_LIMIT_2=12\n", "GENESIS_AI_DIALOGUE_MODE_1=true\n", "GENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_MODE=false\n"]:
		_check(Preset.parse(_row("", "first") + invalid_setting) == {"status":"invalid"}, "invalid global setting rejects whole source file")
	var rows: Array = legacy.get("sources", [])
	_check(rows.size() == 1, "legacy one source array")
	var multi := Preset.parse(_row("_8", "eight") + _row("", "first") + _row("_3", "third", "http://localhost:9000/v1", "m3", "false"))
	rows = multi.get("sources", [])
	_check(multi.status == "loaded" and multi.get("profile") == "first" and rows.size() == 3, "legacy plus sparse numbered")
	if rows.size() == 3:
		_check(rows[0].profile == "first" and rows[1].profile == "third" and rows[2].profile == "eight", "numeric ordering")
		_check(rows[1].base == "http://localhost:9000/v1" and rows[1].model == "m3" and rows[1].llama == false and rows[1].status == "loaded", "independent endpoint/model/compatibility")
	var opted := Preset.parse(_row("", "first") + "GENESIS_AI_UNLIMITED=true\n" + _row("_2", "second") + "GENESIS_AI_UNLIMITED_2=true\n")
	var opted_rows: Array = opted.get("sources", [])
	_check(opted_rows.size() == 2 and opted_rows.all(func(row): return row.get("unlimited_requested", false)), "two independent unlimited preferences")
	_check(Preset.parse(_row("", "first", "http://localhost:8080", "fixture", "false") + "GENESIS_AI_UNLIMITED=true\n").status == "invalid", "unlimited requires llama")
	_check(Preset.parse(_row("", "first") + "GENESIS_AI_UNLIMITED=yes\n").status == "invalid", "reject noncanonical boolean")
	var all := ""
	for n in range(8, 0, -1): all += _row("_%d" % n, "model%d" % n)
	rows = Preset.parse(all).get("sources", [])
	_check(rows.size() == 8 and rows[0].profile == "model1" and rows[7].profile == "model8", "all eight numbered")
	for bad in [
		_row("", "first") + _row("_1", "other"),
		_row("", "first") + _row("_2", "FIRST"),
		_row("", "first") + "GENESIS_AI_PROFILE_2=partial\n",
		_row("", "first") + _row("_9", "ninth"),
		_row("", "first") + _row("_02", "noncanonical"),
		_row("", "first") + "GENESIS_AI_UNLIMITED_2=true\n",
		_row("", "first") + "GENESIS_AI_TAILNET_2=true\n",
		_row("", "first") + "GENESIS_AI_API_KEY_2=private\n",
		_row("", "first") + "UNRELATED=value\n",
		_row("", "first") + "GENESIS_AI_MODEL=again\n",
		_row("", "first") + _row("_2", "other", "https://example.org"),
		_row("", "first") + _row("_2", "other", "http://localhost:65536"),
		_row("", "first") + _row("_2", "other", "http://user:pass@localhost"),
		_row("", "first") + _row("_2", "local"),
		_row("", "first") + "#" + "a".repeat(4096)
	]:
		_check(Preset.parse(bad) == {"status":"invalid"}, "malformed bundle rejected %d" % checks)
	var tailnet := _row("", "first") + _row("_2", "tail", "100.90.48.108:8080")
	_check(Preset.parse(tailnet).status == "invalid", "tailnet default denied")
	_check(Preset.parse(tailnet, true).get("sources", []).size() == 2, "explicit mac tailnet draft")
	_check(Preset.parse(_row("", "first") + _row("_2", "tail", "http://100.90.48.108:8080?secret=1"), true).status == "invalid", "tailnet query rejected")
	# Dynamic lookup permits testing the other cases against the historical parser.
	if legacy.get("sources", []).size() == 1:
		var loader: Variant = load("res://local_ai_preset.gd")
		var injected := {"status":"loaded","profile":"older","base":"http://localhost","model":"older/model","llama":false}
		_check(loader.sources(injected).size() == 1, "legacy injected normalized")
		_check(loader.sources(multi).size() == 3, "multi normalized")
		_check(loader.sources({"status":"invalid","sources":[injected]}).is_empty(), "invalid cannot leak row")
		_check(loader.sources({"status":"loaded","sources":[injected, injected]}).is_empty(), "injected duplicate alias denied")
		_check(loader.sources({"status":"loaded","sources":[injected.merged({"unlimited":true})]}).is_empty(), "injected authority denied")
		_check(loader.sources({"status":"loaded","sources":[injected.merged({"base":"https://evil.example"}, true)]}).is_empty(), "injected remote denied")
		_check(loader.sources({"status":"loaded","sources":[injected.merged({"status":"unknown"}, true)]}).is_empty(), "injected unknown status denied")
		_check(loader.sources({"status":"loaded","sources":[injected.merged({"model":"fixture\n"}, true)]}).is_empty(), "injected newline denied")
		_check(loader.sources(injected.merged({"sources":[injected.merged({"profile":"another"}, true)]})).is_empty(), "injected conflicting first row denied")
	else: _check(false, "sources API exists")
	var app := Bilingual.new()
	_check(Preset.hint(app, multi).contains("3") and Preset.hint(app, multi).contains(".env"), "zh multi hint count")
	app.english = true
	_check(Preset.hint(app, multi).contains("3") and Preset.hint(app, multi).contains(".env"), "en multi hint count")
	app.free()
	print("MULTI_AI_PRESET_PARSER %d checks, %d failures" % [checks, failures])
	if failures==0:print("GENESIS_MULTI_AI_PARSER_OK")
	quit(1 if failures > 0 else 0)
