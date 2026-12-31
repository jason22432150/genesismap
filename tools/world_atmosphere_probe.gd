extends SceneTree
## Pure deterministic time, weather and bounded visual effects. Does not use a
## real player profile, network, world save, or existing game session.
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, why: String) -> void:
	if not ok:
		failures.append(why)

func _run() -> void:
	const PATH := "res://world_atmosphere.gd"
	if not ResourceLoader.exists(PATH):
		push_error("Weather module not implemented")
		quit(1)
		return
	var weather = load(PATH)
	var seed := "18446744073709551615"
	var at := Vector2i(10, 10)
	var dawn: Dictionary = weather.sample(seed, 0, at, 0, 0)
	var noon: Dictionary = weather.sample(seed, 300, at, 0, 0)
	var dusk: Dictionary = weather.sample(seed, 625, at, 0, 0)
	var before_midnight: Dictionary = weather.sample(seed, 899, at, 0, 0)
	var midnight: Dictionary = weather.sample(seed, 900, at, 0, 0)
	var next_dawn: Dictionary = weather.sample(seed, 1200, at, 0, 0)
	check(dawn.day == 1 and dawn.minute == 360 and dawn.phase == "dawn", "opening dawn is day 1 06:00")
	check(noon.day == 1 and noon.minute == 720 and noon.phase == "day", "noon is 12:00")
	check(dusk.phase == "dusk", "evening dusk")
	check(before_midnight.day == 1 and before_midnight.minute == 1438, "before midnight")
	check(midnight.day == 2 and midnight.minute == 0 and midnight.phase == "night", "midnight increments day")
	check(next_dawn.day == 2 and next_dawn.minute == 360, "next morning")
	check(weather.sample(seed, 900, at, 0, 0) == midnight, "replay/pause deterministic")
	check(weather.sample(seed, 900 + 1200, at, 0, 0).minute == midnight.minute, "24h repeats")
	var big: Dictionary = weather.sample(seed, 9223372036854775807, at, 5, 64)
	check(big.day > 0 and big.minute >= 0 and big.minute < 1440, "clock overflow near int64")
	check(str(weather.describe(dawn, true)).contains("06:00") and str(weather.describe(midnight, false)).contains("00:00"), "localized day/time")
	check(str(weather.describe(midnight, true)).contains("第 2 天"), "Traditional Chinese day count")

	var states: Dictionary = {}
	var temperate_states: Dictionary = {}
	for epoch in range(96):
		var tick := epoch * 240 + 100
		for tile in [at, Vector2i(80, 50), Vector2i(512, 256)]:
			var humid: Dictionary = weather.sample(seed, tick, tile, 1, 0)
			var cold: Dictionary = weather.sample(seed, tick, tile, 5, 0)
			var arid: Dictionary = weather.sample(seed, tick, tile, 4, 0)
			check(humid.weather != "snow" and arid.weather != "snow", "snow only in cold/high local region")
			states[humid.weather] = true
			states[cold.weather] = true
			states[arid.weather] = true
			temperate_states[humid.weather] = true
	for day in range(20):
		var night: Dictionary = weather.sample(seed, day * 1200 + 900, at, 0, 0)
		check(night.tint.a <= 0.28 + 0.0001, "all weather overlays preserve map selection contrast at night")
	check(states.size() == 6, "all six weather kinds observed")
	check(temperate_states.size() == 5, "temperate region yields non-snow variety")
	var different_regions := false
	var different_seeds := false
	for epoch in range(20):
		var tick := epoch * 240 + 100
		if weather.sample(seed, tick, at, 0, 0).weather != weather.sample(seed, tick, Vector2i(200, 200), 0, 0).weather:
			different_regions = true
		if weather.sample(seed, tick, at, 0, 0).weather != weather.sample("24", tick, at, 0, 0).weather:
			different_seeds = true
	check(different_regions and different_seeds, "weather varies by region and seed")
	var previous: Dictionary = weather.sample(seed, 239, at, 0, 0)
	var frontier: Dictionary = weather.sample(seed, 240, at, 0, 0)
	check(frontier.previous_weather == previous.weather and is_zero_approx(frontier.blend), "weather transition starts at previous effect")
	check(is_equal_approx(float(weather.sample(seed, 252, at, 0, 0).blend), 0.5), "smooth midpoint blend")
	check(is_equal_approx(float(weather.sample(seed, 264, at, 0, 0).blend), 1.0), "weather settles")
	check(midnight.daylight < noon.daylight and midnight.light_energy >= 0.35 and midnight.ambient_energy >= 0.48, "night distinct but safe minimum")
	check(midnight.tint.a <= 0.36 and noon.tint.a < midnight.tint.a, "map tint bounded and night darker")

	# Lightning intensifies the terrain and real scene light only, not UI.
	var lightning_tick := -1
	for t in range(42, 12000, 83):
		var candidate: Dictionary = weather.sample(seed, t, at, 0, 0)
		if candidate.weather == "thunderstorm" and is_equal_approx(float(candidate.blend), 1.0):
			lightning_tick = t
			break
	check(lightning_tick >= 0, "deterministic thunderstorm flash fixture")
	if lightning_tick >= 0:
		var pulse: Dictionary = weather.sample(seed, lightning_tick, at, 0, 0)
		var preceding: Dictionary = weather.sample(seed, lightning_tick - 1, at, 0, 0)
		check(float(pulse.get("lightning", 0.0)) > 0.0 and float(pulse.get("lightning", 0.0)) <= 0.09, "bounded lightning belongs to deterministic native visual state")
		check(float(preceding.get("lightning", 0.0)) == 0.0 and pulse.light_energy > preceding.light_energy, "lightning affects real scene light only at specified tick")
	var overlay = weather.new()
	root.add_child(overlay)
	overlay.size = Vector2(1000, 600)
	overlay.present(midnight)
	await process_frame
	check(overlay.mouse_filter == Control.MOUSE_FILTER_IGNORE and overlay.clip_contents, "overlay non-interactive and clipped")
	check(overlay.frame == midnight, "native visual node uses exact same frame")
	var native_view := SubViewport.new()
	var light := DirectionalLight3D.new()
	var around := WorldEnvironment.new()
	around.environment = Environment.new()
	native_view.add_child(light)
	native_view.add_child(around)
	root.add_child(native_view)
	overlay.apply_lighting(native_view)
	check(is_equal_approx(light.light_energy, float(midnight.light_energy)) and is_equal_approx(around.environment.ambient_light_energy, float(midnight.ambient_energy)), "actual 3D lights synchronized")
	if not overlay.has_method("rain_drop") or not overlay.has_method("set_animation_clock"):
		check(false, "rain lacks continuous independent droplet sampling")
	else:
		var rain_state: Dictionary = noon.duplicate(true)
		rain_state.previous_weather = "rain"
		rain_state.next_weather = "rain"
		overlay.present(rain_state)
		check(rain_state.has("visual_seed"), "seeded cosmetic field")
		check(weather.RAIN_BASE_LINES == 42 and weather.RAIN_LINES == 60, "bounded normal and storm density")
		var lengths := {}
		var opacities := {}
		var speeds := {}
		for i in range(60):
			var a: Vector4 = overlay.rain_drop(17, i, 5, 0.0, overlay.size)
			var b: Vector4 = overlay.rain_drop(17, i, 5, 0.1, overlay.size)
			var c: Vector4 = overlay.rain_drop(18, i, 5, 0.0, overlay.size)
			check(a == overlay.rain_drop(17, i, 5, 0.0, overlay.size), "repeatable seed")
			check(a != c and a != b, "seed variation plus sub-tick motion")
			check(a.x >= 0.0 and a.x < overlay.size.x and a.y >= 0.0 and a.y < overlay.size.y and a.z >= 7.0 and a.z <= 22.0 and a.w > 0.0 and a.w <= 0.37, "bounded droplets")
			lengths[a.z] = true
			opacities[a.w] = true
			speeds[roundf(fposmod(b.y - a.y, overlay.size.y) * 100.0)] = true
		check(lengths.size() > 12 and opacities.size() > 12 and speeds.size() > 12, "independent drop length, alpha, speed")
		check(overlay.rain_drop(17, 7, 6, 0.0, overlay.size).is_equal_approx(overlay.rain_drop(17, 7, 5, 1.0, overlay.size)), "subtick continuity at native tick boundary")
		overlay.set_animation_clock(true, 1.0, 0.1)
		overlay._process(0.016)
		check(overlay.visual_subtick > 0.0 and overlay.visual_subtick < 1.0, "smooth delta before native tick")
		overlay._process(4.0)
		check(is_equal_approx(overlay.visual_subtick, 1.0), "bounded to native tick")
		overlay.set_animation_clock(false, 1.0, 0.1)
		overlay._process(0.016)
		check(is_zero_approx(overlay.visual_subtick), "pause snaps to authoritative tick and freezes")
		overlay.set_animation_clock(true, 8.0, 0.1)
		overlay._process(0.05)
		check(is_equal_approx(overlay.visual_subtick, 4.0), "batch speed interpolation")
		var next_state := rain_state.duplicate(true)
		next_state.tick += 8
		overlay.present(next_state)
		check(is_zero_approx(overlay.visual_subtick), "native tick reanchors phase")
		var dry_state := next_state.duplicate(true)
		dry_state.previous_weather = "rain"
		dry_state.next_weather = "clear"
		dry_state.blend = 1.0
		overlay.present(dry_state)
		check(not overlay.is_processing(), "fully faded rain stops per-frame redraw")
		overlay.set_animation_clock(false, 1.0, 0.1)
	overlay.present(noon)
	overlay.apply_lighting(native_view)
	check(light.light_energy > float(midnight.light_energy), "daylight brightens real scene")
	if failures.is_empty():
		print("GENESIS_WORLD_ATMOSPHERE_OK")
	else:
		for error in failures:
			push_error(error)
	quit(0 if failures.is_empty() else 1)
