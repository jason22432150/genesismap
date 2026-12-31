extends RefCounted
## Native crisis presentation; no inference or generated outcomes.
static func reason(app: Control, raw: String) -> String:
	match raw:
		"available": return app._tr("可選危機行動", "Crisis action available")
		"extinct": return app._tr("一村無存活居民", "A village has no survivors")
		"no_shortage": return app._tr("糧庫足夠", "Sufficient food")
		"no_hungry": return app._tr("無挨餓且無攜糧居民", "No hungry residents without carried food")
		"no_room": return app._tr("無庫容", "No storage room")
		"no_food": return app._tr("對方無可轉移餘量", "No available neighbour food")
		"cooldown": return app._tr("互信冷卻中", "Trust cooldown")
		_: return app._tr("未知", "Unknown")

static func active(view: Dictionary) -> bool:
	var q = view.get("valley_crisis")
	if not q is Dictionary: return false
	return bool(q.eligible) or int(q.tension_until) >= int(q.round) or view.get("valley",{}).get("crisis_mandate") is Dictionary

static func summary(app: Control, view: Dictionary) -> String:
	var q = view.get("valley_crisis")
	if not q is Dictionary: return ""
	var actor: String = app._tr("西谷", "West") if int(q.actor) == 1 else app._tr("東谷", "East")
	var mandate = view.get("valley",{}).get("crisis_mandate")
	if mandate is Dictionary and int(mandate.round) == int(q.round):
		var choice: String = app._tr("爭糧", "Raid") if str(mandate.choice) == "raid" else app._tr("不採取", "Abstain")
		return app._tr("危機 · %s：%s 已登記／未結算", "Crisis · %s: %s recorded / not settled") % [actor, choice]
	if bool(q.eligible):
		return app._tr("危機 · %s缺%d糧、%d人挨餓｜可不採取或爭糧（最多%d）", "Crisis · %s lacks %d food, %d hungry | abstain or raid (max %d)") % [actor, int(q.shortfall), int(q.hungry), int(q.maximum_transfer)]
	var text: String = app._tr("危機 · %s：%s", "Crisis · %s: %s") % [actor, reason(app, str(q.reason))]
	if int(q.tension_until) >= int(q.round):
		text += app._tr("｜互信受損至第%d季，援糧上限3", " | strained through S%d, aid cap 3") % int(q.tension_until)
	return text

static func record(app: Control, r: Dictionary) -> String:
	var actor: String = app._tr("西谷", "West") if int(r.actor) == 1 else app._tr("東谷", "East")
	var origin: String = app._tr("模型", "Model") if bool(r.model) else app._tr("離線", "Offline")
	var outcome: String
	match str(r.outcome):
		"success": outcome = app._tr("爭糧成功，轉移%d糧", "Raid succeeded, %d food transferred") % int(r.transferred)
		"failed": outcome = app._tr("爭糧失敗，無轉移", "Raid failed, no transfer")
		"averted": outcome = app._tr("危機取消：%s", "Raid averted: %s") % reason(app, str(r.reason))
		"abstained": outcome = app._tr("不採取危機行動", "Abstained from crisis action")
		_: outcome = app._tr("未知危機結果", "Unknown crisis outcome")
	var text: String = app._tr("危機 · %s · %s · %s", "Crisis · %s · %s · %s") % [actor, origin, outcome]
	if str(r.outcome) in ["success", "failed"]:
		text += app._tr("｜互信受損至第%d季", " | trust strained through S%d") % int(r.tension_until)
	return text
