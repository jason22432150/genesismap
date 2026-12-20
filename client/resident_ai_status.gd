extends RefCounted
## Presentation for allowlisted native resident activity only. No model
## response text, explanations, prompts, or reasoning are accepted here.
const KINDS := ["thinking", "validated", "applied", "wait", "fallback", "paused", "rejected"]
const ACTIONS := ["rest", "wait"]


static func sanitize(row: Dictionary) -> Dictionary:
	var kind: Variant = row.get("kind", "")
	if typeof(kind) != TYPE_STRING and typeof(kind) != TYPE_STRING_NAME:
		return {}
	if kind not in KINDS:
		return {}
	var action: Variant = row.get("action", "")
	return {"kind": String(kind), "action": String(action) if action in ACTIONS else ""}


static func text(row: Dictionary, chinese: bool) -> String:
	var safe := sanitize(row)
	if safe.is_empty():
		return ""
	match safe.kind:
		"thinking":
			return "AI 思考中" if chinese else "AI thinking"
		"validated":
			return "AI：等待執行" if chinese else "AI: action queued"
		"applied":
			match safe.action:
				"rest":
					return "AI：休息" if chinese else "AI: rest"
				"wait":
					return "AI：等待" if chinese else "AI: wait"
				_:
					return "AI：已執行" if chinese else "AI: applied"
		"wait":
			return "AI：等待" if chinese else "AI: wait"
		"fallback":
			return "AI：改用遊戲規則" if chinese else "AI: offline rules"
		"paused":
			return "AI：代理暫停" if chinese else "AI: agent paused"
		"rejected":
			return "AI：指令未採用" if chinese else "AI: not applied"
	return ""
