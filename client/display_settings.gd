extends Node
## Pixel-size settings for the root native window only. No display mode changes,
## UI scale changes, world serialization, or save-slot access.
signal changed

const DEFAULT_PATH := "user://display-preferences.cfg"
const PRESETS := {
	"p1080": Vector2i(1920, 1080),
	"p1440": Vector2i(2560, 1440),
	"p2160": Vector2i(3840, 2160),
}
const TITLES := {"p1080": "1080p", "p1440": "1440p", "p2160": "4K"}
const ORDER := ["auto", "p1080", "p1440", "p2160", "native"]
# Leave room for title bar and resizing borders. Native fullscreen covers the
# exact screen only when explicitly selected or a fixed preset matches it.
const WINDOW_MARGIN := Vector2i(32, 80)
# Minimum used only for the initial default; explicit manual dimensions
# may still be smaller. A small screen's safe bounds always take priority.
const DEFAULT_WINDOW_MINIMUM := Vector2i(720,600)
const WATCH_INTERVAL := 0.25
const SETTLE_MS := 2400
const STARTUP_SETTLE_MS := 900
const MANUAL_SETTLE_MS := 500

var preferences_override := "" # Test only; set before adding to the scene.
var selected_id := "auto"
var _window: Window
var _auto_size := Vector2i.ZERO # Last windowed size for this launch.
var _saved_auto_size := Vector2i.ZERO # Only explicit/manual stable resize.
var _manual_candidate := Vector2i.ZERO
var _manual_since := 0
var _observe_auto_after := 0
var _auto_mode := Window.MODE_WINDOWED
var _pending: Dictionary = {}
var _monitor_seen: Array = []
var _watch := 0.0
var _note := ""
var _previous_status := ""
var _restore_token := 0
var _restoring := false

func _ready() -> void:
	_window = get_tree().root
	_remember_auto()
	_monitor_seen = _monitor_signature()
	if not desktop_available():
		set_process(false)
		return
	var prefs := ConfigFile.new()
	var id: String="auto"
	if prefs.load(_path()) == OK:
		var preset: Variant=prefs.get_value("display","preset","auto")
		if typeof(preset)==TYPE_STRING: id=preset
		var width: Variant=prefs.get_value("display","auto_width",0)
		var height: Variant=prefs.get_value("display","auto_height",0)
		# Validate before constructing Vector2i; external settings cannot
		# request an unbounded or overflowing native window.
		if typeof(width)==TYPE_INT and typeof(height)==TYPE_INT and width>=1 and width<=16384 and height>=1 and height<=16384:
			_saved_auto_size=Vector2i(width,height)
	var monitor:=_monitor()
	if not monitor.is_empty():
		var work:=_usable_or_screen(monitor)
		_auto_size=_saved_auto_size if _saved_auto_size!=Vector2i.ZERO else default_window_size(work.size)
	_auto_mode=Window.MODE_WINDOWED
	_observe_auto_after=Time.get_ticks_msec()+STARTUP_SETTLE_MS
	# Preserve the selected preset if available; otherwise use the saved
	# manual/half-screen size. Defer until Godot creates the native window.
	if id!="auto": _restore_preference.call_deferred(id)
	else: _restore_auto.call_deferred()

static func default_window_size(work: Vector2i) -> Vector2i:
	var maximum:=Vector2i(maxi(1,work.x-WINDOW_MARGIN.x),maxi(1,work.y-WINDOW_MARGIN.y))
	return (work/2).max(DEFAULT_WINDOW_MINIMUM).min(maximum)

static func _usable_or_screen(monitor: Dictionary) -> Rect2i:
	var work: Rect2i=monitor.work
	return monitor.area if not work.has_area() else work

func desktop_available() -> bool:
	return is_instance_valid(_window) and DisplayServer.get_name() != "headless" and DisplayServer.get_screen_count() > 0

func actual_size() -> Vector2i:
	return _window.size if is_instance_valid(_window) else Vector2i.ZERO

func options(chinese := true) -> Array[Dictionary]:
	var monitor := _monitor()
	var available: Array[Dictionary] = []
	for id: String in ORDER:
		var spec := _plan(id, monitor)
		var target: Vector2i = spec.get("size", _preset_size(id, monitor))
		var title: String
		match id:
			"auto":
				title = "自動（目前視窗）" if chinese else "Auto (current window)"
			"native":
				title = "原生全螢幕" if chinese else "Native fullscreen"
				if target.x > 0:
					title += " · %s" % _format_size(target)
			_:
				title = "%s · %s" % [TITLES[id], _format_size(target)]
		available.push_back({"id": id, "label": title, "supported": not spec.is_empty(), "size": target})
	return available

func status_text(chinese := true) -> String:
	if not desktop_available():
		return "此執行環境沒有可調整的桌面視窗。" if chinese else "This session has no configurable desktop window."
	var size_text := _format_size(actual_size())
	var monitor := _monitor()
	var monitor_text := _format_size(monitor.get("size", Vector2i.ZERO))
	var whole := _is_fullscreen()
	var maximized := _window.mode == Window.MODE_MAXIMIZED
	var kind := ("全螢幕" if whole else ("最大化視窗" if maximized else "視窗")) if chinese else (
		"Fullscreen" if whole else ("Maximized window" if maximized else "Window"))
	var label := ("%s：%s｜螢幕：%s" if chinese else "%s: %s | Display: %s") % [kind, size_text, monitor_text]
	if not _pending.is_empty():
		return label + ("\n正在調整，等待系統確認…" if chinese else "\nApplying; waiting for the window system…")
	match _note:
		"unsupported":
			return label + ("\n此螢幕的可用空間目前不支援所選解析度。" if chinese else "\nThis display does not have enough usable space for that resolution.")
		"saved_unavailable":
			return label + ("\n原設定不適用於此螢幕，已使用自動。" if chinese else "\nThe saved resolution is unavailable on this display; using Auto.")
		"not_confirmed":
			return label + ("\n系統沒有套用所選解析度，已改回自動。" if chinese else "\nThe window system did not apply the requested resolution; switched to Auto.")
		"manual":
			return label + ("\n偵測到手動變更視窗，已使用自動。" if chinese else "\nThe window was resized manually; using Auto.")
		"write_error":
			return label + ("\n已套用，但無法儲存顯示偏好。" if chinese else "\nApplied, but could not save the display preference.")
	return label

func apply(id: String) -> bool:
	if id not in ORDER:
		return false
	if id == "auto" and not desktop_available():
		return true # UI smoke and headless launches must never mutate display preferences.
	var plan := _plan(id, _monitor())
	if plan.is_empty():
		_note = "unsupported"
		changed.emit()
		return false
	if selected_id == "auto" and _pending.is_empty():
		_remember_auto()
		# Keep a manual resize already observed before switching presets.
		if _manual_candidate!=Vector2i.ZERO and _window.mode==Window.MODE_WINDOWED and _manual_candidate==actual_size():
			_saved_auto_size=_manual_candidate
		_manual_candidate=Vector2i.ZERO
	_note = ""
	if id == "auto":
		var needs_restore := selected_id != "auto"
		_pending.clear()
		selected_id = "auto"
		if needs_restore:
			_restore_auto()
		_save_pref("auto")
		changed.emit()
		return true
	_begin_apply(id, plan)
	return true # The request is supported; changed/status reports actual OS acceptance.

func _process(delta: float) -> void:
	if not _pending.is_empty():
		_update_pending()
	_watch += delta
	if _watch < WATCH_INTERVAL:
		return
	_watch = 0.0
	var signature := _monitor_signature()
	var monitor_changed := signature != _monitor_seen
	_monitor_seen = signature
	if _pending.is_empty() and selected_id != "auto" and _window.mode != Window.MODE_MINIMIZED:
		var plan := _plan(selected_id, _monitor())
		if plan.is_empty():
			_fallback("saved_unavailable")
		elif not _matches(plan):
			if monitor_changed:
				# The native choice follows a different monitor if the system moved our window.
				_begin_apply(selected_id, plan)
			else:
				# Honor OS resize/fullscreen shortcuts instead of fighting the window manager.
				selected_id = "auto"
				_note = "manual"
				_remember_auto()
				if _window.mode==Window.MODE_WINDOWED: _saved_auto_size=actual_size()
				_manual_candidate=Vector2i.ZERO
				_save_pref("auto")
				changed.emit()
	elif _pending.is_empty() and selected_id == "auto" and not _restoring:
		_observe_auto_resize(monitor_changed)
	var status := status_text()
	if monitor_changed or status != _previous_status:
		_previous_status = status
		changed.emit()

func _observe_auto_resize(monitor_changed: bool) -> void:
	var previous:=_auto_size
	_remember_auto()
	var now:=Time.get_ticks_msec()
	if _window.mode!=Window.MODE_WINDOWED or monitor_changed or now<_observe_auto_after:
		_manual_candidate=Vector2i.ZERO
		return
	if _auto_size!=previous:
		_manual_candidate=_auto_size
		_manual_since=now
	elif _manual_candidate!=Vector2i.ZERO and _manual_candidate==_auto_size and now-_manual_since>=MANUAL_SETTLE_MS:
		_saved_auto_size=_manual_candidate
		_manual_candidate=Vector2i.ZERO
		_save_pref("auto")

func _restore_preference(id: String) -> void:
	if _pending.is_empty() and selected_id == "auto":
		if id in ORDER and not _plan(id, _monitor()).is_empty():
			# Do not replace the resolved initial Auto dimensions with the
			# engine's transient startup size before applying a saved preset.
			_begin_apply(id,_plan(id,_monitor()))
		else:
			# Do not permanently clear an otherwise valid choice just because the
			# current launch is on a temporarily smaller or disconnected screen.
			_note = "saved_unavailable"
			_restore_auto()
			changed.emit()

func _begin_apply(id: String, spec: Dictionary) -> void:
	_restore_token += 1
	_restoring = false
	selected_id = id
	var now := Time.get_ticks_msec()
	_pending = {
		"plan": spec, "deadline": now + SETTLE_MS, "retry_at": now + 240,
		"stable_since": -1,
	}
	_drive(spec)
	changed.emit()

func _update_pending() -> void:
	var now := Time.get_ticks_msec()
	var spec: Dictionary = _pending.plan
	var plan := _plan(selected_id, _monitor())
	if plan.is_empty():
		_fallback("saved_unavailable")
		return
	if plan.size != spec.size or plan.full != spec.full:
		_begin_apply(selected_id, plan)
		return
	if _matches(spec):
		if _pending.stable_since < 0:
			_pending.stable_since = now
		elif now - _pending.stable_since >= 120:
			_pending.clear()
			_save_pref(selected_id)
			changed.emit()
			return
	else:
		_pending.stable_since = -1
		if now >= _pending.retry_at:
			_pending.retry_at = now + 320
			_drive(plan)
	if now >= _pending.deadline:
		_fallback("not_confirmed")

func _drive(plan: Dictionary) -> void:
	if plan.full:
		if not _is_fullscreen():
			_window.mode = Window.MODE_FULLSCREEN
		return
	if _window.mode != Window.MODE_WINDOWED:
		_window.mode = Window.MODE_WINDOWED
		if _window.mode != Window.MODE_WINDOWED:
			return # Asynchronous fullscreen exit, especially on macOS.
	_center(plan.size, plan.work)

func _is_fullscreen() -> bool:
	return is_instance_valid(_window) and _window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]

func _matches(plan: Dictionary) -> bool:
	return actual_size() == plan.size and (
		_is_fullscreen() if plan.full else _window.mode == Window.MODE_WINDOWED
	)

func _fallback(why: String) -> void:
	_pending.clear()
	selected_id = "auto"
	_note = why
	_restore_auto()
	changed.emit()

func _remember_auto() -> void:
	if not is_instance_valid(_window) or _restoring:
		return
	if _window.mode == Window.MODE_WINDOWED:
		_auto_size = actual_size()
		_auto_mode = Window.MODE_WINDOWED
	elif _window.mode == Window.MODE_MAXIMIZED:
		_auto_mode = Window.MODE_MAXIMIZED

func _restore_auto() -> void:
	if not desktop_available():
		return
	var monitor := _monitor()
	if monitor.is_empty():
		return
	if _auto_mode == Window.MODE_MAXIMIZED:
		_window.mode = Window.MODE_MAXIMIZED
		return
	_restore_token += 1
	_restoring = true
	_manual_candidate=Vector2i.ZERO
	_observe_auto_after=Time.get_ticks_msec()+STARTUP_SETTLE_MS
	var desired := _auto_size if _auto_size.x > 0 and _auto_size.y > 0 else default_window_size(_usable_or_screen(monitor).size)
	_window.mode = Window.MODE_WINDOWED
	if _window.mode == Window.MODE_WINDOWED:
		_center_auto(desired, monitor)
		_restoring = false
	else:
		_finish_restore_auto(_restore_token, desired)

func _center_auto(desired: Vector2i, monitor: Dictionary) -> void:
	# An unknown compositor work area cannot authorize an exact-size preset;
	# for a fallback window, the whole screen is still a safe upper bound.
	var work:=_usable_or_screen(monitor)
	var maximum := Vector2i(maxi(1, work.size.x - WINDOW_MARGIN.x), maxi(1, work.size.y - WINDOW_MARGIN.y))
	_center(Vector2i(mini(desired.x, maximum.x), mini(desired.y, maximum.y)), work)
	_observe_auto_after=Time.get_ticks_msec()+STARTUP_SETTLE_MS

func _finish_restore_auto(token: int, desired: Vector2i) -> void:
	# The macOS fullscreen animation may report its previous mode for a while.
	# Keep the pre-preset size immutable until the exit finishes, and cancel if
	# the user selects another preset meanwhile.
	for attempt in range(10):
		await get_tree().create_timer(0.22).timeout
		if token != _restore_token or selected_id != "auto" or not _pending.is_empty():
			return
		if _window.mode == Window.MODE_WINDOWED:
			var monitor := _monitor()
			if not monitor.is_empty():
				_center_auto(desired, monitor)
			break
	_restoring = false
	changed.emit()

func _center(size: Vector2i, work: Rect2i) -> void:
	if size.x <= 0 or size.y <= 0:
		return
	_window.size = size
	if DisplayServer.get_name() != "Wayland":
		_window.position = work.position + (work.size - size) / 2

func _monitor() -> Dictionary:
	if not desktop_available():
		return {}
	var count := DisplayServer.get_screen_count()
	var screen := _window.current_screen
	if screen < 0 or screen >= count:
		screen = DisplayServer.get_primary_screen()
	if screen < 0 or screen >= count:
		return {}
	var size := DisplayServer.screen_get_size(screen)
	if size.x <= 0 or size.y <= 0:
		return {}
	var area := Rect2i(DisplayServer.screen_get_position(screen), size)
	var work := DisplayServer.screen_get_usable_rect(screen)
	if work.size.x <= 0 or work.size.y <= 0:
		# On a compositor that does not publish a work area, do not claim an
		# exact decorated window fits; native fullscreen may still work.
		work = Rect2i(area.position, Vector2i.ZERO)
	elif DisplayServer.get_name() != "Wayland":
		work = area.intersection(work)
	return {"screen": screen, "size": size, "work": work, "area": area}

func _monitor_signature() -> Array:
	var monitor := _monitor()
	return [monitor.get("screen", -1), monitor.get("size", Vector2i.ZERO), monitor.get("work", Rect2i())]

func _preset_size(id: String, monitor: Dictionary) -> Vector2i:
	match id:
		"auto":
			return actual_size()
		"native":
			return monitor.get("size", Vector2i.ZERO)
	return PRESETS.get(id, Vector2i.ZERO)

func _plan(id: String, monitor: Dictionary) -> Dictionary:
	if id == "auto":
		return {"size": actual_size(), "full": false, "work": Rect2i()}
	if monitor.is_empty() or id not in ORDER:
		return {}
	var target := _preset_size(id, monitor)
	var display: Vector2i = monitor.size
	var work: Rect2i = monitor.work
	if target == display:
		return {"size": target, "full": true, "work": work}
	if target.x + WINDOW_MARGIN.x <= work.size.x and target.y + WINDOW_MARGIN.y <= work.size.y:
		return {"size": target, "full": false, "work": work}
	return {}

func _path() -> String:
	return DEFAULT_PATH if preferences_override.is_empty() else preferences_override

func _save_pref(id: String) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "preset", id)
	if _saved_auto_size!=Vector2i.ZERO:
		cfg.set_value("display","auto_width",_saved_auto_size.x)
		cfg.set_value("display","auto_height",_saved_auto_size.y)
	var target := ProjectSettings.globalize_path(_path())
	# The file is independent of world, interface and tutorial preferences.
	# A per-process temporary file avoids collisions between game instances.
	var tmp := target + "." + str(OS.get_process_id()) + ".tmp"
	if cfg.save(tmp) == OK and DirAccess.rename_absolute(tmp, target) == OK:
		return
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	_note = "write_error"

func _format_size(size: Vector2i) -> String:
	return "%d × %d" % [size.x, size.y]
