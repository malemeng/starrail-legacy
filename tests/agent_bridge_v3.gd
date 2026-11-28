extends SceneTree

const SCENE = preload("res://game.tscn")
const AgentBridge = preload("res://agent_bridge.gd")
const Economy = preload("res://economy.gd")

var checks := 0
var failures := 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: ", label)

func _initialize() -> void:
	call_deferred("_run")

func _http_call(bridge, method: String, path: String, body_str: String = "", token: String = "") -> Dictionary:
	var client := StreamPeerTCP.new()
	if client.connect_to_host("127.0.0.1", bridge.http_server.port) != OK:
		return {"status": 0, "body": {}}
	for _i in range(40):
		client.poll()
		bridge.poll(0.01)
		if client.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		OS.delay_msec(2)
	var body_bytes := body_str.to_utf8_buffer()
	var req := "%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: %d\r\n" % [method, path, body_bytes.size()]
	if not token.is_empty():
		req += "Authorization: Bearer %s\r\n" % token
	req += "Connection: close\r\n\r\n"
	client.put_data(req.to_utf8_buffer())
	if body_bytes.size() > 0:
		client.put_data(body_bytes)

	var raw := PackedByteArray()
	for _i in range(100):
		bridge.poll(0.01)
		client.poll()
		var avail := client.get_available_bytes()
		if avail > 0:
			var chunk := client.get_data(avail)
			if chunk[0] == OK:
				raw.append_array(chunk[1])
		if client.get_status() == StreamPeerTCP.STATUS_NONE or (raw.size() > 0 and client.get_available_bytes() == 0 and raw.get_string_from_utf8().contains("\r\n\r\n")):
			if raw.get_string_from_utf8().contains("\r\n\r\n"):
				break
		OS.delay_msec(2)
	client.disconnect_from_host()
	var text := raw.get_string_from_utf8()
	var sep := text.find("\r\n\r\n")
	if sep < 0:
		return {"status": 0, "body": {}}
	var status_line := text.substr(0, text.find("\r\n")).split(" ")
	var status_code := int(status_line[1]) if status_line.size() >= 2 else 0
	var body_text := text.substr(sep + 4)
	var parsed: Variant = JSON.parse_string(body_text) if not body_text.strip_edges().is_empty() else {}
	return {"status": status_code, "body": parsed if parsed != null else {}}

func _remove_dir_recursive(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for file in d.get_files():
		d.remove(file)
	for sub in d.get_directories():
		_remove_dir_recursive(path.path_join(sub))
	DirAccess.remove_absolute(path)

func _run() -> void:
	var game = SCENE.instantiate()
	game.cli_agent_mode = true
	game.test_profile = true
	root.add_child(game)
	await process_frame

	var session_dir := OS.get_user_data_dir().path_join("test_bridge_v3_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(session_dir)

	var bridge := AgentBridge.new()
	bridge.game = game
	check(bridge.start(session_dir, false, true, 0), "bridge started with local HTTP server")
	var ready_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(session_dir.path_join("ready.json")))
	var supported_ints: Array = ready_data.get("supported_protocols", []).map(func(x): return int(x))
	check(3 in supported_ints, "ready.json advertises Protocol 3 support")
	check(bridge.http_server.running and ready_data.has("http_url") and ready_data.has("mcp_url") and ready_data.has("token"),
		"ready.json publishes local HTTP/MCP URLs and session token")

	# Start a new game via execute_direct
	var ng := bridge.execute_direct("new_game", {"seed": "bridge-v3-test", "name": "协议测试员"}, {"state_mode": "full", "protocol": 2})
	check(ng.ok and ng.state.protocol == 2, "Protocol 2 full state remains 100% compatible")

	# 1. Context-aware ActionRegistry & describe_actions
	var desc_docked := bridge.execute_direct("describe_actions", {}, {"state_mode": "none"})
	var names_docked: Array = desc_docked.result.actions.map(func(a): return a.name)
	check("trade" in names_docked and "depart" in names_docked and "station_catalog" in names_docked,
		"docked context exposes trade, depart, and station_catalog")
	check("jump" not in names_docked and "cheat" not in names_docked,
		"docked context filters out space-only jump and disabled cheat")
	bridge.allow_cheats = true
	check("cheat" in bridge.registry.available_names(bridge), "enabling allow_cheats exposes cheat dynamically")
	bridge.allow_cheats = false

	# 2. Scoped observation & compact summary receipts
	var full_size := JSON.stringify(ng).length()
	var scoped := bridge.execute_direct("observe", {"scope": ["summary", "mods"]}, {"state_mode": "scoped"})
	check(scoped.ok and scoped.state.has("mods") and not scoped.state.has("ship_catalog"),
		"scoped observe returns requested domains without bulky ship_catalog")
	var intent_res := bridge.execute_direct("set_intent", {"text": "测试精简回执", "target": "炉心"}, {"state_mode": "summary"})
	var compact_size := JSON.stringify(intent_res).length()
	check(intent_res.ok and intent_res.has("summary") and intent_res.has("changed") and compact_size < full_size * 0.5,
		"Protocol 3 summary receipt is dramatically smaller than Protocol 2 full state (%d vs %d)" % [compact_size, full_size])

	# 3. Tiered station catalog & upgrade_station + list_mods
	var scat := bridge.execute_direct("station_catalog", {}, {"state_mode": "none"})
	check(scat.ok and scat.result.models.size() >= 5 and scat.result.levels.size() == 5,
		"station_catalog exposes all models and 5 levels")
	var mods_res := bridge.execute_direct("list_mods", {}, {"state_mode": "none"})
	check(mods_res.ok and int(mods_res.result.generation) >= 1, "list_mods reports ContentRegistry state")

	var home_port_id: int = int(game.world.active().loc)
	game.world.ports[home_port_id].owner = game.world.player
	var upg_prev := bridge.execute_direct("upgrade_station", {"port": home_port_id, "preview": true}, {"state_mode": "none"})
	check(upg_prev.ok and upg_prev.result.preview and upg_prev.result.target_level == upg_prev.result.current_level + 1,
		"upgrade_station preview quotes next level accurately")

	# 4. Batch execution & structured error hints
	var batch_res := bridge.execute_direct("batch", {
		"steps": [
			{"action": "set_intent", "args": {"text": "批量步骤1"}},
			{"action": "list_mods", "args": {}},
			{"action": "nonexistent_action_xyz", "args": {}},
			{"action": "station_catalog", "args": {}},
		],
		"stop_on_error": true,
	}, {"state_mode": "none"})
	check(batch_res.ok and batch_res.result.completed == 3 and batch_res.result.failed_index == 2 and not batch_res.result.all_ok,
		"batch executes sequentially and stops on first error")
	var err_res := bridge.execute_direct("nonexistent_action_xyz", {}, {"state_mode": "none"})
	check(not err_res.ok and err_res.has("hint") and not err_res.get("suggested_actions", []).is_empty(),
		"structured error includes actionable hint and suggested_actions")

	# 5. Real TCP/HTTP + MCP JSON-RPC 2.0 end-to-end
	var tok := String(bridge.http_server.token)
	var health := _http_call(bridge, "GET", "/health")
	check(health.status == 200 and health.body.get("ok", false) and int(health.body.get("protocol", 0)) == 3,
		"HTTP GET /health succeeds without auth")
	var unauth := _http_call(bridge, "GET", "/schema")
	check(unauth.status == 401, "HTTP GET /schema rejects missing token with 401")
	var schema_resp := _http_call(bridge, "GET", "/schema", "", tok)
	check(schema_resp.status == 200 and schema_resp.body.get("actions", []).size() > 10,
		"HTTP GET /schema returns action schemas with valid Bearer token")
	var rpc_resp := _http_call(bridge, "POST", "/rpc", JSON.stringify({"action": "station_catalog", "args": {}, "state_mode": "none"}), tok)
	check(rpc_resp.status == 200 and rpc_resp.body.get("ok", false) and rpc_resp.body.result.models.size() >= 5,
		"HTTP POST /rpc executes station_catalog")

	var mcp_init := _http_call(bridge, "POST", "/mcp", JSON.stringify({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}}), tok)
	check(mcp_init.status == 200 and mcp_init.body.get("result", {}).get("serverInfo", {}).get("name") == "starrail-legacy",
		"MCP initialize handshake succeeds")
	var mcp_list := _http_call(bridge, "POST", "/mcp", JSON.stringify({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}), tok)
	check(mcp_list.status == 200 and mcp_list.body.get("result", {}).get("tools", []).size() > 10,
		"MCP tools/list returns context-filtered tool catalog")
	var mcp_call := _http_call(bridge, "POST", "/mcp", JSON.stringify({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "list_mods", "arguments": {}}}), tok)
	check(mcp_call.status == 200 and not mcp_call.body.get("result", {}).get("isError", true),
		"MCP tools/call executes list_mods cleanly")

	bridge.stop()
	game.queue_free()
	await process_frame
	_remove_dir_recursive(session_dir)
	print("Agent Bridge Protocol 3 %d/%d" % [checks - failures, checks])
	quit(1 if failures > 0 else 0)
