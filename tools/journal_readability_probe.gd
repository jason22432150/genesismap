extends SceneTree
## Real native scene with real retained seasons and synthetic status only.
var app: Control
var journal: Control
var failures: Array[String]=[]
var sample_count := 0
var default_22 := false
var maximum_32 := false
const ALIAS := "local-model-xxxxxxxxxxxxxxxxxxxx"

func _initialize() -> void: call_deferred("_run")
func settle() -> void:
	for i in range(10): await process_frame
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func geometry() -> Array:
	return [app.map_stage.get_global_rect(),app.world_atlas.get_global_rect(),app.world_atlas.center,app.world_atlas.zoom]
func status() -> Dictionary:
	return {"agents":[
		{"id":{"kind":"tribe","id":1},"external":true,"paused":true,"pause_reason":"agent_budget","profile":ALIAS,"used_attempts":8,"limited_attempts":8,"attempt_budget":8,"unlimited":false},
		{"id":{"kind":"tribe","id":2},"external":true,"paused":true,"pause_reason":"session_budget","profile":ALIAS,"used_attempts":100,"limited_attempts":100,"attempt_budget":100,"unlimited":false}]}
func required_height(control: Control, value: String, width: float, wrap: bool) -> float:
	var text := TextParagraph.new()
	text.width=maxf(width,1)
	text.break_flags=TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE if wrap else TextServer.BREAK_MANDATORY
	text.add_string(value,control.get_theme_font("font"),control.get_theme_font_size("font_size"))
	return text.get_size().y
func verify(label: String) -> void:
	journal.refresh_sim(app.ui_snapshot,status())
	await settle()
	var summary: Label=journal.summary
	check(summary.text.contains(ALIAS) and summary.text.contains(app._tr("代理額度用盡","agent limit")) and summary.text.contains(app._tr("8／8","8/8")),label+" missing actual quota text")
	check(summary.autowrap_mode!=TextServer.AUTOWRAP_OFF and summary.text_overrun_behavior==TextServer.OVERRUN_NO_TRIMMING,label+" summary remains ellipsized")
	var wrap_height:=required_height(summary,summary.text,summary.size.x,true)
	check(summary.size.y+2>=wrap_height,label+" summary measured content cropped "+str([summary.size,wrap_height]))
	check(summary.get_visible_line_count()==summary.get_line_count(),label+" summary hides wrapped lines")
	var header:=summary.get_parent() as Control
	if header is ScrollContainer:
		check(journal.get_global_rect().grow(1).encloses(header.get_global_rect()),label+" header viewport exceeds journal")
		var bar: VScrollBar=header.get_v_scroll_bar()
		check(bar.max_value-bar.page+2>=maxf(0,summary.size.y-header.size.y),label+" hidden summary content cannot be scrolled")
		if label=="detached wide": check(bar.max_value>bar.page,"short detached summary should become scrollable")
		elif not default_22 and not maximum_32: check(bar.max_value<=bar.page+2,label+" normal header should not need a scrollbar")
		else:
			# Keep the original standard-size assertion above. At the new
			# larger default, independently assess whether full summary and
			# one complete season physically fit without the scrollbar.
			var row_height:=maxf(60.0,journal.rows.get_child(0).size.y)
			var gaps:=float(journal._body.get_theme_constant("separation"))*3.0
			var room: float=journal._body.size.y-journal._top_host.size.y-journal._filters_host.size.y-gaps-row_height
			var unscrolled_text:=TextParagraph.new()
			unscrolled_text.width=header.size.x
			unscrolled_text.break_flags=TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			unscrolled_text.add_string(summary.text,summary.get_theme_font("font"),summary.get_theme_font_size("font_size"))
			var full_height:=unscrolled_text.get_size().y+maxi(0,unscrolled_text.get_line_count()-1)*summary.get_theme_constant("line_spacing")
			if bar.max_value>bar.page+2:
				check(room+2<full_height,label+" scrollbar appeared despite space for complete summary "+str([room,full_height]))
				var prior: int=journal.scroll.scroll_vertical
				header.scroll_vertical=roundi(bar.max_value-bar.page)
				await settle()
				check(header.scroll_vertical>0 and summary.get_global_rect().end.y<=header.get_global_rect().end.y+2,label+" clipped summary not reachable")
				check(journal.scroll.scroll_vertical==prior,label+" header scrolling moved history")
				header.scroll_vertical=0
				await settle()
			else: check(summary.size.y<=header.size.y+2,label+" normal header text clipped")
	else:
		check(journal.get_global_rect().grow(1).encloses(summary.get_global_rect()),label+" summary exceeds journal")
	check(journal.filtered_rounds.size()==12,label+" lost native seasons")
	for i in journal.filtered_rounds.size():
		var button: Button=journal._row_buttons[i]
		var style:=button.get_theme_stylebox("normal")
		var width:=button.size.x-style.get_minimum_size().x
		var height:=required_height(button,button.text,width,true)+style.get_minimum_size().y
		check(button.autowrap_mode!=TextServer.AUTOWRAP_OFF and button.text_overrun_behavior==TextServer.OVERRUN_NO_TRIMMING,label+" row remains clipped "+str(i))
		check(button.size.y+2>=height,label+" row too short "+str([i,button.size,height]))
		check(button.text.contains(str(journal.filtered_rounds[i])) and not button.text.contains("→"),label+" collapsed row lost season or retained stock log")
		var record: Dictionary = journal._history[journal._history.size()-1-i]
		var stocks := "%d:%d → %d:%d" % [int(record.stock_before[0]),int(record.stock_before[1]),int(record.stock_after[0]),int(record.stock_after[1])]
		check(button.tooltip_text.contains(stocks.replace(" → ","→")) and journal._row_details[i].text.contains(stocks),label+" row lost actual stock data in tooltip or expansion")
		check(button.get_parent().get_global_rect().grow(1).encloses(button.get_global_rect()),label+" row overflows frame")
		sample_count+=1
	var first: Control=journal.rows.get_child(0)
	var full_row:=maxf(60.0,first.size.y)
	if maximum_32 and journal.scroll.size.y<full_row-1:
		# A max-font season can be physically taller than all remaining
		# pane space. Retain the original complete-row assertion for the
		# old sizes; prove every pixel remains reachable at the new size.
		var room: float=journal._body.size.y-journal._top_host.size.y-journal._filters_host.size.y-header.size.y-float(journal._body.get_theme_constant("separation"))*3.0
		check(room+2<full_row,label+" full row omitted although space exists")
		var follow: bool=journal.following
		journal.scroll.scroll_vertical=0
		await settle()
		check(first.get_global_rect().position.y>=journal.scroll.get_global_rect().position.y-2,label+" first row start unreachable")
		journal.scroll.scroll_vertical=ceili(full_row-journal.scroll.size.y)
		await settle()
		check(first.get_global_rect().end.y<=journal.scroll.get_global_rect().end.y+2,label+" first row end unreachable")
		journal.scroll.scroll_vertical=0
		if follow: journal.jump_latest()
		await settle()
	else: check(journal.scroll.size.y>=full_row-1,label+" list cannot show even one complete season")
	if maximum_32:
		for pane: ScrollContainer in [journal._top_host,journal._filters_host]:
			for child in pane.get_child(0).get_children():
				if child is BaseButton and child.is_visible_in_tree():
					pane.ensure_control_visible(child)
					await settle()
					check(pane.get_global_rect().grow(2).encloses(child.get_global_rect()),label+" journal action unreachable "+str([child.name,child.get_global_rect(),pane.get_global_rect()]))
	print("JOURNAL_READABILITY ",label," pane=",journal.size," summary=",summary.size," lines=",summary.get_line_count()," row=",journal._row_buttons[0].size," required=",required_height(journal._row_buttons[0],journal._row_buttons[0].text,journal._row_buttons[0].size.x-16,true)," scroll=",journal.scroll.size)
func _run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	default_22=OS.get_cmdline_user_args().has("--default22")
	maximum_32=OS.get_cmdline_user_args().has("--max32")
	if maximum_32:
		app._reset_hud_typography()
		app._set_hud_font_size(32)
		check(app.hud_font_size==32 and not app.hud_large_text,"max font baseline")
	elif default_22:
		app._reset_hud_typography()
		check(app.hud_font_size==22 and not app.hud_large_text,"new default font baseline")
	else:
		app._set_hud_text_size_policy("standard")
		check(app.hud_font_size==0,"standard font baseline")
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	# This fixture alone injects deterministic statuses; stop its native
	# poll timer from replacing them with offline status between frames.
	for node in app.get_children():
		if node is Timer and node.timeout.is_connected(app._poll_ai_status):
			node.stop()
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"native valley")
	app._after_world_change()
	var remaining:=720
	while remaining>0:
		var ticks:=mini(100,remaining)
		check(app.world.advance_ticks(ticks)==ticks,"native advance failed")
		remaining-=ticks
	app._refresh()
	await settle()
	journal=app.valley_journal
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	for dims in [Vector2i(1920,1080),Vector2i(1120,720),Vector2i(720,720)]:
		root.content_scale_size=dims
		root.size=dims
		await settle()
		for large in [false,true]:
			app._set_hud_text_size(large)
			for zh in [true,false]:
				if app.chinese!=zh: app._toggle_language()
				journal=app.valley_journal
				await settle()
				for wide in [false,true]:
					journal.set_wide(wide)
					await settle()
					var before:=geometry()
					await verify(str([dims,large,zh,wide]))
					check(geometry()==before,"status update changed map geometry")
					if not large and zh and DisplayServer.get_name()!="headless":
						var shots:=OS.get_cmdline_user_args()
						if shots.has("--default22"): shots.remove_at(shots.find("--default22"))
						if shots.has("--max32"): shots.remove_at(shots.find("--max32"))
						var path: String = shots[0] if dims==Vector2i(1920,1080) and wide and shots.size()>=1 else (shots[1] if dims==Vector2i(1120,720) and not wide and shots.size()>=2 else "")
						if not path.is_empty():
							await RenderingServer.frame_post_draw
							check(root.get_texture().get_image().save_png(path)==OK,"native screenshot")
	if DisplayServer.get_name()!="headless":
		root.content_scale_size=Vector2i(1600,900)
		root.size=Vector2i(1600,900)
		await settle()
		app.control_window.detach()
		await settle()
		check(app.control_window.detached,"native detach")
		# With a fixed canvas, a 900px high secondary window can display the
		# complete summary naturally. Deliberately use a short wide window.
		app.control_window.size=Vector2i(1120,500)
		await settle()
		await verify("detached wide")
		var header_scroll: ScrollContainer=journal.summary.get_parent()
		var bar: VScrollBar=header_scroll.get_v_scroll_bar()
		header_scroll.scroll_vertical=roundi(bar.max_value-bar.page)
		await settle()
		check(header_scroll.scroll_vertical>0 and journal.summary.get_global_rect().end.y<=header_scroll.get_global_rect().end.y+2,"short header can reveal its last line")
		check(journal.following and journal.scroll.scroll_vertical==0,"summary scrolling unexpectedly stopped journal follow")
		app.control_window.size=Vector2i(800,880)
		await settle()
		await verify("detached narrow")
		app.control_window.dock()
		await settle()
		check(not app.control_window.detached,"redock")
		await verify("redocked")
	for why in failures: print("JOURNAL_READABILITY_FAIL ",why)
	print("JOURNAL_ROWS_MEASURED ",sample_count)
	if failures.is_empty(): print("GENESIS_JOURNAL_MAX32_READABILITY_OK" if maximum_32 else ("GENESIS_JOURNAL_DEFAULT22_READABILITY_OK" if default_22 else "GENESIS_JOURNAL_READABILITY_OK"))
	quit(0 if failures.is_empty() else 1)
