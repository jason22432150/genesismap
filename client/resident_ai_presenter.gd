extends RefCounted
## Short-lived overlays, persistent inspection for the current native assignment.
## This projects only allowlisted status enums, never provider text.
const RESULT_BADGE_MS := 2600
const NATIVE_RESIDENT_CAP := 32
const NATIVE_REPORT_CAP := 64

var _current_world := 0
var _recent := {}

func project(world_id: int, status: Dictionary, running: bool, now_ms: int) -> Dictionary:
	if _current_world != world_id:
		_current_world = world_id
		_recent.clear()
	var external := {}
	var agents: Variant = status.get("agents", [])
	if agents is Array:
		for i in mini(NATIVE_RESIDENT_CAP, agents.size()):
			var agent: Variant = agents[i]
			if not agent is Dictionary or not bool(agent.get("external", false)):
				continue
			var id := _resident_id(agent.get("id"))
			var assignment: Variant = agent.get("assignment_id")
			if id > 0 and assignment is String and not assignment.is_empty():
				external[id] = {"assignment": assignment, "thinking": bool(agent.get("thinking", false)),
					"paused": bool(agent.get("paused", false))}
	var latest := {}
	var reports: Variant = status.get("reports", [])
	if reports is Array:
		for i in range(maxi(0, reports.size() - NATIVE_REPORT_CAP), reports.size()):
			var report: Variant = reports[i]
			if not report is Dictionary:
				continue
			var id := _resident_id(report.get("agent"))
			if not external.has(id) or report.get("assignment_id") != external[id].assignment:
				continue
			var line := _decision(report)
			if not line.is_empty():
				latest[id] = {"line": line, "key": [line, int(report.get("tick", -1)), report.get("decision_id", "")]}
	for id: int in _recent.keys():
		if not external.has(id) or _recent[id].assignment != external[id].assignment:
			_recent.erase(id)
	var details := {}
	var badges := {}
	for id: int in external:
		if latest.has(id):
			var found: Dictionary = latest[id]
			var old: Dictionary = _recent.get(id, {})
			if found.key != old.get("key", []):
				_recent[id] = {"assignment": external[id].assignment, "line": found.line,
					"key": found.key, "badge_until": now_ms + RESULT_BADGE_MS}
		var current: Dictionary = external[id]
		var recent: Dictionary = _recent.get(id, {})
		if running and current.thinking and not current.paused:
			var thinking := {"kind": "thinking"}
			details[id] = thinking
			badges[id] = thinking
		elif not recent.is_empty():
			details[id] = recent.line
			if running and now_ms < int(recent.badge_until):
				badges[id] = recent.line
		elif current.paused:
			details[id] = {"kind": "paused"}
	return {"details": details, "badges": badges}

static func _resident_id(value: Variant) -> int:
	if value is Dictionary and value.get("kind") == "resident":
		var number: Variant = value.get("id")
		if number is int or number is float:
			return maxi(0, int(number))
	return 0

static func _decision(report: Dictionary) -> Dictionary:
	var action: Variant = report.get("action")
	var action_kind: String = str(action.get("kind", "")) if action is Dictionary else ""
	match report.get("outcome"):
		"queued":
			return {"kind": "validated", "action": "rest"} if action_kind == "rest" else {}
		"executed":
			return {"kind": "applied", "action": "rest"} if action_kind == "rest" else {}
		"wait":
			return {"kind": "wait", "action": "wait"} if action_kind == "wait" else {}
		"fallback":
			return {"kind": "fallback"}
		"paused":
			return {"kind": "paused"}
		"rejected":
			return {"kind": "rejected", "action": "rest"} if action_kind == "rest" else {}
	return {}
