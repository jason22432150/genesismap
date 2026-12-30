extends Node
## Default-off IPv4 loopback daemon. No HTTP/CORS, no token file, no peripheral input.
const Registry = preload("res://debug_mcp_controls.gd")
const MAX_CLIENTS := 4
const MAX_BYTES := 8192
const REQUEST_TIMEOUT := 2500
const APPROVAL_TIMEOUT := 30000
const RESULT_TIMEOUT := 120000
var app
var reg
var listener: TCPServer
var token := ""
var peers := []
var audit := []
var tickets := {}
var pending := {}
var last_protected_frame := -100
var prompt: ConfirmationDialog
var toggle: CheckButton
var pair_button: Button
var status: Label

func setup(host) -> void:
	app = host
	reg = Registry.new(host)
	prompt = ConfirmationDialog.new()
	prompt.title = "GenesisMap MCP"
	prompt.confirmed.connect(_approved)
	prompt.canceled.connect(_declined)
	add_child(prompt)
	set_process(false)

func mount(parent: Container) -> void:
	toggle = CheckButton.new()
	toggle.name = "DebugMcpToggle"
	toggle.text = app._tr("啟用本機 AI 查修（本次遊戲）","Enable local AI debugging for this session")
	toggle.tooltip_text = app._tr("配對的 AI 可讀取遊戲畫面、改動選項。隨時關閉即可撤銷配對。","Paired clients can inspect the game screen and edit options. Turn off to revoke.")
	toggle.set_pressed_no_signal(listener != null)
	toggle.toggled.connect(_toggle)
	parent.add_child(toggle)
	pair_button = Button.new()
	pair_button.name = "DebugMcpPair"
	pair_button.text = app._tr("複製本次配對碼","Copy session pairing code")
	pair_button.pressed.connect(_copy_pair)
	parent.add_child(pair_button)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(status)
	_sync()

func _sync() -> void:
	if not is_instance_valid(status): return
	toggle.set_pressed_no_signal(listener != null)
	pair_button.disabled = listener == null
	status.text = app._tr("僅限本機・已啟用。配對碼請勿貼到 AI 對話。","Loopback only. Do not paste the pairing code into an AI conversation.") if listener != null else app._tr("關閉：不接受連線。","Off: not listening.")

func _copy_pair() -> void:
	if listener != null:
		DisplayServer.clipboard_set("%d:%s" % [listener.get_local_port(),token])
		status.text = app._tr("已複製，請填入 MCP 用戶端的 GENESIS_MCP_PAIR 環境變數。","Copied. Set the client's GENESIS_MCP_PAIR environment variable.")

func _toggle(on: bool) -> void:
	if not on:
		_stop()
		_sync()
		return
	if listener != null: return
	var candidate := TCPServer.new()
	var raw := Crypto.new().generate_random_bytes(32)
	if raw.size() != 32 or candidate.listen(0,"127.0.0.1") != OK:
		_sync()
		status.text = app._tr("無法啟用，請查看本機連線權限。","Could not start loopback listener.")
		return
	token = raw.hex_encode()
	listener = candidate
	set_process(true)
	_sync()

func _stop() -> void:
	token = ""
	if listener != null: listener.stop()
	listener = null
	for entry in peers: entry.peer.disconnect_from_host()
	peers.clear()
	pending.clear()
	tickets.clear()
	audit.clear()
	if is_instance_valid(prompt): prompt.hide()
	set_process(false)

func _exit_tree() -> void:
	_stop()

func _protected_ui() -> bool:
	return (is_instance_valid(app.ai_transcript_window) and app.ai_transcript_window.visible) or (is_instance_valid(app.settings_center) and app.settings_center.visible) or (is_instance_valid(app.ai_world_wizard) and app.ai_world_wizard.visible) or not pending.is_empty() or app.active_section=="settings" or app.ai_panel.settings_box.is_visible_in_tree() or not app.ai_panel.credential.text.is_empty()

func _process(_dt: float) -> void:
	if listener == null: return
	if _protected_ui(): last_protected_frame = Engine.get_frames_drawn()
	var now := Time.get_ticks_msec()
	if listener.is_connection_available():
		var peer := listener.take_connection()
		if peers.size() >= MAX_CLIENTS: peer.disconnect_from_host()
		else: peers.append({"peer":peer,"input":PackedByteArray(),"since":now})
	for i in range(peers.size()-1,-1,-1):
		var e: Dictionary = peers[i]
		var peer: StreamPeerTCP = e.peer
		peer.poll()
		if now - e.since > REQUEST_TIMEOUT or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			peer.disconnect_from_host()
			peers.remove_at(i)
			continue
		if e.has("output"):
			# Never block the frame loop on an MCP client not reading its screenshot.
			var out: PackedByteArray = e.output
			var cursor: int = e.cursor
			var progress := peer.put_partial_data(out.slice(cursor,mini(cursor+65536,out.size())))
			if progress[0] != OK or cursor+int(progress[1]) >= out.size():
				peer.disconnect_from_host()
				peers.remove_at(i)
			else:
				e.cursor = cursor+int(progress[1])
			continue
		var size := peer.get_available_bytes()
		if size == 0: continue
		if size+e.input.size() > MAX_BYTES:
			peer.disconnect_from_host()
			peers.remove_at(i)
			continue
		var data := peer.get_partial_data(size)
		if data[0] != OK:
			peer.disconnect_from_host()
			peers.remove_at(i)
			continue
		var buf: PackedByteArray = e.input
		buf.append_array(data[1])
		e.input = buf
		var newline := buf.find(10)
		if newline >= 0:
			var obj = JSON.parse_string(buf.slice(0,newline).get_string_from_utf8())
			var result := _request(obj)
			e.output = (JSON.stringify(result)+"\n").to_utf8_buffer()
			e.cursor = 0
			e.since = now
	if not pending.is_empty() and now >= int(pending.expires):
		_finish({"status":"expired"})
	for k in tickets.keys():
		if now >= int(tickets[k].expires): tickets.erase(k)

func _request(o: Variant) -> Dictionary:
	if not o is Dictionary or o.size() != 3 or not o.get("token") is String or not o.get("tool") is String or not o.get("arguments") is Dictionary:
		return reg.failure("Malformed game request")
	if token.is_empty() or not token.sha256_buffer() == o.token.sha256_buffer():
		return reg.failure("Unauthorized or expired session")
	var t: String = o.tool
	var a: Dictionary = o.arguments
	if t == "approval_status":
		if a.size() != 1 or not a.get("ticket") is String or not tickets.has(a.ticket): return reg.failure("Unknown ticket")
		return reg.success(tickets[a.ticket].result)
	if t == "diagnostics" and a == {"kind":"audit"}: return reg.success(audit.duplicate())
	if t == "screenshot":
		if not a.is_empty(): return reg.failure("Unexpected arguments")
		if _protected_ui() or (DisplayServer.get_name()!="headless" and Engine.get_frames_drawn()-last_protected_frame < 2):
			return reg.failure("Protected settings, credential field or dialog; close it before capture")
		if DisplayServer.get_name() == "headless": return reg.failure("No rendered display")
		var img: Image = app.get_viewport().get_texture().get_image()
		if img == null or img.is_empty(): return reg.failure("Viewport not rendered yet")
		var scale := minf(1.0, minf(960.0/img.get_width(),720.0/img.get_height()))
		if scale < 1.0: img.resize(maxi(1,int(img.get_width()*scale)),maxi(1,int(img.get_height()*scale)),Image.INTERPOLATE_BILINEAR)
		var png := img.save_png_to_buffer()
		if png.is_empty() or png.size() > 2100000: return reg.failure("Capture exceeds limit")
		return reg.success({"png":Marshalls.raw_to_base64(png)})
	reg.lookup()
	var mutate := t in ["set","invoke","map","backup"]
	if mutate and is_instance_valid(app.ai_world_wizard) and app.ai_world_wizard.visible: return reg.failure("Human-only AI world setup in progress")
	if mutate and is_instance_valid(app.settings_center) and app.settings_center.visible and app.settings_center.confirm_box.visible:
		return reg.failure("Human settings confirmation in progress")
	if mutate and not pending.is_empty(): return reg.failure("Await the pending in-game decision")
	if mutate:
		var preflight: Dictionary = reg.run(t,a,true)
		if not preflight.ok: return preflight
		if reg.risk(t,a):
			if tickets.size() >= 24: return reg.failure("Too many recent confirmation requests")
			var ticket := Crypto.new().generate_random_bytes(12).hex_encode()
			pending = {"id":ticket,"tool":t,"args":a.duplicate(true),"expires":Time.get_ticks_msec()+APPROVAL_TIMEOUT,"signature":reg.consent_signature(t,a)}
			var result := {"status":"pending","ticket":ticket}
			tickets[ticket] = {"result":result,"expires":Time.get_ticks_msec()+RESULT_TIMEOUT}
			prompt.dialog_text = app._tr("AI 要執行下列操作。可能取代世界／存檔或開始已配置的模型請求。只同意這一次？","AI requested this operation. It may replace a world/save or start assigned model requests. Allow this instance?")+"\n"+JSON.stringify(reg.consent_context(t,a),"  ")
			prompt.popup_centered()
			_record(t,a,"pending")
			return reg.success(result)
	var r: Dictionary = reg.run(t,a)
	if mutate: _record(t,a,"dispatched" if r.ok else "rejected")
	return r

func _record(t: String, a: Dictionary, outcome: String) -> void:
	audit.append({"tool":t,"control":str(a.get("id",a.get("action",""))).left(64),"status":outcome,"tick":app.ui_snapshot.get("tick",0)})
	if audit.size()>64: audit.pop_front()

func _approved() -> void:
	if pending.is_empty(): return
	reg.lookup()
	var t: String = pending.tool
	var a: Dictionary = pending.args
	if Time.get_ticks_msec() >= int(pending.expires) or pending.signature != reg.consent_signature(t,a):
		_finish({"status":"stale","reason":"Game context changed; request again"})
		return
	var r: Dictionary = reg.run(t,a)
	_finish({"status":"dispatched" if r.ok else "rejected","outcome":r})

func _declined() -> void:
	if not pending.is_empty(): _finish({"status":"declined"})

func _finish(r: Dictionary) -> void:
	_record(pending.tool,pending.args,r.status)
	tickets[pending.id] = {"result":r,"expires":Time.get_ticks_msec()+RESULT_TIMEOUT}
	pending.clear()
	prompt.hide()
