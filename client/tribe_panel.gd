extends VBoxContainer
## A role-aware view/controller for P04. All mutations are queued through Rust.
const COMMODITIES_ZH := ["食物", "木材", "石材", "木板"]
const COMMODITIES := ["Food", "Wood", "Stone", "Planks"]
const BUILDINGS_ZH := ["聚落", "倉庫", "工坊", "住宅"]
const BUILDINGS := ["Settlement", "Warehouse", "Workshop", "Residence"]
const EXPANSION_CHECK_MS := 500
const POLICY_ZH := ["生存補給", "製造工藝", "領地擴張"]
const POLICY := ["Subsistence", "Craft", "Territorial"]
enum Action { HARVEST, BUILD, CRAFT, TRADE, NATION, POLICY }

var app: Control
var roster: OptionButton
var focus: Button
var demo: Button
var view: Label
var expansion_note: Label
var _expansion_checked_at := -EXPANSION_CHECK_MS
var _expansion_checked_tribe := 0
var _expansion_checked_world := 0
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
var building_tip: Label
var building_preview: Dictionary = {}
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
var build_panel := false
var last_economy_action := Action.HARVEST
var panel_heading: Label
var hazard_options: VBoxContainer
var disease_toggle: CheckButton
var famine_toggle: CheckButton
var crop_expand: CheckButton
var crop_box: VBoxContainer
var crop_custom: VBoxContainer
var crop_mode: OptionButton
var crop_seed: SpinBox
var crop_cycles: SpinBox
var crop_harvest: SpinBox
var crop_feedback: Label
var crop_key: Array = []
var demolish_button: Button
var demolition_dialog: ConfirmationDialog
var demolition_key: Array = []
var demolition_feedback: Label
var market_expand: CheckButton
var market_box: VBoxContainer
var tax_mode: OptionButton
var tax_rate: SpinBox
var tax_apply: Button
var policy_mode: OptionButton
var market_feedback: Label
var market_key: Array = []

func setup(owner_app: Control) -> void:
	app = owner_app
	panel_heading = app._label(app._tr("部落與國家", "Tribes and nations"), 16, app.MINT)
	add_child(panel_heading)
	var choose: HBoxContainer = app._row(self)
	roster = app._options(choose, [], "TribeRoster")
	roster.item_selected.connect(_select)
	focus = app._button(app._tr("定位", "Locate"), _locate, "LocateTribe")
	choose.add_child(focus)
	view = app._label("", 13, app.MUTED)
	view.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(view)
	hazard_options = VBoxContainer.new()
	add_child(hazard_options)
	disease_toggle = CheckButton.new()
	disease_toggle.text = app._tr("疾病模擬", "Disease simulation")
	disease_toggle.name = "EconomicDisease"
	famine_toggle = CheckButton.new()
	famine_toggle.text = app._tr("飢荒模擬", "Famine simulation")
	famine_toggle.name = "EconomicFamine"
	hazard_options.add_child(disease_toggle)
	hazard_options.add_child(famine_toggle)
	disease_toggle.toggled.connect(_hazards_changed)
	famine_toggle.toggled.connect(_hazards_changed)
	hazard_options.hide()
	crop_expand = CheckButton.new()
	crop_expand.text = app._tr("作物設定（下次播種）", "Crop plan (next sowing)")
	crop_expand.name = "EconomicCropExpand"
	add_child(crop_expand)
	crop_box = VBoxContainer.new()
	add_child(crop_box)
	crop_mode = app._options(crop_box, [app._tr("自動選擇", "Automatic"), app._tr("穀物", "Grain"), app._tr("根莖", "Roots"), app._tr("果樹", "Orchard"), app._tr("自訂", "Custom")], "EconomicCropMode")
	crop_custom = VBoxContainer.new()
	crop_box.add_child(crop_custom)
	crop_seed = app._number(crop_custom, app._tr("種子糧食", "Seed food"), 1, 4, 2, "EconomicCropSeed")
	crop_cycles = app._number(crop_custom, app._tr("工作週期", "Work cycles"), 3, 8, 4, "EconomicCropGrowth")
	crop_harvest = app._number(crop_custom, app._tr("收成糧食", "Harvest food"), 2, 20, 8, "EconomicCropHarvest")
	crop_feedback = app._label("", 13, app.MUTED)
	crop_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	crop_box.add_child(crop_feedback)
	crop_box.add_child(app._button(app._tr("套用下次播種", "Apply next sowing"), _crop_apply, "EconomicCropApply"))
	crop_mode.item_selected.connect(func(_index: int) -> void: crop_custom.visible = crop_mode.selected == 4)
	crop_expand.toggled.connect(func(value: bool) -> void: crop_box.visible = value and crop_expand.visible)
	crop_expand.hide()
	crop_box.hide()
	crop_custom.hide()
	demolish_button = app._button(app._tr("拆除選定建築…", "Demolish selected building…"), _demolition_preview, "EconomicDemolish")
	add_child(demolish_button)
	demolish_button.hide()
	demolition_feedback = app._label("",13,app.MUTED)
	demolition_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(demolition_feedback)
	demolition_feedback.hide()
	demolition_dialog = ConfirmationDialog.new()
	demolition_dialog.title = app._tr("確認拆除", "Confirm demolition")
	demolition_dialog.ok_button_text = app._tr("確定拆除", "Demolish")
	demolition_dialog.cancel_button_text = app._tr("取消", "Cancel")
	demolition_dialog.confirmed.connect(_demolition_commit)
	demolition_dialog.canceled.connect(func() -> void: demolition_key.clear())
	add_child(demolition_dialog)
	market_expand=CheckButton.new()
	market_expand.text=app._tr("財政與市場制度","Fiscal & market policy")
	market_expand.name="EconomicMarketExpand"
	add_child(market_expand)
	market_box=VBoxContainer.new()
	add_child(market_box)
	market_box.add_child(app._label(app._tr("國家稅率","National tax"),13,app.MUTED))
	tax_mode=app._options(market_box,[app._tr("自治政策","Autonomous"),app._tr("自訂稅率","Custom rate")],"EconomicTaxMode")
	tax_rate=app._number(market_box,app._tr("稅率（%）","Tax (%)"),0,20,5,"EconomicTaxRate")
	tax_rate.step=0.25
	tax_apply=app._button(app._tr("套用稅率","Apply tax"),_market_apply_tax,"EconomicTaxApply")
	market_box.add_child(tax_apply)
	tax_mode.item_selected.connect(func(_index: int)->void: tax_rate.editable=tax_mode.selected==1)
	market_box.add_child(app._label(app._tr("跨部落交易規則","Cross-tribe trade policy"),13,app.MUTED))
	policy_mode=app._options(market_box,[app._tr("自治政策","Autonomous"),app._tr("開放","Open"),app._tr("許可管制","Licensed"),app._tr("禁運","Embargo")],"EconomicPolicyMode")
	market_box.add_child(app._button(app._tr("套用市場規則","Apply policy"),_market_apply_policy,"EconomicPolicyApply"))
	market_feedback=app._label("",13,app.MUTED)
	market_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	market_box.add_child(market_feedback)
	market_expand.toggled.connect(func(value:bool)->void:market_box.visible=value and market_expand.visible)
	market_expand.hide()
	market_box.hide()
	expansion_note = app._label("", 13, app.MUTED)
	expansion_note.name = "TribeResidentialStatus"
	expansion_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	expansion_note.hide()
	add_child(expansion_note)
	expansion_note.visibility_changed.connect(_refresh_expansion)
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
	action.item_selected.connect(_change_action)
	harvest_items = app._row(actions)
	harvest_resource = app._options(harvest_items, ["食物", "木材", "石材"] if app.chinese else ["Food", "Wood", "Stone"], "HarvestResource")
	harvest_count = app._number(harvest_items, app._tr("數量", "Units"), 1, 12, 5, "HarvestAmount")
	build_items = app._row(actions)
	var labels: Array[String] = []
	var building_names := BUILDINGS_ZH if app.chinese else BUILDINGS
	for i in building_names.size():
		var extent: Vector2i = app.world.building_dimensions(i)
		labels.append("%s · %d×%d" % [building_names[i], extent.x, extent.y])
	building = app._options(build_items, labels, "Building")
	building.item_selected.connect(func(_index: int) -> void: _action_controls())
	building_tip = app._label("", 13, app.MUTED)
	building_tip.name = "BuildFootprintHint"
	building_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	actions.add_child(building_tip)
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
	_expansion_checked_tribe = 0
	_expansion_checked_world = 0
	expansion_note.text = ""
	expansion_note.hide()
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
	form.visible = god and not build_panel
	actions.visible = god and not camp.is_empty()
	view.visible = not build_panel or camp.is_empty()
	var hazards: Variant = app.ui_snapshot.get("economic_hazards")
	hazard_options.visible = god and not build_panel and hazards is Dictionary
	crop_expand.visible = god and not build_panel and hazards is Dictionary and not camp.is_empty()
	crop_box.visible = crop_expand.visible and crop_expand.button_pressed
	var selected_building: Dictionary = app.occupied_buildings.get(app.selected,{})
	demolish_button.visible = crop_expand.visible and not selected_building.is_empty() and int(selected_building.tribe_id)==tribe_id
	if not demolish_button.visible: demolition_feedback.hide()
	market_expand.visible=crop_expand.visible and bool(camp.get("economy",{}).get("settlement",false))
	market_box.visible=market_expand.visible and market_expand.button_pressed
	var local_market: Variant=camp.get("market")
	var tax_override: Variant=local_market.get("tax_override") if local_market is Dictionary else null
	var policy_override: Variant=local_market.get("policy_override") if local_market is Dictionary else null
	var key := [str(app.ui_snapshot.get("seed","")),tribe_id,tax_override,policy_override]
	if market_key != key:
		market_key=key
		tax_mode.select(1 if tax_override != null else 0)
		tax_rate.value=float(tax_override)/100.0 if tax_override != null else 5.0
		policy_mode.select(["","open","licensed","embargo"].find(str(policy_override) if policy_override != null else ""))
	tax_apply.disabled=not camp.get("economy",{}).get("nation") is Dictionary
	tax_mode.disabled=tax_apply.disabled
	tax_rate.editable=not tax_apply.disabled and tax_mode.selected==1


	var crop_industry: Variant = camp.get("industry")
	var plan: Variant = crop_industry.get("crop_plan") if crop_industry is Dictionary else null
	var next_crop_key := [str(app.ui_snapshot.get("seed","")), tribe_id, plan]
	if crop_key != next_crop_key:
		crop_key = next_crop_key
		var kind: String = str(plan.get("kind","")) if plan is Dictionary else ""
		crop_mode.select(["", "grain", "root", "orchard", "custom"].find(kind))
		if plan is Dictionary:
			crop_seed.value = int(plan.seed_food)
			crop_cycles.value = int(plan.growth_steps)
			crop_harvest.value = int(plan.harvest_food)
		crop_custom.visible = crop_mode.selected == 4
	if hazards is Dictionary:
		disease_toggle.set_pressed_no_signal(bool(hazards.disease))
		famine_toggle.set_pressed_no_signal(bool(hazards.famine))
	expansion_note.visible = not build_panel and not camp.is_empty()
	panel_heading.visible = not build_panel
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
		var equipment: Dictionary = economy.get("equipment", {})
		var housing: String = app._tr("獨立住宅 %d 棟｜休息名額 %d／%d", "Residences %d | Resting slots %d/%d") % [
			int(camp.get("residence_count", 0)), int(economy.get("lodging_used", 0)),
			int(camp.get("lodging_capacity", 0))]
		var autonomy: String = app._tr("工作裝備 %d｜巡守裝備 %d", "Work gear %d | Guard gear %d") % [
			int(equipment.get("work_kits", 0)), int(equipment.get("guard_kits", 0))]
		var stage: String = app._tr("部落階段", "Tribal stage")
		if economy.nation != null:
			var nation: Dictionary = economy.nation
			var policy_keys := ["subsistence", "craft", "territorial"]
			var pi := policy_keys.find(str(nation.policy))
			var policy_name: String = (POLICY_ZH if app.chinese else POLICY)[pi] if pi >= 0 else str(nation.policy)
			var t: Dictionary = nation.territory
			var tiles := (int(t.max_x) - int(t.min_x) + 1) * (int(t.max_y) - int(t.min_y) + 1)
			stage = app._tr("國家｜%s｜領地 %d 格", "Nation | %s | Territory %d tiles") % [policy_name, tiles]
		view.text = "\n".join([heading, storage, structures, housing, autonomy, stage]) + _economic_summary(camp)
	_refresh_expansion()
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

func _market_apply_tax() -> void:
	var rate: int=roundi(tax_rate.value*100.0) if tax_mode.selected==1 else -1
	var accepted: bool=app.mode==app.Mode.GOD and app.world.set_economic_tax(tribe_id,rate)
	market_feedback.text=app._tr("稅率已套用。","Tax applied.") if accepted else app._tr("需成立國家且稅率為 0～20%。","Requires a nation and tax of 0–20%.")
	if accepted: app._refresh()

func _market_apply_policy() -> void:
	var accepted: bool=app.mode==app.Mode.GOD and app.world.set_economic_market_policy(tribe_id,policy_mode.selected-1)
	market_feedback.text=app._tr("市場制度已套用。","Market policy applied.") if accepted else app._tr("市場制度無效。","Invalid market policy.")
	if accepted: app._refresh()

func _demolition_reason(error: String) -> String:
	var labels := {
		"protected_settlement": [ "營地與主聚落受保護。", "The central settlement is protected." ],
		"occupied_structure": [ "建築內仍有居民。", "Residents are still inside." ],
		"warehouse_required": [ "國家或在途交易仍需使用倉庫。", "The nation or active trade requires the warehouse." ],
		"workshop_has_equipment": [ "工坊仍有設備。", "The workshop still holds equipment." ],
		"inventory_or_lodging": [ "拆除會造成庫存或住宿容量不足。", "Demolition would leave insufficient stock or lodging capacity." ],
		"disconnected_structure": [ "拆除會使其他建築失去連接。", "Demolition would disconnect other buildings." ],
		"preview_changed": [ "地圖或選取建築已改變，請重新確認。", "The map or building changed. Confirm again." ],
		"unauthorized": [ "只有上帝模式可以拆除。", "Demolition requires God mode." ],
	}
	var message: Array = labels.get(error, [ "無法拆除目前建築。", "This building cannot be demolished." ])
	return str(message[0 if app.chinese else 1])

func _demolition_preview() -> void:
	var item: Dictionary = app.occupied_buildings.get(app.selected,{})
	if app.mode != app.Mode.GOD or item.is_empty() or int(item.tribe_id)!=tribe_id: return
	var rect: Rect2i = item.rect
	var kind := ["settlement","warehouse","workshop","residence"].find(str(item.kind))
	var reason: String = app.world.preview_economic_demolition(tribe_id,rect.position.x,rect.position.y)
	if not reason.is_empty():
		demolition_feedback.text = _demolition_reason(reason)
		demolition_feedback.show()
		return
	demolition_key = [tribe_id,rect.position.x,rect.position.y,kind,app.world.overview_revision()]
	demolition_dialog.dialog_text = app._tr("確認拆除 # %d 的%s（%d,%d）？不會退還建材。", "Demolish tribe #%d %s (%d,%d)? Materials are not refunded.") % [tribe_id,(BUILDINGS_ZH if app.chinese else BUILDINGS)[kind],rect.position.x,rect.position.y]
	demolition_dialog.popup_centered()

func _demolition_commit() -> void:
	if demolition_key.size()!=5: return
	var key := demolition_key.duplicate()
	demolition_key.clear()
	var reason: String = app.world.demolish_economic_building(key[0],key[1],key[2],key[3],key[4])
	demolition_feedback.text = app._tr("建築已拆除。", "Building demolished.") if reason.is_empty() else _demolition_reason(reason)
	demolition_feedback.show()
	if reason.is_empty(): app._refresh()

func _crop_apply() -> void:
	var accepted: bool = app.mode == app.Mode.GOD and app.world.set_economic_crop(tribe_id, crop_mode.selected - 1, int(crop_seed.value), int(crop_cycles.value), int(crop_harvest.value))
	crop_feedback.text = app._tr("已儲存，下次播種生效。", "Saved for next sowing.") if accepted else app._tr("設定無效：收成不得超過種子加兩倍工作週期。", "Invalid: harvest cannot exceed seed plus twice the work cycles.")
	if accepted:
		app._refresh()

func _hazards_changed(_enabled: bool) -> void:
	if app.mode != app.Mode.GOD or not app.world.set_economic_hazards(disease_toggle.button_pressed, famine_toggle.button_pressed):
		_refresh()

func _economic_summary(camp: Dictionary) -> String:
	var lines := PackedStringArray()
	var org_names := {"merchant_cooperative":app._tr("商人合作社","Merchant cooperative"),"artisan_guild":app._tr("工匠公會","Artisan guild"),"chamber_of_commerce":app._tr("商會","Chamber of commerce")}
	var industry: Variant = camp.get("industry")
	if industry is Dictionary:
		lines.append(app._tr("產業與民生", "Industry & livelihood"))
		var farm: Variant = industry.get("farm")
		if farm is Dictionary:
			var recipe: Dictionary = farm.get("recipe", {"kind":"grain","growth_steps":4})
			var crop_names := {"grain":app._tr("穀物","Grain"),"root":app._tr("根莖","Roots"),"orchard":app._tr("果樹","Orchard"),"custom":app._tr("自訂作物","Custom crop")}
			lines.append(app._tr("農田 (%d,%d)｜%s %d／%d", "Farm (%d,%d) | %s %d/%d") % [farm.position[0], farm.position[1], crop_names.get(str(recipe.kind),str(recipe.kind)), farm.growth,recipe.growth_steps])
		var herd: Variant = industry.get("herd")
		if herd is Dictionary:
			lines.append(app._tr("畜群 %d 隻", "Livestock %d") % int(herd.count))
		lines.append(app._tr("累計收成 %d｜肉類 %d｜患病 %d", "Harvest %d | Meat %d | Ill %d") % [industry.harvested_food, industry.slaughtered_food, industry.sick_count])
		var production: Variant = industry.get("production")
		if production is Dictionary:
			lines.append(app._tr("加工木板 %d（木材 %d／石材 %d）", "Planks %d (wood %d / stone %d)") % [production.planks, production.wood_for_planks,production.get("stone_for_planks",0)])
			lines.append(app._tr("製造工具 %d｜運具 %d｜道路 %d", "Tools %d | Carts %d | Roads %d") % [int(production.work_kits) + int(production.guard_kits), production.transport_tools, production.roads_built])
		for condition: Dictionary in industry.get("building_conditions",[]):
			var kind := ["settlement","warehouse","workshop","residence"].find(str(condition.building))
			if kind >= 0:
				lines.append(app._tr("%s (%d,%d)｜耐久 %d%%｜等級 %d", "%s (%d,%d) | Condition %d%% | Level %d") % [(BUILDINGS_ZH if app.chinese else BUILDINGS)[kind], condition.position[0],condition.position[1],condition.durability,condition.level])
		if bool(industry.famine):
			lines.append(app._tr("當前發生飢荒", "Famine in progress"))
	var industry_records: Variant = camp.get("industry_history")
	if industry_records is Array and not industry_records.is_empty():
		lines.append(app._tr("近期產業紀錄", "Recent industry records"))
		var names := {
			"sowed": ["播種","Sowed"], "harvested": ["收成","Harvested"], "farm_lost": ["農田失效","Farm lost"],
			"pasture_lost": ["牧場失效","Pasture lost"], "captured": ["捕獲活體","Animal captured"],
			"herd_born": ["畜群繁衍","Livestock born"], "herd_slaughtered": ["畜群產肉","Livestock harvested"],
			"herd_fed": ["餵養畜群","Livestock fed"], "famine_started": ["飢荒開始","Famine started"],
			"famine_ended": ["飢荒結束","Famine ended"], "sickened": ["居民患病","Resident ill"], "recovered": ["居民康復","Resident recovered"],
			"building_repaired": ["建築修復","Building repaired"], "building_reinforced": ["建築強化","Building reinforced"], "building_demolished": ["建築已拆除","Building demolished"]
		}
		for record: Dictionary in industry_records.slice(0,3):
			var title: Array = names.get(str(record.kind),[str(record.kind),str(record.kind)])
			lines.append("T%d · %s · (%d,%d) · %d" % [record.tick,title[0 if app.chinese else 1],record.position[0],record.position[1],record.amount])
	var market: Variant = camp.get("market")
	if market is Dictionary:
		lines.append(app._tr("市場與國庫", "Market & treasury"))
		lines.append(app._tr("成交 %d 筆｜已發行 %d｜銀行 %d", "Trades %d | Issued %d | Bank %d") % [market.completed_trades, market.issued, market.bank])
		var own_currency := str(int(camp.id))
		var treasury: Dictionary = market.treasury
		lines.append(app._tr("本國國庫 %d｜稅率 %.1f%%", "Own treasury %d | Tax %.1f%%") % [int(treasury.get(own_currency, 0)), float(market.tax_basis_points) / 100.0])
		var policy_names := {"open":app._tr("開放","Open"),"licensed":app._tr("許可管制","Licensed"),"embargo":app._tr("禁運","Embargo")}
		lines.append(app._tr("市場制度：%s","Market policy: %s") % policy_names.get(str(market.get("market_policy","open")),""))
		for org: Dictionary in market.get("organizations",[]):
			var holdings: Dictionary=org.stock
			var funds: Dictionary=org.funds
			lines.append(app._tr("%s｜%d 人｜庫存 %d｜資金 %d｜交易 %d","%s | %d members | Stock %d | Funds %d | Trades %d") % [org_names.get(str(org.kind),str(org.kind)),org.members,int(holdings.food)+int(holdings.wood)+int(holdings.stone)+int(holdings.planks),int(funds.get(own_currency,0)),org.transactions])
			var process: Variant=org.get("process")
			if process is Dictionary:
				lines.append(app._tr("改良製程：木材 %d＋石材 %d → 木板 %d","Improved process: Wood %d + Stone %d → Planks %d") % [process.wood,process.stone,process.planks])
		var loan: Variant = market.get("loan")
		if loan is Dictionary:
			lines.append(app._tr("待償貸款 %d", "Outstanding loan %d") % (int(loan.principal) + int(loan.interest)))
	var shipments: Variant = camp.get("shipments")
	if shipments is Array and not shipments.is_empty():
		lines.append(app._tr("運輸中 %d 筆", "Active shipments %d") % shipments.size())
		for shipment: Dictionary in shipments:
			var cargo: Dictionary = shipment.cargo
			var item_index := ["food", "wood", "stone", "planks"].find(str(cargo.item))
			var label: String = (COMMODITIES_ZH if app.chinese else COMMODITIES)[item_index] if item_index >= 0 else str(cargo.item)
			var status: String = app._tr("退回中", "Returning") if bool(shipment.returning) else app._tr("運送中", "In transit")
			var route_names := {"regional":app._tr("區域","Regional"),"international":app._tr("國際","International"),"unlicensed":app._tr("未許可交易","Unlicensed")}
			status += " · "+str(route_names.get(str(shipment.get("market_route","")),""))
			lines.append("%s · %s ×%d · #%d → #%d" % [status, label, cargo.count, cargo.owner, cargo.receiver])
	var recent: Variant = camp.get("market_history")
	if recent is Array and not recent.is_empty():
		lines.append(app._tr("近期市場紀錄", "Recent market records"))
		var labels := {
			"provisioned": ["行程補給", "Travel provisions"], "dispatched": ["派送", "Dispatched"], "delivered": ["交付", "Delivered"],
			"returning": ["取消並返程", "Returning"], "returned": ["退回", "Returned"],
			"cargo_lost": ["貨物損失", "Cargo lost"], "currency_issued": ["發行貨幣", "Currency issued"],
			"tax_collected": ["收稅", "Tax collected"], "wage_paid": ["發薪", "Wage paid"],
			"bank_deposit": ["銀行存款", "Bank deposit"], "loan_issued": ["貸款", "Loan issued"],
			"loan_repaid": ["還款", "Loan repaid"], "loan_overdue": ["債務逾期", "Loan overdue"],
			"exchange": ["外匯交換", "Currency exchange"], "estate_transferred": ["遺產入庫", "Estate transferred"], "relief_funded": ["國庫撥付救濟", "Treasury funds relief"], "road_built": ["築路", "Road built"], "road_lost": ["道路失效", "Road lost"], "transport_built": ["製造運具", "Transport built"], "transport_material": ["運具材料", "Transport materials"], "organization_founded": ["成立組織","Organization founded"], "organization_bought": ["組織採購","Organization bought"], "organization_sold": ["組織販售","Organization sold"], "organization_processed": ["公會加工","Guild production"], "organization_input": ["製程耗材","Process inputs"], "organization_invented": ["研發新製程","Process innovation"], "organization_leader_changed": ["組織改選","Organization leadership"], "organization_fee": ["商會費用","Chamber fee"], "tax_rate_changed": ["稅率改革","Tax change"], "market_policy_changed": ["市場規則改革","Market policy change"], "unlicensed_dispatched": ["未許可交易出發","Unlicensed dispatch"], "unlicensed_intercepted": ["未許可貨運取消","Unlicensed interception"]
		}
		for record: Dictionary in recent:
			var title: Array = labels.get(str(record.kind), [str(record.kind), str(record.kind)])
			var detail: String = "T%d · %s · #%d → #%d · %d" % [record.tick, title[0 if app.chinese else 1], record.from, record.to, record.amount]
			var paid: Variant=record.get("consideration")
			if paid != null: detail += app._tr("｜支付 %d"," | Paid %d") % int(paid)
			if record.get("organization") != null: detail += " · "+str(org_names.get(str(record.organization),str(record.organization)))
			lines.append(detail)
	return "\n\n" + "\n".join(lines) if not lines.is_empty() else ""

func _refresh_expansion() -> void:
	# Some reasons require the native planner to check candidate squares. Request
	# one selected tribe only when its message is actually visible; faster game
	# speeds must not turn this into a second economy pass.
	if not expansion_note.is_visible_in_tree() or tribe_id == 0 or not is_instance_valid(app.world):
		return
	var now := Time.get_ticks_msec()
	var world_id: int = app.world.get_instance_id()
	if tribe_id == _expansion_checked_tribe and world_id == _expansion_checked_world \
			and now - _expansion_checked_at < EXPANSION_CHECK_MS and not expansion_note.text.is_empty():
		return
	_expansion_checked_tribe = tribe_id
	_expansion_checked_world = world_id
	_expansion_checked_at = now
	var reason: String = app.world.residential_status(tribe_id)
	var translated: String
	match reason:
		"needs_settlement":
			translated = app._tr("先建立聚落，才會增建住宅。", "The tribe needs a settlement before it can add houses.")
		"ecology_disabled", "no_residents":
			translated = app._tr("目前未進行自治擴建。請檢查自然生態與部落人口。", "Expansion is inactive. Check wild resources and tribal population.")
		"enough_housing":
			translated = app._tr("目前休息名額足夠。", "There is enough space for the residents to rest.")
		"needs_materials":
			translated = app._tr("等待木材、石材。讓居民採集，或補充附近可採資源。", "Waiting for wood and stone. Let residents gather, or add nearby sources.")
		"needs_worker":
			translated = app._tr("等待空地附近有能工作的住民。讓村民靠近，並確保有食物和休息。", "Waiting for a worker near a free site. Let residents approach with food and rest.")
		"no_suitable_plot":
			translated = app._tr("附近沒有可用的 2×2 陸地。請保留平坦、無占用的空地。", "No clear 2×2 site nearby. Leave some level, unoccupied land.")
		"paused_for_food":
			translated = app._tr("先補充糧食，再增建住宅。", "Food comes first. Housing expansion can resume after supplies improve.")
		"ready":
			translated = app._tr("條件已齊，執行後居民會依規則選地建造。", "Ready. When time advances, residents can choose a site and build.")
		"residence_limit":
			translated = app._tr("已達部落住宅上限。", "This tribe has reached its residence limit.")
		_:
			translated = app._tr("等待部落評估。", "Awaiting the tribe’s decision.")
	expansion_note.text = app._tr("住宅擴建：%s", "Housing expansion: %s") % translated
	expansion_note.tooltip_text = expansion_note.text


func set_build_panel(enabled: bool) -> void:
	if build_panel == enabled:
		return
	build_panel = enabled
	action.visible = not build_panel
	if build_panel:
		if action.selected != Action.BUILD:
			last_economy_action = action.selected
		action.select(Action.BUILD)
	else:
		action.select(last_economy_action)
	_refresh()

func _change_action(index: int) -> void:
	if index == Action.BUILD and not build_panel:
		app._show_hud_section("build")
		return
	if not build_panel:
		last_economy_action = index
	_action_controls()

func is_choosing_footprint() -> bool:
	return build_panel and action != null and action.selected == Action.BUILD and tribe_id > 0 and app.mode == app.Mode.GOD and not app.tutorial_active

func _action_controls() -> void:
	var current := action.selected
	harvest_items.visible = current == Action.HARVEST
	build_items.visible = current == Action.BUILD
	craft_items.visible = current == Action.CRAFT
	trade_items.visible = current == Action.TRADE
	policy_items.visible = current == Action.POLICY
	request.disabled = tribe_id == 0 or (current == Action.HARVEST and app.selected.x < 0) or (current == Action.TRADE and trade_ids.is_empty())
	var choose := is_choosing_footprint()
	building_tip.visible = choose
	building_preview = {}
	if not choose:
		app._set_build_preview(Rect2i(), false)
		return
	var tile: Vector2i = app.selected
	var extent: Vector2i = app.world.building_dimensions(building.selected)
	var instruction: String = app._tr("選建築的左上角（%d×%d 格）。", "Choose the upper-left tile (%d×%d).") % [extent.x, extent.y]
	if tile.x < 0 or extent.x <= 0:
		building_tip.text = instruction
		request.disabled = true
		app._set_build_preview(Rect2i(), false)
		return
	building_preview = app.world.preview_tribe_build(tribe_id, building.selected, tile.x, tile.y)
	var allowed := bool(building_preview.get("ok", false))
	var note: String = app._tr("可建造", "Ready to build") if allowed else _reason(str(building_preview.get("error", "")))
	building_tip.text = "%s\n%d,%d · %s" % [instruction, tile.x, tile.y, note]
	request.disabled = not allowed
	app._set_build_preview(Rect2i(tile, extent), allowed)

func _locate() -> void:
	var camp := _current()
	if camp.is_empty():
		return
	var p := Vector2i(int(camp.x), int(camp.y))
	app.follow_id = 0
	app.selected = p
	if not app.full_map and not app.tutorial_active:
		app._focus_detail(p)
	else:
		app._refresh()

func _start_demo() -> void:
	if app.mode == app.Mode.OBSERVER or not app.paused or not app.world.begin_tribal_ecology_demo():
		return
	app._after_world_change()
	app.world_title_code = "tribal"
	app.message = app._demo_playback_message("已開啟雙部落示範。按「執行」觀察離線經濟與建國。", "Two-tribe demo loaded. Press Run to observe offline economy and nation formation.")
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
			var tile: Vector2i = app.selected
			var preview: Dictionary = app.world.preview_tribe_build(tribe_id, building.selected, tile.x, tile.y)
			if not bool(preview.get("ok", false)):
				app.message = app._tr("無法建造：%s", "Cannot build: %s") % _reason(str(preview.get("error", "")))
				app._update_readout()
				return
			accepted = app.world.queue_tribe_build_at(tribe_id, building.selected, tile.x, tile.y)
		Action.CRAFT:
			accepted = app.world.queue_tribe_craft(tribe_id, int(craft_batches.value))
		Action.TRADE:
			if trade_target.selected >= 0 and trade_target.selected < trade_ids.size():
				accepted = app.world.queue_tribe_trade(tribe_id, trade_ids[trade_target.selected], give.selected, int(give_count.value), get_resource.selected, int(get_count.value))
		Action.NATION:
			accepted = app.world.request_nation(tribe_id)
		Action.POLICY:
			accepted = app.world.set_tribe_policy(tribe_id, policy.selected)
	_submit(accepted, ["harvested", "built_at", "crafted", "traded", "founded", "policy_changed"][action.selected])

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
					var code: String = ["harvest", "build_at", "craft", "trade", "found_nation", "set_policy"][action.selected]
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
		"footprint_outside": "建築會超出地圖",
		"footprint_blocked": "占地包含水域或不通行地形",
		"footprint_overlap": "占地與既有建築或營地重疊",
		"footprint_deposit": "占地有資源，先採集或改選位置",
		"footprint_unlevel": "占地高低差太大",
		"footprint_out_of_reach": "占地離部落營地太遠",
		"mode_denied": "請改用上帝模式",
		"invalid_placement": "不是有效的建築位置",
		"residence_limit": "已達部落住宅上限", "residence_requires_plot": "住宅須指定地圖上的實際占地",
		"footprint_disconnected": "住宅須靠近本部落已有聚落或住宅",
		"footprint_foreign_claim": "住宅不能占用其他部落的領地",
	}
	return zh.get(raw, raw) if app.chinese else raw.replace("_", " ").capitalize()
