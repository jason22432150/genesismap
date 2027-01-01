extends SceneTree
var failures: Array[String] = []
var base := "http://127.0.0.1:18789"
const TEXT := "# local only\nGENESIS_AI_PROFILE=fixture-local\nGENESIS_AI_BASE_URL=http://127.0.0.1:18789\nGENESIS_AI_MODEL=fixture/model-v1\nGENESIS_AI_LLAMA_CPP=true\n"

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, description: String) -> void:
	if not value: failures.append(description)

func _run() -> void:
	if not ResourceLoader.exists("res://local_ai_preset.gd"):
		push_error("P07-T16 missing local AI preset loader")
		quit(1)
		return
	var loader = load("res://local_ai_preset.gd")
	if OS.get_cmdline_user_args().size() == 1: base = "http://127.0.0.1:" + OS.get_cmdline_user_args()[0]
	var text := TEXT.replace("http://127.0.0.1:18789", base)
	var preset: Dictionary = loader.parse(text)
	check(preset.get("status") == "loaded", "valid preset")
	var tailnet_text := TEXT.replace("http://127.0.0.1:18789", "100.100.1.2:8080")
	check(loader.parse(tailnet_text).get("status") == "invalid", "Tailnet draft restricted to Mac")
	check(loader.parse(tailnet_text, true).get("status") == "loaded", "canonical Tailnet draft available on Mac")
	check(loader.parse(tailnet_text.replace("100.100", "100.63"), true).get("status") == "invalid", "outside tailnet")
	check(loader.parse(tailnet_text.replace("8080", "08080"), true).get("status") == "invalid", "noncanonical port")
	check(loader.parse(tailnet_text.replace("8080", "8080/v1"), true).get("status") == "invalid", "no path on bare address")
	var requested_tailnet: Dictionary = loader.parse(tailnet_text + "GENESIS_AI_UNLIMITED=true\n", true)
	check(requested_tailnet.get("status") == "loaded" and requested_tailnet.get("unlimited_requested", false) and not requested_tailnet.has("unlimited"), "only a preference, not a grant")
	check(loader.parse(tailnet_text + "API_KEY=fixture\n", true).get("status") == "invalid", "no key grant")

	for bad in [TEXT + "API_KEY=synthetic-secret\n", TEXT + "GENESIS_AI_PROFILE=other\n", TEXT.replace("127.0.0.1", "remote.invalid"), TEXT.replace("127.0.0.1", "127.0.0.1@remote.invalid"), TEXT.replace("18789", "0"), TEXT.replace("fixture/model-v1", "$(echo nope)"), TEXT.replace("true", "yes"), TEXT.replace("GENESIS_AI_MODEL=fixture/model-v1\n", ""), TEXT + "GENESIS_AI_UNLIMITED=bogus\n", TEXT.replace("fixture-local", "local"), TEXT.repeat(200)]:
		var rejected: Dictionary = loader.parse(bad)
		check(rejected == {"status":"invalid"}, "fail-closed invalid input")
	var file := FileAccess.open("user://preset-fixture.env", FileAccess.WRITE)
	file.store_string(text)
	file.close()
	check(loader.read_file(ProjectSettings.globalize_path("user://preset-fixture.env")) == preset, "explicit isolated file parse")
	check(loader.read_file(ProjectSettings.globalize_path("user://missing-preset.env")) == {"status":"missing"}, "missing file")
	check(loader.read_source() == {"status":"missing"}, "headless never reads live source preset")
	var fixture := ProjectSettings.globalize_path("user://fixture-checkout")
	DirAccess.make_dir_recursive_absolute(fixture.path_join("client"))
	var local_file := FileAccess.open(fixture.path_join(".env"), FileAccess.WRITE)
	local_file.store_string(text)
	local_file.close()
	check(loader.read_checkout(fixture.path_join("client")) == {"status":"missing"}, "unpackaged checkout marker absent")
	DirAccess.make_dir_absolute(fixture.path_join(".git"))
	var manifest := FileAccess.open(fixture.path_join("Cargo.toml"), FileAccess.WRITE)
	manifest.store_string("# fixture marker")
	manifest.close()
	check(loader.read_checkout(fixture.path_join("client")) == preset, "fixed source root loads fixture")
	check(loader.read_checkout(fixture.path_join("game")) == {"status":"missing"}, "package asset directory never reads .env")
	if OS.get_name() != "Windows":
		var dir := DirAccess.open(fixture)
		dir.rename(".env", "synthetic.env")
		if dir.create_link(fixture.path_join("synthetic.env"), fixture.path_join(".env")) == OK:
			check(loader.read_checkout(fixture.path_join("client")) == {"status":"invalid"}, "symlink refused")
	var app = load("res://main.tscn").instantiate()
	app.local_ai_preset = loader.parse(text + "GENESIS_AI_UNLIMITED=true\n")
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	var generation: int = app.debug_world_generation
	check(app._read_ai_status().get("profiles", []).is_empty(), "startup must not save profile")
	app.ai_world_wizard.open()
	var wizard = app.ai_world_wizard
	for i in range(3): wizard.next.pressed.emit()
	check(wizard.alias.text == "fixture-local" and wizard.address.text == base and wizard.model.text == "fixture/model-v1", "wizard loaded draft")
	check(wizard.llama.button_pressed and not wizard.requires_key.button_pressed and not wizard.unlimited_local.button_pressed and wizard.key.text.is_empty(), "safe defaults and explicit unlimited")
	check(wizard.feedback.text.contains(".env"), "wizard source visible")
	check(app._read_ai_status().get("profiles", []).is_empty() and app.debug_world_generation == generation, "wizard does not contact or begin world")
	wizard.save_button.pressed.emit()
	var profiles: Array = app._read_ai_status().get("profiles", [])
	check(profiles.size() == 1 and not profiles[0].get("unlimited",false) and int(profiles[0].requests) == 0, "explicit native save, finite, no request")
	wizard.next.pressed.emit()
	check(wizard.role_ids == ["fixture-local", "fixture-local"], "dual valley prefill after save")
	wizard.role_picks[0].select(1)
	wizard.role_picks[0].item_selected.emit(1)
	wizard.back.pressed.emit()
	wizard.next.pressed.emit()
	check(wizard.role_ids[0] == "local", "preserve manual role choice")
	wizard.next.pressed.emit()
	check(app.debug_world_generation == generation, "confirmation must not auto-start")
	wizard.close()
	app.ai_world_wizard.open()
	for i in range(3): wizard.next.pressed.emit()
	check(wizard.alias.text == "fixture-local", "reopen prefill")
	wizard.close()
	var panel = app.ai_panel
	panel.config_toggle.button_pressed = true
	panel.refresh_controls()
	check(panel.profile_id.text == "fixture-local" and panel.endpoint.text == base + "/v1/chat/completions" and panel.model.text == "fixture/model-v1" and panel.llama_cpp_compatibility.button_pressed and not panel.unlimited_local.button_pressed, "advanced preset")
	check(panel.preset_hint.text.contains(".env"), "advanced source")
	check(app._read_ai_status().get("profiles",[]).size() == 1 and app.debug_world_generation == generation, "no automatic advanced save")
	var registry = app.debug_mcp.reg
	registry.lookup()
	check(registry.types.get("WizardUnlimitedLocal") == "human_only" and not registry.run("set", {"id":"WizardUnlimitedLocal","value":true}).ok, "human-only unlimited unchanged")
	for failure in failures: push_error("LOCAL_AI_PRESET_FAIL: " + failure)
	if failures.is_empty(): print("GENESIS_LOCAL_AI_PRESET_OK")
	quit(0 if failures.is_empty() else 1)
