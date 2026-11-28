extends RefCounted

## Pure-GDScript non-blocking local HTTP/1.1 server bound strictly to 127.0.0.1.
## Exposes /health, /schema, /rpc (Protocol 3), and /mcp (MCP JSON-RPC 2.0)
## with zero external/native dependencies on both Windows and Android.

const MAX_BODY_BYTES := 131072 # 128 KB
const CLIENT_TIMEOUT_MS := 5000

var bridge
var server := TCPServer.new()
var port: int = 0
var token: String = ""
var running: bool = false
var _clients: Array[Dictionary] = []

static func generate_token() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var chars := "0123456789abcdef"
	var out := ""
	for _i in range(32):
		out += chars[rng.randi_range(0, 15)]
	return out

func start(p_bridge, listen_port: int = 0, auth_token: String = "") -> bool:
	stop()
	bridge = p_bridge
	token = auth_token if not auth_token.is_empty() else generate_token()
	if server.listen(listen_port, "127.0.0.1") != OK:
		return false
	port = server.get_local_port()
	running = true
	return true

func stop() -> void:
	running = false
	for c in _clients:
		var peer: StreamPeerTCP = c.peer
		peer.disconnect_from_host()
	_clients.clear()
	if server.is_listening():
		server.stop()
	port = 0

func base_url() -> String:
	return "http://127.0.0.1:%d" % port if running and port > 0 else ""

func poll() -> void:
	if not running:
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		if peer != null:
			peer.set_no_delay(true)
			_clients.append({"peer": peer, "buf": PackedByteArray(), "started": Time.get_ticks_msec()})

	var now := Time.get_ticks_msec()
	for i in range(_clients.size() - 1, -1, -1):
		var c: Dictionary = _clients[i]
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		var st := peer.get_status()
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE or now - int(c.started) > CLIENT_TIMEOUT_MS:
			peer.disconnect_from_host()
			_clients.remove_at(i)
			continue
		var avail := peer.get_available_bytes()
		if avail > 0:
			var chunk := peer.get_data(mini(avail, MAX_BODY_BYTES))
			if chunk[0] == OK:
				c.buf.append_array(chunk[1])
		var parsed := _try_parse_http(c.buf)
		if parsed.get("complete", false):
			var resp: Dictionary = _handle_request(parsed)
			_send_http(peer, int(resp.status), String(resp.reason), resp.body)
			peer.disconnect_from_host()
			_clients.remove_at(i)
		elif c.buf.size() > MAX_BODY_BYTES + 8192:
			_send_http(peer, 413, "Payload Too Large", {"ok": false, "error": "payload_too_large"})
			peer.disconnect_from_host()
			_clients.remove_at(i)

static func _try_parse_http(buf: PackedByteArray) -> Dictionary:
	var text := buf.get_string_from_utf8()
	var sep := text.find("\r\n\r\n")
	var sep_len := 4
	if sep < 0:
		sep = text.find("\n\n")
		sep_len = 2
	if sep < 0:
		return {"complete": false}
	var head_text := text.substr(0, sep)
	var lines := head_text.replace("\r\n", "\n").split("\n")
	if lines.is_empty():
		return {"complete": false}
	var req_line := lines[0].split(" ")
	if req_line.size() < 2:
		return {"complete": true, "bad": true}
	var method := String(req_line[0]).to_upper()
	var path := String(req_line[1])
	var headers := {}
	for idx in range(1, lines.size()):
		var colon := lines[idx].find(":")
		if colon > 0:
			var hk := lines[idx].substr(0, colon).strip_edges().to_lower()
			var hv := lines[idx].substr(colon + 1).strip_edges()
			headers[hk] = hv
	var content_length := int(headers.get("content-length", "0"))
	var head_bytes := text.substr(0, sep + sep_len).to_utf8_buffer().size()
	if buf.size() - head_bytes < content_length:
		return {"complete": false}
	var body_bytes := buf.slice(head_bytes, head_bytes + content_length) if content_length > 0 else PackedByteArray()
	return {
		"complete": true,
		"method": method,
		"path": path,
		"headers": headers,
		"body": body_bytes.get_string_from_utf8(),
	}

func _authorized(headers: Dictionary) -> bool:
	if token.is_empty():
		return true
	var auth := String(headers.get("authorization", ""))
	if auth == "Bearer " + token:
		return true
	if String(headers.get("x-agent-token", "")) == token:
		return true
	return false

func _handle_request(req: Dictionary) -> Dictionary:
	if req.get("bad", false):
		return {"status": 400, "reason": "Bad Request", "body": {"ok": false, "error": "bad_request"}}
	var method: String = req.method
	var path: String = req.path.split("?")[0]
	var headers: Dictionary = req.headers

	if method == "GET" and path == "/health":
		var playing: bool = bridge != null and bridge.game != null and bool(bridge.game.playing)
		var day: int = int(bridge.game.world.day) if playing else 0
		return {"status": 200, "reason": "OK", "body": {
			"ok": true,
			"protocol": 3,
			"supported_protocols": [1, 2, 3],
			"playing": playing,
			"day": day,
		}}

	if not _authorized(headers):
		return {"status": 401, "reason": "Unauthorized", "body": {"ok": false, "error": "unauthorized"}}

	if method == "GET" and path == "/schema":
		return {"status": 200, "reason": "OK", "body": {
			"ok": true,
			"protocol": 3,
			"actions": bridge.registry.describe_actions(bridge, "", "", false),
		}}

	if method == "POST" and path == "/rpc":
		var payload: Variant = JSON.parse_string(req.body) if not String(req.body).strip_edges().is_empty() else {}
		if not payload is Dictionary:
			return {"status": 400, "reason": "Bad Request", "body": {"ok": false, "error": "invalid_json"}}
		var state_mode := String(payload.get("state_mode", "summary"))
		if payload.has("steps") and not payload.has("action"):
			var batch_res: Dictionary = bridge.execute_direct("batch", payload, {"state_mode": state_mode, "protocol": 3})
			return {"status": 200, "reason": "OK", "body": batch_res}
		var action := String(payload.get("action", ""))
		var args: Variant = payload.get("args", {})
		if action.is_empty() or not args is Dictionary:
			return {"status": 400, "reason": "Bad Request", "body": {"ok": false, "error": "invalid_request"}}
		var res: Dictionary = bridge.execute_direct(action, args, {"state_mode": state_mode, "protocol": 3})
		if payload.has("id"):
			res["id"] = payload.id
		return {"status": 200, "reason": "OK", "body": res}

	if method == "POST" and path == "/mcp":
		return _handle_mcp(req.body)

	return {"status": 404, "reason": "Not Found", "body": {"ok": false, "error": "not_found", "path": path}}

func _handle_mcp(body_text: String) -> Dictionary:
	var rpc: Variant = JSON.parse_string(body_text)
	if not rpc is Dictionary or String(rpc.get("jsonrpc", "")) != "2.0":
		return {"status": 400, "reason": "Bad Request", "body": {"jsonrpc": "2.0", "id": null, "error": {"code": -32600, "message": "Invalid JSON-RPC 2.0 request"}}}
	var rpc_id: Variant = rpc.get("id", null)
	var method := String(rpc.get("method", ""))
	var params: Dictionary = rpc.get("params", {}) if rpc.get("params") is Dictionary else {}

	match method:
		"initialize":
			return {"status": 200, "reason": "OK", "body": {
				"jsonrpc": "2.0",
				"id": rpc_id,
				"result": {
					"protocolVersion": "2024-11-05",
					"capabilities": {"tools": {}},
					"serverInfo": {"name": "starrail-legacy", "version": "3.0.0"},
				},
			}}
		"notifications/initialized":
			return {"status": 202, "reason": "Accepted", "body": {}}
		"tools/list":
			return {"status": 200, "reason": "OK", "body": {
				"jsonrpc": "2.0",
				"id": rpc_id,
				"result": {"tools": bridge.registry.mcp_tools(bridge)},
			}}
		"tools/call":
			var tool_name := String(params.get("name", ""))
			var tool_args: Variant = params.get("arguments", {})
			if tool_name.is_empty() or not tool_args is Dictionary:
				return {"status": 200, "reason": "OK", "body": {
					"jsonrpc": "2.0", "id": rpc_id,
					"error": {"code": -32602, "message": "Invalid tools/call params"},
				}}
			var res: Dictionary = bridge.execute_direct(tool_name, tool_args, {"state_mode": "summary", "protocol": 3})
			return {"status": 200, "reason": "OK", "body": {
				"jsonrpc": "2.0",
				"id": rpc_id,
				"result": {
					"content": [{"type": "text", "text": JSON.stringify(res)}],
					"isError": not bool(res.get("ok", false)),
				},
			}}
		_:
			return {"status": 200, "reason": "OK", "body": {
				"jsonrpc": "2.0",
				"id": rpc_id,
				"error": {"code": -32601, "message": "Method not found: %s" % method},
			}}

static func _send_http(peer: StreamPeerTCP, status: int, reason: String, body_obj: Variant) -> void:
	var body_str := "" if status == 202 else JSON.stringify(body_obj)
	var body_bytes := body_str.to_utf8_buffer()
	var header := "HTTP/1.1 %d %s\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [status, reason, body_bytes.size()]
	peer.put_data(header.to_utf8_buffer())
	if body_bytes.size() > 0:
		peer.put_data(body_bytes)
