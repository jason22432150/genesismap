extends RefCounted
## Local source-tree preferences; unlimited grants require a separate exact remembered record.
const MAX_BYTES := 4096
const UNLIMITED_KEY := "GENESIS_AI_UNLIMITED"
const KEYS := ["GENESIS_AI_PROFILE", "GENESIS_AI_BASE_URL", "GENESIS_AI_MODEL", "GENESIS_AI_LLAMA_CPP"]
const GLOBAL_KEYS := ["GENESIS_AI_DIALOGUE_MODE", "GENESIS_AI_LEARNING_MODE", "GENESIS_AI_LEARNING_LIMIT"]
const DEFAULT_SETTINGS := {"dialogue_enabled": true, "learning_enabled": false, "learning_limit": 12}
const INVALID_SETTINGS := {"dialogue_enabled": false, "learning_enabled": false, "learning_limit": 12}

static func _matches(pattern: String, value: String) -> bool:
	var regex := RegEx.new()
	return regex.compile(pattern) == OK and regex.search(value) != null

const MAX_SOURCES := 8

static func parse(raw: String, allow_mac_tailnet: bool = false) -> Dictionary:
	var invalid := {"status": "invalid"}
	if raw.to_utf8_buffer().size() > MAX_BYTES: return invalid
	var groups := {}
	var globals := {}
	var legacy := false
	var explicit_first := false
	for line in raw.split("\n"):
		var text := line.strip_edges()
		if text.is_empty() or text.begins_with("#"): continue
		var parts := text.split("=", true, 1)
		if parts.size() != 2: return invalid
		var key := parts[0].strip_edges()
		if key in GLOBAL_KEYS:
			if globals.has(key): return invalid
			var value := parts[1].strip_edges()
			if key == GLOBAL_KEYS[2]:
				if value not in ["12", "24", "48"]: return invalid
			elif value not in ["true", "false"]: return invalid
			globals[key] = value
			continue
		var field := ""
		var number := 0
		for candidate: String in KEYS + [UNLIMITED_KEY]:
			if key == candidate:
				field = candidate
				number = 1
				legacy = true
				break
			if key.begins_with(candidate + "_"):
				var suffix := key.trim_prefix(candidate + "_")
				if suffix.length() != 1 or not suffix.is_valid_int(): return invalid
				number = int(suffix)
				if number < 1 or number > MAX_SOURCES or str(number) != suffix: return invalid
				field = candidate
				if number == 1: explicit_first = true
				break
		if field.is_empty() or (legacy and explicit_first): return invalid
		if not groups.has(number): groups[number] = {}
		var fields: Dictionary = groups[number]
		if fields.has(field): return invalid
		fields[field] = parts[1].strip_edges()
	var aliases := {}
	var rows: Array[Dictionary] = []
	for number in range(1, MAX_SOURCES + 1):
		if not groups.has(number): continue
		var fields: Dictionary = groups[number]
		for required: String in KEYS:
			if not fields.has(required): return invalid
		var row := _validate_fields(fields, allow_mac_tailnet)
		if row.is_empty() or aliases.has(row.profile.to_lower()): return invalid
		aliases[row.profile.to_lower()] = true
		rows.append(row)
	if rows.is_empty() and globals.is_empty(): return invalid
	var result: Dictionary = {"status":"loaded"} if rows.is_empty() else rows[0].duplicate()
	result["sources"] = rows
	result["settings"] = {
		"dialogue_enabled": globals.get(GLOBAL_KEYS[0], "true") == "true",
		"learning_enabled": globals.get(GLOBAL_KEYS[1], "false") == "true",
		"learning_limit": int(globals.get(GLOBAL_KEYS[2], "12")),
	}
	return result

# No remembered profile, provider capability, or model assignment is represented
# by these global preferences. Invalid input disables both features safely.
static func startup_settings(preset: Dictionary) -> Dictionary:
	if preset.get("status") not in ["loaded", "missing"]: return INVALID_SETTINGS.duplicate()
	if not preset.has("settings"): return DEFAULT_SETTINGS.duplicate()
	var settings: Variant = preset.settings
	if not settings is Dictionary or settings.size() != 3 or not settings.get("dialogue_enabled") is bool or not settings.get("learning_enabled") is bool or not settings.get("learning_limit") is int or settings.get("learning_limit") not in [12,24,48]:
		return INVALID_SETTINGS.duplicate()
	return settings.duplicate()

# Source management tracks only the exact normalized source drafts. Changing a
# dialogue or learning preference cannot revoke, unlock or invalidate a grant.
static func source_identity(preset: Dictionary) -> Dictionary:
	return {"invalid": preset.get("status") == "invalid", "sources": sources(preset)}

static func _validate_fields(fields: Dictionary, allow_mac_tailnet: bool) -> Dictionary:
	var alias: String = fields.GENESIS_AI_PROFILE
	var base: String = fields.GENESIS_AI_BASE_URL
	var model: String = fields.GENESIS_AI_MODEL
	var compatibility: String = fields.GENESIS_AI_LLAMA_CPP
	for value in [alias, base, model, compatibility]:
		if _matches("[\\s\\x00-\\x1f\\x7f]", value): return {}
	if alias.to_lower() == "local" or not _matches("^[A-Za-z0-9_.-]{1,32}$", alias): return {}
	if not _matches("^[A-Za-z0-9][A-Za-z0-9_.:/-]{0,127}$", model): return {}
	# Literal loopback or a macOS-only canonical Tailnet draft. No userinfo, query, fragment, arbitrary
	# path, escaped host, shell/interpolation syntax, credentials or Tailnet opt-in.
	var url := RegEx.new()
	if url.compile("^https?://(?:127\\.0\\.0\\.1|localhost|\\[::1\\])(?::([0-9]{1,5}))?(?:/v1(?:/chat/completions)?)?/?$") != OK: return {}
	var matched := url.search(base)
	if matched == null:
		if not allow_mac_tailnet or not _valid_tailnet_draft(base): return {}
	else:
		var port := matched.get_string(1)
		if not port.is_empty() and (int(port) < 1 or int(port) > 65535): return {}
	if compatibility not in ["true", "false"]: return {}
	var preference: String = fields.get(UNLIMITED_KEY, "false")
	if preference not in ["true", "false"] or (preference == "true" and compatibility != "true"): return {}
	var result := {"status": "loaded", "profile": alias, "base": base, "model": model, "llama": compatibility == "true"}
	if preference == "true": result["unlimited_requested"] = true
	return result


# Normalize the old injected single draft and the new multi-source payload.
# Do not let arbitrary dictionaries introduce credentials, authority or unknown statuses.
static func sources(preset: Dictionary) -> Array[Dictionary]:
	var empty: Array[Dictionary] = []
	if preset.get("status") != "loaded": return empty
	var top := preset.duplicate()
	top.erase("sources")
	top.erase("settings")
	var candidates: Variant = preset.get("sources", [top])
	if not candidates is Array or candidates.is_empty() or candidates.size() > MAX_SOURCES: return empty
	var rows: Array[Dictionary] = []
	var aliases := {}
	for candidate: Variant in candidates:
		if not candidate is Dictionary: return empty
		var row := _normalize_row(candidate)
		if row.is_empty() or aliases.has(row.profile.to_lower()): return empty
		aliases[row.profile.to_lower()] = true
		rows.append(row)
	if top.size() > 1:
		var first := _normalize_row(top)
		if first.is_empty() or first != rows[0]: return empty
	return rows

static func _normalize_row(row: Dictionary) -> Dictionary:
	for key in row:
		if key not in ["status", "profile", "base", "model", "llama", "unlimited_requested"]: return {}
	if row.get("status", "loaded") != "loaded" or not row.get("profile") is String or not row.get("base") is String or not row.get("model") is String or not row.get("llama") is bool: return {}
	if not row.get("unlimited_requested", false) is bool: return {}
	return _validate_fields({"GENESIS_AI_PROFILE": row.profile, "GENESIS_AI_BASE_URL": row.base, "GENESIS_AI_MODEL": row.model, "GENESIS_AI_LLAMA_CPP": str(row.llama), UNLIMITED_KEY: str(row.get("unlimited_requested", false))}, OS.get_name() == "macOS")

# Draft only; native provider still requires explicit consent and a bound verified route.
static func _valid_tailnet_draft(base: String) -> bool:
	if not base.begins_with("http://") and "/" in base: return false
	var origin := base.trim_prefix("http://").trim_suffix("/")
	if origin.ends_with("/v1/chat/completions"): origin = origin.trim_suffix("/v1/chat/completions")
	elif origin.ends_with("/v1"): origin = origin.trim_suffix("/v1")
	var parts := origin.split(":")
	if parts.size() != 2: return false
	var octets := parts[0].split(".")
	if octets.size() != 4: return false
	for value in octets:
		if not _matches("^[0-9]{1,3}$", value) or str(int(value)) != value or int(value) > 255: return false
	var port := parts[1]
	return octets[0] == "100" and int(octets[1]) >= 64 and int(octets[1]) <= 127 and _matches("^[0-9]{1,5}$", port) and str(int(port)) == port and int(port) > 0 and int(port) <= 65535

static func read_file(path: String, allow_mac_tailnet: bool = false) -> Dictionary:
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()) or dir.dir_exists(path.get_file()): return {"status": "invalid"}
	if not FileAccess.file_exists(path): return {"status": "missing"}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return {"status": "invalid"}
	return parse(file.get_as_text(), allow_mac_tailnet)

static func read_source() -> Dictionary:
	# QA launches native scenes with --headless or --script. Never read real
	# local values from an automated probe, even with a graphical renderer.
	if not OS.has_feature("editor") or DisplayServer.get_name() == "headless" or "--script" in OS.get_cmdline_args(): return {"status": "missing"}
	return read_checkout(ProjectSettings.globalize_path("res://"))

static func checkout_env_path(path: String) -> String:
	# Never derive from CWD, never use a packaged executable.
	var resource_root := path.trim_suffix("/").trim_suffix("\\").simplify_path()
	if resource_root.get_file() != "client": return ""
	var repo := resource_root.get_base_dir()
	if not DirAccess.dir_exists_absolute(repo.path_join(".git")) or not FileAccess.file_exists(repo.path_join("Cargo.toml")): return ""
	return repo.path_join(".env")

static func read_checkout(path: String) -> Dictionary:
	var env_path:=checkout_env_path(path)
	return {"status":"missing"} if env_path.is_empty() else read_file(env_path, OS.get_name()=="macOS")

static func hint(app: Control, preset: Dictionary) -> String:
	match preset.get("status", "missing"):
		"loaded":
			var rows := sources(preset)
			if rows.is_empty():
				return app._tr("專案根 .env 提供對話與學習預設，沒有模型來源草稿。", "Project .env provides dialogue and learning defaults, with no model source drafts.")
			if rows.size() > 1:
				return app._tr("專案根 .env 提供 %d 組來源草稿；請逐一確認並儲存。已記住且相符的不限次數設定會還原；新來源仍須確認，不會自動推論。", "Project .env provides %d source drafts; review and save each one. Matching remembered unlimited preferences restore; new sources require confirmation. No automatic inference.") % rows.size()
			return app._tr("初始草稿來自專案根 .env；請確認並儲存。已記住且相符的不限次數設定會還原；新來源仍須確認，不會自動推論。", "Initial draft from project .env; review and save. Matching remembered unlimited preferences restore; new sources require confirmation. No automatic inference.")
		"invalid": return app._tr("專案 .env 設定不合規則，已忽略。請核對 .env.example 或手動填寫。", "Invalid project .env ignored. Check .env.example or enter manually.")
		_: return ""

# Explicitly remembered, credential-free local profiles. No agent assignment,
# secrets, saved world, provider request or external path. V2 may store an explicit unlimited grant.
const REMEMBERED_MAX_BYTES := 16384
const REMEMBERED_MAX_PROFILES := 8
const REMEMBERED_FIELDS := ["id", "endpoint", "model", "tailnet", "llama"]

static func valid_remembered(row: Variant, allow_unlimited := false, allow_source := false) -> bool:
	if not row is Dictionary: return false
	if row.size() != REMEMBERED_FIELDS.size() + (1 if row.has("unlimited") else 0) + (1 if row.has("source") else 0): return false
	if row.has("source") and (not allow_source or row.source != "env"): return false
	if row.has("unlimited") and (not allow_unlimited or not row.unlimited is bool or not row.unlimited or not row.get("llama", false)): return false
	for field in REMEMBERED_FIELDS:
		if not row.has(field): return false
	if not row.id is String or not row.endpoint is String or not row.model is String or not row.tailnet is bool or not row.llama is bool: return false
	if not _matches("^[A-Za-z0-9_-]{1,32}$", row.id) or row.id.to_lower() == "local": return false
	if not _matches("^[A-Za-z0-9][A-Za-z0-9_.:/-]{0,127}$", row.model): return false
	if not row.endpoint.ends_with("/v1/chat/completions") or _matches("[\\s\\x00-\\x1f\\x7f]", row.endpoint): return false
	if row.tailnet:
		return row.endpoint.begins_with("http://") and _valid_tailnet_draft(row.endpoint)
	return parse("GENESIS_AI_PROFILE=%s\nGENESIS_AI_BASE_URL=%s\nGENESIS_AI_MODEL=%s\nGENESIS_AI_LLAMA_CPP=%s" % [row.id, row.endpoint, row.model, str(row.llama)]).status == "loaded"

static func read_remembered(path: String) -> Dictionary:
	var invalid := {"status":"invalid","profiles":[]}
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()): return invalid
	if not FileAccess.file_exists(path):
		return invalid if dir.dir_exists(path.get_file()) else {"status":"missing","profiles":[]}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > REMEMBERED_MAX_BYTES: return invalid
	var parser := JSON.new()
	var error := parser.parse(file.get_as_text())
	file.close()
	if error != OK: return invalid
	var value: Variant = parser.data
	if not value is Dictionary or value.size() != 2 or (value.get("version") != 1 and value.get("version") != 2 and value.get("version") != 3) or not value.get("profiles") is Array: return invalid
	if value.profiles.size() > REMEMBERED_MAX_PROFILES: return invalid
	var ids := {}
	for row: Variant in value.profiles:
		if not valid_remembered(row, value.version >= 2, value.version == 3) or ids.has(row.id): return invalid
		ids[row.id] = true
	return {"status":"loaded","profiles":value.profiles}

static func update_remembered(path: String, id: String, row: Dictionary = {}) -> bool:
	var state := read_remembered(path)
	if state.status == "invalid": return false
	var profiles: Array = state.profiles.filter(func(value): return value.id != id)
	if row.is_empty() and profiles.size() == state.profiles.size(): return false
	if not row.is_empty():
		if not valid_remembered(row, true, true) or row.id != id or profiles.size() >= REMEMBERED_MAX_PROFILES: return false
		profiles.append(row)
	return _write_remembered(path, state, profiles)

# Compare and replace one exact record; never restore or overwrite unrelated rows.
static func conditional_remembered_replace(path: String, id: String, expected: Dictionary, replacement: Dictionary) -> bool:
	var state := read_remembered(path)
	if state.status == "invalid" or id.is_empty(): return false
	var current: Dictionary = {}
	var profiles: Array = state.profiles.duplicate()
	var index := -1
	for i in range(profiles.size()):
		if profiles[i].id == id:
			index = i
			current = profiles[i]
			break
	if current != expected or (expected.is_empty() and replacement.is_empty()): return false
	if replacement.is_empty():
		profiles.remove_at(index)
	else:
		if not valid_remembered(replacement, true, true) or replacement.id != id: return false
		if index >= 0: profiles[index] = replacement
		else:
			if profiles.size() >= REMEMBERED_MAX_PROFILES: return false
			profiles.append(replacement)
	return _write_remembered(path, state, profiles)

static func _write_remembered(path: String, state: Dictionary, profiles: Array) -> bool:
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null or dir.is_link(path.get_file()): return false
	var permissions:=FileAccess.get_unix_permissions(path) if OS.get_name()!="Windows" and FileAccess.file_exists(path) else FileAccess.UNIX_READ_OWNER|FileAccess.UNIX_WRITE_OWNER
	var temp := path + ".%s-%s.tmp" % [OS.get_process_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify({"version":3 if profiles.any(func(item): return item.has("source")) else (2 if profiles.any(func(item): return item.has("unlimited")) else 1),"profiles":profiles}))
	file.flush()
	var success := file.get_error() == OK
	file.close()
	if OS.get_name()!="Windows":success=success and FileAccess.set_unix_permissions(temp,permissions)==OK
	if success and not dir.is_link(path.get_file()) and read_remembered(path) == state:
		success = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(path)) == OK
	else:
		success = false
	if not success: DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
	return success

# Explicit local source maintenance. All callers use a fixed checkout path or
# isolated test fixture. Exact raw compares preserve non-target bytes and reject
# stale/invalid files. An empty whitelist is a valid authoritative source set.
static func source_snapshot(path: String) -> Dictionary:
	if path.is_empty(): return {"status":"missing"}
	var dir:=DirAccess.open(path.get_base_dir())
	if dir==null or dir.is_link(path.get_file()) or dir.dir_exists(path.get_file()):return {"status":"invalid"}
	if not FileAccess.file_exists(path):return {"status":"missing"}
	var f:=FileAccess.open(path,FileAccess.READ)
	if f==null or f.get_length()>MAX_BYTES:return {"status":"invalid"}
	var data:=f.get_buffer(MAX_BYTES+1)
	f.close()
	var raw:=data.get_string_from_utf8()
	if data.size()>MAX_BYTES or raw.to_utf8_buffer()!=data:return {"status":"invalid"}
	var preset:=parse(raw,OS.get_name()=="macOS")
	return {"status":"loaded","raw":raw,"preset":preset} if preset.status=="loaded" else {"status":"invalid"}

static func source_replacement(raw: String, id: String, row: Dictionary = {}) -> Dictionary:
	var parsed := parse(raw, OS.get_name()=="macOS")
	if parsed.status!="loaded":return {}
	var suffix := ""
	var found := false
	var fields:=KEYS + [UNLIMITED_KEY]
	for line in raw.split("\n"):
		var t:=line.strip_edges()
		if t.begins_with("#"):continue
		var parts:=t.split("=",true,1)
		if parts.size()!=2:continue
		var key:=parts[0].strip_edges()
		if (key==KEYS[0] or key.begins_with(KEYS[0]+"_")) and parts[1].strip_edges()==id:
			suffix=key.trim_prefix(KEYS[0])
			found=true
			break
	if not found:return {}
	if not row.is_empty() and (row.get("id")!=id or not valid_remembered(row,true,true)):return {}
	var replacements:Dictionary={}
	if not row.is_empty():
		replacements={KEYS[0]:id,KEYS[1]:row.endpoint,KEYS[2]:row.model,KEYS[3]:str(row.llama),UNLIMITED_KEY:str(row.get("unlimited",false))}
	var lines:=raw.split("\n")
	var out:=PackedStringArray()
	var optional_exists:=false
	for original in lines:
		if original.strip_edges().split("=",true,1)[0].strip_edges()==UNLIMITED_KEY+suffix:optional_exists=true
	for line in lines:
		var t:=line.strip_edges()
		var parts:=t.split("=",true,1)
		var key:=parts[0].strip_edges() if parts.size()==2 and not t.begins_with("#") else ""
		var target:=""
		for field:String in fields:
			if key==field+suffix:target=field;break
		if target.is_empty():
			out.append(line)
		elif not row.is_empty():
			out.append(key+"="+str(replacements[target])+("\r" if line.ends_with("\r") else ""))
			if target==KEYS[3] and not optional_exists and row.get("unlimited",false):
				out.append(UNLIMITED_KEY+suffix+"=true"+("\r" if line.ends_with("\r") else ""))
	var next_raw:="\n".join(out)
	var next:=parse(next_raw, OS.get_name()=="macOS")
	if next.status=="invalid" and row.is_empty():
		# Last source with no globals: explicit empty marker, same default.
		# A transient bare/zero-byte file is never authoritative.
		next_raw += ("" if next_raw.ends_with("\n") or next_raw.is_empty() else "\n")+"GENESIS_AI_DIALOGUE_MODE=true\n"
		next=parse(next_raw,OS.get_name()=="macOS")
	return {"raw":next_raw,"preset":next} if next.status=="loaded" else {}

static func conditional_source_replace(path: String, expected: String, replacement: String) -> bool:
	var current:=source_snapshot(path)
	if current.status!="loaded" or current.raw!=expected or parse(replacement,OS.get_name()=="macOS").status!="loaded":return false
	var dir:=DirAccess.open(path.get_base_dir())
	if dir==null or dir.is_link(path.get_file()):return false
	var permissions:=FileAccess.get_unix_permissions(path) if OS.get_name()!="Windows" else 0
	var temp:=path+".%s-%s.tmp"%[OS.get_process_id(),Time.get_ticks_usec()]
	var file:=FileAccess.open(temp,FileAccess.WRITE)
	if file==null:return false
	file.store_string(replacement)
	file.flush()
	var ok:=file.get_error()==OK
	file.close()
	if OS.get_name()!="Windows":
		ok=ok and FileAccess.set_unix_permissions(temp,permissions)==OK
	if ok and source_snapshot(path)==current:
		ok=DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(path))==OK
	else:ok=false
	if not ok:DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
	return ok

static func conditional_remembered_rows(path:String, expected:Dictionary, replacement:Array)->bool:
	if read_remembered(path)!=expected or expected.status=="invalid" or replacement.size()>REMEMBERED_MAX_PROFILES:return false
	var ids:Dictionary={}
	for row in replacement:
		if not valid_remembered(row,true,true) or ids.has(row.id):return false
		ids[row.id]=true
	return _write_remembered(path,expected,replacement)
