extends Control
## Keeps the HUD's logical units independent of the 3D framebuffer. The view
## draws into the number of device pixels actually occupied by its Control.
## A manually sized SubViewport is necessary: a stretching container otherwise
## creates a logical-size target and scales that low-resolution image again.
signal scene_buffer_changed

const PIXEL_BUDGET := 3840.0 * 2160.0
const DIMENSION_LIMIT := 7680.0

var _scene: SubViewport
var _scene_texture_rect: TextureRect
var _bound_window: Window
var _sync_queued := false
var scene_budget_limited := false

func mount_scene(target: SubViewport) -> void:
	_scene = target
	_scene_texture_rect = TextureRect.new()
	_scene_texture_rect.name = "NativeSceneTexture"
	_scene_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scene_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_scene_texture_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_scene_texture_rect.texture = _scene.get_texture()
	add_child(_scene_texture_rect)
	_scene_texture_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	_bound_window = get_window()
	_bound_window.size_changed.connect(_queue_scene_size)
	resized.connect(_queue_scene_size)
	visibility_changed.connect(_queue_scene_size)
	_queue_scene_size()

func _queue_scene_size() -> void:
	if not _sync_queued:
		_sync_queued = true
		_sync_scene_size.call_deferred()

func device_pixels_per_unit() -> Vector2:
	if not is_instance_valid(_bound_window):
		return Vector2.ONE
	var logical := _bound_window.get_visible_rect().size.max(Vector2.ONE)
	return Vector2(_bound_window.size).max(Vector2.ONE) / logical

func _sync_scene_size() -> void:
	_sync_queued = false
	if not is_instance_valid(_scene) or not is_inside_tree():
		return
	var wanted := (size * device_pixels_per_unit()).max(Vector2(2, 2))
	var cap := minf(1.0, minf(sqrt(PIXEL_BUDGET / (wanted.x * wanted.y)),
		DIMENSION_LIMIT / maxf(wanted.x, wanted.y)))
	var limited := cap < 0.9999 and is_visible_in_tree()
	var pixels := Vector2i((wanted * cap).floor()).max(Vector2i(2, 2))
	if not is_visible_in_tree():
		pixels = Vector2i(2, 2)
	if pixels != _scene.size or limited != scene_budget_limited:
		scene_budget_limited = limited
		_scene.size = pixels
		scene_buffer_changed.emit()

func scene_pixels() -> Vector2i:
	return _scene.size if is_instance_valid(_scene) else Vector2i.ZERO

func to_frame(p: Vector2) -> Vector2:
	return p * Vector2(scene_pixels()).max(Vector2.ONE) / size.max(Vector2.ONE)

func from_frame(p: Vector2) -> Vector2:
	return p * size / Vector2(scene_pixels()).max(Vector2.ONE)
