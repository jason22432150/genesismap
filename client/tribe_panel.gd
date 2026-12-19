extends VBoxContainer
## A role-aware view/controller for P04. All mutations are queued through Rust.
const COMMODITIES_ZH := ["食物", "木材", "石材", "木板"]
const COMMODITIES := ["Food", "Wood", "Stone", "Planks"]
const BUILDINGS_ZH := ["聚落", "倉庫", "工坊"]
const BUILDINGS := ["Settlement", "Warehouse", "Workshop"]
const POLICY_ZH := ["生存補給", "製造工藝", "領地擴張"]
const POLICY := ["Subsistence", "Craft", "Territorial"]
enum Action { HARVEST, BUILD, CRAFT, TRADE, NATION, POLICY }

var app: Control
var roster: OptionButton
var focus: Button
var demo: Button
var view: Label
var form: VBoxContainer
var form_species: OptionButton
var form_count: SpinBox
var found: Button
var camp_label: Label
var actions: VBoxContainer
var action: OptionButton
var harvest_items: HBoxContainer
var harvest_resource: OptionButton
var harvest_count: SpinBox
var build_items: HBoxContainer
var building: OptionButton
var craft_items: HBoxContainer
var craft_batches: SpinBox
var trade_items: VBoxContainer
var trade_target: OptionButton
var give: OptionButton
var get_resource: OptionButton
var give_count: SpinBox
var get_count: SpinBox
var policy_items: HBoxContainer
var policy: OptionButton
var request: Button
var roster_ids: Array[int] = []
var trade_ids: Array[int] = []
var tribe_id := 0
var camps: Array = []

func setup(owner_app: Control) -> void:
	app = owner_app
	add_child(HSeparator.new())
	add_child(app._label(app._tr("03   部落與國家", "03   TRIBES AND NATIONS"), 12, app.MINT))
	var choose: HBoxContainer = app._row(self)
	roster = app._options(choose, [], "TribeRoster")
	roster.item_selected.connect(_select)
	focus = app._button(app._tr("定位", "Locate"), _locate, "LocateTribe")
	choose.add_child(focus)
	view = app._label("", 13, app.MUTED)
	view.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(view)
	demo = app._button(app._tr("開啟雙部落示範", "Load two-tribe demo"), _start_demo, "TribalDemo")
	demo.tooltip_text = app._tr("建立新世界，不覆寫存檔。部落可離線運作。", "Starts a new world without overwriting saves. Tribes run offline.")
	add_child(demo)
	form = VBoxContainer.new()
	add_child(form)
	camp_label = app._label("", 13, app.MUTED)
	form.add_child(camp_label)
	var founders: HBoxContainer = app._row(form)
	form_species = app._options(founders, app.SPECIES_ZH if app.chinese else app.SPECIES, "TribeSpecies")
	form_count = app._number(founders, app._tr("人口", "Size"), 1, 100, 20, "TribePopulation")
	found = app._button(app._tr("在選取地塊建立部落", "Found tribe at selected tile"), _found, "FoundTribe")
	form.add_child(found)

	actions = VBoxContainer.new()
	add_child(actions)
	action = app._options(actions,
		["採集選取地塊", "建築", "製造木板", "部落交易", "嘗試建國", "國家政策"] if app.chinese else
		["Harvest selected tile", "Build", "Craft planks", "Trade with tribe", "Found nation", "Set nation policy"],
		"TribeAction")
	action.item_selected.connect(func(_index: int) -> void: _action_controls())
	harvest_items = app._row(actions)
	harvest_resource = app._options(harvest_items, ["食物", "木材", "石材"] if app.chinese else ["Food", "Wood", "Stone"], "HarvestResource")
	harvest_count = app._number(harvest_items, app._tr("數量", "Units"), 1, 12, 5, "HarvestAmount")
	build_items = app._row(actions)
	building = app._options(build_items, BUILDINGS_ZH if app.chinese else BUILDINGS, "Building")
	craft_items = app._row(actions)
	craft_batches = app._number(craft_items, app._tr("批次", "Batches"), 1, 12, 1, "CraftBatches")
	trade_items = VBoxContainer.new()
	actions.add_child(trade_items)
	var partner: HBoxContainer = app._row(trade_items)
	partner.add_child(app._label(app._tr("對象", "Partner"), 13, app.MUTED))
	trade_target = app._options(partner, [], "TradeTarget")
	var offer: HBoxContainer = app._row(trade_items)
	give = app._options(offer, COMMODITIES_ZH if app.chinese else COMMODITIES, "TradeGive")
	give_count = app._number(offer, app._tr("付出", "Give"), 1, 100, 1, "TradeGiveAmount")
	var ask: HBoxContainer = app._row(trade_items)
	get_resource = app._options(ask, COMMODITIES_ZH if app.chinese else COMMODITIES, "TradeReceive")
	get_resource.select(1)
	get_count = app._number(ask, app._tr("取得", "Get"), 1, 100, 1, "TradeReceiveAmount")
	policy_items = app._row(actions)
	policy = app._options(policy_items, POLICY_ZH if app.chinese else POLICY, "NationPolicy")
	request = app._button(app._tr("送出部落指令", "Send tribal order"), _act, "SendTribeOrder")
	actions.add_child(request)
	roster.add_item(app._tr("尚無部落", "No tribes yet"))
	_action_controls()

func reset_roster() -> void:
	camps = []
	tribe_id = 0
	roster_ids.clear()
	trade_ids.clear()
	roster.clear()
	roster.add_item(app._tr("尚無部落", "No tribes yet"))
	trade_target.clear()

func redraw(tribes: Array) -> void:
	camps = tribes
	var ids: Array[int] = []
	for camp: Dictionary in camps:
		ids.append(int(camp.id))
	if ids != roster_ids:
		roster_ids = ids
		roster.clear()
		for camp: Dictionary in camps:
			roster.add_item(_name(camp))
		if ids.is_empty():
			roster.add_item(app._tr("尚無部落", "No tribes yet"))
	if not ids.has(tribe_id):
		tribe_id = ids[0] if not ids.is_empty() else 0
	roster.select(maxi(0, ids.find(tribe_id)))
	_refresh()

func _name(camp: Dictionary) -> String:
	return "#%d · %s" % [int(camp.id), app._species_name(str(camp.species))]

func _current() -> Dictionary:
	for camp: Dictionary in camps:
		if int(camp.id) == tribe_id:
			return camp
	return {}

func _select(index: int) -> void:
	tribe_id = roster_ids[index] if index >= 0 and index < roster_ids.size() else 0
	_refresh()

func _refresh() -> void:
	var camp := _current()
	var god: bool = app.mode == app.Mode.GOD
	focus.disabled = camp.is_empty()
	form.visible = god
	actions.visible = god and not camp.is_empty()
	demo.disabled = app.mode == app.Mode.OBSERVER or not app.paused
	var chosen: Vector2i = app.selected
	found.disabled = chosen.x < 0
	camp_label.text = (app._tr("出生點 %d,%d", "Camp tile %d,%d") % [chosen.x, chosen.y]) if chosen.x >= 0 else app._tr("先在地圖選取陸地格。", "Select a land tile on the map.")
	if camp.is_empty():
		view.text = app._tr("切換上帝模式建立部落；或開啟雙部落示範。", "Use God mode to found a tribe, or load the two-tribe demo.")
	else:
		var economy: Dictionary = camp.economy
		var stock: Dictionary = economy.stock
		var heading: String = app._tr("營地 %d,%d｜居民 %d", "Camp %d,%d | Members %d") % [int(camp.x), int(camp.y), int(camp.members)]
		var storage: String = app._tr("食物 %d　木材 %d　石材 %d　木板 %d", "Food %d  Wood %d  Stone %d  Planks %d") % [stock.food, stock.wood, stock.stone, stock.planks]
		var built := PackedStringArray()
		var building_labels := BUILDINGS_ZH if app.chinese else BUILDINGS
		for j in range(3):
			if economy.get(["settlement", "warehouse", "workshop"][j], false):
				built.append(building_labels[j])
		var structures: String = ", ".join(built) if not built.is_empty() else app._tr("尚無建築", "No buildings")
		var stage: String = app._tr("部落階段", "Tribal stage")
		if economy.nation != null:
			var nation: Dictionary = economy.nation
			var policy_keys := ["subsistence", "craft", "territorial"]
			var pi := policy_keys.find(str(nation.policy))
			var policy_name: String = (POLICY_ZH if app.chinese else POLICY)[pi] if pi >= 0 else str(nation.policy)
			var t: Dictionary = nation.territory
			var tiles := (int(t.max_x) - int(t.min_x) + 1) * (int(t.max_y) - int(t.min_y) + 1)
			stage = app._tr("國家｜%s｜領地 %d 格", "Nation | %s | Territory %d tiles") % [policy_name, tiles]
		view.text = "\n".join([heading, storage, structures, stage])
	var partners: Array[int] = []
	for other: Dictionary in camps:
		if int(other.id) != tribe_id:
			partners.append(int(other.id))
	if partners != trade_ids:
		trade_ids = partners
		trade_target.clear()
		for other: Dictionary in camps:
			if int(other.id) != tribe_id:
				trade_target.add_item(_name(other))
	_action_controls()

func _action_controls() -> void:
	var current := action.selected
	harvest_items.visible = current == Action.HARVEST
	build_items.visible = current == Action.BUILD
	craft_items.visible = current == Action.CRAFT
	trade_items.visible = current == Action.TRADE
	policy_items.visible = current == Action.POLICY
	request.disabled = tribe_id == 0 or (current == Action.HARVEST and app.selected.x < 0) or (current == Action.TRADE and trade_ids.is_empty())

func _locate() -> void:
	var camp := _current()
	if camp.is_empty():
		return
	var p := Vector2i(int(camp.x), int(camp.y))
	app.follow_id = 0
	app.selected = p
	app.region = (p - Vector2i.ONE * (app.EDGE >> 1)).clamp(Vector2i.ZERO, app._region_limit())
	app._refresh()

func _start_demo() -> void:
	if app.mode == app.Mode.OBSERVER or not app.paused or not app.world.begin_tribal_demo():
		return
	app._set_mode(app.Mode.OBSERVER)
	app._after_world_change()
	app.message = app._tr("已開啟雙部落示範。按「執行」觀察離線經濟與建國。", "Two-tribe demo loaded. Press Run to observe offline economy and nation formation.")
	app._update_readout()

func _found() -> void:
	if app.mode != app.Mode.GOD or app.selected.x < 0:
		return
	_submit(app.world.queue_tribe(form_species.selected, int(form_count.value), app.selected.x, app.selected.y),
		"tribe_founded")

func _act() -> void:
	if app.mode != app.Mode.GOD or tribe_id == 0:
		return
	var accepted := false
	match action.selected:
		Action.HARVEST:
			if app.selected.x >= 0:
				accepted = app.world.queue_tribe_harvest(tribe_id, app.selected.x, app.selected.y, harvest_resource.selected, int(harvest_count.value))
		Action.BUILD:
			accepted = app.world.queue_tribe_build(tribe_id, building.selected)
		Action.CRAFT:
			accepted = app.world.queue_tribe_craft(tribe_id, int(craft_batches.value))
		Action.TRADE:
			if trade_target.selected >= 0 and trade_target.selected < trade_ids.size():
				accepted = app.world.queue_tribe_trade(tribe_id, trade_ids[trade_target.selected], give.selected, int(give_count.value), get_resource.selected, int(get_count.value))
		Action.NATION:
			accepted = app.world.request_nation(tribe_id)
		Action.POLICY:
			accepted = app.world.set_tribe_policy(tribe_id, policy.selected)
	_submit(accepted, ["harvested", "built", "crafted", "traded", "founded", "policy_changed"][action.selected])

func _submit(accepted: bool, hint: String) -> void:
	if not accepted:
		app.message = app._tr("核心未接受指令。請檢查出生點、參數或目前模式。", "Core rejected the request. Check the tile, parameters, or active mode.")
	elif app.paused:
		var next := int(app.ui_snapshot.tick) + 1
		app._step()
		var result: Array = JSON.parse_string(app.world.last_events_json())
		app.message = app._tr("核心已處理指令，請查看部落狀態。", "The core processed the order; check the tribe readout.")
		for event: Dictionary in result:
			if int(event.get("tick", 0)) != next:
				continue
			var kind: Dictionary = event.get("kind", {})
			if hint == "tribe_founded":
				if kind.get("type") == hint:
					tribe_id = int(kind.id)
					app.message = app._tr("部落已建立。", "Tribe founded.")
					app._refresh()
					break
				if kind.get("type") == "rejected":
					app.message = app._tr("建立部落遭拒：%s", "Tribe creation denied: %s") % _reason(str(kind.get("reason", "")))
					break
			elif kind.get("type") == "economy":
				var order: Dictionary = kind.event
				if order.get("type") == "rejected":
					var denied: Dictionary = order.action
					var code: String = ["harvest", "build", "craft", "trade", "found_nation", "set_policy"][action.selected]
					if int(denied.get("tribe_id", denied.get("from", 0))) == tribe_id and denied.get("type") == code:
						app.message = app._tr("部落指令遭拒：%s", "Tribal order denied: %s") % _reason(str(order.reason))
						break
				elif order.get("type") == hint and int(order.get("tribe_id", order.get("from", 0))) == tribe_id:
					app.message = app._tr("部落指令已完成。", "Tribal order completed.")
					break
	else:
		app.message = app._tr("指令已排入下一 Tick；尚未執行。", "Queued for the next tick; not yet executed.")
	app._update_readout()

func _reason(raw: String) -> String:
	var zh := {
		"not_enough_stock": "庫存不足", "not_enough_deposit": "地塊資源不足",
		"no_worker": "附近沒有可工作的部落成員", "population_too_small": "部落人口不足",
		"missing_building": "缺少前置建築", "already_built": "建築已存在",
		"already_nation": "已建立國家", "no_nation": "尚未建國",
		"territory_conflict": "領地重疊", "wrong_location": "地塊不通行或不在工作範圍",
		"inventory_full": "庫存容量不足", "unchanged_policy": "政策未變動",
		"population_limit": "世界人口已達上限", "occupied_home": "出生點已有部落",
	}
	return zh.get(raw, raw) if app.chinese else raw.replace("_", " ").capitalize()
