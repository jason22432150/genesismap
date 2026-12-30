extends RefCounted
## Local source-tree draft, never a credential store or a profile grant.
const MAX_BYTES := 4096
const KEYS := ["GENESIS_AI_PROFILE", "GENESIS_AI_BASE_URL", "GENESIS_AI_MODEL", "GENESIS_AI_LLAMA_CPP"]

static func _matches(pattern: String, value: String) -> bool:
	var regex := RegEx.new()
	return regex.compile(pattern) == OK and regex.search(value) != null

static func parse(raw: String) -> Dictionary:
	var invalid := {"status": "invalid"}
	if raw.to_utf8_buffer().size() > MAX_BYTES: return invalid
	var fields := {}
	for line in raw.split("\n"):
		var text := line.strip_edges()
		if text.is_empty() or text.begins_with("#"): continue
		var parts := text.split("=", true, 1)
		if parts.size() != 2: return invalid
		var key := parts[0].strip_edges()
		if not key in KEYS or fields.has(key): return invalid
		fields[key] = parts[1].strip_edges()
	if fields.size() != KEYS.size(): return invalid
	var alias: String = fields.GENESIS_AI_PROFILE
	var base: String = fields.GENESIS_AI_BASE_URL
	var model: String = fields.GENESIS_AI_MODEL
	var compatibility: String = fields.GENESIS_AI_LLAMA_CPP
	if alias.to_lower() == "local" or not _matches("^[A-Za-z0-9_.-]{1,32}$", alias): return invalid
	if not _matches("^[A-Za-z0-9][A-Za-z0-9_.:/-]{0,127}$", model): return invalid
	# Only literal loopback origins. No userinfo, query, fragment, arbitrary
	# path, escaped host, shell/interpolation syntax, credentials or Tailnet opt-in.
	var url := RegEx.new()
	if url.compile("^https?://(?:127\\.0\\.0\\.1|localhost|\\[::1\\])(?::([0-9]{1,5}))?(?:/v1(?:/chat/completions)?)?/?$") != OK: return invalid
	var matched := url.search(base)
	if matched == null: return invalid
	var port := matched.get_string(1)
	if not port.is_empty() and (int(port) < 1 or int(port) > 65535): return invalid
	if compatibility not in ["true", "false"]: return invalid
	return {"status": "loaded", "profile": alias, "base": base, "model": model, "llama": compatibility == "true"}

static func read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {"status": "missing"}
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()): return {"status": "invalid"}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return {"status": "invalid"}
	return parse(file.get_as_text())

static func read_source() -> Dictionary:
	# QA launches native scenes with --headless or --script. Never read real
	# local values from an automated probe, even with a graphical renderer.
	if DisplayServer.get_name() == "headless" or "--script" in OS.get_cmdline_args(): return {"status": "missing"}
	return read_checkout(ProjectSettings.globalize_path("res://"))

static func read_checkout(path: String) -> Dictionary:
	# Source checkout only, never current working directory or packaged game.
	var resource_root := path.trim_suffix("/").trim_suffix("\\").simplify_path()
	if resource_root.get_file() != "client": return {"status": "missing"}
	var repo := resource_root.get_base_dir()
	if not DirAccess.dir_exists_absolute(repo.path_join(".git")) or not FileAccess.file_exists(repo.path_join("Cargo.toml")): return {"status": "missing"}
	return read_file(repo.path_join(".env"))

static func hint(app: Control, preset: Dictionary) -> String:
	match preset.get("status", "missing"):
		"loaded": return app._tr("初始草稿來自專案根 .env；請確認並儲存。不會自動連線或啟用不限次數。", "Initial draft from project .env; review and save. No automatic connection or unlimited attempts.")
		"invalid": return app._tr("專案 .env 設定不合規則，已忽略。請核對 .env.example 或手動填寫。", "Invalid project .env ignored. Check .env.example or enter manually.")
		_: return ""
