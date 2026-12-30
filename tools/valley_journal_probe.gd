extends SceneTree
## Real native world and UI; the optional PNG contains only this isolated game viewport.
const HUD = preload("res://hud_smoke.gd")
var app: Control
var failures: Array[String] = []
var journal

func _initialize() -> void:
	call_deferred("_run")

func settle() -> void:
	for i in range(5):
		await process_frame

func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)

func geometry() -> Array:
	return [app.map_stage.get_global_rect(), app.world_atlas.get_global_rect(), app.world_atlas.center, app.world_atlas.zoom]

func rounds_from_history(filter: String) -> Array[int]:
	var result: Array[int] = []
	var history: Array = app.ui_snapshot.valley.history
	for i in range(history.size()-1,-1,-1):
		var record: Dictionary = history[i]
		if filter == "all" or (filter == "model" and record.model) or (filter == "local" and not record.model) or (filter == "aid" and int(record.gift)>0):
			result.append(int(record.round))
	return result

func tick_many(n: int) -> void:
	while n > 0:
		var amount := mini(100,n)
		check(app.world.advance_ticks(amount)==amount,"native advance failed")
		n -= amount
	app._refresh()
	await settle()

func scroll_down() -> void:
	var p: Vector2 = journal.scroll.get_global_transform_with_canvas() * (journal.scroll.size * 0.5)
	for i in range(4):
		var event := InputEventMouseButton.new()
		event.position=p
		event.button_index=MOUSE_BUTTON_WHEEL_DOWN
		event.factor=1.0
		event.pressed=true
		root.push_input(event,true)
		event=event.duplicate()
		event.pressed=false
		root.push_input(event,true)
		await process_frame
	await settle()

func complete_visible_rows() -> int:
	var clipping: Rect2 = journal.scroll.get_global_rect()
	var count := 0
	for row in journal.rows.get_children():
		if row is Control and row.is_visible_in_tree() and clipping.grow(1).encloses(row.get_global_rect()):
			count+=1
	return count

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	# Keep this density regression at its original standard-size baseline.
	# The startup and readability probes separately test the new 22px default.
	app._set_hud_text_size_policy("standard")
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app._show_hud_section("observe")
	if not app.world.begin_valley_demo():
		quit(1)
		return
	app._after_world_change()
	app._refresh()
	await settle()
	if app.find_child("ValleyJournalToggle",true,false) == null:
		push_error("JOURNAL_FAIL missing independent ValleyJournalToggle")
		quit(1)
		return
	journal=app.get("valley_journal")
	if journal==null:
		push_error("JOURNAL_FAIL independent timeline not built")
		quit(1)
		return
	check(journal.visible, "new valley did not auto-open journal")
	check(journal.filtered_rounds.is_empty(),"created invented records before first season")
	await tick_many(720)
	check(app.ui_snapshot.valley.history.size()==12,"native fixture must hold 12 real recorded seasons")
	check(journal.filtered_rounds==rounds_from_history("all"),"journal did not show all 12 real records newest-first")
	check(journal.following and journal.scroll.scroll_vertical==0,"latest follow initially not at top")
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	for large in [false,true]:
		app._set_hud_text_size(large)
		await settle()
		for dimensions in [Vector2i(1920,1080), Vector2i(1120,720), Vector2i(720,720)]:
			root.size=dimensions
			await settle()
			var before:=geometry()
			var pose:=before.slice(2)
			check(root.get_visible_rect().grow(1).encloses(journal.get_global_rect()),"journal clipped outside viewport "+str(dimensions))
			if dimensions.x>=900:
				check(app.map_stage.is_visible_in_tree() and not app.map_stage.get_global_rect().intersects(journal.get_global_rect()),"desktop map and journal overlap")
			else:
				check(not app.map_stage.is_visible_in_tree(),"compact view should switch rather than obscure map")
			await HUD._press(app,"ValleyJournalWide")
			check(journal.wide,"full width action did not switch")
			check(geometry().slice(2)==pose,"wide journal changed manual camera pose")
			await HUD._press(app,"ValleyJournalLatest")
			var visible_count:=complete_visible_rows()
			print("JOURNAL_LAYOUT ",dimensions," large=",large," wide=",journal.get_global_rect()," scroll=",journal.scroll.get_global_rect()," whole_rows=",visible_count)
			if dimensions!=Vector2i(720,720): check(visible_count>=6,"wide desktop must show at least 6 complete compact rows "+str([dimensions,large,visible_count]))
			else: check(visible_count>=2,"narrow journal list unusable")
			await HUD._press(app,"ValleyJournalDock")
			check(not journal.wide,"dock action did not switch")
			check(geometry().slice(2)==pose,"dock journal changed manual camera pose")
			var dock_count:=complete_visible_rows()
			print("JOURNAL_LAYOUT ",dimensions," large=",large," dock=",journal.get_global_rect()," scroll=",journal.scroll.get_global_rect()," whole_rows=",dock_count)
			if dimensions!=Vector2i(720,720): check(dock_count>=6,"dock desktop must show at least 6 complete compact rows "+str([dimensions,large,dock_count]))
			else: check(dock_count>=2,"narrow dock unusable")
			await HUD._press(app,"ValleyJournalClose")
			check(not journal.visible,"close action failed")
			check(app.map_stage.is_visible_in_tree(),"closing journal did not restore map")
			check(geometry().slice(2)==pose,"closing journal changed manual camera")
			await HUD._press(app,"ValleyJournalMapToggle")
			check(journal.visible,"open journal failed")
			check(geometry().slice(2)==pose,"opening journal changed manual camera")
			if dimensions.x>=900: check(geometry()==before,"reopening did not restore desktop split geometry "+str(dimensions))
			else: check(journal.is_visible_in_tree() and not app.map_stage.is_visible_in_tree(),"compact journal not restored")
	# Stress the actual dock summary with native-shaped status from an approved
	# deterministic UI fixture; no credentials/endpoints or network requests.
	root.size=Vector2i(1120,720)
	journal.set_wide(false)
	app._set_hud_text_size(true)
	await settle()
	var long_alias := "model-" + "x".repeat(26)
	var status_fixture := {"agents":[{"id":{"kind":"tribe","id":1},"profile":long_alias,"external":true,"unlimited":false,"used_attempts":100,"limited_attempts":100,"attempt_budget":100,"paused":true,"pause_reason":"session_budget"}]}
	if not app.chinese: app._toggle_language()
	await settle()
	journal.refresh_sim(app.ui_snapshot,status_fixture)
	check(journal.summary.tooltip_text.contains(long_alias),"summary tooltip lost complete long profile alias")
	var line_zh: String=journal.summary.text.split("\n")[1]
	check(line_zh.contains("100") and line_zh.contains("暫停") and line_zh.contains("額度"),"long alias obscured usage or pause reason in Chinese")
	var alias_at:=line_zh.find(long_alias.left(7))
	var reason_at:=line_zh.find("額度")
	check(reason_at>=0 and (alias_at<0 or reason_at<alias_at),"long alias was prioritized ahead of pause reason")
	var zh_end:=line_zh.find("額度")+4
	var zh_prefix:=line_zh.left(zh_end)
	var font: Font=journal.summary.get_theme_font("font")
	var font_size: int=journal.summary.get_theme_font_size("font_size")
	check(font.get_string_size(zh_prefix,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x<=journal.summary.size.x+1,"Chinese pause reason clipped by actual dock width")
	app._toggle_language()
	await settle()
	journal.refresh_sim(app.ui_snapshot,status_fixture)
	var line_en: String=journal.summary.text.split("\n")[1]
	check(line_en.contains("100") and line_en.to_lower().contains("paused") and (line_en.to_lower().contains("budget") or line_en.to_lower().contains("limit")),"long alias obscured usage or pause reason in English")
	check(journal.summary.tooltip_text.contains(long_alias),"English summary tooltip lost full alias")
	var en_reason:=maxi(line_en.to_lower().find("budget")+6,line_en.to_lower().find("limit")+5)
	var en_status:=line_en.to_lower().find("paused")+6
	var en_prefix:=line_en.left(maxi(en_reason,en_status))
	font=journal.summary.get_theme_font("font")
	font_size=journal.summary.get_theme_font_size("font_size")
	check(font.get_string_size(en_prefix,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x<=journal.summary.size.x+1,"English pause status/reason clipped by actual dock width")
	app._toggle_language()
	app._set_hud_text_size(false)
	app._refresh()
	await settle()
	# History is native, filtered by actual fields (no synthetic rows).
	await HUD._press(app,"ValleyJournalModel")
	check(journal.filtered_rounds==rounds_from_history("model"),"model filter invented results")
	await HUD._press(app,"ValleyJournalLocal")
	check(journal.filtered_rounds==rounds_from_history("local"),"local filter differs from native history")
	await HUD._press(app,"ValleyJournalAid")
	check(journal.filtered_rounds==rounds_from_history("aid"),"aid filter differs from real gifts")
	await HUD._press(app,"ValleyJournalAll")
	check(journal.filtered_rounds==rounds_from_history("all"),"all filter omitted retained records")
	# At fixed native scale large windows fit all twelve rows. Use a short
	# window with actual overflow to exercise the original real wheel test.
	root.size=Vector2i(1120,600)
	await settle()
	await HUD._press(app,"ValleyJournalWide")
	await HUD._press(app,"ValleyJournalLatest")
	await HUD._press(app,"ValleyJournalRow0")
	var stable:=geometry()
	await scroll_down()
	check(not journal.following and journal.scroll.scroll_vertical>0,"manual scroll did not suspend latest follow")
	await tick_many(60)
	check(not journal.following and journal.scroll.scroll_vertical>0,"new season yanked scroll to latest")
	check(journal.filtered_rounds==rounds_from_history("all") and journal.filtered_rounds.size()==12 and journal.filtered_rounds[0]==13 and journal.filtered_rounds[-1]==2,"history eviction/order incorrect")
	check(geometry()==stable,"new season changed calendar/map geometry")
	await HUD._press(app,"ValleyJournalLatest")
	check(journal.scroll.scroll_vertical==0 and journal.following,"jump latest did not return to live follow")
	# Reset the selected expanded record, then prove row expansion remains functional.
	if journal.expanded_round!=-1:
		var selected_index: int=journal.filtered_rounds.find(journal.expanded_round)
		if selected_index>=0: await HUD._press(app,"ValleyJournalRow"+str(selected_index))
	# Row is expanded by actual click; header and map stay fixed.
	var row_button: Control=app.find_child("ValleyJournalRow0",true,false)
	var row_before: Vector2=row_button.get_parent().size
	await HUD._press(app,"ValleyJournalRow0")
	check(row_button.get_parent().size.y>row_before.y,"record click did not expand detail")
	check(geometry()==stable,"expanded record changed underlying map geometry")
	await HUD._press(app,"ValleyJournalRow0")
	# Language rebuild must preserve actual records and selected follow mode.
	var rows_before: Array=journal.filtered_rounds.duplicate()
	app._toggle_language()
	await settle()
	journal=app.get("valley_journal")
	check(journal.filtered_rounds==rows_before,"language switch lost native retained records")
	app._toggle_language()
	await settle()
	journal=app.get("valley_journal")
	if failures.is_empty():
		var args:=OS.get_cmdline_user_args()
		if args.size()==1 and args[0].begins_with("--shot="):
			root.size=Vector2i(1920,1080)
			await settle()
			journal.set_wide(false)
			await settle()
			journal.jump_latest()
			await settle()
			for i in range(8):
				await process_frame
			var capture:=root.get_texture().get_image()
			if capture==null or capture.is_empty() or capture.save_png(args[0].trim_prefix("--shot="))!=OK:
				failures.append("actual rendered viewport PNG unavailable")
	# Native world replacement should hide the journal and clear stale history.
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_world_sized(99,12,12),"ordinary world fixture failed")
	app._after_world_change()
	await settle()
	check(not journal.visible,"journal remained visible outside valley")
	check(journal.filtered_rounds.is_empty(),"replaced world retained old journal")
	if not failures.is_empty():
		for why in failures: push_error("JOURNAL_FAIL "+why)
		quit(1)
		return
	print("GENESIS_VALLEY_JOURNAL_UI_OK")
	quit(0)
