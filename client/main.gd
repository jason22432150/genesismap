extends Control
## Read-only projection of a region of the Rust world. Painting is a queued command.
const EDGE := 16
const TERRAINS := ["Grassland", "Forest", "Mountain", "River", "Desert", "Snow", "Mana"]
const TERRAIN_ZH := ["草地", "森林", "山脈", "河流", "沙漠", "雪地", "魔力區域"]
const TINTS := [Color("#86aa70"), Color("#48765d"), Color("#969d97"),
	Color("#5f9ea9"), Color("#c6aa75"), Color("#d7e4db"), Color("#968caf")]
## Exaggerated diagram styling, not simulation elevation.
const RELIEF := [0.4, 0.78, 1.35, 0.16, 0.38, 0.68, 0.58]
const SPECIES := ["Human", "Elf", "Dwarf", "Orc"]
const SPECIES_ZH := ["人類", "精靈", "矮人", "獸人"]
const MINT := Color("#a6d5b3")
const MUTED := Color("#a9b9b2")

var world: Object
var chinese := true
var cam: Camera3D
var view: SubViewport
var viewport_box: SubViewportContainer
var terrain_mesh: MultiMeshInstance3D
var resident_mesh: MultiMeshInstance3D
var sidebar: VBoxContainer
var body: HBoxContainer
var state_label: Label
var status_label: Label
var region_label: Label
var pick_label: Label
var seed_input: SpinBox
var paint_select: OptionButton
var species_select: OptionButton
var turn := 0
var region := Vector2i.ZERO
var selected := Vector2i(-1, -1)
var current_seed := 42
var zoom := 26.0
var ui_snapshot: Dictionary
var message := ""
var tile_codes := PackedInt32Array()

func _ready() -> void:
	if not ClassDB.class_exists("GenesisWorld"):
		var error := "GenesisMap: Rust extension not loaded. Build and copy genesis-bridge (see README)."
		push_error(error)
		add_child(_label(error, 18, Color.SALMON))
		if DisplayServer.get_name() == "headless":
			get_tree().quit(2)
		return
	world = ClassDB.instantiate("GenesisWorld")
	world.begin_world(current_seed)
	_make_layout()
	_refresh()
	if "--genesis-smoke" in OS.get_cmdline_user_args():
		call_deferred("_smoke")

func _tr(zh: String, en: String) -> String:
	return zh if chinese else en

func _label(value: String, size_px := 16, tint := Color.WHITE) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", tint)
	return label

func _button(value: String, callback: Callable) -> Button:
	var b := Button.new()
	b.text = value
	b.custom_minimum_size.y = 32
	b.pressed.connect(callback)
	return b

func _row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row

func _section(value: String) -> void:
	sidebar.add_child(HSeparator.new())
	sidebar.add_child(_label(value, 12, MINT))

func _make_layout() -> void:
	body = HBoxContainer.new()
	add_child(body)
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body.add_theme_constant_override("separation", 0)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 302
	body.add_child(panel)
	var box_style := StyleBoxFlat.new()
	box_style.bg_color = Color("#182824")
	for side in [SIDE_LEFT, SIDE_RIGHT]:
		box_style.set_content_margin(side, 17)
	for side in [SIDE_TOP, SIDE_BOTTOM]:
		box_style.set_content_margin(side, 14)
	panel.add_theme_stylebox_override("panel", box_style)
	var scroll := ScrollContainer.new()
	panel.add_child(scroll)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sidebar = VBoxContainer.new()
	sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sidebar.add_theme_constant_override("separation", 4)
	scroll.add_child(sidebar)
	_build_sidebar()
	var stage := VBoxContainer.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(stage)
	var header := MarginContainer.new()
	header.add_theme_constant_override("margin_left", 14)
	stage.add_child(header)
	region_label = _label("", 14, MINT)
	region_label.custom_minimum_size.y = 40
	header.add_child(region_label)
	viewport_box = SubViewportContainer.new()
	viewport_box.stretch = true
	viewport_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_child(viewport_box)
	view = SubViewport.new()
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport_box.add_child(view)
	viewport_box.gui_input.connect(_map_input)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.add_child(cam)
	_camera_pose()
	var sunlight := DirectionalLight3D.new()
	sunlight.rotation_degrees = Vector3(-65, -38, 0)
	sunlight.light_energy = 1.05
	view.add_child(sunlight)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#23352e")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#e2eee5")
	env.ambient_light_energy = 0.75
	var sky := WorldEnvironment.new()
	sky.environment = env
	view.add_child(sky)
	var tile := BoxMesh.new()
	tile.size = Vector3(0.96, 1, 0.96)
	var surface := StandardMaterial3D.new()
	surface.vertex_color_use_as_albedo = true
	surface.vertex_color_is_srgb = true
	tile.material = surface
	terrain_mesh = MultiMeshInstance3D.new()
	terrain_mesh.multimesh = MultiMesh.new()
	terrain_mesh.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	terrain_mesh.multimesh.use_colors = true
	terrain_mesh.multimesh.mesh = tile
	terrain_mesh.multimesh.instance_count = EDGE * EDGE
	view.add_child(terrain_mesh)
	var pawn := SphereMesh.new()
	pawn.radius = 0.21
	pawn.height = 0.44
	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color("#ffe09a")
	pawn.material = gold
	resident_mesh = MultiMeshInstance3D.new()
	resident_mesh.multimesh = MultiMesh.new()
	resident_mesh.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	resident_mesh.multimesh.mesh = pawn
	view.add_child(resident_mesh)

func _build_sidebar() -> void:
	for child in sidebar.get_children():
		sidebar.remove_child(child)
		child.queue_free()
	sidebar.add_child(_label("GENESIS  /  MAP", 27, Color("#f3eddb")))
	var brand_row := _row(sidebar)
	brand_row.add_child(_label(_tr("世界觀測站　P01", "Field station   P01"), 14, MINT))
	brand_row.add_child(_button(_tr("English", "繁體中文"), _toggle_language))
	_section(_tr("01   世界狀態", "01   WORLD STATE"))
	state_label = _label("", 16)
	sidebar.add_child(state_label)
	var seed_row := _row(sidebar)
	seed_row.add_child(_label(_tr("種子", "Seed"), 14))
	seed_input = SpinBox.new()
	seed_input.max_value = 2147483647
	seed_input.value = current_seed
	seed_row.add_child(seed_input)
	seed_row.add_child(_button(_tr("新世界", "New world"), _reset))
	var sim_row := _row(sidebar)
	sim_row.add_child(_button(_tr("前進 1 Tick", "Step 1 tick"), _step))
	species_select = OptionButton.new()
	for species in (SPECIES_ZH if chinese else SPECIES):
		species_select.add_item(species)
	sim_row.add_child(species_select)
	sim_row.add_child(_button(_tr("新增", "Spawn"), _spawn))
	_section(_tr("02   地圖觀測", "02   MAP VIEW"))
	var nav := _row(sidebar)
	for pair in [["←", Vector2i.LEFT], ["↑", Vector2i.UP], ["↓", Vector2i.DOWN], ["→", Vector2i.RIGHT]]:
		nav.add_child(_button(pair[0], _pan.bind(pair[1])))
	var lens := _row(sidebar)
	lens.add_child(_button(_tr("轉向", "Rotate"), _rotate))
	lens.add_child(_button("−", _change_zoom.bind(2.0)))
	lens.add_child(_button("+", _change_zoom.bind(-2.0)))
	_section(_tr("03   地形筆刷", "03   TERRAIN BRUSH"))
	paint_select = OptionButton.new()
	paint_select.add_item(_tr("觀察（不修改）", "Inspect (no edit)"))
	for terrain in (TERRAIN_ZH if chinese else TERRAINS):
		paint_select.add_item(terrain)
	sidebar.add_child(paint_select)
	pick_label = _label("", 14, MUTED)
	sidebar.add_child(pick_label)
	_section(_tr("04   本機存檔", "04   LOCAL ARCHIVE"))
	var slots := _row(sidebar)
	slots.add_child(_button(_tr("儲存", "Save"), _save))
	slots.add_child(_button(_tr("讀取", "Load"), _load_save.bind(false)))
	slots.add_child(_button(_tr("上一份", "Previous"), _load_save.bind(true)))
	status_label = _label(message, 13, MUTED)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(status_label)

func _toggle_language() -> void:
	chinese = not chinese
	message = ""
	_build_sidebar()
	_refresh()

func _camera_pose() -> void:
	var center := Vector3((EDGE - 1) * 0.5, 0, (EDGE - 1) * 0.5)
	var offset := Vector3(15, 17, 15).rotated(Vector3.UP, turn * PI * 0.5)
	cam.position = center + offset
	cam.look_at(center)
	cam.size = zoom

func _rotate() -> void:
	turn = (turn + 1) % 4
	_camera_pose()

func _change_zoom(delta: float) -> void:
	zoom = clampf(zoom + delta, 12, 38)
	_camera_pose()

func _pan(direction: Vector2i) -> void:
	region = (region + EDGE * direction).clamp(Vector2i.ZERO, _region_limit())
	selected = Vector2i(-1, -1)
	_refresh()

func _region_limit() -> Vector2i:
	return Vector2i(maxi(0, int(ui_snapshot.width) - EDGE), maxi(0, int(ui_snapshot.height) - EDGE))

func _reset() -> void:
	current_seed = int(seed_input.value)
	world.begin_world(current_seed)
	selected = Vector2i(-1, -1)
	region = Vector2i.ZERO
	message = _tr("已建立世界；未覆蓋存檔。", "New world; archive unchanged.")
	_refresh()

func _step() -> void:
	world.advance()
	_refresh()

func _spawn() -> void:
	var previous_count: int = ui_snapshot.entities.size()
	if not world.queue_resident(species_select.selected):
		message = _tr("核心未接受指令。", "Command not accepted.")
		_refresh()
		return
	_step()
	if ui_snapshot.entities.size() > previous_count:
		var resident: Dictionary = ui_snapshot.entities.back()
		selected = Vector2i(int(resident.x), int(resident.y))
		region = (selected - Vector2i.ONE * (EDGE >> 1)).clamp(Vector2i.ZERO, _region_limit())
		message = _tr("已移至新居民的位置。", "Centered on new resident.")
	else:
		message = _tr("核心拒絕新增居民。", "Spawn rejected by core.")
	_refresh()

func _refresh() -> void:
	ui_snapshot = JSON.parse_string(world.snapshot_json())
	current_seed = int(ui_snapshot.seed)
	region = region.clamp(Vector2i.ZERO, _region_limit())
	if selected.x >= int(ui_snapshot.width) or selected.y >= int(ui_snapshot.height):
		selected = Vector2i(-1, -1)
	state_label.text = "Tick  %d     /     %s  %d" % [int(ui_snapshot.tick), _tr("居民", "Residents"), ui_snapshot.entities.size()]
	seed_input.value = current_seed
	region_label.text = "%s    /    X %03d–%03d    Y %03d–%03d" % [_tr("地圖切片", "ATLAS SECTION"), region.x, mini(region.x + EDGE, int(ui_snapshot.width)) - 1, region.y, mini(region.y + EDGE, int(ui_snapshot.height)) - 1]
	tile_codes.resize(EDGE * EDGE)
	for z in range(EDGE):
		for x in range(EDGE):
			var i := z * EDGE + x
			var code: int = world.terrain_code(region.x + x, region.y + z)
			tile_codes[i] = code
			if code < 0:
				terrain_mesh.multimesh.set_instance_transform(i, Transform3D(Basis(), Vector3(x, -1000, z)))
				continue
			var h: float = RELIEF[code]
			terrain_mesh.multimesh.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(1, h, 1)), Vector3(x, h * 0.5, z)))
			var tint: Color = TINTS[code]
			if selected == region + Vector2i(x, z):
				tint = tint.lightened(0.45)
			terrain_mesh.multimesh.set_instance_color(i, tint)
	var visible_residents: Array[Vector3] = []
	for resident in ui_snapshot.entities:
		var local := Vector2i(int(resident.x), int(resident.y)) - region
		if Rect2i(0, 0, EDGE, EDGE).has_point(local):
			var top: float = RELIEF[tile_codes[local.y * EDGE + local.x]]
			visible_residents.append(Vector3(local.x, top + 0.21, local.y))
	resident_mesh.multimesh.instance_count = visible_residents.size()
	for i in range(visible_residents.size()):
		resident_mesh.multimesh.set_instance_transform(i, Transform3D(Basis(), visible_residents[i]))
	if selected.x >= 0:
		var t: int = world.terrain_code(selected.x, selected.y)
		pick_label.text = "%d, %d   ·   %s" % [selected.x, selected.y, (TERRAIN_ZH if chinese else TERRAINS)[t]]
	else:
		pick_label.text = _tr("點選地塊查看；選筆刷後點選編輯。", "Pick a tile; choose a brush to paint.")
	status_label.text = message

func _map_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_change_zoom(-1)
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_change_zoom(1)
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	var origin := cam.project_ray_origin(event.position)
	var ray := cam.project_ray_normal(event.position)
	var closest := INF
	var pos := Vector2i(-1, -1)
	for i in range(EDGE * EDGE):
		if tile_codes[i] < 0:
			continue
		var x := i % EDGE
		@warning_ignore("integer_division")
		var z := i / EDGE
		var box := AABB(Vector3(x - 0.48, 0, z - 0.48), Vector3(0.96, RELIEF[tile_codes[i]], 0.96))
		var hit: Variant = box.intersects_ray(origin, ray)
		if hit != null:
			var d := origin.distance_squared_to(hit)
			if d < closest:
				closest = d
				pos = region + Vector2i(x, z)
	if pos.x < 0:
		return
	selected = pos
	if paint_select.selected > 0:
		if world.queue_paint(pos.x, pos.y, paint_select.selected - 1):
			world.advance()
	_refresh()

func _save_path() -> String:
	return ProjectSettings.globalize_path("user://world.sqlite3")

func _save() -> void:
	var error: String = world.write_save(_save_path())
	message = _tr("存檔已寫入。", "Archive saved.") if error.is_empty() else error
	_refresh()

func _load_save(previous: bool) -> void:
	var error: String = world.read_save(_save_path(), previous)
	message = _tr("已載入存檔。", "Archive loaded.") if error.is_empty() else error
	_refresh()

func _smoke() -> void:
	var path := ProjectSettings.globalize_path("user://smoke-%s-%s.sqlite3" % [OS.get_process_id(), Time.get_ticks_usec()])
	var failure := _exercise(path)
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(path + suffix)
	if not failure.is_empty():
		push_error("GENESIS_SMOKE_FAIL: " + failure)
		get_tree().quit(1)
	else:
		print("GENESIS_SMOKE_OK")
		get_tree().quit(0)

func _exercise(path: String) -> String:
	if tile_codes.size() != EDGE * EDGE or terrain_mesh.multimesh.instance_count != EDGE * EDGE:
		return "missing map mesh"
	var before: String = world.snapshot_json()
	_rotate()
	_change_zoom(-2)
	_pan(Vector2i.RIGHT)
	_pan(Vector2i.LEFT)
	if world.snapshot_json() != before:
		return "camera modified world"
	if not world.write_save(path).is_empty():
		return "initial save"
	if world.queue_paint(-1, 0, 0) or world.queue_resident(99):
		return "accepted an invalid command"
	if not world.queue_paint(3, 4, 6) or not world.queue_resident(2):
		return "valid commands rejected"
	_step()
	if int(ui_snapshot.tick) != 1 or ui_snapshot.entities.size() != 1 or world.terrain_code(3, 4) != 6:
		return "step did not reach view"
	var after: String = world.snapshot_json()
	if not world.write_save(path).is_empty():
		return "second save"
	if not world.read_save(path, true).is_empty() or world.snapshot_json() != before:
		return "previous revision"
	world.queue_paint(3, 4, 6)
	world.queue_resident(2)
	_step()
	if world.snapshot_json() != after:
		return "replay diverged"
	world.begin_world(17)
	if not world.read_save(path, false).is_empty() or world.snapshot_json() != after:
		return "current revision"
	_refresh()
	return ""
