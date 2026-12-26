extends RefCounted
## Checks the real world actor renderer with verified combat observation data.
static func exercise(app: Control) -> String:
	var layer = app.world_atlas.resident_layer
	var guard := {"id":999,"species":"human","tribe_id":1,"combat_duty":"guard","health":70,"energy":45,"activity":"fighting"}
	var entries: Array[Dictionary] = [{"resident":guard,"position":Vector3.ZERO,"detail":true}]
	layer.set_battle_hits({999:100})
	layer.update_residents(entries,18.0,100)
	var counts: Dictionary = layer.render_diagnostics()
	if int(counts.get("battle_bars",0)) != 1:
		layer.reset_residents()
		return "Guard has no visible battle health/energy bars"
	var state: Dictionary = layer.state_for(999)
	if int(state.get("health",0)) != 70 or int(state.get("energy",0)) != 45:
		layer.reset_residents()
		return "Health and energy bars lack authoritative values"
	if int(counts.get("battle_hits",0)) != 1:
		layer.reset_residents()
		return "Real contact flash was not rendered"
	layer.update_residents(entries,18.0,109)
	if int(layer.render_diagnostics().get("battle_hits",0)) != 0:
		layer.reset_residents()
		return "Stale contact flash still visible after eight ticks"
	layer.reset_residents()
	if int(layer.render_diagnostics().get("battle_bars",0)) != 0:
		return "Battle overlay survived world reset"
	app._refresh()
	print("GENESIS_BATTLE_VISUAL_OK")
	return ""
