extends RefCounted
const ResidentProjection = preload("res://resident_ai_presenter.gd")
const Wording = preload("res://resident_ai_status.gd")

static func exercise() -> String:
	var p := ResidentProjection.new()
	var id := {"kind":"resident", "id":17}
	var tribe := {"kind":"tribe", "id":17}
	var resident := {"id":id, "assignment_id":"20", "external":true, "thinking":false, "pending":true, "paused":false}
	var weather := {"id":tribe, "assignment_id":"21", "external":true, "thinking":true, "paused":false}
	var raw := {"agents":[resident, weather], "reports":[]}
	var rows := p.project(1, raw, true, 100)
	if not rows.badges.is_empty() or not rows.details.is_empty():
		return "a queued reservation or a tribe displayed on a resident"
	resident.thinking = true
	rows = p.project(1, raw, true, 110)
	if rows.badges.size() != 1 or Wording.text(rows.details[17], true) != "AI 思考中":
		return "expected a single localized resident AI activity status"
	rows = p.project(1, raw, false, 120)
	if not rows.badges.is_empty() or rows.details.has(17):
		return "paused simulation still showed a thinking indicator"
	resident.thinking = false
	raw.reports = [{"agent":id,"assignment_id":"19","tick":2,"outcome":"wait","action":{"kind":"wait"}},
		{"agent":id,"assignment_id":"20","decision_id":"88","tick":2,"outcome":"queued",
		"action":{"kind":"rest","content":"MUST_NOT_RENDER"}}]
	rows = p.project(1, raw, true, 140)
	if rows.badges.get(17) != {"kind":"validated","action":"rest"}:
		return "a validated resident action did not survive strict display projection"
	raw.reports.append({"agent":id,"assignment_id":"20","decision_id":"88","tick":3,"outcome":"executed","action":{"kind":"rest"}})
	rows = p.project(1, raw, true, 150)
	if rows.details.get(17) != {"kind":"applied","action":"rest"} or Wording.text(rows.details[17], false).contains("MUST_NOT_RENDER"):
		return "native execution receipt did not replace the proposal"
	rows = p.project(1, raw, true, 3000)
	if not rows.badges.is_empty() or rows.details.get(17) != {"kind":"applied","action":"rest"}:
		return "finished overlay did not expire independently of the inspection line"
	raw.reports = []
	rows = p.project(1, raw, false, 3050)
	if not rows.details.has(17):
		return "evicting old activity log reports lost the current resident inspection"
	raw.reports = [{"agent":id,"assignment_id":"20","tick":4,"outcome":"fallback","reason":"provider_failure"}]
	rows = p.project(1, raw, false, 3060)
	if not rows.badges.is_empty() or rows.details.get(17) != {"kind":"fallback"}:
		return "fallback did not appear in inspection independently of paused overlay"
	resident.assignment_id = "22"
	rows = p.project(1, raw, true, 3100)
	if not rows.details.is_empty() or not rows.badges.is_empty():
		return "a previous assignment leaked onto the new configured profile"
	resident.external = false
	resident.thinking = true
	rows = p.project(2, raw, true, 3200)
	if not rows.details.is_empty() or not rows.badges.is_empty():
		return "local-only config or previous world generated an AI indicator"
	print("GENESIS_RESIDENT_AI_STATUS_UI_OK")
	return ""
