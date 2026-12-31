extends VBoxContainer
## Visual tokens and fixed navigation for the GenesisMap in-game HUD.
## Scroll, gameplay state, and panel ownership stay with the parent.
signal enter_section(section_key: String)

const BACK := Color("#101719")
const PANEL := Color("#132021")
const CARD := Color("#223031")
const LINE := Color("#394B4C")
const FIELD_LINE := Color("#768A7D")
const ERROR := Color("#F0A69C")
const SUCCESS := Color("#A9DDB4")
const WARNING := Color("#F1CE81")
const SPACE_4 := 4
const SPACE_8 := 8
const SPACE_12 := 12
const SPACE_16 := 16
const SPACE_24 := 24
const CONTROL_HEIGHT := 40
const COMPACT_HEIGHT := 32
const CORNER := 8
const INK := Color("#F5F0DF")
const SOFT := Color("#C8D1BD")
const MUTED := Color("#A6B5A5")
const GOLD := Color("#E9BE60")
const LIME := Color("#D7EAB3")
const DARK_INK := Color("#141B16")
const SELECT := Color("#33472E")
const SELECT_LINE := Color("#8CA56B")
const CONTROL := Color("#273537")
const HOVER := Color("#34494A")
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
	"brand": '<path d="M1.5 19.5 10 7l4 5.5 4-6 6 13H1.5Z"/><path d="m7 13 3 3 3-3M15 11l3 4 2-2"/>',
	"stats": '<path d="M3 20h18M5 20V11h3v9m3 0V6h3v14m3 0V3h3v17" fill="currentColor" stroke="none"/>',
	"grain": '<path d="M11 22V3m0 5C5 8 4 5 4 3c5 0 7 2 7 5Zm0 5c-6 0-7-3-7-5 5 0 7 2 7 5Zm0 5c-6 0-7-3-7-5 5 0 7 2 7 5Zm0-10c6 0 8-3 8-5-5 0-8 2-8 5Zm0 5c6 0 8-3 8-5-5 0-8 2-8 5Zm0 5c6 0 8-3 8-5-5 0-8 2-8 5Z"/>',
	"book": '<path d="M12 5v15M3 4c4-1 7 0 9 2 2-2 5-3 9-2v15c-4-1-7 0-9 2-2-2-5-3-9-2V4Z"/>',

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
static var _component_icons: Dictionary = {}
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
var _rail_layout := false
var _rows: Dictionary = {}
var _copies: Dictionary = {}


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
		var row := BoxContainer.new()
		_rows[key]=row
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
		rail.add_theme_stylebox_override("panel", _box(GOLD, CLEAR, 2, 0, 0, 0))
		rail_holder.add_child(rail)
		_rails[key] = rail

		var icon := TextureRect.new()
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		_icons[key] = icon

		var copy := VBoxContainer.new()
		_copies[key]=copy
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


func set_rail_layout(value: bool) -> void:
	if value==_rail_layout: return
	_rail_layout=value
	_ensure_navigation()
	_apply_layout()
	_apply_active()


func restyle(chinese: bool, large: bool, compact: bool, font_scale := 1.0) -> void:
	_chinese = chinese
	_large = large
	_compact = compact
	_font_scale = font_scale
	_ensure_navigation()
	_apply_layout()


func _apply_layout() -> void:
	add_theme_constant_override("separation", 10 if _rail_layout else (3 if _compact else 5))
	# Responsive layout may hide hints or change their spacing, never enlarge
	# their typography merely because the user dragged the window wider.
	var title_size := 20 if _large else 17
	var hint_size := 15 if _large else 13
	var row_height := (54 if _large else 56) if _rail_layout else ((42 if _large else 36) if _detached_layout else (52 if _large else 46))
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
		hint.visible = not _detached_layout and not _rail_layout
		title.add_theme_font_override("font",_font(true))
		title.add_theme_font_size_override("font_size", font_pixels(title_size, _font_scale))
		hint.add_theme_font_size_override("font_size", font_pixels(hint_size, _font_scale))
		var icon: TextureRect = _icons[key]
		icon.custom_minimum_size.x = 29 if _rail_layout else (18 if _detached_layout else (22 if _compact else 27))
		icon.custom_minimum_size.y = 29 if _rail_layout else 0
		icon.size_flags_horizontal=Control.SIZE_SHRINK_CENTER if _rail_layout else Control.SIZE_FILL
		var row: BoxContainer=_rows[key]
		row.vertical=_rail_layout
		row.alignment=BoxContainer.ALIGNMENT_CENTER if _rail_layout else BoxContainer.ALIGNMENT_BEGIN
		row.add_theme_constant_override("separation",3 if _rail_layout else 10)
		title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER if _rail_layout else HORIZONTAL_ALIGNMENT_LEFT
		_rails[key].get_parent().visible=not _rail_layout
		_copies[key].size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var rail: Panel = _rails[key]
		rail.custom_minimum_size.y = 24 if _detached_layout else (26 if _compact else 34)
		var margins: MarginContainer = _row_margins[key]
		margins.add_theme_constant_override("margin_left", 4)
		margins.add_theme_constant_override("margin_right",4 if _rail_layout else (5 if _detached_layout else (11 if _compact else 15)))
		_arrows[key].visible = not _detached_layout and not _rail_layout
		margins.add_theme_constant_override("margin_top", 0)
		margins.add_theme_constant_override("margin_bottom", 0)


func _apply_active() -> void:
	for key in SECTION_KEYS:
		var selected: bool = key == _active
		var button: Button = category_buttons[key]
		button.set_pressed_no_signal(selected)
		button.add_theme_stylebox_override("normal", _box(CLEAR, CLEAR, 9, 0, 0, 0))
		button.add_theme_stylebox_override("hover", _box(CONTROL, LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("pressed", _box(GOLD if _rail_layout else SELECT, GOLD if _rail_layout else SELECT_LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("hover_pressed", _box(Color("#FFE5A9") if _rail_layout else HOVER, GOLD if _rail_layout else SELECT_LINE, 9, 1, 0, 0))
		button.add_theme_stylebox_override("focus", _box(CLEAR, DARK_INK if _rail_layout and selected else GOLD, 9, 2, 0, 0))
		var icon: TextureRect = _icons[key]
		icon.texture = _icon(key,DARK_INK if _rail_layout and selected else (GOLD if selected else INK))
		_titles[key].add_theme_color_override("font_color",DARK_INK if _rail_layout and selected else INK)
		var arrow: TextureRect = _arrows[key]
		arrow.texture = _icon("next", LIME if selected else MUTED)
		var rail: Panel = _rails[key]
		# A constant-width holder prevents text from shifting when focus changes.
		rail.visible = selected and not _rail_layout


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
			return _box(CARD, LINE, 14, 1, 16, 13)
		"map":
			return _box(BACK, LINE, 14, 1, 1, 1)
		"toolbar":
			return _box(BACK, LINE, 10, 1, 10, 7)
		"status":
			return _box(CARD, LINE, 8, 1, 10, 6)
		_:
			return _box(PANEL, LINE, 14, 1, 12, 10)


static func dock_tab_style(button: Button, selected: bool) -> void:
	var normal:=_box(CARD if selected else PANEL,CLEAR,6,0,10,6)
	if selected:
		normal.border_color=GOLD
		normal.set_border_width(SIDE_BOTTOM,3)
	var hover:=normal.duplicate() as StyleBoxFlat
	hover.bg_color=CONTROL
	for state in ["normal","pressed","disabled"]: button.add_theme_stylebox_override(state,normal)
	for state in ["hover","hover_pressed"]: button.add_theme_stylebox_override(state,hover)
	button.add_theme_stylebox_override("focus",_box(CLEAR,GOLD,6,2,0,0))
	for state in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_hover_pressed_color"]:
		button.add_theme_color_override(state,GOLD if selected else INK)

static func button_role(id: String) -> String:
	if id in ["RunPause","StartAIWorld","WizardNext","WizardFinish","AIProfileSave","AIProfileRemember","AIAssign","SettingsConfirmAction","Save","ApplySelection","Spawn","FoundTribe","SendTribeOrder","ChronicleBatchApply","StartValley","StartCivilization","BeginnerTutorial","TutorialStart"]:
		return "primary"
	if id in ["AIProfileForget","AIKeyRemove","Generate","Load","Previous","AutoLoad","AutoPrevious","DeclareWar","Betray"]:
		return "danger"
	if id in ["Step","Rotate","ZoomIn","ZoomOut","PanLeft","PanRight","PanUp","PanDown","CloseSelectionCard","CloseChronicle","ValleyJournalClose","AITranscriptClose","ControlWindowDock","HudCollapse","WizardBack","WizardCancel","SettingsCancelAction","Undo","Redo"]:
		return "subtle"
	return "plain"


static func _button_styles(role: String) -> Dictionary:
	var fill := BACK
	var border := FIELD_LINE
	var hover := CONTROL
	var down := HOVER
	var text := INK
	match role:
		"primary":
			fill = GOLD
			border = GOLD
			hover = Color("#FFE5A9")
			down = Color("#C5A15C")
			text = DARK_INK
		"selected":
			fill = SELECT
			border = GOLD
			hover = HOVER
			down = Color("#293B2B")
		"danger":
			fill = BACK
			border = ERROR
			text = ERROR
			hover = Color("#402C29")
			down = Color("#52352F")
		"subtle":
			fill = Color("#1B2620")
			border = LINE
			hover = CONTROL
			down = SELECT
	var result := {
		"normal": _box(fill, border, CORNER, 1, 11, 5),
		"hover": _box(hover, border, CORNER, 1, 11, 5),
		"pressed": _box(down, border, CORNER, 1, 11, 5),
		"hover_pressed": _box(down, border, CORNER, 1, 11, 5),
		"focus": _box(CLEAR, DARK_INK if role=="primary" else GOLD, CORNER, 2, 0, 0),
		"disabled": _box(DISABLED, LINE, CORNER, 1, 11, 5),
		"color": text,
	}
	if role=="selected":
		result["disabled"]=_box(SELECT,GOLD,CORNER,1,11,5)
		# Shape as well as colour identifies the selected tab, without altering
		# its content margins or changing the container size.
		for state in ["normal","hover","pressed","hover_pressed","disabled"]:
			result[state].set_border_width(SIDE_BOTTOM,3)
	return result


static func style_button(button: Button, role: String = "plain") -> void:
	var styles := _button_styles(role)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, styles[state])
	for state in ["font_color", "font_hover_color", "font_hover_pressed_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(state, styles["color"])
	button.add_theme_color_override("font_disabled_color", INK if role=="selected" else DISABLED_TEXT)


static func style_field_error(field: LineEdit, invalid: bool) -> void:
	# No new validation policy: callers supply the result of their existing
	# checks. Both boxes have the same metrics as normal/focus.
	if invalid:
		if field.has_meta("design_field_error"): return
		field.add_theme_stylebox_override("normal", _box(BACK,ERROR,CORNER,1,8,5))
		field.add_theme_stylebox_override("focus", _box(CLEAR,ERROR,CORNER,2,0,0))
		field.set_meta("design_field_error",true)
	elif field.has_meta("design_field_error"):
		field.remove_theme_stylebox_override("normal")
		field.remove_theme_stylebox_override("focus")
		field.remove_meta("design_field_error")


static func feedback_color(label: Label, tone := "neutral") -> void:
	var tint:=MUTED
	match tone:
		"error": tint=ERROR
		"success": tint=SUCCESS
		"warning": tint=WARNING
	if not label.has_theme_color_override("font_color") or label.get_theme_color("font_color")!=tint:
		label.add_theme_color_override("font_color",tint)


static func _component_icon(key: String, width: int, height: int, content: String) -> Texture2D:
	if _component_icons.has(key): return _component_icons[key]
	var svg:="<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d' viewBox='0 0 %d %d'>%s</svg>" % [width,height,width,height,content]
	var pic:=Image.new()
	if pic.load_svg_from_string(svg)!=OK: return null
	var texture:=ImageTexture.create_from_image(pic)
	_component_icons[key]=texture
	return texture


static func _toggle_icon(on: bool, disabled: bool, mirrored: bool) -> Texture2D:
	var fill:="#F1CE81" if on else "#26362D"
	var stroke:="#F1CE81" if on else "#99AA9E"
	if disabled:
		fill="#35443C"
		stroke="#829489"
	var cx:=31 if on!=mirrored else 11
	var knob:="#F5F0DF" if not disabled else "#A1ADA2"
	return _component_icon("switch:%s:%s:%s" % [on,disabled,mirrored],42,24,
		"<rect x='1' y='2' width='40' height='20' rx='10' fill='%s' stroke='%s' stroke-width='1.5'/><circle cx='%d' cy='12' r='7.5' fill='%s' stroke='#202D19' stroke-width='1'/>" % [fill,stroke,cx,knob])


static func _check_icon(on: bool, disabled: bool, radio: bool) -> Texture2D:
	var fill:="#F1CE81" if on and not radio else "#131C17"
	var stroke:="#F1CE81" if on else "#99AA9E"
	var mark:="#202D19" if not disabled else "#A1ADA2"
	if disabled:
		fill="#35443C"
		stroke="#829489"
	var shape:="<circle cx='10' cy='10' r='8.5' fill='%s' stroke='%s' stroke-width='1.5'/>" % [fill,stroke] if radio else "<rect x='1.5' y='1.5' width='17' height='17' rx='4' fill='%s' stroke='%s' stroke-width='1.5'/>" % [fill,stroke]
	if on:
		shape += "<circle cx='10' cy='10' r='4' fill='%s'/>" % (stroke if not disabled else mark) if radio else "<path d='M5 10l3.5 3.5L15 6.5' fill='none' stroke='%s' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/>" % mark
	return _component_icon("check:%s:%s:%s" % [on,disabled,radio],20,20,shape)


static func _chevron(direction: String) -> Texture2D:
	var d: String={"down":"M4 6l5 5 5-5","up":"M4 11l5-5 5 5","right":"M6 4l5 5-5 5","left":"M11 4l-5 5 5 5"}[direction]
	return _component_icon("chevron:"+direction,18,18,"<path d='%s' fill='none' stroke='#F5F0DF' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/>" % d)


static func _apply_component_icons(look: Theme) -> void:
	for state: String in ["checked","unchecked","checked_disabled","unchecked_disabled"]:
		var on:=state.begins_with("checked")
		var disabled:=state.ends_with("disabled")
		look.set_icon(state,"CheckButton",_toggle_icon(on,disabled,false))
		look.set_icon(state+"_mirrored","CheckButton",_toggle_icon(on,disabled,true))
		for kind in ["CheckBox","PopupMenu"]:
			look.set_icon(state,kind,_check_icon(on,disabled,false))
			look.set_icon("radio_"+state,kind,_check_icon(on,disabled,true))
	look.set_icon("arrow","OptionButton",_chevron("down"))
	look.set_icon("submenu","PopupMenu",_chevron("right"))
	look.set_icon("submenu_mirrored","PopupMenu",_chevron("left"))
	for direction in ["up","down"]:
		for suffix in ["","_hover","_pressed","_disabled"]:
			look.set_icon(direction+suffix,"SpinBox",_chevron(direction))
		for key in ["","_hover","_pressed","_disabled"]:
			var tint:=DISABLED_TEXT if key=="_disabled" else INK
			look.set_color(direction+key+"_icon_modulate", "SpinBox", tint)
		for suffix in ["","_hovered","_pressed","_disabled"]:
			var fill:=BACK if suffix=="" else (DISABLED if suffix=="_disabled" else (CONTROL if suffix=="_hovered" else SELECT))
			look.set_stylebox(direction+"_background"+suffix,"SpinBox",_box(fill,FIELD_LINE,4,1,2,1))
	look.set_constant("buttons_width","SpinBox",24)
	look.set_constant("buttons_vertical_separation","SpinBox",2)
	look.set_constant("field_and_buttons_separation","SpinBox",2)
	for kind in ["HSlider","VSlider"]:
		look.set_icon("grabber",kind,_component_icon("slider",20,20,"<circle cx='10' cy='10' r='8.5' fill='#F1CE81' stroke='#202D19' stroke-width='1.5'/>"))
		look.set_icon("grabber_highlight",kind,_component_icon("slider_hover",20,20,"<circle cx='10' cy='10' r='8.5' fill='#FFE5A9' stroke='#F5F0DF' stroke-width='1.5'/>"))
		look.set_icon("grabber_disabled",kind,_component_icon("slider_disabled",20,20,"<circle cx='10' cy='10' r='8.5' fill='#829489' stroke='#35443C' stroke-width='1.5'/>"))
		look.set_stylebox("slider",kind,_box(CONTROL,FIELD_LINE,4,1,3,3))
		look.set_stylebox("grabber_area",kind,_box(GOLD,GOLD,4,1,3,3))
		look.set_stylebox("grabber_area_highlight",kind,_box(Color("#FFE5A9"),GOLD,4,1,3,3))
	look.set_stylebox("background","ProgressBar",_box(CONTROL,FIELD_LINE,6,1,4,4))
	look.set_stylebox("fill","ProgressBar",_box(GOLD,GOLD,6,1,4,4))
	look.set_color("font_color","ProgressBar",INK)
	look.set_color("font_outline_color","ProgressBar",BACK)
	look.set_constant("outline_size","ProgressBar",3)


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
	look.set_color("font_color", "HudAccent", GOLD)
	look.set_color("font_color", "Label", INK)
	look.set_color("default_color", "RichTextLabel", INK)
	look.set_color("font_outline_color", "Label", CLEAR)
	look.set_constant("outline_size", "Label", 0)
	look.set_constant("separation", "VBoxContainer", SPACE_8)
	look.set_constant("separation", "HBoxContainer", SPACE_8)
	look.set_stylebox("panel", "PanelContainer", panel_style())
	look.set_stylebox("panel", "Panel", panel_style())
	var styles := _button_styles("plain")
	for type in ["Button", "OptionButton", "MenuButton", "CheckButton", "CheckBox"]:
		for state in ["font_color", "font_hover_color", "font_hover_pressed_color", "font_pressed_color", "font_focus_color"]:
			look.set_color(state, type, INK)
		look.set_color("font_disabled_color", type, DISABLED_TEXT)
		if type == "CheckButton" or type == "CheckBox":
			look.set_stylebox("focus", type, styles["focus"])
			for state in ["normal","hover","pressed","hover_pressed","disabled"]:
				var fill:=HOVER if state=="hover" else (SELECT if state in ["pressed","hover_pressed"] else CLEAR)
				look.set_stylebox(state,type,_box(fill,CLEAR,CORNER,0,4,4))
			look.set_constant("h_separation",type,SPACE_8)
			continue
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			look.set_stylebox(state, type, styles[state])
	for type in ["LineEdit", "TextEdit"]:
		look.set_stylebox("normal", type, _box(BACK, FIELD_LINE, CORNER, 1, 8, 5))
		look.set_stylebox("focus", type, _box(CLEAR, GOLD, CORNER, 2, 0, 0))
		look.set_stylebox("read_only", type, _box(DISABLED, FIELD_LINE, CORNER, 1, 8, 5))
		look.set_color("font_color", type, INK)
		look.set_color("font_placeholder_color", type, MUTED)
		look.set_color("caret_color", type, GOLD)
		look.set_color("font_selected_color",type,INK)
		look.set_color("selection_color", type, Color("#526647"))
	look.set_stylebox("panel", "PopupMenu", _box(CARD, SELECT_LINE, 9, 1, 6, 6))
	look.set_stylebox("hover", "PopupMenu", _box(SELECT, CLEAR, 6, 0, 3, 2))
	look.set_color("font_color", "PopupMenu", INK)
	look.set_color("font_hover_color", "PopupMenu", INK)
	look.set_color("font_disabled_color", "PopupMenu", DISABLED_TEXT)
	look.set_color("font_separator_color", "PopupMenu", GOLD)
	# Keep menu row targets comparable when the glyphs are compact.
	look.set_constant("v_separation", "PopupMenu", maxi(SPACE_4, SPACE_8 + (18 if large else 15) - look.default_font_size))
	look.set_stylebox("panel", "TooltipPanel", _box(CARD, SELECT_LINE, 7, 1, 9, 6))
	look.set_color("font_color", "TooltipLabel", INK)
	look.set_stylebox("panel", "ItemList", _box(BACK, LINE, 7, 1, 5, 5))
	look.set_stylebox("selected", "ItemList", _box(SELECT, GOLD, 5, 1, 4, 3))
	look.set_stylebox("focus","ItemList",_box(CLEAR,GOLD,7,2,0,0))
	look.set_stylebox("hovered","ItemList",_box(CONTROL,CLEAR,5,0,4,3))
	look.set_stylebox("selected_focus", "ItemList", _box(SELECT, GOLD, 5, 1, 4, 3))
	look.set_color("font_color", "ItemList", INK)
	look.set_color("font_selected_color", "ItemList", INK)
	look.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	look.set_stylebox("panel","AcceptDialog",panel_style())
	look.set_constant("buttons_separation","AcceptDialog",SPACE_12)
	_apply_component_icons(look)
	var separator := StyleBoxLine.new()
	separator.color = LINE
	separator.thickness = 1
	look.set_stylebox("separator", "HSeparator", separator)
	for type in ["VScrollBar", "HScrollBar"]:
		look.set_stylebox("scroll", type, _box(BACK, CLEAR, 4, 0, 5, 5))
		look.set_stylebox("grabber", type, _box(LINE.lightened(0.13), CLEAR, 4, 0, 5, 5))
		look.set_stylebox("grabber_highlight", type, _box(SOFT, CLEAR, 4, 0, 5, 5))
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
