extends Button
## A single accessible native button; its decorative children never receive input.
const Shell = preload("res://hud_shell.gd")
var _icon_view: TextureRect
var _title: Label
var _hint: Label

func setup() -> void:
	name = "HudExpand"
	custom_minimum_size = Vector2(60, 94)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_contents = true
	Shell.style_button(self, "selected")
	for state in ["font_color", "font_hover_color", "font_hover_pressed_color",
			"font_pressed_color", "font_focus_color", "font_disabled_color"]:
		add_theme_color_override(state, Shell.CLEAR)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 3)
	add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_icon_view = TextureRect.new()
	_icon_view.custom_minimum_size.y = 27
	_icon_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_icon_view)
	_title = Label.new()
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.add_theme_color_override("font_color", Shell.INK)
	box.add_child(_title)
	_hint = Label.new()
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.add_theme_color_override("font_color", Shell.SOFT)
	box.add_child(_hint)

func refresh(key: String, chinese: bool, large: bool, font_scale: float) -> void:
	var section := key if Shell.NAV.has(key) or key == "settings" else "observe"
	_title.text = ("設定" if chinese else "Settings") if section == "settings" else Shell.NAV[section][0 if chinese else 2]
	# The native Button text remains discoverable to keyboard/MCP/accessibility;
	# its children supply the visible hierarchy without double drawing.
	text = _title.text
	tooltip_text = ("%s — 點擊展開控制面板" if chinese else "%s — expand controls") % _title.text
	_icon_view.texture = Shell.icon_texture(section, true)
	_title.add_theme_font_size_override("font_size", Shell.font_pixels(19 if large else 17, font_scale))
	_hint.text = "⌄ 展開" if chinese else "⌄ Open"
	_hint.add_theme_font_size_override("font_size", Shell.font_pixels(14 if large else 13, font_scale))
