extends PanelContainer
## A view of the current selection, not an editor or source of game state.
const HudShell = preload("res://hud_shell.gd")
signal close_requested
signal focus_requested

const TEXT := Color("#f1f4e6")
const SOFT := Color("#c0d0c2")
const ACCENT := Color("#a8dcb6")
const MIN_WIDTH := 252.0

var focus_button: Button
var close_button: Button
var detail_button: Button
var title_label: Label
var kind_label: Label
var summary_label: Label
var detail_label: Label
var detail_scroll: ScrollContainer
var kind_icon: TextureRect

var _focus_callback := Callable()
var _clear_callback := Callable()
var _ready_controls := false
var _chinese := true
var _expanded := false
var _has_selection := false
var _identity: Variant
var _large := false
var _font_scale := 1.0
var _text_layout_queued := false


func _init() -> void:
	name = "SelectionCard"
	hide()


func _ready() -> void:
	_build()


func setup(focus_callback: Callable, clear_callback: Callable) -> void:
	_focus_callback = focus_callback
	_clear_callback = clear_callback
	_build()


func _build() -> void:
	if _ready_controls:
		return
	_ready_controls = true
	custom_minimum_size.x = MIN_WIDTH
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	var shell := _box(Color("#142520"), Color("#577565"), 10, 1)
	shell.content_margin_left = 12
	shell.content_margin_right = 12
	shell.content_margin_top = 9
	shell.content_margin_bottom = 10
	shell.shadow_color = Color(0.03, 0.08, 0.06, 0.32)
	shell.shadow_size = 4
	shell.shadow_offset = Vector2(0, 2)
	add_theme_stylebox_override("panel", shell)

	var contents := VBoxContainer.new()
	contents.name = "SelectionBody"
	contents.mouse_filter = Control.MOUSE_FILTER_IGNORE
	contents.add_theme_constant_override("separation", 6)
	add_child(contents)

	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_theme_constant_override("separation", 8)
	contents.add_child(header)
	kind_icon = TextureRect.new()
	kind_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	kind_icon.custom_minimum_size = Vector2(22, 22)
	kind_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	kind_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	header.add_child(kind_icon)
	kind_label = _label("SelectionKind", ACCENT)
	kind_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	kind_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(kind_label)
	close_button = _button("CloseSelectionCard", "×", _request_clear)
	close_button.custom_minimum_size = Vector2(31, 29)
	header.add_child(close_button)

	title_label = _label("SelectionTitle", TEXT)
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_label.max_lines_visible = 2
	contents.add_child(title_label)
	var divider := HSeparator.new()
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rule := _box(Color("#416155"), Color.TRANSPARENT, 0, 0)
	rule.content_margin_top = 0.5
	rule.content_margin_bottom = 0.5
	divider.add_theme_stylebox_override("separator", rule)
	divider.add_theme_constant_override("separation", 1)
	contents.add_child(divider)

	summary_label = _label("SelectionSummary", SOFT)
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary_label.max_lines_visible = 4
	contents.add_child(summary_label)

	var actions := HBoxContainer.new()
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.add_theme_constant_override("separation", 7)
	contents.add_child(actions)
	focus_button = _button("FocusObject", "", _request_focus, true)
	focus_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(focus_button)

	detail_button = _button("SelectionCardDetails", "", _toggle_detail)
	detail_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(detail_button)

	detail_scroll = ScrollContainer.new()
	detail_scroll.name = "SelectionDetailScroll"
	detail_scroll.custom_minimum_size.y = 108
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	detail_scroll.mouse_force_pass_scroll_events = false
	contents.add_child(detail_scroll)
	detail_label = _label("SelectionDetail", SOFT)
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.add_child(detail_label)
	detail_scroll.hide()
	for label: Label in [title_label, summary_label, detail_label]:
		label.resized.connect(_queue_text_layout)
	_apply_text_size()


func _box(fill: Color, border: Color, radius: int, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	return style


func _label(node_name: String, tint: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", tint)
	return label


func _button(node_name: String, caption: String, action: Callable, primary := false) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = caption
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.clip_text = true
	button.custom_minimum_size.y = 34
	button.mouse_force_pass_scroll_events = false
	var fill := Color("#294b39") if primary else Color("#21362e")
	button.add_theme_stylebox_override("normal", _button_box(fill, Color("#476956")))
	button.add_theme_stylebox_override("hover", _button_box(fill.lightened(0.12), ACCENT))
	button.add_theme_stylebox_override("pressed", _button_box(fill.darkened(0.18), ACCENT))
	button.add_theme_stylebox_override("focus", _button_box(Color.TRANSPARENT, ACCENT))
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.pressed.connect(action)
	return button


func _button_box(fill: Color, border: Color) -> StyleBoxFlat:
	var style := _box(fill, border, 6, 1)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style


func _kind_caption(kind: String) -> String:
	match kind:
		"resident":
			return _tr("居民", "RESIDENT")
		"camp":
			return _tr("部落", "TRIBE")
		"building":
			return _tr("建築", "BUILDING")
		"resource":
			return _tr("資源", "RESOURCE")
		_:
			return _tr("地塊", "TILE")


func _tr(zh: String, en: String) -> String:
	return zh if _chinese else en


func show_selection(data: Dictionary, chinese := true) -> void:
	_build()
	if data.is_empty():
		hide_selection()
		return
	_chinese = chinese
	var kind := str(data.get("kind", "tile"))
	var title := str(data.get("title", "")).strip_edges()
	var identity: Variant = data.get("selection_key", kind + ":" + title)
	if not _has_selection or identity != _identity:
		_expanded = false
		detail_scroll.scroll_vertical = 0
	_identity = identity
	_has_selection = true
	kind_label.text = _tr("目前選取", "SELECTED") + " · " + _kind_caption(kind)
	var icon_by_kind := {"resident": "residents", "camp": "tribes", "building": "build", "resource": "resource"}
	kind_icon.texture = HudShell.icon_texture(icon_by_kind.get(kind, "land"))
	title_label.text = title if not title.is_empty() else _kind_caption(kind)
	title_label.tooltip_text = title_label.text
	summary_label.text = str(data.get("summary", "")).strip_edges()
	summary_label.visible = not summary_label.text.is_empty()
	summary_label.tooltip_text = summary_label.text
	detail_label.text = str(data.get("detail", "")).strip_edges()
	detail_button.visible = not detail_label.text.is_empty()
	focus_button.visible = bool(data.get("can_focus", false))
	focus_button.text = _tr("近看物件", "Inspect object")
	focus_button.tooltip_text = _tr("放大目前選中的建築或資源", "Zoom to the selected building or resource")
	close_button.tooltip_text = _tr("清除選取（Esc）", "Clear selection (Esc)")
	_sync_expansion()
	show()
	_queue_text_layout()


func hide_selection() -> void:
	_has_selection = false
	_expanded = false
	hide()


func set_large(enabled: bool, font_scale := 1.0) -> void:
	_large = enabled
	_font_scale = font_scale
	if _ready_controls:
		_apply_text_size()
		_queue_text_layout()


func _apply_text_size() -> void:
	var extra := 2 if _large else 0
	kind_label.add_theme_font_size_override("font_size", HudShell.font_pixels(12 + extra, _font_scale))
	title_label.add_theme_font_size_override("font_size", HudShell.font_pixels(18 + extra, _font_scale))
	summary_label.add_theme_font_size_override("font_size", HudShell.font_pixels(14 + extra, _font_scale))
	detail_label.add_theme_font_size_override("font_size", HudShell.font_pixels(13 + extra, _font_scale))
	for node: Button in [focus_button, detail_button, close_button]:
		node.add_theme_font_size_override("font_size", HudShell.font_pixels(13 + extra, _font_scale))


func _sync_expansion() -> void:
	detail_scroll.visible = _expanded and detail_button.visible
	detail_button.text = _tr("收起", "Less") if _expanded else _tr("詳細資料", "Details")
	detail_button.tooltip_text = _tr("切換詳細資料", "Show or hide details")


func _toggle_detail() -> void:
	if _has_selection and detail_button.visible:
		_expanded = not _expanded
		_sync_expansion()
		_queue_text_layout()


func _queue_text_layout() -> void:
	if not _text_layout_queued:
		_text_layout_queued = true
		_fit_height.call_deferred()


func _measure_label(label: Label) -> void:
	if not label.is_visible_in_tree():
		return
	# Godot 4.4 reports only a 1px intrinsic wrapped height with overrun
	# enabled. Use the shaped line count rather than guessing from characters
	# or leaving CJK titles invisible until opening the details.
	var lines := maxi(1, label.get_line_count())
	if label.max_lines_visible > 0:
		lines = mini(lines, label.max_lines_visible)
	var line_spacing := maxi(0, label.get_theme_constant("line_spacing"))
	label.custom_minimum_size.y = lines * label.get_line_height() + (lines - 1) * line_spacing + 1


func _fit_height() -> void:
	_text_layout_queued = false
	if not visible:
		return
	_measure_label(title_label)
	_measure_label(summary_label)
	_measure_label(detail_label)
	if not get_parent() is Container:
		size.y = get_combined_minimum_size().y


func _request_clear() -> void:
	hide_selection()
	close_requested.emit()
	if _clear_callback.is_valid():
		_clear_callback.call()


func _request_focus() -> void:
	if not _has_selection or not focus_button.visible:
		return
	focus_requested.emit()
	if _focus_callback.is_valid():
		_focus_callback.call()
