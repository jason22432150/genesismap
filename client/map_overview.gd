extends Control
## A north-up, single-texture view of the native terrain, with no per-tile nodes.
signal focused(tile: Vector2i)
signal detail_requested(tile: Vector2i)
signal zoom_requested(tile: Vector2i)
signal context_requested(tile: Vector2i, viewport_position: Vector2)

const INVALID := Vector2i(-1, -1)
const SIDE_PAD := 18.0
const TOP_PAD := 27.0
const BOTTOM_PAD := 27.0
const CONTEXT_THRESHOLD := 5.0
var chinese := true:
	set(value):
		if chinese != value:
			chinese = value
			queue_redraw()

var inspector_inset := 0.0:
	set(value):
		if not is_equal_approx(inspector_inset, value):
			inspector_inset = value
			hovered = INVALID
			queue_redraw()
var world_size := Vector2i.ZERO
var raster_size := Vector2i.ZERO
var picked := INVALID
var hovered := INVALID
var texture: ImageTexture
var _weather_tint := Color.WHITE
var cached_image: Image
var texture_updates := 0
var _source: Object
var _revision := -1
var _camps: Array[Vector2i] = []
var _wildlife: Array[Dictionary] = []
var _roads: Dictionary = {}
var _buildings: Array[Dictionary] = []
var selected_footprint := Rect2i()
var preview_footprint := Rect2i()
var preview_allowed := false
var _occupied := false
var _right_start := Vector2.ZERO
var _right_down := false
var _right_moved := false
var _right_serial := 0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_exited.connect(_clear_hover)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_right_down = false)

func redraw(world: Object, selection: Vector2i, tribes: Array, people: Array, wildlife: Dictionary = {}, roads: Array = []) -> void:
	if world == null:
		return
	var dimensions: Vector2i = world.map_size()
	var sample: Vector2i = world.overview_size()
	var revision: int = world.overview_revision()
	var changed := false
	if _source != world or _revision != revision or world_size != dimensions or raster_size != sample or texture == null:
		var bytes: PackedByteArray = world.overview_pixels()
		_source = world
		_revision = revision
		world_size = dimensions
		raster_size = sample
		hovered = INVALID
		if sample.x > 0 and sample.y > 0 and bytes.size() == sample.x * sample.y * 4:
			var image := Image.create_from_data(sample.x, sample.y, false, Image.FORMAT_RGBA8, bytes)
			if texture != null and texture.get_size() == Vector2(sample):
				texture.update(image)
			else:
				texture = ImageTexture.create_from_image(image)
			cached_image = image
			texture_updates += 1
		else:
			texture = null
			cached_image = null
		changed = true
	var next: Array[Vector2i] = []
	for tribe: Dictionary in tribes:
		var camp := Vector2i(int(tribe.x), int(tribe.y))
		if _valid(camp):
			next.append(camp)
	if next != _camps:
		_camps = next
		changed = true
	var animal_markers: Array[Dictionary] = []
	for animal in wildlife.get("animals",[]):
		if animal_markers.size()>=512: break
		if not animal is Dictionary or int(animal.get("health",0))<=0: continue
		var tile:=Vector2i(int(animal.get("x",-1)),int(animal.get("y",-1)))
		if _valid(tile):
			animal_markers.append({"tile":tile,"water":str(animal.get("species",""))=="fish"})
	if animal_markers!=_wildlife:
		_wildlife=animal_markers
		changed=true
	var road_markers: Dictionary = {}
	for road: Variant in roads:
		if road_markers.size() >= 2048: break
		if not road is Dictionary or not road.get("position") is Array or road.position.size() != 2: continue
		var tile := Vector2i(int(road.position[0]), int(road.position[1]))
		if _valid(tile): road_markers[tile] = true
	if road_markers != _roads:
		_roads = road_markers
		changed = true
	var occupied := false
	if _valid(selection):
		for person: Dictionary in people:
			if Vector2i(int(person.x), int(person.y)) == selection:
				occupied = true
				break
	if picked != selection or _occupied != occupied:
		picked = selection
		_occupied = occupied
		changed = true
	if changed:
		queue_redraw()

func set_footprints(rows: Array[Dictionary], selected_rect: Rect2i, preview_rect: Rect2i, allowed: bool) -> void:
	if rows == _buildings and selected_rect == selected_footprint and preview_rect == preview_footprint and allowed == preview_allowed:
		return
	_buildings = rows
	selected_footprint = selected_rect
	preview_footprint = preview_rect
	preview_allowed = allowed
	queue_redraw()

func _screen_rect(rect: Rect2i) -> Rect2:
	var clipped := rect.intersection(Rect2i(Vector2i.ZERO, world_size))
	if not clipped.has_area():
		return Rect2()
	var fitted := fit_rect()
	var scale := fitted.size / Vector2(world_size)
	return Rect2(fitted.position + Vector2(clipped.position) * scale, Vector2(clipped.size) * scale)

func _highlight(rect: Rect2i, color: Color) -> void:
	var screen := _screen_rect(rect)
	if not screen.has_area():
		return
	# A distant large-world view still shows a clear target without resizing tiles.
	var extent := screen.size.max(Vector2(8, 8))
	screen = Rect2(screen.get_center() - extent * 0.5, extent)
	draw_rect(screen.intersection(fit_rect()), Color(color, 0.25))
	draw_rect(screen.intersection(fit_rect()), Color("#15241e"), false, 3.5)
	draw_rect(screen.intersection(fit_rect()), color, false, 1.9)

func _valid(p: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, world_size).has_point(p)

func fit_rect() -> Rect2:
	if world_size.x <= 0 or world_size.y <= 0:
		return Rect2()
	var space := size - Vector2(SIDE_PAD * 2, TOP_PAD + BOTTOM_PAD)
	var available_width := space.x - inspector_inset
	if available_width <= 0 or space.y <= 0:
		return Rect2()
	var dimensions := Vector2(world_size)
	var stretch := minf(available_width / dimensions.x, space.y / dimensions.y)
	var fitted := dimensions * stretch
	# Keep its normal map center when the textured square already fits. Only
	# shift left as far as needed to clear this overlay, not a whole card width.
	var x := minf((space.x - fitted.x) / 2.0, available_width - fitted.x)
	return Rect2(Vector2(SIDE_PAD + x, TOP_PAD + (space.y - fitted.y) / 2.0), fitted)

func screen_to_tile(pos: Vector2) -> Vector2i:
	if texture == null:
		return INVALID
	var fitted := fit_rect()
	if not fitted.has_point(pos):
		return INVALID
	var normalized := (pos - fitted.position) / fitted.size
	var tile := Vector2i((normalized * Vector2(world_size)).floor())
	return tile.clamp(Vector2i.ZERO, world_size - Vector2i.ONE)

func tile_center(tile: Vector2i) -> Vector2:
	var fitted := fit_rect()
	if not _valid(tile) or not fitted.has_area():
		return Vector2(-1, -1)
	return fitted.position + (Vector2(tile) + Vector2(0.5, 0.5)) / Vector2(world_size) * fitted.size

func pixel_at(tile: Vector2i) -> Color:
	if cached_image == null or not _valid(tile):
		return Color.TRANSPARENT
	var sampled := Vector2i(((Vector2(tile) + Vector2(0.5, 0.5)) * Vector2(raster_size) / Vector2(world_size)).floor())
	sampled = sampled.clamp(Vector2i.ZERO, raster_size - Vector2i.ONE)
	return cached_image.get_pixelv(sampled)

func set_weather_tint(tint: Color) -> void:
	if not _weather_tint.is_equal_approx(tint):
		_weather_tint = tint
		queue_redraw()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#142a26"))
	var fitted := fit_rect()
	if texture == null or not fitted.has_area():
		return
	draw_texture_rect(texture, fitted, false, _weather_tint)
	draw_rect(fitted.grow(1), Color("#98b69f"), false, 1.0)
	for tile: Vector2i in _roads:
		var at := tile_center(tile)
		draw_circle(at, 1.4, Color("#a28563"))
		for dir: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
			if _roads.has(tile + dir):
				draw_line(at, tile_center(tile + dir), Color("#a28563"), 2.0, true)
	for animal in _wildlife:
		var at:=tile_center(animal.tile)
		draw_circle(at,2.6,Color("#17362e"))
		draw_circle(at,1.7,Color("#8fd9ef") if animal.water else Color("#eac283"))
	for camp in _camps:
		var center := tile_center(camp)
		var diamond := PackedVector2Array([center + Vector2(0, -5), center + Vector2(5, 0),
			center + Vector2(0, 5), center + Vector2(-5, 0)])
		draw_colored_polygon(diamond, Color("#ffeaaa"))
		diamond.append(diamond[0])
		draw_polyline(diamond, Color("#172d28"), 1.6, true)
	for item: Dictionary in _buildings:
		var box := _screen_rect(item.rect)
		if box.has_area():
			var extent := box.size.max(Vector2(3, 3))
			draw_rect(Rect2(box.get_center() - extent * 0.5, extent), Color("#bdd4c1"))
	if selected_footprint.has_area():
		_highlight(selected_footprint, Color("#fff0a6"))
	elif _valid(picked):
		var center := tile_center(picked)
		var radius := 8.5 if _occupied else 6.0
		draw_arc(center, radius + 1.0, 0.0, TAU, 20, Color("#10211d"), 3.5, true)
		draw_arc(center, radius, 0.0, TAU, 20, Color("#ecfff0"), 2.0, true)
	if preview_footprint.has_area():
		_highlight(preview_footprint, Color("#9ef2c6") if preview_allowed else Color("#ff9590"))
	var font := ThemeDB.fallback_font
	var ink := Color("#bde0cd")
	draw_string(font, Vector2(SIDE_PAD, 18), "↑ 北" if chinese else "↑ N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)
	var point := hovered if _valid(hovered) else picked
	if _valid(point):
		var readout := "%d, %d  ·  %d × %d" % [point.x, point.y, world_size.x, world_size.y]
		draw_string(font, Vector2(SIDE_PAD, size.y - 8), readout, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)
	else:
		var readout := "全圖 %d × %d · 點選地塊，雙擊或向上滾動查看細節" % [world_size.x, world_size.y] if chinese else "Map %d × %d · Click to select; double-click or scroll up for detail" % [world_size.x, world_size.y]
		draw_string(font, Vector2(SIDE_PAD, size.y - 8), readout, HORIZONTAL_ALIGNMENT_LEFT, maxf(0, size.x - 2 * SIDE_PAD), 13, ink)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_right_down = false

func _input(event: InputEvent) -> void:
	if _right_down and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
		# If another Control receives the release first, don't keep a stale gesture.
		_cancel_right_release.call_deferred(_right_serial)

func _cancel_right_release(serial: int) -> void:
	if serial == _right_serial:
		_right_down = false

func _clear_hover() -> void:
	if hovered != INVALID:
		hovered = INVALID
		queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if _right_down and event.position.distance_to(_right_start) >= CONTEXT_THRESHOLD:
			_right_moved = true
		var current := screen_to_tile(event.position)
		if current != hovered:
			hovered = current
			queue_redraw()
		return
	if not (event is InputEventMouseButton):
		return
	var tile := screen_to_tile(event.position)
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if tile == INVALID:
				return
			_right_down = true
			_right_moved = false
			_right_start = event.position
			_right_serial += 1
		else:
			var click: bool = _right_down and not _right_moved and event.position.distance_to(_right_start) < CONTEXT_THRESHOLD
			_right_down = false
			if click and tile != INVALID:
				context_requested.emit(tile, get_global_transform_with_canvas() * event.position)
		accept_event()
		return
	if not event.pressed or tile == INVALID:
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_UP:
		zoom_requested.emit(tile)
		accept_event()
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			detail_requested.emit(tile)
		else:
			focused.emit(tile)
		accept_event()
