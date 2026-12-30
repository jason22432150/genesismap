extends Control
## A read-only projection of native seed/tick and the inspected map region.
## No independent timer, random state, save field, gameplay or model requests.
const DAY_TICKS := 1200
const BEGIN_AT := DAY_TICKS / 4
const WEATHER_WINDOW := 240
const TRANSITION_TICKS := 24
const REGION_SIDE := 32
const RAIN_LINES := 60
const SNOW_FLAKES := 42
const PHASE_ZH := {"dawn": "清晨", "day": "白天", "dusk": "黃昏", "night": "夜晚"}
const PHASE_EN := {"dawn": "Dawn", "day": "Daytime", "dusk": "Dusk", "night": "Night"}
const WEATHER_ZH := {"clear": "晴天", "cloudy": "陰天", "rain": "雨天", "thunderstorm": "雷雨", "snow": "雪天", "fog": "霧天"}
const WEATHER_EN := {"clear": "Clear", "cloudy": "Cloudy", "rain": "Rain", "thunderstorm": "Thunderstorm", "snow": "Snow", "fog": "Fog"}
const WEATHER_COVER := {"clear": 0.0, "cloudy": 0.065, "rain": 0.085, "thunderstorm": 0.10, "snow": 0.025, "fog": 0.05}
var frame: Dictionary = {}

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	clip_contents = true
	resized.connect(queue_redraw)

# Stable integer mixer for region/time slots. It accepts the native u64 seed
# as its decimal string (including values above the signed Godot int range).
# A 32-bit operand times this constant remains within signed i64 bounds.
static func _mix(value: int) -> int:
	var v := value & 0xffffffff
	v = ((v ^ (v >> 16)) * 0x45d9f3b) & 0xffffffff
	v = ((v ^ (v >> 16)) * 0x45d9f3b) & 0xffffffff
	return (v ^ (v >> 16)) & 0xffffffff

static func _weather(seed: String, epoch: int, region: Vector2i, terrain: int, elevation: int) -> String:
	var bucket := _mix(("%s:%d:%d:%d" % [seed, epoch, region.x, region.y]).hash()) % 100
	# Native terrain codes: forest=1, river=3, desert=4, snow=5.
	# The region hash is shared; climate adjusts the local probabilities.
	if terrain == 5 or elevation >= 24:
		if bucket < 24: return "clear"
		if bucket < 44: return "cloudy"
		if bucket < 80: return "snow"
		if bucket < 87: return "rain"
		if bucket < 91: return "thunderstorm"
		return "fog"
	if terrain == 4:
		if bucket < 65: return "clear"
		if bucket < 86: return "cloudy"
		if bucket < 91: return "rain"
		if bucket < 94: return "thunderstorm"
		return "fog"
	if terrain == 1 or terrain == 3:
		if bucket < 28: return "clear"
		if bucket < 48: return "cloudy"
		if bucket < 73: return "rain"
		if bucket < 85: return "thunderstorm"
		return "fog"
	if bucket < 38: return "clear"
	if bucket < 61: return "cloudy"
	if bucket < 81: return "rain"
	if bucket < 90: return "thunderstorm"
	return "fog"

static func sample(seed: String, tick: int, cell: Vector2i, terrain: int, elevation: int) -> Dictionary:
	tick = maxi(tick, 0)
	# Avoid overflowing on a saved tick close to INT64_MAX.
	@warning_ignore("integer_division")
	var day := tick / DAY_TICKS + 1
	@warning_ignore("integer_division")
	var shifted := tick % DAY_TICKS + int(BEGIN_AT)
	if shifted >= DAY_TICKS:
		day += 1
		shifted -= DAY_TICKS
	@warning_ignore("integer_division")
	var minute := shifted * 1440 / DAY_TICKS
	var hour := float(shifted) * 24.0 / DAY_TICKS
	var phase := "night"
	if hour >= 5.0 and hour < 7.0: phase = "dawn"
	elif hour >= 7.0 and hour < 17.0: phase = "day"
	elif hour >= 17.0 and hour < 20.0: phase = "dusk"
	var daylight := smoothstep(4.5, 7.5, hour) * (1.0 - smoothstep(17.0, 20.5, hour))
	var twilight := maxf(0.0, 1.0 - absf(hour - 6.0) / 2.0)
	twilight = maxf(twilight, maxf(0.0, 1.0 - absf(hour - 18.0) / 2.0))
	@warning_ignore("integer_division")
	var epoch := tick / WEATHER_WINDOW
	@warning_ignore("integer_division")
	var region := cell / REGION_SIDE
	var next_weather := _weather(seed, epoch, region, terrain, elevation)
	var previous := _weather(seed, maxi(epoch - 1, 0), region, terrain, elevation)
	var blend := smoothstep(0.0, 1.0, float(tick % WEATHER_WINDOW) / TRANSITION_TICKS)
	if epoch == 0:
		blend = 1.0
	var cover := lerpf(float(WEATHER_COVER[previous]), float(WEATHER_COVER[next_weather]), blend)
	var night_tint := Color("#263861")
	var warm_tint := Color("#ca894d")
	var tint := Color(night_tint.lerp(warm_tint, twilight * 0.6), 0.28 * (1.0 - daylight) + 0.045 * twilight)
	tint = tint.blend(Color(Color("#64758c"), cover))
	tint.a = minf(tint.a, 0.28)
	var storm_weight := (1.0 - blend if previous == "thunderstorm" else 0.0) + (blend if next_weather == "thunderstorm" else 0.0)
	var lightning := 0.09 * storm_weight if tick % 83 == 42 else 0.0
	var sun_color := Color("#a5bfdc").lerp(Color("#f1f6e7"), daylight).lerp(Color("#ffd5ac"), twilight * 0.6)
	var light_energy := maxf(0.35, lerpf(0.43, 0.94, daylight) * (1.0 - cover * 1.75)) + lightning * 0.85
	var ambient_energy := maxf(0.48, lerpf(0.55, 0.74, daylight) * (1.0 - cover * 0.65)) + lightning * 0.5
	var sun_height := lerpf(23.0, 67.0, maxf(0.0, sin((hour - 6.0) * PI / 12.0)))
	return {
		"tick": tick, "day": day, "minute": minute, "phase": phase,
		"region": region, "weather": next_weather if blend >= 0.5 else previous,
		"previous_weather": previous, "next_weather": next_weather, "blend": blend,
		"daylight": daylight, "tint": tint, "sun_color": sun_color, "lightning": lightning,
		"light_energy": light_energy, "ambient_energy": ambient_energy,
		"sun_rotation": Vector3(-sun_height, lerpf(-110.0, 70.0, hour / 24.0), 0.0),
	}

static func describe(state: Dictionary, chinese: bool) -> String:
	if state.is_empty():
		return ""
	@warning_ignore("integer_division")
	var hours := int(state.minute) / 60
	var minutes := int(state.minute) % 60
	var phase: String = (PHASE_ZH if chinese else PHASE_EN)[state.phase]
	var sky: String = (WEATHER_ZH if chinese else WEATHER_EN)[state.weather]
	return ("第 %d 天 · %02d:%02d · %s · %s" if chinese else "Day %d · %02d:%02d · %s · %s") % [state.day, hours, minutes, phase, sky]

# Only the actual 2D raster and 3D unshaded terrain receive this multiplier;
# selection borders, map badges and screen-space HUD must keep their colours.
func terrain_modulate() -> Color:
	if frame.is_empty():
		return Color.WHITE
	var tint: Color = frame.tint
	return Color.WHITE.lerp(Color(tint, 1.0), tint.a).lerp(Color.WHITE, float(frame.lightning))

func present(state: Dictionary) -> void:
	if state != frame:
		frame = state
		queue_redraw()

func apply_lighting(viewport: SubViewport) -> void:
	if frame.is_empty() or not is_instance_valid(viewport):
		return
	# Scene-owned lighting only. No camera, material, mesh, picking, or
	# background simulator changes. The unshaded map LOD is tinted in _draw.
	for child in viewport.get_children():
		if child is DirectionalLight3D:
			child.light_energy = float(frame.light_energy)
			child.light_color = frame.sun_color
			child.rotation_degrees = frame.sun_rotation
		elif child is WorldEnvironment and child.environment != null:
			child.environment.ambient_light_energy = float(frame.ambient_energy)
			child.environment.ambient_light_color = Color("#bed0ee").lerp(Color("#e2eee5"), float(frame.daylight))

func _draw() -> void:
	if frame.is_empty() or size.x <= 0.0 or size.y <= 0.0:
		return
	var before: String = frame.previous_weather
	var after: String = frame.next_weather
	if before == after:
		_draw_weather(before, 1.0)
	else:
		_draw_weather(before, 1.0 - float(frame.blend))
		_draw_weather(after, float(frame.blend))

# Fixed count regardless of map/window size. The simulation Tick is the sole
# animation clock, so pause and reloaded worlds have identical effects.
func _draw_weather(kind: String, weight: float) -> void:
	if weight < 0.006:
		return
	var cursor := float(int(frame.tick) % 10000)
	if kind in ["rain", "thunderstorm"]:
		var dense := kind == "thunderstorm"
		var limit := RAIN_LINES if dense else RAIN_LINES / 2
		for i in range(limit):
			var x := fposmod(float(_mix(i + 27) % 1000) / 1000.0 + cursor * 0.003, 1.0)
			var y := fposmod(float(_mix(i + 470) % 1000) / 1000.0 + cursor * 0.021, 1.0)
			var point := Vector2(x, y) * size
			draw_line(point, point + Vector2(-5.0, 15.0 if dense else 12.0), Color(0.75, 0.87, 0.98, 0.37 * weight), 1.2, true)
	elif kind == "snow":
		for i in range(SNOW_FLAKES):
			var x := fposmod(float(_mix(i + 91) % 1000) / 1000.0 + cursor * 0.0007, 1.0)
			var y := fposmod(float(_mix(i + 280) % 1000) / 1000.0 + cursor * 0.006, 1.0)
			draw_circle(Vector2(x, y) * size, 1.1 + float(i % 3) * 0.45, Color(0.95, 0.98, 1.0, 0.57 * weight), true, -1.0, true)
	elif kind == "fog":
		var width := size.x
		for i in range(4):
			var y := fposmod(float(i) / 4.0 + cursor * 0.0006, 1.0) * size.y
			var h := size.y * 0.1
			var faint := Color(0.87, 0.91, 0.92, 0.0)
			var middle := Color(0.87, 0.91, 0.92, 0.14 * weight)
			draw_polygon(PackedVector2Array([Vector2(0,y-h),Vector2(width,y-h),Vector2(width,y),Vector2(0,y)]), PackedColorArray([faint,faint,middle,middle]))
			draw_polygon(PackedVector2Array([Vector2(0,y),Vector2(width,y),Vector2(width,y+h),Vector2(0,y+h)]), PackedColorArray([middle,middle,faint,faint]))
