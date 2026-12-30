extends VBoxContainer
## Visual tokens and fixed navigation for the GenesisMap in-game HUD.
## Scroll, gameplay state, and panel ownership stay with the parent.
signal enter_section(section_key: String)

const BACK := Color("#111915")
const PANEL := Color("#1B2620")
const CARD := Color("#19271F")
const LINE := Color("#415648")
const INK := Color("#FCF3DC")
const SOFT := Color("#C8D1BD")
const MUTED := Color("#A6B5A5")
const GOLD := Color("#F1CE81")
const LIME := Color("#D7EAB3")
const DARK_INK := Color("#202D19")
const SELECT := Color("#33472E")
const SELECT_LINE := Color("#8CA56B")
const CONTROL := Color("#26362D")
const HOVER := Color("#354A3C")
const DISABLED := Color("#222F29")
const DISABLED_TEXT := Color("#A1ADA2")
const CLEAR := Color(0, 0, 0, 0)

const SECTION_KEYS := ["observe", "map", "residents", "build", "tribes", "more"]
const NAV := {
	"observe": ["觀察", "追蹤居民、看目前狀態", "Observe", "Follow residents and watch time"],
	"map": ["地圖", "切換全圖與地形工具", "Map", "Switch views and edit terrain"],
	"residents": ["居民", "查看或新增居民", "Residents", "Inspect or add residents"],
	"build": ["建造", "選建築並預覽占地", "Build", "Choose buildings and preview sites"],
	"tribes": ["部落", "查看庫存、外交與決策", "Tribes", "Review stock, diplomacy and decisions"],
	"more": ["更多", "世界、存檔、進階設定", "More", "World, saves and advanced settings"],
}

# Small original line icons. They are scalable SVGs, not glyphs requiring an emoji font.
const ICONS := {
	"observe": '<path d="M2 12c2.7-3.8 6.1-6 10-6s7.3 2.2 10 6c-2.7 3.8-6.1 6-10 6s-7.3-2.2-10-6Z"/><circle cx="12" cy="12" r="2.5" fill="currentColor" stroke="none"/>',
	"map": '<path d="M3 5.5 9 3l6 2.5L21 3v15.5l-6 2.5L9 18.5 3 21V5.5Z M9 3v15.5 M15 5.5V21"/>',
	"residents": '<circle cx="12" cy="6.5" r="3"/><path d="M3.5 21c.9-4.4 4.2-7 8.5-7s7.6 2.6 8.5 7"/>',
	"build": '<path d="m2.5 11.5 9.5-8.5 9.5 8.5M5 9.4V21h14V9.4"/>',
	"tribes": '<path d="M5 22V3m0 1h15.5l-3 4 3 4H5"/>',
	"more": '<g fill="currentColor" stroke="none"><circle cx="4.5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="19.5" cy="12" r="2"/></g>',
	"next": '<path d="m9 6 6 6-6 6"/>',
	"close": '<path d="m6 6 12 12M6 18 18 6"/>',
	"land": '<path d="M2 20h20L16 5l-4.5 7L8 8Z"/>',
	"resource": '<path d="M4 20c1-7 5-13 15.5-16.5 0 10-2.7 15.5-12 15.5M4 21l8-8"/>',
	"settings": '<path d="M4 6h16M4 12h16M4 18h16"/><circle cx="9" cy="6" r="2.3" fill="currentColor"/><circle cx="15" cy="12" r="2.3" fill="currentColor"/><circle cx="10" cy="18" r="2.3" fill="currentColor"/>',
}

static var _icon_cache: Dictionary = {}
static var _regular_font: SystemFont
static var _heading_font: SystemFont
static var _chosen_family := ""
static var _available_families := PackedStringArray()
static var _families_loaded := false
const DEFAULT_FONT_FAMILIES := ["Noto Sans CJK TC","Noto Sans TC","PingFang TC","Microsoft JhengHei","Heiti TC","WenQuanYi Zen Hei","Noto Sans","Arial"]

static func font_families() -> PackedStringArray:
	if not _families_loaded:
		_available_families = OS.get_system_fonts()
		_available_families.sort()
		_families_loaded=true
	return _available_families

static func font_family_available(family: String) -> bool:
	return family.is_empty() or family in font_families()

static func _configure_font(font: SystemFont,bold: bool) -> void:
	font.font_weight=700 if bold else 400
	font.allow_system_fallback=true
	var families:=PackedStringArray(DEFAULT_FONT_FAMILIES)
	if not _chosen_family.is_empty():
		var existing:=families.find(_chosen_family)
		if existing>=0: families.remove_at(existing)
		families.insert(0,_chosen_family)
		var fallback:=SystemFont.new()
		fallback.font_names=PackedStringArray(DEFAULT_FONT_FAMILIES)
		fallback.font_weight=font.font_weight
		fallback.allow_system_fallback=true
		font.fallbacks=[fallback]
	else: font.fallbacks=[]
	font.font_names=families

static func set_font_family(family: String) -> void:
	if not font_family_available(family): family=""
	if family==_chosen_family: return
	_chosen_family=family
	# Do not mutate a SystemFont already used by TextServer shaped strings.
	# Build fresh immutable fonts; all themes and explicit heading overrides
	# are updated by the normal typography pass.
	_regular_font=null
	_heading_font=null

var category_buttons: Dictionary = {}
var _titles: Dictionary = {}
var _hints: Dictionary = {}
var _icons: Dictionary = {}
var _arrows: Dictionary = {}
var _rails: Dictionary = {}
var _row_margins: Dictionary = {}
var _button_group := ButtonGroup.new()
var _active := "observe"
var _built := false
var _chinese := true
var _large := false
var _compact := false
var _font_scale := 1.0
var _detached_grid: GridContainer
var _detached_layout := false


func _ready() -> void:
	_ensure_navigation()


func _ensure_navigation() -> void:
	if _built:
		return
	_built = true
	_button_group.allow_unpress = false
	for key_value in SECTION_KEYS:
		var key := str(key_value)
		var button := Button.new()
		button.name = "Tab" + key.capitalize()
		button.toggle_mode = true
		button.button_group = _button_group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.clip_contents = true
		# Preserve native control name/tooltip/focus, but draw title and hint as
		# separate labels to keep their hierarchy and independent font sizes.
		for state in ["font_color", "font_hover_color", "font_hover_pressed_color",
				"font_pressed_color", "font_focus_color", "font_disabled_color"]:
			button.add_theme_color_override(state, CLEAR)
		button.pressed.connect(_section_pressed.bind(key))

		var margins := MarginContainer.new()
		margins.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(margins)
		margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_row_margins[key] = margins
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 10)
		margins.add_child(row)

		var rail_holder := CenterContainer.new()
		rail_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail_holder.custom_minimum_size.x = 4
		row.add_child(rail_holder)
		var rail := Panel.new()
		rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.custom_minimum_size = Vector2(4, 30)
		rail.add_theme_stylebox_override("panel", _box(LIME, CLEAR, 2, 0, 0, 0))
		rail_holder.add_child(rail)
		_rails[key] = rail

		var icon := TextureRect.new()
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		_icons[key] = icon

		var copy := VBoxContainer.new()
		copy.alignment = BoxContainer.ALIGNMENT_CENTER
		copy.add_theme_constant_override("separation", 0)
		copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		copy.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(copy)
		var title := Label.new()
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.add_theme_font_override("font", _font(true))
		title.add_theme_color_override("font_color", INK)
		copy.add_child(title)
		_titles[key] = title
		var hint := Label.new()
		hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		hint.add_theme_color_override("font_color", SOFT)
		copy.add_child(hint)
		_hints[key] = hint

		var arrow := TextureRect.new()
		arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		arrow.custom_minimum_size.x = 15
		row.add_child(arrow)
		_arrows[key] = arrow
		add_child(button)
		category_buttons[key] = button
	_apply_layout()
	_apply_active()


func _section_pressed(key: String) -> void:
	set_active(key)
	enter_section.emit(key)


func set_active(key: String) -> void:
	_active = key if NAV.has(key) else ""
	_ensure_navigation()
	_apply_active()


func set_detached_layout(value: bool) -> void:
	if value == _detached_layout: return
	_ensure_navigation()
	_detached_layout = value
	if value:
		if not is_instance_valid(_detached_grid):
			_detached_grid=GridContainer.new()
			_detached_grid.columns=2
			_detached_grid.add_theme_constant_override("h_separation",4)
			_detached_grid.add_theme_constant_override("v_separation",3)
			add_child(_detached_grid)
		_detached_grid.show()
		for key in SECTION_KEYS: category_buttons[key].reparent(_detached_grid,false)
	else:
		for key in SECTION_KEYS: category_buttons[key].reparent(self,false)
		_detached_grid.hide()
	_apply_layout()


func restyle(chinese: bool, large: bool, compact: bool, font_scale := 1.0) -> void:
	_chinese = chinese
	_large = large
	_compact = compact
	_font_scale = font_scale
	_ensure_navigation()
	_apply_layout()


func _apply_layout() -> void:
	add_theme_constant_override("separation", 3 if _compact else 5)
	# Responsive layout may hide hints or change their spacing, never enlarge
	# their typography merely because the user dragged the window wider.
	var title_size := 20 if _large else 17
	var hint_size := 15 if _large else 13
	var row_height := (42 if _large else 36) if _detached_layout else (52 if _large else 46)
	for key in SECTION_KEYS:
		var localized: Array = NAV[key]
		var index := 0 if _chinese else 2
		var button: Button = category_buttons[key]
		button.text = localized[index]
		button.tooltip_text = "%s\n%s" % [localized[index], localized[index + 1]]
		button.custom_minimum_size.y = maxf(row_height, row_height*maxf(1.0,_font_scale))
		var title: Label = _titles[key]
		var hint: Label = _hints[key]
		title.text = localized[index]
		hint.text = localized[index + 1]
		hint.visible = not _detached_layout
		title.add_theme_font_override("font",_font(true))
		title.add_theme_font_size_override("font_size", font_pixels(title_size, _font_scale))
		hint.add_theme_font_size_override("font_size", font_pixels(hint_size, _font_scale))
		var icon: TextureRect = _icons[key]
		icon.custom_minimum_size.x = 18 if _detached_layout else (22 if _compact else 27)
		var rail: Panel = _rails[key]
		rail.custom_minimum_size.y = 24 if _detached_layout else (26 if _compact else 34)
		var margins: MarginContainer = _row_margins[key]
		margins.add_theme_constant_override("margin_left", 4)
		margins.add_theme_constant_override("margin_right", 5 if _detached_layout else (11 if _compact else 15))
		_arrows[key].visible = not _detached_layout
		margins.add_theme_constant_override("margin_top", 0)
		margins.add_theme_constant_override("margin_bottom", 0)


func _apply_active() -> void:
	for key in SECTION_KEYS:
		var selected: bool = key == _active
		var button: Button = category_buttons[key]
		button.set_pressed_no_signal(selected)
		button.add_theme_stylebox_override("normal", _box(CLEAR, CLEAR, 9, 0, 0, 0))
		button.add_theme_stylebox_override("hover", _box(CONTROL, LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("pressed", _box(SELECT, SELECT_LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("hover_pressed", _box(HOVER, SELECT_LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("focus", _box(CLEAR, GOLD, 9, 2, 0, 0))
		var icon: TextureRect = _icons[key]
		icon.texture = icon_texture(key, selected)
		var arrow: TextureRect = _arrows[key]
		arrow.texture = _icon("next", LIME if selected else MUTED)
		var rail: Panel = _rails[key]
		# A constant-width holder prevents text from shifting when focus changes.
		rail.visible = selected


static func _font(bold: bool) -> SystemFont:
	var cached := _heading_font if bold else _regular_font
	if cached == null:
		cached = SystemFont.new()
		# Pick Traditional Chinese glyphs before generic CJK fallbacks. SystemFont
		# transparently falls back to the engine's default on an unsupported OS.
		_configure_font(cached,bold)
		if bold:
			_heading_font = cached
		else:
			_regular_font = cached
	return cached


static func _box(fill: Color, border: Color, radius: int, width: int, x: int, y: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	for side in [SIDE_LEFT, SIDE_RIGHT]:
		style.set_content_margin(side, x)
	for side in [SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, y)
	return style


static func panel_style(tone: String = "panel") -> StyleBoxFlat:
	match tone:
		"card":
			return _box(CARD, SELECT_LINE, 14, 1, 16, 13)
		"map":
			return _box(BACK, LINE, 14, 1, 1, 1)
		"toolbar":
			return _box(BACK, LINE, 10, 1, 10, 7)
		"status":
			return _box(CARD, LINE, 8, 1, 10, 6)
		_:
			return _box(PANEL, LINE, 14, 1, 12, 10)


static func _button_styles(role: String) -> Dictionary:
	var fill := CONTROL
	var border := LINE
	var hover := HOVER
	var pressed := SELECT
	var text := INK
	match role:
		"primary":
			fill = LIME
			border = LIME
			hover = Color("#E6F4C7")
			pressed = Color("#B3CA91")
			text = DARK_INK
		"selected":
			fill = SELECT
			border = SELECT_LINE
		"danger":
			fill = Color("#4D3029")
			border = Color("#AC7466")
			hover = Color("#704237")
			pressed = Color("#432A25")
	return {
		"normal": _box(fill, border, 8, 1, 11, 5),
		"hover": _box(hover, border, 8, 1, 11, 5),
		"pressed": _box(pressed, border, 8, 1, 11, 5),
		"hover_pressed": _box(pressed, border, 8, 1, 11, 5),
		"focus": _box(CLEAR, GOLD, 8, 2, 0, 0),
		"disabled": _box(DISABLED, LINE, 8, 1, 11, 5),
		"color": text,
	}


static func style_button(button: Button, role: String = "plain") -> void:
	var styles := _button_styles(role)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, styles[state])
	for state in ["font_color", "font_hover_color", "font_hover_pressed_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(state, styles["color"])
	button.add_theme_color_override("font_disabled_color", DISABLED_TEXT)


static func font_pixels(standard_px: int, font_scale: float) -> int:
	return maxi(11, roundi(standard_px * font_scale))


static func make_theme(large: bool = false, font_scale := 1.0) -> Theme:
	var look := Theme.new()
	look.default_font = _font(false)
	look.default_font_size = font_pixels(18 if large else 15, font_scale)
	look.set_type_variation("HudHeading", "Label")
	look.set_font("font", "HudHeading", _font(true))
	look.set_font_size("font_size", "HudHeading", font_pixels(27 if large else 23, font_scale))
	look.set_color("font_color", "HudHeading", INK)
	look.set_type_variation("HudHint", "Label")
	look.set_font_size("font_size", "HudHint", font_pixels(16 if large else 14, font_scale))
	look.set_color("font_color", "HudHint", SOFT)
	look.set_type_variation("HudAccent", "Label")
	look.set_font("font", "HudAccent", _font(true))
	look.set_color("font_color", "HudAccent", LIME)
	look.set_color("font_color", "Label", INK)
	look.set_color("default_color", "RichTextLabel", INK)
	look.set_color("font_outline_color", "Label", CLEAR)
	look.set_constant("outline_size", "Label", 0)
	look.set_constant("separation", "VBoxContainer", 7 if large else 6)
	look.set_constant("separation", "HBoxContainer", 7 if large else 6)
	look.set_stylebox("panel", "PanelContainer", panel_style())
	look.set_stylebox("panel", "Panel", panel_style())
	var styles := _button_styles("plain")
	for type in ["Button", "OptionButton", "MenuButton", "CheckButton", "CheckBox"]:
		for state in ["font_color", "font_hover_color", "font_hover_pressed_color", "font_pressed_color", "font_focus_color"]:
			look.set_color(state, type, INK)
		look.set_color("font_disabled_color", type, DISABLED_TEXT)
		if type == "CheckButton" or type == "CheckBox":
			look.set_stylebox("focus", type, styles["focus"])
			continue
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			look.set_stylebox(state, type, styles[state])
	for type in ["LineEdit", "TextEdit"]:
		look.set_stylebox("normal", type, _box(BACK, LINE, 7, 1, 8, 5))
		look.set_stylebox("focus", type, _box(CLEAR, GOLD, 7, 2, 0, 0))
		look.set_stylebox("read_only", type, _box(DISABLED, LINE, 7, 1, 8, 5))
		look.set_color("font_color", type, INK)
		look.set_color("font_placeholder_color", type, MUTED)
		look.set_color("caret_color", type, LIME)
		look.set_color("selection_color", type, Color("#526647"))
	look.set_stylebox("panel", "PopupMenu", _box(CARD, SELECT_LINE, 9, 1, 6, 6))
	look.set_stylebox("hover", "PopupMenu", _box(SELECT, CLEAR, 6, 0, 3, 2))
	look.set_color("font_color", "PopupMenu", INK)
	look.set_color("font_hover_color", "PopupMenu", INK)
	look.set_color("font_disabled_color", "PopupMenu", DISABLED_TEXT)
	look.set_color("font_separator_color", "PopupMenu", LIME)
	# Keep menu row targets comparable when the glyphs are compact.
	look.set_constant("v_separation", "PopupMenu", 8 + (18 if large else 15) - look.default_font_size)
	look.set_stylebox("panel", "TooltipPanel", _box(CARD, SELECT_LINE, 7, 1, 9, 6))
	look.set_color("font_color", "TooltipLabel", INK)
	look.set_stylebox("panel", "ItemList", _box(BACK, LINE, 7, 1, 5, 5))
	look.set_stylebox("selected", "ItemList", _box(SELECT, SELECT_LINE, 5, 1, 4, 3))
	look.set_stylebox("selected_focus", "ItemList", _box(SELECT, GOLD, 5, 1, 4, 3))
	look.set_color("font_color", "ItemList", INK)
	look.set_color("font_selected_color", "ItemList", INK)
	look.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	var separator := StyleBoxLine.new()
	separator.color = LINE
	separator.thickness = 1
	look.set_stylebox("separator", "HSeparator", separator)
	for type in ["VScrollBar", "HScrollBar"]:
		look.set_stylebox("scroll", type, _box(BACK, CLEAR, 4, 0, 5, 5))
		look.set_stylebox("grabber", type, _box(SELECT_LINE, CLEAR, 4, 0, 5, 5))
		look.set_stylebox("grabber_highlight", type, _box(LIME, CLEAR, 4, 0, 5, 5))
		look.set_stylebox("grabber_pressed", type, _box(GOLD, CLEAR, 4, 0, 5, 5))
	return look


static func icon_texture(key: String, active: bool = false) -> Texture2D:
	return _icon(key, LIME if active else GOLD)


static func _icon(key: String, color: Color) -> Texture2D:
	if not ICONS.has(key):
		return null
	var hex := "#" + color.to_html(false)
	var cache_key := key + hex
	if _icon_cache.has(cache_key):
		return _icon_cache[cache_key]
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 24 24" fill="none" stroke="%s" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % [
		hex, str(ICONS[key]).replace("currentColor", hex),
	]
	var bitmap := Image.new()
	if bitmap.load_svg_from_string(svg) != OK:
		return null
	var texture := ImageTexture.create_from_image(bitmap)
	_icon_cache[cache_key] = texture
	return texture
