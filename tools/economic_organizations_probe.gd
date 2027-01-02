extends SceneTree
func _initialize() -> void:
	call_deferred("_run")

func fail(message: String) -> void:
	push_error(message)
	quit(1)

func _run() -> void:
	var app: Control=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var world: Object=app.world
	if not world.has_method("set_economic_tax") or not world.has_method("set_economic_market_policy"):
		fail("fiscal or market settings bridge missing")
		return
	world.set_player_mode(2)
	if not world.begin_configured_playable_world(1,0,31,Vector2i(80,64),PackedInt32Array([0,1,2]),PackedInt32Array([12,12,12])):
		fail("new civilization unavailable")
		return
	var founder: Dictionary={}
	for step in range(30):
		world.advance_ticks(20)
		var snapshot: Dictionary=JSON.parse_string(world.view_json())
		for t: Dictionary in snapshot.tribes:
			if t.economy.nation is Dictionary:
				founder=t
				break
		if not founder.is_empty(): break
	if founder.is_empty():
		fail("native country never formed")
		return
	app._refresh()
	var panel: Control=app.tribes_panel
	panel.tribe_id=int(founder.id)
	app._refresh()
	if not is_instance_valid(panel.get("tax_mode")):
		fail("fiscal settings panel missing")
		return
	panel.tax_mode.select(1)
	panel.tax_rate.value=12.5
	panel._market_apply_tax()
	panel.policy_mode.select(3)
	panel._market_apply_policy()
	var view: Dictionary=JSON.parse_string(world.view_json())
	var updated: Dictionary={}
	for t: Dictionary in view.tribes:
		if int(t.id)==int(founder.id): updated=t
	if int(updated.market.tax_override)!=1250 or str(updated.market.policy_override)!="embargo":
		fail("native fiscal/market setting did not persist")
		return
	var before: String=world.snapshot_json()
	world.set_player_mode(0)
	if world.set_economic_tax(int(founder.id),1000) or world.set_economic_market_policy(int(founder.id),0) or world.snapshot_json()!=before:
		fail("observer changed fiscal regulation")
		return
	world.set_player_mode(2)
	if world.set_economic_tax(int(founder.id),2001) or world.set_economic_market_policy(int(founder.id),99):
		fail("invalid fiscal/market configuration accepted")
		return
	updated.market.organizations=[{"kind":"merchant_cooperative","leader":1,"members":2,"funds":{"1":5},"stock":{"food":2,"wood":0,"stone":0,"planks":0},"transactions":1}]
	var text: String=panel._economic_summary(updated)
	if not text.contains("商人合作社") and not text.contains("Merchant cooperative"):
		fail("organization receipt not rendered")
		return
	print("GENESIS_ECONOMIC_ORGANIZATIONS_UI_PASS")
	quit()
