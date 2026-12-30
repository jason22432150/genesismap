extends PanelContainer
## First-time practice UI. The app swaps the native world; this panel never saves.
const HudShell = preload("res://hud_shell.gd")
const FOOD_TILE := Vector2i(8, 7)
const FOOD_AMOUNT := 40
const OBSERVE_BATCH := 20
const MAX_OBSERVE_TICKS := 240

enum Stage { WELCOME, SELECT, PLACE, STEP, OBSERVE, DONE }
var app: Control
var stage := Stage.WELCOME
var step_from_tick := 0
var observation_start := 0
var last_observed_tick := 0
var last_observed_food := 0
var note := ""
var heading: Label
var badge: Label
var objective: Label
var detail: Label
var feedback: Label
var start: Button
var skip: Button
var locate: Button
var place: Button
var step: Button
var observe: Button
var finish: Button
var retry: Button

func setup(owner_app: Control) -> void:
	app = owner_app
	var backdrop := StyleBoxFlat.new()
	backdrop.bg_color = Color("#162e29")
	backdrop.border_color = Color("#5caa8c")
	backdrop.set_border_width_all(1)
	backdrop.set_corner_radius_all(8)
	backdrop.content_margin_left = 13
	backdrop.content_margin_right = 13
	backdrop.content_margin_top = 7
	backdrop.content_margin_bottom = 8
	add_theme_stylebox_override("panel", backdrop)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	add_child(body)
	var line := HBoxContainer.new()
	body.add_child(line)
	heading = _label("", 19, Color("#edf4e1"))
	# Header words must not wrap in a one-pixel minimum-width HBox child.
	# Wrap only the instructional body so the welcome card leaves room for the map.
	heading.autowrap_mode = TextServer.AUTOWRAP_OFF
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(heading)
	badge = _label("", 12, Color("#98d3ae"))
	badge.autowrap_mode = TextServer.AUTOWRAP_OFF
	line.add_child(badge)
	objective = _label("", 15, Color("#edf4e1"))
	body.add_child(objective)
	detail = _label("", 13, Color("#bfdbcb"))
	body.add_child(detail)
	feedback = _label("", 13, Color("#f0d299"))
	body.add_child(feedback)
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 7)
	actions.add_theme_constant_override("v_separation", 4)
	body.add_child(actions)
	start = _button("TutorialStart", actions, _start)
	HudShell.style_button(start, "primary")
	locate = _button("TutorialLocate", actions, _locate)
	place = _button("TutorialPlaceFood", actions, _place_food)
	step = _button("TutorialStep", actions, _one_step)
	observe = _button("TutorialObserve", actions, _observe)
	finish = _button("TutorialFinish", actions, _close)
	retry = _button("TutorialRestart", actions, _restart)
	skip = _button("TutorialSkip", actions, _close)
	hide()

func set_font_scale(font_scale: float) -> void:
	for label: Label in [heading, badge, objective, detail, feedback]:
		if is_instance_valid(label):
			label.add_theme_font_size_override("font_size", HudShell.font_pixels(int(label.get_meta("tutorial_font_size")), font_scale))

func _label(text: String, font_size: int, tint: Color) -> Label:
	var result := Label.new()
	result.text = text
	result.set_meta("tutorial_font_size", font_size)
	result.add_theme_font_size_override("font_size", font_size)
	result.add_theme_color_override("font_color", tint)
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return result

func _button(id: String, actions: HFlowContainer, callback: Callable) -> Button:
	var result := Button.new()
	result.name = id
	result.custom_minimum_size.y = 30
	result.pressed.connect(callback)
	actions.add_child(result)
	return result

func show_welcome() -> void:
	if not app.tutorial_active:
		stage = Stage.WELCOME
		note = ""
	show()
	sync()

func sync() -> void:
	if not visible:
		return
	if not app.tutorial_active:
		stage = Stage.WELCOME
		_render()
		return
	if stage <= Stage.PLACE:
		stage = Stage.PLACE if app.selected == FOOD_TILE else Stage.SELECT
	elif stage == Stage.STEP or stage == Stage.OBSERVE:
		var current_tick := _tick()
		var remaining := _stock_on_tile()
		if current_tick == last_observed_tick and remaining != last_observed_food:
			stage = Stage.PLACE if app.selected == FOOD_TILE else Stage.SELECT
			note = _tr("食物格已在同一 Tick 被改動；可以重新放置。", "The deposit was edited without advancing time. You can place food again.")
		elif current_tick > last_observed_tick:
			if stage == Stage.STEP and current_tick > step_from_tick:
				stage = Stage.OBSERVE
				observation_start = current_tick
			if app.mode == 0 and remaining < last_observed_food:
				stage = Stage.DONE
				note = ""
			last_observed_food = remaining
			last_observed_tick = current_tick
	_render()

func _tick() -> int:
	return int(app.ui_snapshot.get("tick", 0))

func _stock_on_tile() -> int:
	var data: PackedInt32Array = app.world.tile_info(FOOD_TILE.x, FOOD_TILE.y)
	return data[3] if data.size() == 4 and data[2] == 1 else 0

func _tr(zh: String, en: String) -> String:
	return app._tr(zh, en)

func _render() -> void:
	# The welcome dock has a fixed width and scrollable height; allow
	# long translated headings to wrap without enlarging the game split.
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if stage == Stage.WELCOME else TextServer.AUTOWRAP_OFF
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	start.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART if extended and stage==Stage.WELCOME else TextServer.AUTOWRAP_OFF
	start.size_flags_horizontal=Control.SIZE_EXPAND_FILL if extended and stage==Stage.WELCOME else Control.SIZE_FILL
	start.custom_minimum_size.x=180 if extended and stage==Stage.WELCOME else 0
	heading.text = _tr("從一個部落開始", "Start with one tribe")
	badge.visible = stage != Stage.WELCOME
	badge.text = _tr("入門 · 可隨時跳過", "GETTING STARTED · OPTIONAL") if stage == Stage.WELCOME else _tr("獨立練習 · %d／4", "PRACTICE WORLD · %d / 4") % clampi(int(stage), 1, 4)
	start.text = _tr("開始練習", "Start practice")
	skip.text = _tr("略過", "Skip") if stage == Stage.WELCOME else _tr("離開練習", "Leave practice")
	locate.text = _tr("定位並選取格子 (8, 7)", "Locate and select (8, 7)")
	place.text = _tr("放置 40 份食物", "Place 40 food")
	step.text = _tr("觀察者：前進 1 Tick", "Observe: step 1 tick")
	observe.text = _tr("繼續觀察 20 Tick", "Observe for 20 ticks")
	finish.text = _tr("完成並返回原世界", "Finish and return")
	retry.text = _tr("重新練習", "Restart practice")
	start.visible = stage == Stage.WELCOME
	skip.visible = stage != Stage.DONE
	locate.visible = stage == Stage.SELECT or stage == Stage.PLACE
	place.visible = stage == Stage.PLACE
	step.visible = stage == Stage.STEP
	observe.visible = stage == Stage.OBSERVE
	observe.disabled = stage == Stage.OBSERVE and _tick() - observation_start >= MAX_OBSERVE_TICKS
	finish.visible = stage == Stage.DONE
	retry.visible = stage == Stage.DONE or (stage == Stage.OBSERVE and observe.disabled)
	feedback.visible = not note.is_empty()
	feedback.text = note
	match stage:
		Stage.WELCOME:
			objective.text = _tr("選地塊、放食物，再看居民怎麼採集。", "Pick a tile, add food, and watch the residents gather it.")
			detail.text = _tr("練習不會改動存檔。也可從「更多 → 教學」重開。", "Practice leaves saves untouched. Reopen it from More → Tutorial.")
		Stage.SELECT:
			objective.text = _tr("1. 選取營地東邊的地塊 (8, 7)。", "1. Pick tile (8, 7), immediately east of the camp.")
			detail.text = _tr("可以直接點地圖，也可用定位按鈕。用滾輪縮放不會改動地圖。", "Click the map or use Locate. Scroll to zoom without changing the map.")
		Stage.PLACE:
			objective.text = _tr("2. 已選取 (8, 7)。試著替部落放一格食物。", "2. Tile (8, 7) selected. Place a food deposit for the tribe.")
			detail.text = _tr("地圖編輯模式會暫停時間。這個按鈕會真的修改練習地圖。", "Map Editor pauses time. The button applies a real edit to the practice map.")
		Stage.STEP:
			objective.text = _tr("3. 切換觀察者，讓練習世界走一小步。", "3. Switch to Observer and advance the practice world once.")
			detail.text = _tr("Tick 是模擬的一小步，不是秒數。觀察者可以推進時間，不會誤改地圖。地塊食物：%d。", "A tick is one simulation step, not one second. Observer advances time without editing the map. Food on tile: %d.") % _stock_on_tile()
		Stage.OBSERVE:
			objective.text = _tr("4. 觀察部落是否取用這格食物。", "4. Watch whether the tribe takes food from the deposit.")
			detail.text = _tr("Tick %d｜地塊剩餘食物 %d。每次前進 20 Tick，可看見實際變化。", "Tick %d | %d food remains on the tile. Advance in 20-tick batches to see what changes.") % [_tick(), _stock_on_tile()]
			if observe.disabled:
				detail.text += _tr(" 目前尚未取用，可重新練習或回原世界。", " Nothing was taken yet. Restart or return to your world.")
		Stage.DONE:
			objective.text = _tr("完成！部落已從這個地塊取用 %d 份食物。", "Done! The tribe took %d food from this tile.") % maxi(0, FOOD_AMOUNT - _stock_on_tile())
			detail.text = _tr("切到「上帝模式」，在「更多 → 世界」開啟首版沙盒。要留進度，到「更多 → 存檔」選「儲存」。", "Switch to God mode and open the sandbox in More → World. To keep progress, use More → Saves → Save.")

func _start() -> void:
	stage = Stage.SELECT
	note = ""
	if not app._enter_tutorial():
		stage = Stage.WELCOME
		note = _tr("未能開啟練習。原世界未變更。", "Practice could not open. Your world is unchanged.")
		_render()
		return
	app._tutorial_switch_mode(1)
	show()
	sync()

func _locate() -> void:
	if not app.tutorial_active:
		return
	app._tutorial_locate(FOOD_TILE)
	sync()

func _place_food() -> void:
	if not app.tutorial_active or stage != Stage.PLACE or app.selected != FOOD_TILE:
		return
	app._tutorial_switch_mode(1)
	var result: Dictionary = app.world.edit_brush(FOOD_TILE.x, FOOD_TILE.y, 0, 4, 1, FOOD_AMOUNT)
	if not result.ok or _stock_on_tile() != FOOD_AMOUNT:
		note = _tr("食物沒有放置成功。請重新定位後再試。", "Food was not placed. Locate the tile and try again.")
		_render()
		return
	stage = Stage.STEP
	step_from_tick = _tick()
	last_observed_food = FOOD_AMOUNT
	last_observed_tick = step_from_tick
	note = _tr("食物已放進練習地圖。", "Food placed on the practice map.")
	app._refresh()
	sync()

func _one_step() -> void:
	if not app.tutorial_active or stage != Stage.STEP:
		return
	app._tutorial_switch_mode(0)
	var before := _tick()
	note = ""
	app._step()
	if _tick() != before + 1:
		note = _tr("未步進。請暫停後再試。", "No step was taken. Pause and try again.")
	sync()

func _observe() -> void:
	if not app.tutorial_active or stage != Stage.OBSERVE or observe.disabled:
		return
	if not app.paused:
		note = _tr("世界正在執行；可直接觀察，或按「暫停」再使用此按鈕。", "Time is already running. Watch it live, or pause before using this button.")
		sync()
		return
	app._tutorial_switch_mode(0)
	var count := mini(OBSERVE_BATCH, MAX_OBSERVE_TICKS - (_tick() - observation_start))
	if count > 0 and app.world.advance_ticks(count) != count:
		note = _tr("世界未完成這次步進。", "The world did not finish this batch.")
	app._refresh()
	sync()

func _restart() -> void:
	if app.tutorial_active:
		app._leave_tutorial()
	_start()

func _close() -> void:
	if app.tutorial_active:
		app._leave_tutorial()
	else:
		app._dismiss_tutorial_welcome()
	hide()
