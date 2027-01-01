extends SceneTree
var app:Control
var failures:Array[String]=[]
func _initialize(): _run.call_deferred()
func settle():
	for i in range(12): await process_frame
func check(ok:bool,why:String):
	if not ok: failures.append(why)
func finish():
	for why in failures: push_error("MODEL_STATUS_FLOW_FAIL "+why)
	if failures.is_empty(): print("GENESIS_MODEL_STATUS_FLOW_OK")
	quit(0 if failures.is_empty() else 1)
func _run():
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://model-status-flow-fixture.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var before:String=app.world.snapshot_json()
	var panel=app.ai_panel
	panel.config_toggle.button_pressed=true
	app.settings_center.open("ai",app.active_section)
	await settle()
	var profiles:Array=[
		{"id":"configured","model":"fixture-a","requests":0,"last_error_kind":null,"backend_capacity":1,"capacity_status":"unverified","llama_cpp_compatibility":true},
		{"id":"pending","model":"fixture-b","requests":1,"last_error_kind":null},
		{"id":"attempted","model":"fixture-c","requests":2,"last_error_kind":null},
		{"id":"timeout","model":"fixture-d","requests":1,"last_error_kind":"timeout"},
		{"id":"accepted","model":"fixture-e","requests":1,"last_error_kind":null,"backend_capacity":3,"capacity_status":"verified","capacity_age_ms":4500},
		{"id":"stale","model":"fixture-f","requests":1,"last_error_kind":"stale_proposal","last_latency_ms":11551,"backend_capacity":1,"capacity_status":"unavailable"},
		{"id":"transport","model":"fixture-g","requests":1,"last_error_kind":"unavailable","transport_errors":1,"last_latency_ms":900}]
	var agents:Array=[
		{"id":{"kind":"tribe","id":1},"assignment_id":"11","profile":"pending","external":true,"thinking":true,"in_flight":true},
		{"id":{"kind":"tribe","id":2},"assignment_id":"22","profile":"attempted","external":true},
		{"id":{"kind":"resident","id":4},"assignment_id":"44","profile":"timeout","external":true,"waiting_for_worker":true},
		{"id":{"kind":"resident","id":5},"assignment_id":"55","profile":"accepted","external":true}]
	var reports:Array=[
		{"agent":{"kind":"tribe","id":2},"assignment_id":"21","outcome":"executed","tick":9},
		{"agent":{"kind":"resident","id":4},"assignment_id":"44","outcome":"fallback","reason":"timeout","tick":30},
		{"agent":{"kind":"resident","id":5},"assignment_id":"55","outcome":"wait","tick":31}]
	for chinese in [true,false]:
		if app.chinese!=chinese: app._toggle_language()
		await settle()
		panel=app.ai_panel
		panel.config_toggle.button_pressed=true
		app.settings_center.open("ai",app.active_section)
		await settle()
		panel.refresh({"profiles":profiles,"agents":agents,"reports":reports})
		var rows:=str(panel.profile_status.text)
		var summary:=str(panel.status.text)
		check(rows.contains("尚未送出推論") if chinese else rows.contains("No inference sent"),"configured mistaken for inference")
		check(rows.contains("模型推論進行中") if chinese else rows.contains("Inference in progress"),"native thinking not shown")
		check(rows.contains("未確認推論結果") if chinese else rows.contains("Inference result unconfirmed"),"attempt count interpreted as inference success")
		check(rows.contains("模型逾時") if chinese else rows.contains("timed out"),"timeout not shown")
		check(rows.contains("改用傳統規則") if chinese else rows.contains("Offline fallback"),"current assignment fallback not shown")
		check(rows.contains("決策：等待") if chinese else rows.contains("Decision: wait"),"current native decision not shown")
		check(not rows.contains("已由核心執行") if chinese else not rows.contains("Applied by core"),"old assignment report incorrectly attributed")
		check(summary.contains("歷史決策") if chinese else summary.contains("Decision history"),"historical report context absent")
		check(not rows.contains("catalog tested") and not rows.contains("清單測試成功"),"catalog success fabricated")
		check(rows.contains("容量未驗證") if chinese else rows.contains("Capacity unverified"),"conservative capacity not explained")
		check(rows.contains("已量測：3 槽") if chinese else rows.contains("Measured: 3 slots"),"verified physical capacity not shown")
		check(rows.contains("容量無法取得") if chinese else rows.contains("Capacity unavailable"),"unavailable capacity not distinguished")
		check(rows.contains("模型已回覆，但提案過期") if chinese else rows.contains("Model replied, but proposal expired"),"stale valid response mistaken for offline")
		check(rows.contains("11551 ms"),"actual response latency missing")
		var cap=app.find_child("AICapacityProbe",true,false)
		check(cap!=null and app.debug_mcp.reg.types.get("AICapacityProbe")=="human_only" and not app.debug_mcp.reg.run("invoke",{"id":"AICapacityProbe"}).ok,"capacity control missing or not human-only")
		for manual_id in ["AIMeetingPeer","AIMeetingStart","AIMeetingLimit"]:
			check(app.find_child(manual_id,true,false)!=null and app.debug_mcp.reg.types.get(manual_id)=="human_only" and not app.debug_mcp.reg.run("invoke",{"id":manual_id}).ok,"meeting control missing or not human-only "+manual_id)

		panel.refresh({"profiles":[],"agents":[],"reports":[]})
		check(panel.profile_status.text.contains("離線規則") if chinese else panel.profile_status.text.contains("Offline rules"),"offline state not explicit")
		app.settings_center.close()
	check(app.world.snapshot_json()==before,"display-only status changed world")
	finish()
