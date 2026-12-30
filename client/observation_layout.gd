extends HBoxContainer
## The journal is a separate right-hand sibling of the map. Only an explicit
## layout choice, splitter drag or window resize changes their geometry.
signal custom_split_selected
const Shell = preload("res://hud_shell.gd")
const MIN_MAP := 240.0
const MIN_JOURNAL := 330.0
const DIVIDER_WIDTH := 14.0
const DEFAULT_FRACTION := 0.50
const WIDE_FRACTION := 0.65
const COMPACT_WINDOW := 900
var map: Control
var host: Control
var divider: Control
var _open := false
var _wide := false
var _compact := false
var _fraction := DEFAULT_FRACTION
var _dragging := false
var _laying_out := false

func setup(map_stage: Control, journal_host: Control) -> void:
	name = "ObservationLayout"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	map = map_stage
	host = journal_host
	divider = Control.new()
	divider.name = "ObservationDivider"
	divider.custom_minimum_size.x = DIVIDER_WIDTH
	divider.mouse_filter = Control.MOUSE_FILTER_STOP
	divider.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	divider.draw.connect(_draw_divider)
	divider.resized.connect(divider.queue_redraw)
	divider.gui_input.connect(_divider_input)
	divider.visibility_changed.connect(_divider_visibility)
	add_child(divider)
	add_child(host)
	resized.connect(_layout)
	get_window().size_changed.connect(_layout)
	host.hide()
	divider.hide()

func set_journal(enabled: bool, wide: bool) -> void:
	if _open == enabled and _wide == wide:
		return
	_open = enabled
	_wide = wide
	_layout()

func reset_fraction() -> void:
	_fraction = DEFAULT_FRACTION
	_layout()

func _min_map() -> float:
	return maxf(MIN_MAP, map.get_combined_minimum_size().x)

func _available() -> float:
	return maxf(1.0, size.x - DIVIDER_WIDTH - 2.0 * float(get_theme_constant("separation")))

func _layout() -> void:
	if _laying_out or not is_instance_valid(map):
		return
	_laying_out = true
	# Physical narrow windows get an explicit full map / full journal switch.
	# A second minimum protects desktop layouts with an expanded left dock or
	# another pane; never chop or overlay the map to satisfy the journal.
	var available := _available()
	_compact = get_window().size.x < COMPACT_WINDOW or available < _min_map() + MIN_JOURNAL
	var split := _open and not _compact
	var journal_only := _open and _compact
	map.visible = not journal_only
	divider.visible = split
	host.visible = _open
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL if journal_only else Control.SIZE_FILL
	var wanted := clampf(available * (WIDE_FRACTION if _wide else _fraction), MIN_JOURNAL, maxf(MIN_JOURNAL, available - _min_map())) if split else 0.0
	if absf(host.custom_minimum_size.x - wanted) > 0.5:
		host.custom_minimum_size.x = wanted
	if not split: _dragging = false
	divider.queue_redraw()
	_laying_out = false

func localize(chinese: bool) -> void:
	if is_instance_valid(divider):
		divider.tooltip_text = "拖曳調整地圖與手札寬度" if chinese else "Drag to resize map and field notes"

func _divider_visibility() -> void:
	if not divider.is_visible_in_tree(): _dragging = false

func _draw_divider() -> void:
	var at := divider.size * 0.5
	divider.draw_line(Vector2(at.x, 0), Vector2(at.x, divider.size.y), Shell.LINE, 2.0)
	var handle := Rect2(at - Vector2(6, 36), Vector2(12, 72))
	divider.draw_rect(handle, Shell.SELECT if _dragging else Shell.CONTROL)
	divider.draw_rect(handle, Shell.SELECT_LINE, false, 1.0)
	for offset in [-7.0, 0.0, 7.0]:
		divider.draw_line(at + Vector2(-3, offset), at + Vector2(3, offset), Shell.LIME, 1.7)

func _divider_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed and divider.is_visible_in_tree()
		divider.queue_redraw()
		divider.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_dragging = false
		else:
			var available := _available()
			var next := clampf(host.custom_minimum_size.x - event.relative.x, MIN_JOURNAL, maxf(MIN_JOURNAL, available - _min_map()))
			# Dragging out of the pre-set wide mode is an explicit custom split.
			_fraction = next / available
			var left_wide := _wide
			_wide = false
			if left_wide: custom_split_selected.emit()
			_layout()
		divider.accept_event()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_dragging = false
