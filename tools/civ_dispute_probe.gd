extends SceneTree
## Actual native game view and isolated stored synthetic dispute results.
var failures: Array[String]=[]
func _initialize()->void: call_deferred("_run")
func check(ok:bool, message:String)->void:
	if not ok: failures.append(message)
func _run()->void:
	root.size=Vector2i(1120,720)
	var app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_civilization_demo(), "real civilization")
	app._after_world_change()
	app._refresh()
	await process_frame
	var panel=app.chronicle_panel
	panel.show_tab("battle")
	var label = panel.get("dispute_story")
	check(label != null and (label.text.contains("糧食爭端") or label.text.contains("Food disputes")),"native food dispute battle entry")
	var dir:=OS.get_environment("GENESIS_DISPUTE_FIXTURE_DIR")
	if not dir.is_empty():
		for name in ["pending","settled"]:
			check(app.world.read_save(dir.path_join(name+".sqlite3"),false).is_empty(),"native load "+name)
			app._after_world_change()
			app._refresh()
			await process_frame
			panel.show_tab("battle")
			var view:Dictionary=JSON.parse_string(app.world.view_json())
			var disputes:Dictionary=view.civilization.disputes
			if name=="pending":
				check(disputes.pending.size()==1 and disputes.history.is_empty(),"actual pending native state")
				check(panel.dispute_story.text.contains("未結算") or panel.dispute_story.text.contains("not settled"),"pending wording")
			else:
				check(disputes.pending.is_empty() and disputes.history[0].transferred==4,"actual settled transfer")
				check(panel.dispute_story.text.contains("4 糧") or panel.dispute_story.text.contains("4 food transferred"),"battle true amount")
				check(panel.dispute_story.text.contains("4:21"),"actual stock movement")
			for chinese in [true,false]:
				app.chinese=chinese
				panel.show_tab("history")
				panel.render()
				check(panel.story.text.contains("糧食爭端" if chinese else "Food dispute"),"history localized "+name)
				check(panel.story.text.contains("發起 晨曦谷｜對象 翠林城" if chinese else "Initiator Dawn Valley | Other village Greenwood"),"history initiator/other labels")
				if name=="settled":
					check(panel.story.text.contains("4 糧" if chinese else "4 food actually transferred"),"history true settled amount")
					check(panel.story.text.contains("翠林城 → 晨曦谷" if chinese else "Greenwood → Dawn Valley"),"history actual direction")
				panel.show_tab("battle")
				panel.render()
				check(panel.dispute_story.text.contains("糧食爭端" if chinese else "Food disputes"),"battle localized "+name)
				check(panel.dispute_story.text.contains("模型" if chinese else "Model"),"source explicit")
				check(panel.dispute_story.text.contains("石脊堡" if chinese else "Stone Ridge"),"third village availability not hidden by pending")
				if name=="pending":
					check(panel.dispute_story.text.contains("0 糧" if chinese else "0 food transferred"),"pending zero transfer")
				else:
					check(panel.dispute_story.text.contains("翠林城 → 晨曦谷" if chinese else "Greenwood → Dawn Valley"),"actual direction other to initiator")
					check(panel.dispute_story.text.contains("晨曦谷:翠林城" if chinese else "Dawn Valley:Greenwood"),"stock order explicit")
		check(panel._dispute_reason("evidence_unavailable").contains("evidence"),"evicted proof reason")
	for failure in failures: push_error("CIV_DISPUTE_FAIL "+failure)
	if failures.is_empty(): print("GENESIS_CIV_DISPUTE_UI_OK")
	quit(0 if failures.is_empty() else 1)
