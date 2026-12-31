extends RefCounted
## UI hints only; native Profile validation remains authoritative.

static func consent(app: Control) -> String:
	return app._tr("只在你確認連線是自架 llama.cpp（無金鑰、本機迴環或 Windows／macOS 已驗證 Tailscale）時啟用。不限請求次數，不代表沒有費用；遠端付費 HTTPS 不適用。重試、逾時與並行限制仍有效。重新儲存未勾選時會切回有限模式。", "Enable only for your own self-hosted llama.cpp (keyless loopback or Windows/macOS verified Tailscale). Unlimited attempts does not mean free; remote paid HTTPS is not eligible. Retry, timeout and concurrency safeguards remain. Saving again without this selection returns to limited mode.")

static func eligible(endpoint: String, keyed: bool, verified_tailnet_opt_in: bool, llama: bool) -> bool:
	if keyed or not llama: return false
	var parts := endpoint.strip_edges().split("://", false, 1)
	if parts.size() != 2 or not parts[0] in ["http", "https"]: return false
	var authority := parts[1].get_slice("/", 0)
	if "@" in authority: return false
	var host := authority.get_slice(":", 0)
	if authority.begins_with("[::1]"): return true
	if host == "localhost": return true
	var octets := host.split(".")
	if octets.size() != 4: return false
	for part in octets:
		if not part.is_valid_int() or int(part) < 0 or int(part) > 255: return false
	return int(octets[0]) == 127 or (verified_tailnet_opt_in and parts[0] == "http" and int(octets[0]) == 100 and int(octets[1]) >= 64 and int(octets[1]) <= 127)

static func unlimited_label(app: Control) -> String:
	return app._tr("不限次數", "Unlimited attempts")

static func profile_usage(app: Control, row: Dictionary) -> String:
	if row.get("unlimited", false): return unlimited_label(app)
	return app._tr("有限 %d／%d", "Limited %d / %d") % [int(row.get("limited_attempts", row.get("requests",0))), int(row.get("attempt_limit",40))]

static func reason(app: Control, code: String) -> String:
	match code:
		"agent_budget": return app._tr("代理額度用盡", "agent budget exhausted")
		"profile_budget": return app._tr("連線額度用盡", "profile budget exhausted")
		"session_budget": return app._tr("工作階段額度用盡", "session budget exhausted")
		"budget": return app._tr("額度用盡", "budget exhausted")
		"timeout": return app._tr("模型逾時", "model timeout")
		"provider_failure": return app._tr("連線失敗", "provider failure")
		"invalid_proposal": return app._tr("提案格式錯誤", "invalid proposal")
		"stale": return app._tr("世界資料更新", "world changed")
		"unauthorized": return app._tr("超出權限", "outside scope")
		"world_queue_full": return app._tr("指令佇列已滿", "queue full")
		"unknown_agent": return app._tr("代理已不存在", "agent unavailable")
		"exhausted": return app._tr("達重試限制", "retry limit")
		_: return ""

static func agent_usage(app: Control, row: Dictionary) -> String:
	var used := int(row.get("used_attempts", 0))
	var result: String = app._tr("已用 %d 次 · %s", "%d attempts · %s") % [used, unlimited_label(app)] if row.get("unlimited", false) else app._tr("已用 %d 次 · 有限 %d／%d", "%d attempts · limited %d / %d") % [used, int(row.get("limited_attempts", used)), int(row.get("attempt_budget", 0))]
	var explanation := reason(app, str(row.get("pause_reason", "")))
	if row.get("paused", false): result += " · " + app._tr("已暫停", "Paused")
	if not explanation.is_empty(): result += " · " + explanation
	return result
