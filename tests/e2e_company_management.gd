extends SceneTree

const GameScene = preload("res://game.tscn")
const WorldScript = preload("res://world.gd")
const BridgeScript = preload("res://agent_bridge.gd")
const Economy = preload("res://economy.gd")
const Combat = preload("res://combat.gd")
const StationAssault = preload("res://scripts/campaign/station_assault.gd")
const CompanyHub = preload("res://scripts/ui/company_hub_panel.gd")
const CompanyWars = preload("res://scripts/campaign/company_wars.gd")
const Relations = preload("res://scripts/campaign/shareholder_relations.gd")
const CorporateFinance = preload("res://scripts/economy/corporate_finance.gd")
const CorporateEquity = preload("res://scripts/economy/corporate_equity.gd")
const Executives = preload("res://scripts/campaign/corporate_executives.gd")
const CompanyOps = preload("res://scripts/campaign/company_operations.gd")
const CompanyAI = preload("res://scripts/campaign/company_ai.gd")
const Dividends = preload("res://scripts/economy/station_dividends.gd")
const Finances = preload("res://scripts/economy/financial_report.gd")
const Society = preload("res://scripts/campaign/society.gd")

var total_checks := 0
var total_failures := 0
var _tier_checks := 0
var _tier_failures := 0
var _current_case := ""

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> bool:
	total_checks += 1
	_tier_checks += 1
	if not ok:
		total_failures += 1
		_tier_failures += 1
		var prefix := ("[%s] " % _current_case) if not _current_case.is_empty() else ""
		printerr("FAIL: %s%s" % [prefix, label])
	return ok

func _parse_tiers() -> Array[int]:
	var all_args := OS.get_cmdline_user_args() + OS.get_cmdline_args()
	var selected: Array[int] = []
	var default_tiers: Array[int] = [1, 2, 3, 4]
	var saw_tier_flag := false
	var i := 0
	while i < all_args.size():
		var arg := String(all_args[i])
		var val := ""
		var has_flag := false
		if arg.begins_with("--tier="):
			has_flag = true
			val = arg.trim_prefix("--tier=").strip_edges()
		elif arg == "--tier":
			has_flag = true
			if i + 1 < all_args.size():
				val = String(all_args[i + 1]).strip_edges()
				i += 1
		if not has_flag:
			i += 1
			continue
		saw_tier_flag = true
		if val.is_empty():
			printerr("ERROR: --tier requires a value (1..4 or 'all').")
			quit(1)
			return []
		if val == "all":
			return default_tiers
		for part in val.split(",", false):
			var token := String(part).strip_edges()
			if not token.is_valid_int():
				printerr("ERROR: Invalid --tier token '%s' (expected 1..4 or 'all')." % token)
				quit(1)
				return []
			var t := int(token)
			if t < 1 or t > 4:
				printerr("ERROR: --tier out of range '%d' (expected 1..4)." % t)
				quit(1)
				return []
			if t not in selected:
				selected.append(t)
		i += 1
	if saw_tier_flag and selected.is_empty():
		printerr("ERROR: --tier specified with no valid tiers.")
		quit(1)
		return []
	return default_tiers if not saw_tier_flag else selected

func _setup_game(with_bridge: bool = false, cli_mode: bool = false) -> Dictionary:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1440, 900)
	var game = GameScene.instantiate()
	game.test_profile = true
	game.cli_agent_mode = cli_mode
	root.add_child(game)
	game.set_physics_process(false)
	await process_frame
	check(is_instance_valid(game) and game.is_node_ready(), "game.tscn enters tree and completes _ready()")
	check(game.flight.game == game and is_instance_valid(game.glossary), "game._ready() wires flight.game and @onready glossary")
	var bridge = null
	if with_bridge:
		bridge = BridgeScript.new()
		bridge.game = game
	return {"game": game, "bridge": bridge}

func _assert_bridge_ready(game) -> void:
	check(is_instance_valid(game) and bool(game.playing), "run_bridge() sets game.playing = true")
	check(is_instance_valid(game.layout) and is_instance_valid(game.body) and is_instance_valid(game.tabs), "run_bridge() builds layout, tabs, and sidebar body")
	check(game.hud != null and game.hud.game == game, "hud.game wired")

func _teardown_game(ctx: Dictionary) -> void:
	var bridge = ctx.get("bridge")
	var game = ctx.get("game")
	if bridge != null:
		bridge.stop()
		if bridge.http_server != null:
			bridge.http_server.bridge = null
		if bridge.registry != null:
			bridge.registry._entries.clear()
			bridge.registry._order.clear()
		bridge.registry = null
		bridge.http_server = null
		bridge.game = null
		ctx["bridge"] = null
	await process_frame
	if is_instance_valid(game):
		game.free()
	ctx["game"] = null
	await process_frame

func _new_world(seed_str: String, systems: int = 12, factions: int = 3, corp_factions: bool = true) -> Variant:
	var w = WorldScript.new()
	var opts := {"seed": seed_str, "systems": systems, "factions": factions, "avatar": {"name": "董事测试", "age": 30}}
	if corp_factions:
		opts["overrides"] = [{"regime": 4}, {"regime": 4}]
	w.new_game(opts)
	return w

func _find_adult_npc(world, exclude_ids: Array = [], must_not_oversee: bool = true) -> int:
	for pid: int in world.people:
		if pid in exclude_ids:
			continue
		if must_not_oversee and world.oversees(pid):
			continue
		if CorporateEquity.adult(world, world.people[pid]):
			return pid
	return 0

func _find_rival_firm(world, exclude_fid: int = 0, require_pure: bool = false) -> int:
	for fid: int in world.firms:
		if fid == exclude_fid:
			continue
		var firm: Dictionary = world.firms[fid]
		if world.oversees(int(firm.get("director", 0))):
			continue
		if require_pure and not CompanyWars.is_pure_company(world, fid):
			continue
		return fid
	return 0

func _ensure_pure_rival_firm(world, player_fid: int, name_str: String = "竞对商社") -> int:
	var existing := _find_rival_firm(world, player_fid, true)
	if existing != 0:
		return existing
	var npc := _find_adult_npc(world, [world.player])
	var port_id: int = world.ports.keys().front()
	world.people[npc].wallet = 25000
	return world.incorporate(name_str, npc, port_id, false, 0)

func _create_player_station_firm(world, label: String = "星海实业") -> Dictionary:
	var player: Dictionary = world.active()
	player.wallet = maxi(int(player.wallet), 200000)
	var anchor: int = int(player.loc)
	var site: Dictionary = world.ports.get(anchor, {})
	if site.is_empty() or site.build > 0:
		anchor = world.ports.keys().front()
		site = world.ports[anchor]
	var sys_id := int(site.system)
	var pos := Vector2(site.pos) + Vector2(1800, 1200)
	var port_id: int = world.port(sys_id, label + "港", pos, world.NEUTRAL, world.player, 0, true)
	var ok: bool = Economy.incorporate(world, port_id, label)
	var firm_id: int = int(world.ports.get(port_id, {}).get("firm", 0))
	if not ok or firm_id == 0:
		firm_id = world.incorporate(label, world.player, port_id, true, 10000)
	return {"port_id": port_id, "firm_id": firm_id}

func _find_button(container: Node, caption: String) -> Button:
	if not is_instance_valid(container):
		return null
	for button: Button in container.find_children("*", "Button", true, false):
		if button.text.begins_with(caption):
			return button
	return null

func _find_button_contains(container: Node, needle: String) -> Button:
	if not is_instance_valid(container):
		return null
	for button: Button in container.find_children("*", "Button", true, false):
		if needle in button.text:
			return button
	return null

func _contains_label_text(container: Node, needle: String) -> bool:
	if not is_instance_valid(container):
		return false
	for label: Label in container.find_children("*", "Label", true, false):
		if needle in label.text:
			return true
	return false

func _click_button(game, button: Button, allow_disabled: bool = false) -> bool:
	if not check(is_instance_valid(button) and (allow_disabled or not button.disabled), "button exists and clickable"):
		return false
	button.pressed.emit()
	await process_frame
	return true

func _is_ascii_snake(code: String) -> bool:
	if code.is_empty():
		return false
	for i in range(code.length()):
		var c := code.unicode_at(i)
		var is_lower := c >= 97 and c <= 122
		var is_digit := c >= 48 and c <= 57
		var is_under := c == 95
		if not (is_lower or is_digit or is_under):
			return false
	return true

func _opponent_name_supports_perspective() -> bool:
	for m: Dictionary in (CompanyWars as GDScript).get_script_method_list():
		if str(m.get("name", "")) == "opponent_name":
			var margs: Array = m.get("args", [])
			return margs.size() >= 3
	return false

# ==============================================================================
# TIER 1 — FEATURE COVERAGE (HAPPY PATHS, 31 TEST CASES)
# ==============================================================================

func _t1_a1() -> void:
	_current_case = "T1_A1"
	var ctx := await _setup_game(true, false)
	var game = ctx.game
	var bridge = ctx.bridge
	var res: Dictionary = bridge.execute_direct("new_game", {"seed": "e2e-t1-a1", "name": "星域董事", "systems": 12, "factions": 3}, {"state_mode": "summary"})
	check(bool(res.get("ok", false)), "AgentBridge new_game returns ok=true")
	_assert_bridge_ready(game)
	await _teardown_game(ctx)

func _t1_a2() -> void:
	_current_case = "T1_A2"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	game.world.new_game({"seed": "e2e-t1-a2", "systems": 12, "factions": 3, "avatar": {"name": "星域董事"}})
	var info := _create_player_station_firm(game.world, "星航总司")
	var fid: int = info.firm_id
	game.run_bridge()
	await process_frame
	_assert_bridge_ready(game)
	game.hud.equity.open(game, "company", fid)
	await process_frame
	check(game.hud.equity.mode == "company" and game.hud.equity.target_id == fid, "EquityView opens company mode")
	for i in range(CompanyHub.TABS.size()):
		var tab_btn := _find_button(game.body, CompanyHub.TABS[i])
		check(is_instance_valid(tab_btn), "tab button rendered: %s" % CompanyHub.TABS[i])
	for i in [1, 2, 3, 4, 0]:
		var btn := _find_button(game.body, CompanyHub.TABS[i])
		if await _click_button(game, btn):
			check(game.hud.equity.hub_tab == i, "clicking %s switches hub_tab to %d" % [CompanyHub.TABS[i], i])
	await _teardown_game(ctx)

func _t1_a3() -> void:
	_current_case = "T1_A3"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	game.world.new_game({"seed": "e2e-t1-a3", "systems": 12, "factions": 3, "avatar": {"name": "星域董事"}})
	var info := _create_player_station_firm(game.world, "天枢控股")
	var fid: int = info.firm_id
	var firm: Dictionary = game.world.firms[fid]
	firm.treasury = 10000
	firm.operating_profit = 2000
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	await process_frame
	for p: int in Finances.PERIODS:
		check(is_instance_valid(_find_button(game.body, "近 %d 天" % p)), "period button 近 %d 天 present" % p)
	var p7 := _find_button(game.body, "近 7 天")
	if await _click_button(game, p7):
		check(int(game.hud.equity.report_days) == 7, "period button updates report_days to 7")
	var ap_btn := _find_button(game.body, "开启全权托管")
	if await _click_button(game, ap_btn):
		check(bool(firm.policies.get("autopilot", false)), "Tab 0 autopilot toggle enables autopilot")
	var save_btn := _find_button(game.body, "保存")
	check(is_instance_valid(save_btn), "Tab 0 dividend save button present")
	var pay_btn := _find_button(game.body, "公司派息")
	if await _click_button(game, pay_btn):
		check(int(firm.operating_profit) < 2000, "Tab 0 settle dividend button distributes profit")
	await _teardown_game(ctx)

func _t1_a4() -> void:
	_current_case = "T1_A4"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t1-a4", "systems": 12, "factions": 3, "avatar": {"name": "星域董事"}})
	var info := _create_player_station_firm(w, "海运联合")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 10000
	var cap_id := _find_adult_npc(w, [w.player])
	var sid: int = w.ship(0, 0, cap_id, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[sid].firm = fid
	w.ships[sid].job = {"kind": "停泊待命", "source": pid, "system": w.ports[pid].system}
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	await process_frame
	if await _click_button(game, _find_button(game.body, CompanyHub.TABS[1])):
		var batch_btn := _find_button(game.body, "全员护航巡逻")
		if await _click_button(game, batch_btn):
			check(str(w.ships[sid].get("company_mode", "")) == "patrol", "Tab 1 batch patrol switches company ship mode")
	if await _click_button(game, _find_button(game.body, CompanyHub.TABS[2])):
		var pol_btn := _find_button(game.body, "商业减税")
		if await _click_button(game, pol_btn):
			check(str(w.ports[pid].get("company_policy", "")) == "trade_hub", "Tab 2 policy button sets trade_hub")
		var before_st := int(w.ports[pid].treasury)
		var inv_btn := _find_button(game.body, "注资 ¢1000")
		if await _click_button(game, inv_btn):
			check(int(w.ports[pid].treasury) == before_st + 1000 and int(firm.treasury) == 9000, "Tab 2 invest button transfers 1000 to station")
	await _teardown_game(ctx)

func _t1_a5() -> void:
	_current_case = "T1_A5"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t1-a5", "systems": 12, "factions": 3, "avatar": {"name": "星域董事"}})
	var info := _create_player_station_firm(w, "银河财团")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 50000
	w.active().wallet = 50000
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	await process_frame
	if await _click_button(game, _find_button(game.body, CompanyHub.TABS[3])):
		var appoint_btn := _find_button(game.body, "任命")
		if await _click_button(game, appoint_btn):
			check(not firm.executives.is_empty(), "Tab 3 appoint button assigns executive")
		var dismiss_btn := _find_button(game.body, "解职")
		if await _click_button(game, dismiss_btn):
			check(firm.executives.is_empty(), "Tab 3 dismiss button removes executive")
		check(is_instance_valid(_find_button(game.body, "投董事长票")), "Tab 3 vote director button rendered")
	if await _click_button(game, _find_button(game.body, CompanyHub.TABS[4])):
		var inj_btn := _find_button(game.body, "董事长注资 ¢1000")
		if await _click_button(game, inj_btn):
			check(int(firm.treasury) == 51000, "Tab 4 inject capital adds 1000")
		var bond_btn := _find_button(game.body, "发行 ¢2000 债券")
		if await _click_button(game, bond_btn):
			check(firm.bonds.size() == 1, "Tab 4 issue bond creates bond")
		var bb_btn := _find_button(game.body, "回购 1 股")
		if await _click_button(game, bb_btn):
			check(int(firm.treasury_shares) == 1, "Tab 4 buyback repurchases 1 share")
		var pledge_btn := _find_button(game.body, "质押 1 股融资")
		if await _click_button(game, pledge_btn):
			check(firm.pledges.size() == 1, "Tab 4 pledge creates share pledge")
		check(_contains_label_text(game.body, "商业战与资产冲突"), "Tab 4 displays commercial wars section")
	await _teardown_game(ctx)

func _t1_b1() -> void:
	_current_case = "T1_B1"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b1", "name": "桥接董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	w.active().wallet = 200000
	var base_port := int(w.active().loc)
	var sys_id := int(w.ports[base_port].system)
	var p1: int = w.port(sys_id, "代理前哨", Vector2(w.ports[base_port].pos) + Vector2(1600, 900), w.NEUTRAL, w.player, 0, true)
	var r1: Dictionary = bridge.execute_direct("incorporate_station", {"port": p1, "name": "前哨实业"}, {"state_mode": "none"})
	check(bool(r1.get("ok", false)) and int(r1.get("result", {}).get("firm", 0)) > 0, "incorporate_station succeeds via bridge")
	var fid1 := int(r1.get("result", {}).get("firm", 0))
	var s1: int = w.ship(0, w.player, 0, w.NEUTRAL, sys_id, w.ports[base_port].pos, base_port)
	var r2: Dictionary = bridge.execute_direct("incorporate_ship", {"ship": s1, "name": "单船航运"}, {"state_mode": "none"})
	check(bool(r2.get("ok", false)) and int(r2.get("result", {}).get("firm", 0)) > 0, "incorporate_ship succeeds via bridge")
	var s2: int = w.ship(0, w.player, 0, w.NEUTRAL, sys_id, w.ports[base_port].pos, base_port)
	var r3: Dictionary = bridge.execute_direct("contribute_ship", {"ship": s2, "firm": fid1}, {"state_mode": "none"})
	check(bool(r3.get("ok", false)) and int(w.ships[s2].get("firm", 0)) == fid1, "contribute_ship transfers ship to firm")
	await _teardown_game(ctx)

func _t1_b2() -> void:
	_current_case = "T1_B2"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b2", "name": "高管董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var info := _create_player_station_firm(game.world, "高管航运")
	var fid: int = info.firm_id
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 3
	game.refresh()
	await process_frame
	var r1: Dictionary = bridge.execute_direct("appoint_executive", {"firm": fid, "role": "cfo", "person": game.world.player}, {"state_mode": "none"})
	await process_frame
	check(bool(r1.get("ok", false)) and int(game.world.firms[fid].executives.get("cfo", 0)) == game.world.player, "appoint_executive succeeds")
	check(_contains_label_text(game.body, game.world.active().name), "appoint_executive triggers game.refresh() updating Tab 3 UI")
	var r2: Dictionary = bridge.execute_direct("dismiss_executive", {"firm": fid, "role": "cfo"}, {"state_mode": "none"})
	await process_frame
	check(bool(r2.get("ok", false)) and not game.world.firms[fid].executives.has("cfo"), "dismiss_executive succeeds")
	check(_contains_label_text(game.body, "首席财务官 (CFO)：空缺"), "dismiss_executive triggers game.refresh() updating Tab 3 UI")
	await _teardown_game(ctx)

func _t1_b3() -> void:
	_current_case = "T1_B3"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b3", "name": "运营董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	var info := _create_player_station_firm(w, "运营航运")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	var cap_id := _find_adult_npc(w, [w.player])
	var sid: int = w.ship(0, 0, cap_id, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[sid].firm = fid
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 0
	game.refresh()
	await process_frame
	var r1: Dictionary = bridge.execute_direct("configure_autopilot", {"firm": fid, "enabled": true, "risk": "aggressive", "min_cash": 2500, "auto_dividend": false}, {"state_mode": "none"})
	await process_frame
	check(bool(r1.get("ok", false)) and bool(w.firms[fid].policies.get("autopilot", false)) and int(w.firms[fid].policies.get("min_cash", 0)) == 2500, "configure_autopilot updates policies")
	check(is_instance_valid(_find_button(game.body, "关闭全权托管")), "configure_autopilot refreshes Tab 0 UI button")
	var r2: Dictionary = bridge.execute_direct("batch_fleet_mode", {"firm": fid, "mode": "auto_mine"}, {"state_mode": "none"})
	check(bool(r2.get("ok", false)) and str(w.ships[sid].get("company_mode", "")) == "auto_mine", "batch_fleet_mode sets auto_mine")
	var r3: Dictionary = bridge.execute_direct("set_station_policy", {"firm": fid, "port": pid, "policy": "fortress"}, {"state_mode": "none"})
	check(bool(r3.get("ok", false)) and str(w.ports[pid].get("company_policy", "")) == "fortress", "set_station_policy sets fortress")
	await _teardown_game(ctx)

func _t1_b4() -> void:
	_current_case = "T1_B4"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b4", "name": "资本董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	var info := _create_player_station_firm(w, "资本航运")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 500000
	var rival := _ensure_pure_rival_firm(w, fid, "目标商社")
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	var r1: Dictionary = bridge.execute_direct("issue_company_bond", {"firm": fid, "principal": 2000, "term_days": 60}, {"state_mode": "none"})
	await process_frame
	check(bool(r1.get("ok", false)) and w.firms[fid].get("bonds", []).size() == 1, "issue_company_bond creates bond")
	check(_contains_label_text(game.body, "存续债券：1 笔"), "issue_company_bond calls game.refresh()")
	var r2: Dictionary = bridge.execute_direct("company_buyback", {"firm": fid, "shares": 1}, {"state_mode": "none"})
	check(bool(r2.get("ok", false)) and int(w.firms[fid].treasury_shares) == 1, "company_buyback repurchases share")
	var price := int(w.Equity.overview(w, rival).unit_price)
	var r3: Dictionary = bridge.execute_direct("tender_offer", {"acquirer": fid, "target": rival, "offer_price": price * 2}, {"state_mode": "none"})
	check(bool(r3.get("ok", false)) and int(r3.get("result", {}).get("acquired", 0)) > 0, "tender_offer acquires target shares")
	await _teardown_game(ctx)

func _t1_b5() -> void:
	_current_case = "T1_B5"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b5", "name": "商战董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	var info := _create_player_station_firm(w, "暗影资本")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 10000
	var rival := _ensure_pure_rival_firm(w, fid, "明光商社")
	var reg_names: Array = bridge.registry.describe_actions(bridge, "", "", true).map(func(e): return str(e.get("name", "")))
	check("start_corporate_scheme" in reg_names, "ActionRegistry registers start_corporate_scheme")
	check("fund_scheme" in reg_names, "ActionRegistry registers fund_scheme")
	check("resolve_scheme" in reg_names, "ActionRegistry registers resolve_scheme")
	var r1: Dictionary = bridge.execute_direct("start_corporate_scheme", {"target_firm": rival, "kind": "trade_espionage", "sponsor_firm": fid}, {"state_mode": "none"})
	check(bool(r1.get("ok", false)) and w.campaign.schemes.has(w.player), "start_corporate_scheme starts scheme")
	var r2: Dictionary = bridge.execute_direct("fund_scheme", {}, {"state_mode": "none"})
	check(bool(r2.get("ok", false)), "fund_scheme executes via AgentBridge")
	if w.campaign.schemes.has(w.player):
		w.campaign.schemes[w.player].stage = 3
	var r3: Dictionary = bridge.execute_direct("resolve_scheme", {}, {"state_mode": "none"})
	check(bool(r3.get("ok", false)) and not w.campaign.schemes.has(w.player), "resolve_scheme completes via AgentBridge")
	await _teardown_game(ctx)

func _t1_b6() -> void:
	_current_case = "T1_B6"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t1-b6", "name": "观察董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	var info := _create_player_station_firm(w, "远征商社")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 30000
	var rival := _ensure_pure_rival_firm(w, fid, "对手商社")
	CompanyWars.grant_firm_pretext(w, fid, rival)
	var r_war: Dictionary = bridge.execute_direct("declare_firm_war", {"firm": fid, "target_firm": rival}, {"state_mode": "none"})
	check(bool(r_war.get("ok", false)) and not CompanyWars.active_wars_for_firm(w, fid).is_empty(), "declare_firm_war starts firm war via bridge")
	var r_peace: Dictionary = bridge.execute_direct("settle_firm_war", {"firm": fid, "target_firm": rival, "winner": "white"}, {"state_mode": "none"})
	check(bool(r_peace.get("ok", false)) and CompanyWars.active_wars_for_firm(w, fid).is_empty(), "settle_firm_war settles firm war via bridge")
	var obs: Dictionary = bridge.execute_direct("observe", {"scope": ["equity"]}, {"state_mode": "scoped"})
	var obs_state: Dictionary = obs.get("state", {})
	check(bool(obs.get("ok", false)), "observe equity returns ok")
	check(obs_state.get("firms", []) is Array and not (obs_state.get("firms", []) as Array).is_empty(), "observe equity populates non-empty firms")
	check(obs_state.get("shares", {}) is Dictionary and not (obs_state.get("shares", {}) as Dictionary).is_empty(), "observe equity populates non-empty shares")
	await _teardown_game(ctx)

func _t1_c1() -> void:
	_current_case = "T1_C1"
	var w = _new_world("e2e-t1-c1")
	var info := _create_player_station_firm(w, "注资实业")
	var fid: int = info.firm_id
	var before_w := int(w.active().wallet)
	var before_t := int(w.firms[fid].treasury)
	var res := CorporateFinance.inject_capital(w, fid, 3000)
	check(bool(res.get("ok", false)), "inject_capital returns ok")
	check(int(w.active().wallet) == before_w - 3000 and int(w.firms[fid].treasury) == before_t + 3000, "inject_capital transfers wallet to treasury")
	var rep := Finances.report(w, 30)
	check(rep.assets.any(func(a): return int(a.id) == -fid and a.lines.has("董事长注资")), "inject_capital recorded in Finances")

func _t1_c2() -> void:
	_current_case = "T1_C2"
	var w = _new_world("e2e-t1-c2")
	var info := _create_player_station_firm(w, "回购实业")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 100000
	firm.satisfaction = 70
	var price := int(CorporateEquity.overview(w, fid).unit_price)
	var before_t := int(firm.treasury)
	var res := CorporateFinance.buyback(w, fid, 2)
	check(bool(res.get("ok", false)) and int(res.get("bought", 0)) == 2, "buyback repurchases 2 shares")
	check(int(firm.treasury_shares) == 2 and int(firm.treasury) == before_t - 2 * price, "buyback moves shares to treasury_shares and deducts cash")
	check(int(firm.satisfaction) > 70 and int(firm.satisfaction) <= 100, "buyback boosts satisfaction within cap")
	check(CorporateEquity.valid(w.snapshot()), "buyback preserves CorporateEquity.valid()")

func _t1_c3() -> void:
	_current_case = "T1_C3"
	var w = _new_world("e2e-t1-c3")
	var info := _create_player_station_firm(w, "发债实业")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 5000
	var res := CorporateFinance.issue_bond(w, fid, 2000, 30)
	check(bool(res.get("ok", false)) and firm.get("bonds", []).size() == 1, "issue_bond appends bond")
	check(int(firm.treasury) == 7000, "issue_bond adds principal to treasury")
	var coupon := int(res.get("coupon_pct", 12))
	var expected_due := 2000 + 2000 * coupon / 100
	w.tick(30)
	check(firm.get("bonds", []).is_empty(), "bond matures and clears after 30 days")
	check(int(firm.treasury) <= 7000 - expected_due + 500, "bond repayment deducted from treasury on maturity")

func _t1_c4() -> void:
	_current_case = "T1_C4"
	var w = _new_world("e2e-t1-c4")
	var info := _create_player_station_firm(w, "质押实业")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	var before_shares := int(w.active().shares.get(fid, 0))
	var before_w := int(w.active().wallet)
	var res := CorporateFinance.pledge_shares(w, fid, 1)
	var loan := int(res.get("loan", 0))
	check(bool(res.get("ok", false)) and loan > 0 and firm.get("pledges", []).size() == 1, "pledge_shares creates pledge and pays loan")
	check(int(w.active().wallet) == before_w + loan and int(w.active().shares.get(fid, 0)) == before_shares - 1, "pledge_shares updates wallet and shares")
	check(CorporateEquity.valid(w.snapshot()), "CorporateEquity.valid() passes while pledge is active")
	w.active().wallet = loan + 5000
	w.tick(90)
	check(firm.get("pledges", []).is_empty() and int(w.active().shares.get(fid, 0)) == before_shares, "pledge redeems shares cleanly on maturity")

func _t1_c5() -> void:
	_current_case = "T1_C5"
	var w = _new_world("e2e-t1-c5")
	var info := _create_player_station_firm(w, "并购母司")
	var acq: int = info.firm_id
	w.firms[acq].treasury = 500000
	var tgt := _find_rival_firm(w, acq)
	var price := int(CorporateEquity.overview(w, tgt).unit_price)
	var res := CorporateFinance.tender_offer(w, acq, tgt, price * 2)
	check(bool(res.get("ok", false)) and bool(res.get("controlled", false)), "tender_offer gains majority control")
	check(int(w.firms[tgt].director) == w.player and int(w.firms[tgt].get("parent_firm", 0)) == acq, "tender_offer transfers director and sets parent_firm")
	w.firms[acq].operating_profit = 2000
	w.firms[acq].last_dividend_day = 0
	w.day = 30
	Dividends.monthly(w)
	var rep := Finances.company_report(w, acq, 30)
	check(rep.has("income") and rep.has("expense") and rep.has("net") and rep.has("categories"), "company_report returns structured company financials")

func _t1_d1() -> void:
	_current_case = "T1_D1"
	var w = _new_world("e2e-t1-d1")
	var info := _create_player_station_firm(w, "高管测试")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 20000
	var npc := _find_adult_npc(w, [w.player])
	var r1 := Executives.appoint(w, fid, "cfo", w.player)
	var r2 := Executives.appoint(w, fid, "coo", npc)
	check(bool(r1.get("ok", false)) and bool(r2.get("ok", false)), "appoint CFO and COO")
	var bon := Executives.bonuses(w, fid)
	check(int(bon.cost_reduction_pct) > 0 and int(bon.ops_bonus_pct) > 0 and int(bon.monthly_salary) > 0, "bonuses calculates non-zero role bonuses and monthly salary")
	var before_t := int(firm.treasury)
	w.day = 30
	Executives.daily(w)
	check(int(firm.treasury) == before_t - int(bon.monthly_salary), "day 30 Executives.daily deducts monthly salary")
	var before_op := int(w.Politics.opinion(w, npc, w.player))
	var dis := Executives.dismiss(w, fid, "coo")
	check(bool(dis.get("ok", false)) and not firm.executives.has("coo"), "dismiss removes COO")
	check(int(w.Politics.opinion(w, npc, w.player)) == maxi(-100, before_op - 10), "dismiss lowers NPC executive opinion by 10")

func _t1_d2() -> void:
	_current_case = "T1_D2"
	var w = _new_world("e2e-t1-d2")
	var info := _create_player_station_firm(w, "挖角东家")
	var dst: int = info.firm_id
	w.firms[dst].treasury = 20000
	var src := _find_rival_firm(w, dst)
	var target_exec := _find_adult_npc(w, [w.player, w.firms[src].director])
	Executives.ensure_firm(w.firms[src])
	w.firms[src].executives["coo"] = target_exec
	w.people[target_exec].opinions[w.firms[src].director] = -40
	var before_w := int(w.people[target_exec].wallet)
	var res := Executives.poach(w, src, "coo", dst, 3000)
	check(bool(res.get("ok", false)) and int(w.firms[dst].executives.get("coo", 0)) == target_exec and not w.firms[src].executives.has("coo"), "poach transfers disgruntled executive")
	check(int(w.firms[dst].treasury) == 17000 and int(w.people[target_exec].wallet) == before_w + 3000, "poach transfers offer_bonus to executive")
	var rep := Finances.company_report(w, dst, 30)
	check(int(rep.company.expense) >= 3000, "poach expense recorded in Finances")

func _t1_d3() -> void:
	_current_case = "T1_D3"
	var w = _new_world("e2e-t1-d3")
	var info := _create_player_station_firm(w, "舰队运维")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	w.firms[fid].treasury = 20000
	var cap := _find_adult_npc(w, [w.player])
	var sid: int = w.ship(0, 0, cap, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[sid].firm = fid
	var ap := CompanyOps.configure_autopilot(w, fid, true, "aggressive", 1500, false)
	check(bool(ap.ok) and w.firms[fid].policies.risk == "aggressive" and int(w.firms[fid].policies.min_cash) == 1500 and not bool(w.firms[fid].policies.auto_dividend), "configure_autopilot stores full policy config")
	var sm := CompanyOps.set_ship_mode(w, fid, sid, "auto_trade")
	check(bool(sm.ok) and str(w.ships[sid].get("company_mode", "")) == "auto_trade", "set_ship_mode switches crewed ship")
	var bm := CompanyOps.batch_fleet_mode(w, fid, "patrol")
	check(bool(bm.ok) and int(bm.get("count", 0)) == 1 and str(w.ships[sid].get("company_mode", "")) == "patrol", "batch_fleet_mode updates crewed ship")
	var sp := CompanyOps.set_station_policy(w, fid, pid, "trade_hub")
	check(bool(sp.ok) and str(w.ports[pid].get("company_policy", "")) == "trade_hub", "set_station_policy updates policy")
	var before_st := int(w.ports[pid].treasury)
	var inv := CompanyOps.invest_station(w, fid, pid, 2000)
	check(bool(inv.ok) and int(w.ports[pid].treasury) == before_st + 2000 and int(w.firms[fid].treasury) == 18000, "invest_station transfers funds")

func _t1_d4() -> void:
	_current_case = "T1_D4"
	# Compare ops_bonus_pct (COO) + trade_hub policy vs baseline on identical deterministic worlds
	var w_base = _new_world("e2e-t1-d4-ops")
	var w_buff = _new_world("e2e-t1-d4-ops")
	var base_info := _create_player_station_firm(w_base, "基准商社")
	var buff_info := _create_player_station_firm(w_buff, "增效商社")
	var b_fid: int = base_info.firm_id
	var u_fid: int = buff_info.firm_id
	var b_pid: int = base_info.port_id
	var u_pid: int = buff_info.port_id
	w_base.ports[b_pid].modules = [w_base.Industry.Module.MINE, w_base.Industry.Module.SOLAR]
	w_buff.ports[u_pid].modules = [w_buff.Industry.Module.MINE, w_buff.Industry.Module.SOLAR]
	w_base.Industry.update_market(w_base.ports[b_pid])
	w_buff.Industry.update_market(w_buff.ports[u_pid])
	for w_pair in [[w_base, b_pid], [w_buff, u_pid]]:
		var st: Dictionary = w_pair[0].ports[w_pair[1]]
		st.pop = 800
		st.stability = 85.0
		st.tax_rate = 0.15
		st.treasury = 5000
		for ware in [w_pair[0].Industry.Ware.RATIONS, w_pair[0].Industry.Ware.WATER, w_pair[0].Industry.Ware.ENERGY]:
			st.stock[ware] = maxi(int(st.stock[ware]), 200)
	var mkt_pid := 0
	for pid_k: int in w_base.ports:
		var st: Dictionary = w_base.ports[pid_k]
		if pid_k != b_pid and int(st.build) == 0 and not st.get("landing_only", false) and not w_base.hostile(w_base.NEUTRAL, int(st.flag)) and int(st.treasury) >= 5000:
			mkt_pid = pid_k
			break
	var b_cap := _find_adult_npc(w_base, [w_base.player])
	var u_cap := _find_adult_npc(w_buff, [w_buff.player])
	var b_ship: int = w_base.ship(0, 0, b_cap, w_base.NEUTRAL, w_base.ports[mkt_pid].system, w_base.ports[mkt_pid].pos, mkt_pid)
	var u_ship: int = w_buff.ship(0, 0, u_cap, w_buff.NEUTRAL, w_buff.ports[mkt_pid].system, w_buff.ports[mkt_pid].pos, mkt_pid)
	w_base.ships[b_ship].firm = b_fid
	w_buff.ships[u_ship].firm = u_fid
	w_base.ships[b_ship].cargo[w_base.Industry.Ware.ORE] = 20
	w_buff.ships[u_ship].cargo[w_buff.Industry.Ware.ORE] = 20
	w_base.berth(w_base.ride(), b_pid)
	w_buff.berth(w_buff.ride(), u_pid)
	w_buff.active().stats.stewardship = 18
	w_buff.active().stats.diplomacy = 18
	Executives.appoint(w_buff, u_fid, "coo", w_buff.player)
	CompanyOps.set_station_policy(w_buff, u_fid, u_pid, "trade_hub")
	var b_cash_start := int(w_base.ports[b_pid].treasury) + int(w_base.firms[b_fid].treasury)
	var u_cash_start := int(w_buff.ports[u_pid].treasury) + int(w_buff.firms[u_fid].treasury)
	var b_val_start := int(w_base.StationEquity.net_assets(w_base.ports[b_pid])) + int(w_base.firms[b_fid].treasury)
	var u_val_start := int(w_buff.StationEquity.net_assets(w_buff.ports[u_pid])) + int(w_buff.firms[u_fid].treasury)
	Economy.exchange(w_base, w_base.ships[b_ship], w_base.ports[mkt_pid], w_base.Industry.Ware.ORE, -20)
	Economy.exchange(w_buff, w_buff.ships[u_ship], w_buff.ports[mkt_pid], w_buff.Industry.Ware.ORE, -20)
	Economy.trade(w_base, b_pid, w_base.Industry.Ware.ENERGY, 10)
	Economy.trade(w_buff, u_pid, w_buff.Industry.Ware.ENERGY, 10)
	for _step in range(12):
		w_base.day += 1
		w_buff.day += 1
		Economy.population_day(w_base)
		Economy.population_day(w_buff)
		if (_step + 1) % 6 == 0:
			Economy.produce(w_base, w_base.ports[b_pid])
			Economy.produce(w_buff, w_buff.ports[u_pid])
	var b_cash_gain := (int(w_base.ports[b_pid].treasury) + int(w_base.firms[b_fid].treasury)) - b_cash_start
	var u_cash_gain := (int(w_buff.ports[u_pid].treasury) + int(w_buff.firms[u_fid].treasury)) - u_cash_start
	var b_gain := (int(w_base.StationEquity.net_assets(w_base.ports[b_pid])) + int(w_base.firms[b_fid].treasury)) - b_val_start
	var u_gain := (int(w_buff.StationEquity.net_assets(w_buff.ports[u_pid])) + int(w_buff.firms[u_fid].treasury)) - u_val_start
	check(b_cash_gain > 0 and b_gain > 0, "baseline firm trade and station ops produce positive economic gain")
	check(u_gain > b_gain or u_cash_gain > b_cash_gain, "COO ops_bonus_pct + trade_hub policy yields higher economic output than baseline")

	# Compare Admiral fleet_power_pct in combat damage + fortress policy in StationAssault
	var w_c0 = _new_world("e2e-t1-d4-cbt")
	var w_c1 = _new_world("e2e-t1-d4-cbt")
	var c0_info := _create_player_station_firm(w_c0, "普通舰队")
	var c1_info := _create_player_station_firm(w_c1, "司令舰队")
	w_c1.active().stats.martial = 18
	w_c1.active().stats.stewardship = 18
	Executives.appoint(w_c1, c1_info.firm_id, "admiral", w_c1.player)
	var s0_id: int = w_c0.ship(0, 0, _find_adult_npc(w_c0, [w_c0.player]), w_c0.NEUTRAL, 0, Vector2(0, 0))
	var s1_id: int = w_c1.ship(0, 0, _find_adult_npc(w_c1, [w_c1.player]), w_c1.NEUTRAL, 0, Vector2(0, 0))
	w_c0.ships[s0_id].firm = c0_info.firm_id
	w_c1.ships[s1_id].firm = c1_info.firm_id
	w_c0.ships[s0_id].heading = 0.0
	w_c1.ships[s1_id].heading = 0.0
	var t0_id: int = w_c0.ship(0, 0, 0, 0, 0, Vector2(220, 0))
	var t1_id: int = w_c1.ship(0, 0, 0, 0, 0, Vector2(220, 0))
	w_c0.ships[s0_id].raid = 0
	w_c1.ships[s1_id].raid = 0
	w_c0.ships[t0_id].battle.shield = false
	w_c1.ships[t1_id].battle.shield = false
	var hp0_before := float(w_c0.ships[t0_id].hp)
	var hp1_before := float(w_c1.ships[t1_id].hp)
	Combat.auto_fire(w_c0, w_c0.ships[s0_id], w_c0.ships[t0_id])
	Combat.auto_fire(w_c1, w_c1.ships[s1_id], w_c1.ships[t1_id])
	for _f in range(30):
		Combat.project(w_c0, 0, 0.05)
		Combat.project(w_c1, 0, 0.05)
	var dmg0 := hp0_before - float(w_c0.ships.get(t0_id, {}).get("hp", 0.0))
	var dmg1 := hp1_before - float(w_c1.ships.get(t1_id, {}).get("hp", 0.0))
	check(dmg1 > dmg0, "Admiral fleet_power_pct increases company ship combat damage over baseline")

	# Fortress policy resilience check on StationAssault defense nodes
	CompanyOps.set_station_policy(w_c1, c1_info.firm_id, c1_info.port_id, "fortress")
	var fort_site: Dictionary = w_c1.ports[c1_info.port_id]
	var bal_site: Dictionary = w_c0.ports[c0_info.port_id]
	var lead0: Dictionary = w_c0.ride()
	var lead1: Dictionary = w_c1.ride()
	w_c0.depart(lead0)
	w_c1.depart(lead1)
	lead0.pos = Vector2(bal_site.pos) + Vector2(900, 0)
	lead1.pos = Vector2(fort_site.pos) + Vector2(900, 0)
	StationAssault.start(w_c0, bal_site, lead0, w_c0.NEUTRAL, false)
	StationAssault.start(w_c1, fort_site, lead1, w_c1.NEUTRAL, false)
	var hp_bal := 0.0
	for nid: int in bal_site.get("assault", {}).get("nodes", []):
		hp_bal += float(w_c0.ships[nid].hp)
	var hp_fort := 0.0
	for nid: int in fort_site.get("assault", {}).get("nodes", []):
		hp_fort += float(w_c1.ships[nid].hp)
	check(hp_fort > hp_bal or int(fort_site.get("defense", 0)) > int(bal_site.get("defense", 0)), "fortress policy increases station defense resilience over balanced")

func _t1_d5() -> void:
	_current_case = "T1_D5"
	var w = _new_world("e2e-t1-d5")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	firm.treasury = 10000
	firm.operating_profit = 1000
	firm.satisfaction = 60
	firm.executives = {}
	w.day = 15
	CompanyAI.daily(w)
	check(not firm.executives.is_empty(), "CompanyAI appoints vacant executives on day 15")
	check(int(firm.satisfaction) == 61, "CompanyAI raises satisfaction when operating_profit > 0")

func _t1_e1() -> void:
	_current_case = "T1_E1"
	var w = _new_world("e2e-t1-e1")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	var voter := _find_adult_npc(w, [w.player, int(firm.director)])
	for p: Dictionary in w.people.values():
		p.shares.erase(rival)
	w.active().shares[rival] = int(firm.issued) * 40 / 100
	w.people[voter].shares[rival] = int(firm.issued) * 20 / 100
	w.people[int(firm.director)].shares[rival] = int(firm.issued) - int(w.active().shares[rival]) - int(w.people[voter].shares[rival])
	w.people[voter].opinions[w.player] = 80
	w.active().stats.diplomacy = 15
	var res := Relations.request_support(w, rival, voter)
	check(bool(res.get("accepted", false)) and int(firm.ballots.get(voter, 0)) == w.player, "request_support flips trusted voter ballot")
	check(int(firm.director) == w.player, "request_support majority updates company director")

func _t1_e2() -> void:
	_current_case = "T1_E2"
	var w = _new_world("e2e-t1-e2")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	var voter := _find_adult_npc(w, [w.player, int(firm.director)])
	for p: Dictionary in w.people.values():
		p.shares.erase(rival)
	w.active().shares[rival] = int(firm.issued) * 40 / 100
	w.people[voter].shares[rival] = int(firm.issued) * 20 / 100
	w.people[int(firm.director)].shares[rival] = int(firm.issued) - int(w.active().shares[rival]) - int(w.people[voter].shares[rival])
	var before_op := int(w.Politics.opinion(w, voter, w.player))
	w.active().hooks[voter] = {"kind": "trade_secret", "strength": 2, "expires": w.day + 120}
	var res := Relations.coerce_support(w, rival, voter)
	check(bool(res.get("accepted", false)) and not w.active().hooks.has(voter), "coerce_support consumes valid hook")
	check(int(firm.ballots.get(voter, 0)) == w.player and int(firm.director) == w.player, "coerce_support flips ballot and updates board")
	check(int(w.Politics.opinion(w, voter, w.player)) == maxi(-100, before_op - 20), "coerce_support reduces voter opinion by 20")

func _t1_e3() -> void:
	_current_case = "T1_E3"
	var w = _new_world("e2e-t1-e3")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	var old_dir := int(firm.director)
	var challenger := _find_adult_npc(w, [w.player, old_dir])
	for p: Dictionary in w.people.values():
		p.shares.erase(rival)
	w.people[challenger].shares[rival] = int(firm.issued) * 60 / 100
	w.people[old_dir].shares[rival] = int(firm.issued) - int(w.people[challenger].shares[rival])
	firm.satisfaction = 15
	var res := Relations.evaluate_board(w, rival)
	check(bool(res.get("recalled", false)) and int(firm.director) == challenger, "evaluate_board recalls director when satisfaction < 30 and challenger holds majority")

func _t1_e4() -> void:
	_current_case = "T1_E4"
	var w = _new_world("e2e-t1-e4")
	var info := _create_player_station_firm(w, "做空基金")
	var src: int = info.firm_id
	w.firms[src].treasury = 5000
	var tgt := _find_rival_firm(w, src)
	w.firms[tgt].treasury = 10000
	w.firms[tgt].operating_profit = 1500
	w.firms[tgt].satisfaction = 75
	check(Society.corporate_scheme(w, tgt, "short_rumor", src), "corporate_scheme starts short_rumor")
	check(Society.fund_scheme(w), "fund_scheme funds short_rumor")
	w.campaign.schemes[w.player].stage = 3
	check(Society.resolve_scheme(w), "resolve_scheme resolves short_rumor")
	check(int(w.firms[tgt].operating_profit) < 1500 and int(w.firms[tgt].satisfaction) == 60, "short_rumor lowers target operating_profit and satisfaction by 15")

func _t1_e5() -> void:
	_current_case = "T1_E5"
	var w = _new_world("e2e-t1-e5")
	var info := _create_player_station_firm(w, "谍报商社")
	var src: int = info.firm_id
	w.firms[src].treasury = 10000
	var tgt := _ensure_pure_rival_firm(w, src, "目标公司")
	check(Society.corporate_scheme(w, tgt, "trade_espionage", src), "start trade_espionage")
	w.campaign.schemes[w.player].stage = 3
	check(Society.resolve_scheme(w), "resolve trade_espionage")
	var tgt_dir := int(w.firms[tgt].director)
	check(w.active().hooks.get(tgt_dir, {}).get("kind", "") == "trade_secret", "trade_espionage grants trade_secret hook")
	check(w.campaign.get("casus_belli", {}).has("firm:%d:%d" % [src, tgt]), "trade_espionage grants firm pretext")

	var exec_id := _find_adult_npc(w, [w.player, tgt_dir])
	Executives.ensure_firm(w.firms[tgt])
	w.firms[tgt].executives["admiral"] = exec_id
	w.people[exec_id].opinions[tgt_dir] = 50
	check(Society.corporate_scheme(w, tgt, "turn_exec", src), "start turn_exec")
	w.campaign.schemes[w.player].stage = 3
	check(Society.resolve_scheme(w), "resolve turn_exec")
	check(int(w.people[exec_id].opinions[tgt_dir]) == 15 and int(w.firms[src].executives.get("admiral", 0)) == exec_id, "turn_exec lowers opinion and transfers executive")

func _t1_f1() -> void:
	_current_case = "T1_F1"
	var w = _new_world("e2e-t1-f1")
	var info := _create_player_station_firm(w, "私掠航运")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 15000
	var tflag := 0
	var sp := CompanyWars.start_pretext(w, fid, tflag, "tariff_dispute")
	check(bool(sp.get("ok", false)), "start_pretext succeeds")
	w.tick(45)
	check(CompanyWars.has_ready_pretext(w, fid, tflag), "pretext ready after 45 ticks")
	var dw := CompanyWars.declare_war(w, fid, tflag)
	check(bool(dw.get("ok", false)) and CompanyWars.at_war(w, fid, tflag), "declare_war succeeds")
	var war: Dictionary = dw.get("war", {})
	var opp := CompanyWars.opponent_name(w, war)
	check(opp == w.flag_name(tflag) and not opp.is_empty(), "opponent_name returns faction name for privateer war")
	var peace := CompanyWars.sign_peace(w, fid, tflag, "white")
	check(bool(peace.get("ok", false)) and not CompanyWars.at_war(w, fid, tflag) and CompanyWars.in_truce(w, fid, tflag), "sign_peace clears war and starts truce")

func _t1_f2() -> void:
	_current_case = "T1_F2"
	var w = _new_world("e2e-t1-f2")
	var info := _create_player_station_firm(w, "借口甲")
	var fid1: int = info.firm_id
	var fid2 := _ensure_pure_rival_firm(w, fid1, "借口乙")
	var gr := CompanyWars.grant_firm_pretext(w, fid1, fid2, "trade_espionage", 180)
	check(bool(gr.get("ok", false)), "grant_firm_pretext succeeds")
	w.tick(5)
	check(w.campaign.get("casus_belli", {}).has("firm:%d:%d" % [fid1, fid2]), "firm:%d:%d pretext persists across world.tick(5)" % [fid1, fid2])

func _t1_f3() -> void:
	_current_case = "T1_F3"
	var w = _new_world("e2e-t1-f3")
	var info := _create_player_station_firm(w, "商战甲")
	var fid1: int = info.firm_id
	w.firms[fid1].treasury = 25000
	var fid2 := _ensure_pure_rival_firm(w, fid1, "商战乙")
	CompanyWars.grant_firm_pretext(w, fid1, fid2)
	var dw := CompanyWars.declare_firm_war(w, fid1, fid2)
	check(bool(dw.get("ok", false)) and not CompanyWars.active_wars_for_firm(w, fid1).is_empty(), "declare_firm_war creates active war")
	var st := CompanyWars.settle_firm_war(w, fid1, fid2, "white")
	check(bool(st.get("ok", false)) and CompanyWars.active_wars_for_firm(w, fid1).is_empty(), "settle_firm_war clears active war")
	var sym_key := "firm:%d:%d" % [mini(fid1, fid2), maxi(fid1, fid2)]
	check(int(w.campaign.get("company_truces", {}).get(sym_key, 0)) > w.day, "settle_firm_war records symmetric truce")

func _t1_f4() -> void:
	_current_case = "T1_F4"
	var w = _new_world("e2e-t1-f4")
	var info := _create_player_station_firm(w, "时序公司")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 5000
	firm.operating_profit = 0
	firm.last_dividend_day = 0
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 1000, true)
	w.day = 0
	var b_ok: Dictionary = CorporateFinance.issue_bond(w, fid, 1000, 30) # due_day = 30
	check(bool(b_ok.get("ok", false)), "bond issued on day 0 maturing day 30")
	w.day = 29
	w.tick(1)
	var briefing := str(firm.get("last_briefing", ""))
	check(not briefing.is_empty() and ("¢%d" % int(firm.treasury)) in briefing, "world.tick() runs finance/dividends before CompanyOps.daily so last_briefing reflects post-settlement treasury")

	# board_ship clears privateer_firm & company_mode
	var flagship: Dictionary = w.ride()
	w.depart(flagship)
	var priv_id: int = w.ship(0, 0, _find_adult_npc(w, [w.player]), w.NEUTRAL, flagship.system, flagship.pos + Vector2(20, 0))
	w.ships[priv_id].firm = fid
	w.ships[priv_id]["privateer_firm"] = fid
	w.ships[priv_id]["company_mode"] = "patrol"
	w.ships[priv_id]["disabled"] = true
	w.ships[priv_id].owner = w.player
	check(w.board_ship(priv_id), "board_ship succeeds on disabled privateer")
	check(not w.ships[priv_id].has("privateer_firm") and not w.ships[priv_id].has("company_mode") and not w.ships[priv_id].has("firm"), "board_ship erases privateer_firm, company_mode, and firm")

func _t1_f5() -> void:
	_current_case = "T1_F5"
	var w = _new_world("e2e-t1-f5")
	var info := _create_player_station_firm(w, "存档实业")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 20000
	CorporateFinance.issue_bond(w, fid, 1000, 60)
	CompanyOps.configure_autopilot(w, fid, true, "conservative", 2500, false)
	firm["parent_firm"] = 0
	firm["exec_alerts"] = ["test alert"]
	firm["last_briefing"] = "day 30 ok"
	var snap: Dictionary = w.snapshot()
	check(CorporateEquity.valid(snap), "snapshot passes CorporateEquity.valid()")
	var restored = WorldScript.new()
	check(restored.load_state(snap), "load_state restores snapshot cleanly")
	var rf: Dictionary = restored.firms.get(fid, {})
	check(rf.get("bonds", []).size() == 1 and rf.has("pledges") and rf.get("policies", {}).get("auto_dividend") == false and rf.get("last_briefing", "") == "day 30 ok", "snapshot/load_state preserves full firm schema")

# ==============================================================================
# TIER 2 — BOUNDARY & CORNER CASES (31 TEST CASES)
# ==============================================================================

func _t2_a1() -> void:
	_current_case = "T2_A1"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	game.world.new_game({"seed": "e2e-t2-a1", "systems": 12, "factions": 3, "avatar": {"name": "边界董事"}})
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", 999999)
	await process_frame
	check(is_instance_valid(game.body), "invalid firm ID in EquityView.open renders cleanly without crash")
	var probe := VBoxContainer.new()
	CompanyHub.paint(game, probe, game.hud.equity, 999999)
	check(probe.get_child_count() == 0 and is_instance_valid(game.body), "CompanyHub.paint with invalid firm ID returns safely without partial widgets")
	probe.free()
	await _teardown_game(ctx)

func _t2_a2() -> void:
	_current_case = "T2_A2"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t2-a2", "systems": 12, "factions": 3, "avatar": {"name": "无船长"}})
	var info := _create_player_station_firm(w, "缺人航运")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	var sid: int = w.ship(0, 0, 0, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[sid].firm = fid
	w.ships[sid].job = {"kind": "停泊待命", "source": pid, "system": w.ports[pid].system}
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 1
	game.refresh()
	await process_frame
	var trade_btn := _find_button(game.body, "自动跑商")
	var guarded: bool = _contains_label_text(game.body, "未分配船长") or (is_instance_valid(trade_btn) and trade_btn.disabled)
	check(guarded, "Tab 1 guards uncrewed ship (captain == 0) via hint or disabled mode buttons")
	await _teardown_game(ctx)

func _t2_a3() -> void:
	_current_case = "T2_A3"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t2-a3", "systems": 12, "factions": 3, "avatar": {"name": "零股直辖"}})
	var info := _create_player_station_firm(w, "直辖实业")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	var p2: int = w.port(w.ports[pid].system, "零股直辖港", Vector2(w.ports[pid].pos) + Vector2(2200, 0), w.NEUTRAL, w.player, 0, true)
	w.Capital.register_site(w.ports[p2])
	w.StationEquity.freeze(w, w.ports[p2])
	check(w.Equity.affiliate(w, p2, fid), "affiliate p2 to firm succeeds")
	check(int(w.StationEquity.cap_table(w, w.ports[p2]).get("company_units", -1)) == 0, "T2_A3 precondition: p2 operated with company_units == 0")
	w.firms[fid].treasury = 500 # < 1000
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 2
	game.refresh()
	await process_frame
	var zero_btn := _find_button(game.body, "零股直辖港")
	check(is_instance_valid(zero_btn), "Tab 2 surfaces operated station even when company_units == 0")
	var inv_btn := _find_button(game.body, "注资 ¢1000")
	check(is_instance_valid(inv_btn) and inv_btn.disabled, "Tab 2 disables invest ¢1000 button when firm treasury < 1000")
	await _teardown_game(ctx)

func _t2_a4() -> void:
	_current_case = "T2_A4"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t2-a4", "systems": 12, "factions": 3, "avatar": {"name": "政策边界"}})
	var info := _create_player_station_firm(w, "边界实业")
	var fid: int = info.firm_id
	w.firms[fid].operating_profit = 0
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 0
	game.refresh()
	await process_frame
	var pay_btn := _find_button(game.body, "公司派息")
	check(is_instance_valid(pay_btn) and pay_btn.disabled, "Tab 0 disables settle dividend when payable <= 0")
	var has_auto_div := is_instance_valid(_find_button_contains(game.body, "自动分红")) or is_instance_valid(_find_button_contains(game.body, "自动派息"))
	check(has_auto_div, "Tab 0 exposes auto_dividend toggle in UI")
	var fields: Array = game.body.find_children("*", "LineEdit", true, false)
	if fields.size() >= 2:
		(fields[1] as LineEdit).text = "150"
		var save_btn := _find_button(game.body, "保存")
		if await _click_button(game, save_btn):
			check(int(w.firms[fid].get("dividend_policy", {}).get("percent", 50)) <= 100, "Tab 0 dividend save rejects percent > 100")
	await _teardown_game(ctx)

func _t2_a5() -> void:
	_current_case = "T2_A5"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t2-a5", "systems": 12, "factions": 3, "avatar": {"name": "排版边界"}})
	var info := _create_player_station_firm(w, "排版实业")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 0
	w.active().wallet = 5000
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	var scroller := game.body.get_parent() as ScrollContainer
	var clip := scroller.get_global_rect() if is_instance_valid(scroller) else Rect2(Vector2.ZERO, Vector2(root.size))
	var overflowed := false
	for btn: Button in game.body.find_children("*", "Button", true, false):
		var bounds := btn.get_global_rect()
		if bounds.end.x > clip.end.x + 1.0:
			overflowed = true
			break
	check(not overflowed, "CompanyHub action bars use flow layout within sidebar width")
	var inj := _find_button(game.body, "董事长注资 ¢1000")
	if await _click_button(game, inj):
		check(_contains_label_text(game.body, "注资"), "Tab 4 displays capital_message immediately after action")
	await _teardown_game(ctx)

func _t2_b1() -> void:
	_current_case = "T2_B1"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t2-b1", "name": "缺参董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var info := _create_player_station_firm(game.world, "缺参实业")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	game.world.firms[fid].treasury = 50000
	var rival := _ensure_pure_rival_firm(game.world, fid)
	var sid: int = game.world.ship(0, 0, game.world.player, game.world.NEUTRAL, game.world.ports[pid].system, game.world.ports[pid].pos, pid)
	for pair in [
		["company_buyback", {"firm": fid}],
		["set_station_policy", {"firm": fid, "port": pid}],
		["configure_autopilot", {"firm": fid}],
		["issue_company_bond", {"firm": fid}],
		["tender_offer", {"acquirer": fid, "target": rival}],
		["incorporate_station", {"port": pid}],
		["incorporate_ship", {"ship": sid}],
		["contribute_ship", {"ship": sid}],
		["appoint_executive", {"firm": fid, "role": "cfo"}],
		["dismiss_executive", {"firm": fid}],
		["batch_fleet_mode", {"firm": fid}],
		["start_corporate_scheme", {"target_firm": rival}],
		["declare_firm_war", {"firm": fid}],
		["settle_firm_war", {"firm": fid}],
	]:
		var res: Dictionary = bridge.execute_direct(pair[0], pair[1], {"state_mode": "none"})
		check(not bool(res.get("ok", true)) and str(res.get("error", "")) == "invalid_arguments", "%s rejects missing required argument with invalid_arguments" % pair[0])
	await _teardown_game(ctx)

func _t2_b2() -> void:
	_current_case = "T2_B2"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t2-b2", "name": "类型董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var info := _create_player_station_firm(game.world, "类型实业")
	var fid: int = info.firm_id
	game.world.firms[fid].treasury = 50000
	var rival := _ensure_pure_rival_firm(game.world, fid)
	check(not bool(bridge.execute_direct("issue_company_bond", {"firm": fid, "principal": 100}, {"state_mode": "none"}).get("ok", true)), "issue_company_bond rejects principal < 500")
	check(not bool(bridge.execute_direct("issue_company_bond", {"firm": fid, "principal": 1000, "term_days": 5}, {"state_mode": "none"}).get("ok", true)), "issue_company_bond rejects term_days < 30")
	check(not bool(bridge.execute_direct("configure_autopilot", {"firm": fid, "enabled": "yes"}, {"state_mode": "none"}).get("ok", true)), "configure_autopilot rejects non-bool enabled")
	check(not bool(bridge.execute_direct("configure_autopilot", {"firm": fid, "enabled": true, "min_cash": -10}, {"state_mode": "none"}).get("ok", true)), "configure_autopilot rejects negative min_cash")
	check(not bool(bridge.execute_direct("company_buyback", {"firm": fid, "shares": 0}, {"state_mode": "none"}).get("ok", true)), "company_buyback rejects shares <= 0")
	check(not bool(bridge.execute_direct("start_corporate_scheme", {"target_firm": rival, "kind": "short_rumor", "sponsor_firm": -1}, {"state_mode": "none"}).get("ok", true)), "start_corporate_scheme rejects negative sponsor_firm")
	await _teardown_game(ctx)

func _t2_b3() -> void:
	_current_case = "T2_B3"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t2-b3", "name": "错误码董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var info := _create_player_station_firm(game.world, "错误码司")
	var fid: int = info.firm_id
	for pair in [
		["appoint_executive", {"firm": fid, "role": "bad_role", "person": game.world.player}],
		["dismiss_executive", {"firm": fid, "role": "cfo"}],
		["batch_fleet_mode", {"firm": fid, "mode": "bad_mode"}],
		["declare_firm_war", {"firm": fid, "target_firm": fid}],
	]:
		var res: Dictionary = bridge.execute_direct(pair[0], pair[1], {"state_mode": "none"})
		var err := str(res.get("error", ""))
		check(not bool(res.get("ok", true)) and _is_ascii_snake(err), "%s returns ASCII snake_case error code (got: %s)" % [pair[0], err])
	await _teardown_game(ctx)

func _t2_b4() -> void:
	_current_case = "T2_B4"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t2-b4", "name": "隔离董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var info := _create_player_station_firm(game.world, "隔离实业")
	var fid: int = info.firm_id
	game.notice_text = "STALE_NOTICE_SENTINEL"
	var r1: Dictionary = bridge.execute_direct("appoint_executive", {"firm": fid, "role": "invalid", "person": game.world.player}, {"state_mode": "none"})
	var r2: Dictionary = bridge.execute_direct("company_buyback", {"firm": fid, "shares": 99999}, {"state_mode": "none"})
	check(str(r1.get("detail", "")) != "STALE_NOTICE_SENTINEL" and str(r2.get("detail", "")) != "STALE_NOTICE_SENTINEL", "failure() detail does not leak stale game.notice_text")
	await _teardown_game(ctx)

func _t2_b5() -> void:
	_current_case = "T2_B5"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t2-b5", "name": "越权董事", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var rival := _ensure_pure_rival_firm(game.world, 0, "他人商社")
	var other := _ensure_pure_rival_firm(game.world, rival, "第三商社")
	for pair in [
		["appoint_executive", {"firm": rival, "role": "cfo", "person": game.world.player}],
		["company_buyback", {"firm": rival, "shares": 1}],
		["issue_company_bond", {"firm": rival, "principal": 1000}],
		["configure_autopilot", {"firm": rival, "enabled": true}],
		["declare_firm_war", {"firm": rival, "target_firm": other}],
	]:
		var res: Dictionary = bridge.execute_direct(pair[0], pair[1], {"state_mode": "none"})
		check(not bool(res.get("ok", true)), "%s rejects unauthorized non-director firm" % pair[0])
	await _teardown_game(ctx)

func _t2_b6() -> void:
	_current_case = "T2_B6"
	var ctx := await _setup_game(true, true)
	var bridge = ctx.bridge
	var by_name := {}
	for entry: Dictionary in bridge.registry.describe_actions(bridge, "", "", true):
		by_name[str(entry.get("name", ""))] = entry
	for req_name in [
		"incorporate_station", "incorporate_ship", "contribute_ship",
		"appoint_executive", "dismiss_executive", "configure_autopilot",
		"batch_fleet_mode", "set_station_policy", "company_buyback",
		"issue_company_bond", "tender_offer", "start_corporate_scheme",
		"fund_scheme", "resolve_scheme", "declare_firm_war", "settle_firm_war",
		"start_pretext", "declare_company_war", "sign_company_peace",
	]:
		check(by_name.has(req_name), "ActionRegistry describes %s" % req_name)
	for war_act in ["start_pretext", "declare_company_war", "sign_company_peace"]:
		var req_arr: Array = by_name.get(war_act, {}).get("required", [])
		check(not req_arr.is_empty(), "%s has non-empty required schema" % war_act)
	await _teardown_game(ctx)

func _t2_c1() -> void:
	_current_case = "T2_C1"
	var w = _new_world("e2e-t2-c1")
	var info := _create_player_station_firm(w, "防溢出司")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 5000
	var overflow_res := CorporateFinance.buyback(w, fid, 2147483647)
	check(not bool(overflow_res.get("ok", false)) and int(w.firms[fid].treasury) == 5000, "buyback rejects huge share count without integer overflow")
	var npc := _find_adult_npc(w, [w.player])
	var npc_shares := 3
	w.people[npc].shares[fid] = npc_shares
	w.firms[fid].issued += npc_shares
	w.firms[fid].treasury = 500000
	var p_shares: int = int(w.active().shares.get(fid, 0))
	var orig_p: int = int(w.player)
	w.player = npc
	w.people[npc].ship = 0
	w.people[npc].loc = info.port_id
	var post_res: Dictionary = w.ShareExchange.post(w, "company", fid, npc_shares, 100)
	w.player = orig_p
	w.berth(w.ride(), info.port_id)
	var p_post_res: Dictionary = w.ShareExchange.post(w, "company", fid, p_shares, 100)
	var before_npc_s: int = int(w.people[npc].shares.get(fid, 0))
	var unit_price: int = int(CorporateEquity.overview(w, fid).unit_price)
	var cost: int = unit_price * npc_shares
	check(cost <= int(w.firms[fid].treasury), "T2_C1 precondition: firm treasury covers buyback cost")
	var bb_res := CorporateFinance.buyback(w, fid, npc_shares)
	check(bool(post_res.get("ok", false)) and bool(p_post_res.get("ok", false)) and not bool(bb_res.get("ok", true)) and int(w.people[npc].shares.get(fid, 0)) == before_npc_s, "buyback respects ShareExchange reserved shares")

func _t2_c2() -> void:
	_current_case = "T2_C2"
	var w = _new_world("e2e-t2-c2")
	var info := _create_player_station_firm(w, "发债边界")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 2000
	var net_before := int(CorporateEquity.overview(w, fid).net_assets)
	var b1 := CorporateFinance.issue_bond(w, fid, 2000, 30)
	check(bool(b1.get("ok", false)), "reasonable bond issued")
	var net_after := int(CorporateEquity.overview(w, fid).net_assets)
	check(net_after <= net_before, "issue_bond deducts bond liability from Equity.overview net_assets")
	var huge := CorporateFinance.issue_bond(w, fid, 50000000, 30)
	check(not bool(huge.get("ok", false)), "issue_bond enforces debt ceiling")
	# Default + exec_alerts cap
	firm["exec_alerts"] = ["1", "2", "3", "4", "5", "6", "7", "8"]
	firm.treasury = 100
	w.day = 30
	CorporateFinance.daily(w)
	check(int(firm.treasury) == 0 and int(firm.satisfaction) < 75, "bond default zeroes treasury and drops satisfaction")
	check(firm.get("exec_alerts", []).size() <= 8, "bond default caps exec_alerts <= 8")
	var rep := Finances.company_report(w, fid, 30)
	var default_recorded := false
	for row: Dictionary in rep.assets:
		if int(row.get("id", 0)) == -fid:
			for cat: String in row.get("lines", {}).keys():
				var line: Dictionary = row.lines[cat]
				if ("违约" in cat or "债" in cat) and int(line.get("expense", 0)) > 0:
					default_recorded = true
					break
	check(default_recorded, "bond default expense entry recorded on -fid in Finances")

func _t2_c3() -> void:
	_current_case = "T2_C3"
	var w = _new_world("e2e-t2-c3")
	var info := _create_player_station_firm(w, "质押边界")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	var minor := _find_adult_npc(w, [w.player])
	w.people[minor].birth = w.day - 10 * 360
	w.people[minor].shares[fid] = 2
	firm.issued += 2
	var orig_player: int = int(w.player)
	w.player = minor
	check(not bool(CorporateFinance.pledge_shares(w, fid, 1).get("ok", false)), "pledge_shares rejects minor shareholder")
	w.player = orig_player
	# Reserved share protection
	w.berth(w.ride(), info.port_id)
	var all_p: int = int(w.active().shares.get(fid, 0))
	var post_p: Dictionary = w.ShareExchange.post(w, "company", fid, all_p, 100)
	check(bool(post_p.get("ok", false)) and not bool(CorporateFinance.pledge_shares(w, fid, 1).get("ok", false)), "pledge_shares rejects reserved shares")
	if post_p.has("listing_id"):
		w.ShareExchange.cancel(w, int(post_p.listing_id))
	# Margin call + dead pledger cleanup
	var p1 := CorporateFinance.pledge_shares(w, fid, 1)
	check(bool(p1.get("ok", false)) and CorporateEquity.valid(w.snapshot()), "active pledge passes CorporateEquity.valid()")
	firm.pledges[0].margin_price = 999999999
	var ts_before := int(firm.treasury_shares)
	CorporateFinance.daily(w)
	check(firm.pledges.is_empty() and int(firm.treasury_shares) == ts_before + 1 and CorporateEquity.valid(w.snapshot()), "margin call liquidates into treasury_shares and keeps valid()")
	var npc := _find_adult_npc(w, [w.player])
	w.people[npc].shares[fid] = 1
	firm.issued += 1
	w.player = npc
	var p2 := CorporateFinance.pledge_shares(w, fid, 1)
	w.player = orig_player
	check(bool(p2.get("ok", false)), "NPC pledged 1 share")
	var ts_dead_before := int(firm.treasury_shares)
	w.people[npc].alive = false
	CorporateFinance.daily(w)
	check(firm.pledges.is_empty() and int(w.people[npc].get("shares", {}).get(fid, 0)) == 0 and int(firm.treasury_shares) == ts_dead_before + 1 and CorporateEquity.valid(w.snapshot()), "dead pledger liquidated into treasury_shares cleanly before maturity preserving valid()")

func _t2_c4() -> void:
	_current_case = "T2_C4"
	var w = _new_world("e2e-t2-c4")
	var info := _create_player_station_firm(w, "分红守卫")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 10000
	firm.operating_profit = 4000
	firm.last_dividend_day = 0
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 5000, false)
	w.day = 30
	Dividends.monthly(w)
	check(int(firm.treasury) == 10000, "Dividends.monthly honors autopilot auto_dividend=false")
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 9500, true)
	Dividends.monthly(w)
	check(int(firm.treasury) >= 9500, "Dividends.monthly honors autopilot min_cash floor")

func _t2_c5() -> void:
	_current_case = "T2_C5"
	var w = _new_world("e2e-t2-c5")
	var info := _create_player_station_firm(w, "财报聚合")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	var p2: int = w.port(w.ports[pid].system, "终点港", Vector2(w.ports[pid].pos) + Vector2(1200, 0), w.NEUTRAL, w.NEUTRAL, 0, true)
	var cap := _find_adult_npc(w, [w.player])
	var liner_id: int = w.ship(0, 0, cap, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[liner_id].firm = fid
	w.ships[liner_id].passengers = []
	w.ships[liner_id].job = {"kind": "客运", "home_port": pid, "route": [pid, p2], "stop_index": 0, "layover": 1}
	var pax := _find_adult_npc(w, [w.player, cap])
	w.people[pax].loc = pid
	w.people[pax].wallet = 5000
	w.day = 1
	var board_res := Economy.board_passenger(w, pax, liner_id, p2)
	check(bool(board_res.get("ok", false)), "passenger boarded company liner")
	w.firms[fid].operating_profit = 2000
	w.firms[fid].treasury = 10000
	w.firms[fid].last_dividend_day = 0
	w.day = 30
	Dividends.settle_company(w, fid)
	var rep := Finances.company_report(w, fid, 30)
	check(int(rep.income) > 0, "company liner ticket revenue is operating income (financing=false) in company_report")
	var cat_in := 0
	var cat_out := 0
	for c: Dictionary in rep.categories.values():
		cat_in += int(c.income)
		cat_out += int(c.expense)
	check(cat_in == int(rep.income) and cat_out == int(rep.expense), "company_report operating categories match operating income/expense without mixing financing flows")

func _t2_d1() -> void:
	_current_case = "T2_D1"
	var w = _new_world("e2e-t2-d1")
	var info := _create_player_station_firm(w, "防烧钱司")
	var dst: int = info.firm_id
	w.firms[dst].treasury = 10000
	var src := _find_rival_firm(w, dst)
	var loyal := _find_adult_npc(w, [w.player, w.firms[src].director])
	Executives.ensure_firm(w.firms[src])
	w.firms[src].executives["cfo"] = loyal
	w.people[loyal].opinions[w.firms[src].director] = 100
	w.people[loyal].stats.intrigue = 20
	var res := Executives.poach(w, src, "cfo", dst, 250)
	check(not bool(res.get("ok", false)), "poach fails when attack <= defend")
	check(int(w.firms[dst].treasury) == 10000, "failed poach MUST NOT burn dst.treasury")
	w.people[loyal].alive = false
	var dead_res := Executives.poach(w, src, "cfo", dst, 5000)
	check(not bool(dead_res.get("ok", false)), "poach rejects dead target executive")

func _t2_d2() -> void:
	_current_case = "T2_D2"
	var w = _new_world("e2e-t2-d2")
	var info := _create_player_station_firm(w, "任免边界")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	var npc1 := _find_adult_npc(w, [w.player])
	var npc2 := _find_adult_npc(w, [w.player, npc1])
	Executives.appoint(w, fid, "cfo", npc1)
	var before_op1 := int(w.Politics.opinion(w, npc1, w.player))
	Executives.appoint(w, fid, "cfo", npc2)
	check(int(w.Politics.opinion(w, npc1, w.player)) < before_op1, "replacing executive applies dismiss opinion penalty")
	firm.treasury = 0
	var before_op2 := int(w.Politics.opinion(w, npc2, w.player))
	w.day = 30
	Executives.daily(w)
	check(int(w.Politics.opinion(w, npc2, w.player)) < before_op2, "unpaid executive salary lowers loyalty/opinion")
	w.people[npc2].alive = false
	Executives.audit_executives(w, fid)
	check(not firm.executives.has("cfo"), "audit_executives prunes dead executive")

func _t2_d3() -> void:
	_current_case = "T2_D3"
	var w = _new_world("e2e-t2-d3")
	var info := _create_player_station_firm(w, "调度边界")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	w.firms[fid].treasury = 20000
	var uncrewed: int = w.ship(0, 0, 0, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[uncrewed].firm = fid
	check(not bool(CompanyOps.set_ship_mode(w, fid, uncrewed, "auto_trade").ok), "set_ship_mode rejects uncrewed ship (captain == 0)")

	var c1 := _find_adult_npc(w, [w.player])
	var priv: int = w.ship(0, 0, c1, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[priv].firm = fid
	w.ships[priv]["privateer_firm"] = fid
	w.ships[priv].job = {"kind": "私掠", "target": pid}

	var c2 := _find_adult_npc(w, [w.player, c1])
	var liner: int = w.ship(0, 0, c2, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[liner].firm = fid
	w.ships[liner].job = {"kind": "客运", "home_port": pid}

	var c3 := _find_adult_npc(w, [w.player, c1, c2])
	var builder: int = w.ship(0, 0, c3, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[builder].firm = fid
	w.ships[builder].job = {"kind": "工程承包"}
	w.ships[builder]["construction_contract"] = {"status": "active"}

	CompanyOps.batch_fleet_mode(w, fid, "auto_trade")
	check(w.ships[priv].job.kind == "私掠" and w.ships[liner].job.kind == "客运" and w.ships[builder].job.kind == "工程承包", "batch_fleet_mode protects privateers, liners, and contractors")

	var building_p: int = w.port(w.ports[pid].system, "在建站", Vector2(w.ports[pid].pos) + Vector2(2400, 0), w.NEUTRAL, w.player, 0, false)
	w.ports[building_p].firm = fid
	check(not bool(CompanyOps.invest_station(w, fid, building_p, 1000).ok), "invest_station rejects under-construction station")

func _t2_d4() -> void:
	_current_case = "T2_D4"
	var w = _new_world("e2e-t2-d4")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	firm.treasury = 5000
	# Give only ONE high-scoring candidate so buggy CompanyAI would assign same person to all 4 roles
	var star := _find_adult_npc(w, [w.player, firm.director])
	for pid: int in w.people:
		if pid != star and pid != w.player and pid != firm.director:
			w.people[pid].flag = w.NEUTRAL
			w.people[pid].shares.erase(rival)
			w.people[pid].employer = 0
	w.people[star].shares[rival] = 1
	firm.issued += 1
	firm.executives = {}
	w.day = 15
	CompanyAI.daily(w)
	var assigned := {}
	var dup := false
	for role: String in firm.executives:
		var eid := int(firm.executives[role])
		if assigned.has(eid):
			dup = true
		assigned[eid] = true
	check(not dup, "CompanyAI never appoints duplicate person across multiple executive roles")

func _t2_d5() -> void:
	_current_case = "T2_D5"
	var w = _new_world("e2e-t2-d5")
	var info := _create_player_station_firm(w, "离世高管")
	var fid: int = info.firm_id
	var npc := _find_adult_npc(w, [w.player])
	Executives.appoint(w, fid, "admiral", npc)
	w.people[npc].alive = false
	w.tick(1)
	check(not w.firms[fid].executives.has("admiral"), "world.tick() prunes dead executive from firm.executives")

func _t2_e1() -> void:
	_current_case = "T2_E1"
	var w = _new_world("e2e-t2-e1")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	var voter := _find_adult_npc(w, [w.player, firm.director])
	w.people[voter].shares[rival] = 2
	firm.issued += 2
	w.day = 50
	w.active().hooks[voter] = {"kind": "trade_secret", "strength": 2, "expires": 10}
	var res := Relations.coerce_support(w, rival, voter)
	check(not bool(res.get("accepted", true)), "coerce_support rejects expired hook")
	check(int(firm.ballots.get(voter, 0)) != w.player, "expired hook does not flip ballot")

func _t2_e2() -> void:
	_current_case = "T2_E2"
	var w = _new_world("e2e-t2-e2")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	w.active().shares[rival] = 2
	firm.issued += 2
	w.active().hooks[w.player] = {"kind": "trade_secret", "strength": 2, "expires": w.day + 100}
	check(not bool(Relations.coerce_support(w, rival, w.player).get("accepted", true)), "coerce_support rejects self-coercion (voter_id == actor.id)")
	var voter := _find_adult_npc(w, [w.player, firm.director])
	w.people[voter].shares[rival] = 2
	firm.issued += 2
	w.active().hooks[voter] = {"kind": "trade_secret", "strength": 2, "expires": w.day + 100}
	w.active().shares.erase(rival)
	firm.issued -= 2
	check(not bool(Relations.coerce_support(w, rival, voter).get("accepted", true)), "coerce_support rejects non-shareholder actor")

func _t2_e3() -> void:
	_current_case = "T2_E3"
	var w = _new_world("e2e-t2-e3")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	var dir_id := int(firm.director)
	var minor_holder := _find_adult_npc(w, [w.player, dir_id])
	for p: Dictionary in w.people.values():
		p.shares.erase(rival)
	w.people[dir_id].shares[rival] = int(firm.issued) - 2
	w.people[minor_holder].shares[rival] = 2
	firm.satisfaction = 10
	var r1 := Relations.evaluate_board(w, rival)
	check(not bool(r1.get("recalled", true)), "unwinnable recall does not falsely report recalled")
	w.day = 15
	CompanyAI.daily(w)
	w.day = 30
	CompanyAI.daily(w)
	check(int(firm.director) == dir_id, "low satisfaction with dominant director stabilizes without infinite recall thrashing")

	# 3-way split (~40% / ~35% / ~25%) where no single challenger holds >50% alone:
	# director must not oscillate back and forth across 15-day CompanyAI cycles
	var r3 := _find_rival_firm(w, rival)
	if r3 == 0:
		r3 = _ensure_pure_rival_firm(w, rival, "三方制衡司")
	var f3: Dictionary = w.firms[r3]
	var a_id := int(f3.director)
	var b_id := _find_adult_npc(w, [w.player, a_id])
	var c_id := _find_adult_npc(w, [w.player, a_id, b_id])
	for p: Dictionary in w.people.values():
		p.shares.erase(r3)
	var tot: int = maxi(100, int(f3.issued))
	f3.issued = tot
	f3.treasury_shares = 0
	var s_a := tot * 40 / 100
	var s_b := tot * 35 / 100
	var s_c := tot - s_a - s_b
	w.people[a_id].shares[r3] = s_a
	w.people[b_id].shares[r3] = s_b
	w.people[c_id].shares[r3] = s_c
	f3.ballots = {}
	f3.satisfaction = 10
	var dir_history: Array[int] = []
	for d in [15, 30, 45, 60]:
		w.day = d
		CompanyAI.daily(w)
		dir_history.append(int(f3.director))
	var dir_changes := 0
	for k in range(1, dir_history.size()):
		if dir_history[k] != dir_history[k - 1]:
			dir_changes += 1
	check(dir_changes <= 1, "3-way split (40/35/25) director does not oscillate every 15 days (history=%s)" % str(dir_history))

func _t2_e4() -> void:
	_current_case = "T2_E4"
	var w = _new_world("e2e-t2-e4")
	var info := _create_player_station_firm(w, "密谋甲")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 5000
	check(not Society.corporate_scheme(w, fid, "short_rumor", fid), "corporate_scheme rejects sponsor == target self-sabotage")
	var rival := _ensure_pure_rival_firm(w, fid)
	check(Society.corporate_scheme(w, rival, "trade_espionage", fid), "corporate_scheme starts against rival")
	# Simulate player losing directorship of sponsor firm before funding
	var other_npc := _find_adult_npc(w, [w.player])
	w.firms[fid].director = other_npc
	var before_t := int(w.firms[fid].treasury)
	Society.fund_scheme(w)
	check(int(w.firms[fid].treasury) == before_t, "fund_scheme refuses sponsor firm treasury when player no longer oversees director")

func _t2_e5() -> void:
	_current_case = "T2_E5"
	var w = _new_world("e2e-t2-e5")
	var info := _create_player_station_firm(w, "策反甲")
	var src: int = info.firm_id
	w.firms[src].erase("executives")
	var tgt := _ensure_pure_rival_firm(w, src)
	var tgt_dir := int(w.firms[tgt].director)
	Executives.ensure_firm(w.firms[tgt])
	w.firms[tgt].executives["cfo"] = tgt_dir # director themselves — should be skipped!
	var real_exec := _find_adult_npc(w, [w.player, tgt_dir])
	w.firms[tgt].executives["coo"] = real_exec
	Society.corporate_scheme(w, tgt, "turn_exec", src)
	w.campaign.schemes[w.player].stage = 3
	check(Society.resolve_scheme(w), "turn_exec resolves even when sponsor lacked executives dict")
	check(int(w.firms[src].get("executives", {}).get("cfo", 0)) != tgt_dir and int(w.firms[src].get("executives", {}).get("coo", 0)) == real_exec, "turn_exec skips target director and transfers valid executive")

	# short_rumor still impacts target_firm even if target director died
	var tgt2 := _ensure_pure_rival_firm(w, src)
	w.firms[tgt2].satisfaction = 70
	Society.corporate_scheme(w, tgt2, "short_rumor", src)
	w.campaign.schemes[w.player].stage = 3
	w.people[int(w.firms[tgt2].director)].alive = false
	Society.resolve_scheme(w)
	check(int(w.firms[tgt2].satisfaction) < 70, "short_rumor resolves by target_firm even if target director died")

func _t2_f1() -> void:
	_current_case = "T2_F1"
	var w = _new_world("e2e-t2-f1")
	var f1 := _ensure_pure_rival_firm(w, 0, "未授权甲")
	var f2 := _ensure_pure_rival_firm(w, f1, "未授权乙")
	w.firms[f1].treasury = 20000
	w.firms[f2].treasury = 20000
	var unauth := CompanyWars.declare_firm_war(w, f1, f2)
	check(not bool(unauth.get("ok", true)), "declare_firm_war rejects unauthorized non-director player call")
	var info := _create_player_station_firm(w, "玩家甲")
	var pf: int = info.firm_id
	w.firms[pf].treasury = 20000
	CompanyWars.grant_firm_pretext(w, pf, f1)
	check(bool(CompanyWars.declare_firm_war(w, pf, f1).get("ok", false)), "authorized declare_firm_war succeeds")
	check(bool(CompanyWars.settle_firm_war(w, pf, f1, "white").get("ok", false)), "authorized settle_firm_war succeeds")
	# Symmetric truce blocks reverse declaration too (even if f1 tries to declare on pf)
	var sym_key := "firm:%d:%d" % [mini(pf, f1), maxi(pf, f1)]
	check(int(w.campaign.get("company_truces", {}).get(sym_key, 0)) > w.day, "symmetric truce recorded after settle_firm_war")
	CompanyWars.grant_firm_pretext(w, pf, f1)
	check(not bool(CompanyWars.declare_firm_war(w, pf, f1).get("ok", true)), "active truce blocks re-declaring firm war")

func _t2_f2() -> void:
	_current_case = "T2_F2"
	var w = _new_world("e2e-t2-f2")
	var info := _create_player_station_firm(w, "白和甲")
	var f1: int = info.firm_id
	var p1: int = info.port_id
	w.firms[f1].treasury = 20000
	var f2 := _ensure_pure_rival_firm(w, f1, "白和乙")
	w.firms[f2].treasury = 20000
	CompanyWars.grant_firm_pretext(w, f1, f2)
	CompanyWars.declare_firm_war(w, f1, f2)
	var t1_before := int(w.firms[f1].treasury)
	var t2_before := int(w.firms[f2].treasury)
	var white := CompanyWars.settle_firm_war(w, f1, f2, "white", p1)
	check(bool(white.get("ok", false)) and int(white.get("reparations", -1)) == 0, "white peace returns 0 reparations")
	check(int(w.firms[f1].treasury) == t1_before and int(w.firms[f2].treasury) == t2_before, "white peace transfers 0 cash")
	check(int(w.ports[p1].firm) == f1, "white peace never cedes station even if cede_station_id passed")

func _t2_f3() -> void:
	_current_case = "T2_F3"
	var w = _new_world("e2e-t2-f3")
	var info := _create_player_station_firm(w, "视角甲")
	var f1: int = info.firm_id
	w.firms[f1].treasury = 30000
	var tflag := 0
	CompanyWars.grant_pretext(w, f1, tflag)
	var dw := CompanyWars.declare_war(w, f1, tflag)
	var priv_war: Dictionary = dw.get("war", {})
	check(CompanyWars.opponent_name(w, priv_war) == w.flag_name(tflag), "opponent_name handles privateer war without error")
	var f2 := _ensure_pure_rival_firm(w, f1, "视角乙")
	CompanyWars.grant_firm_pretext(w, f1, f2)
	var fw: Dictionary = CompanyWars.declare_firm_war(w, f1, f2).get("war", {})
	var has_persp := _opponent_name_supports_perspective()
	check(has_persp, "CompanyWars.opponent_name supports perspective_firm_id parameter")
	if has_persp:
		var cw_inst := CompanyWars.new()
		var def_view := str(cw_inst.call("opponent_name", w, fw, f2))
		check(def_view == w.firms[f1].name, "opponent_name returns attacker name from defender perspective")

func _t2_f4() -> void:
	_current_case = "T2_F4"
	var w = _new_world("e2e-t2-f4")
	var info := _create_player_station_firm(w, "迁移实业")
	var fid: int = info.firm_id
	var snap: Dictionary = w.snapshot()
	for k in ["bonds", "pledges", "exec_alerts", "last_briefing", "parent_firm"]:
		snap.firms[fid].erase(k)
	snap.firms[fid].policies.erase("auto_dividend")
	var restored = WorldScript.new()
	check(restored.load_state(snap), "load_state succeeds on legacy firm missing new schema keys")
	var rf: Dictionary = restored.firms.get(fid, {})
	check(rf.has("bonds") and rf.has("pledges") and rf.get("policies", {}).has("auto_dividend"), "load_state migrates missing firm schema keys")

func _t2_f5() -> void:
	_current_case = "T2_F5"
	var w = _new_world("e2e-t2-f5")
	var info := _create_player_station_firm(w, "接管实业")
	var fid: int = info.firm_id
	var flagship: Dictionary = w.ride()
	w.depart(flagship)
	var cap := _find_adult_npc(w, [w.player])
	var target: int = w.ship(0, 0, cap, w.NEUTRAL, flagship.system, flagship.pos + Vector2(30, 0))
	w.ships[target].firm = fid
	w.ships[target]["privateer_firm"] = fid
	w.ships[target]["company_mode"] = "auto_trade"
	w.ships[target]["disabled"] = true
	w.ships[target].owner = w.player
	check(w.board_ship(target), "board_ship succeeds")
	check(not w.ships[target].has("privateer_firm") and not w.ships[target].has("company_mode"), "board_ship strips privateer_firm and company_mode")

# ==============================================================================
# TIER 3 — CROSS-FEATURE PAIRWISE COMBINATIONS (8 SCENARIOS)
# ==============================================================================

func _t3_1() -> void:
	_current_case = "T3_1"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t3-1", "name": "联动一", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	w.active().wallet = 200000
	var p1: int = int(w.port(w.ports[w.active().loc].system, "联动港", Vector2(w.ports[w.active().loc].pos) + Vector2(1800, 900), w.NEUTRAL, w.player, 0, true))
	var r_inc: Dictionary = bridge.execute_direct("incorporate_station", {"port": p1, "name": "联动控股"}, {"state_mode": "none"})
	var fid := int(r_inc.get("result", {}).get("firm", 0))
	check(bool(r_inc.get("ok", false)) and fid > 0, "bridge incorporated station")
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	bridge.execute_direct("issue_company_bond", {"firm": fid, "principal": 3000, "term_days": 60}, {"state_mode": "none"})
	bridge.execute_direct("company_buyback", {"firm": fid, "shares": 1}, {"state_mode": "none"})
	await process_frame
	check(_contains_label_text(game.body, "存续债券：1 笔"), "Tab 4 UI synced with bridge bond")
	var obs: Dictionary = bridge.execute_direct("observe", {"scope": ["equity"]}, {"state_mode": "scoped"})
	check(not obs.get("state", {}).get("firms", []).is_empty() and not obs.get("state", {}).get("shares", {}).is_empty(), "observe equity synced after bridge ops")
	await _teardown_game(ctx)

func _t3_2() -> void:
	_current_case = "T3_2"
	var w = _new_world("e2e-t3-2")
	var info := _create_player_station_firm(w, "月结时序")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 8000
	firm.operating_profit = 3000
	firm.last_dividend_day = 0
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 7000, false)
	w.day = 0
	var b_ok: Dictionary = CorporateFinance.issue_bond(w, fid, 2000, 30) # due day 30, treasury now 10000
	check(bool(b_ok.get("ok", false)), "day 0 bond issued maturing day 30")
	w.day = 20
	w.tick(10) # day 30
	check(firm.get("bonds", []).is_empty() and int(firm.treasury) < 8500, "day 30 bond matured and repaid")
	check(("¢%d" % int(firm.treasury)) in str(firm.get("last_briefing", "")), "day 30 last_briefing reflects post-bond treasury")
	# Next month with auto_dividend=true and min_cash=7000
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 7000, true)
	w.tick(30)
	check(int(firm.treasury) >= 7000, "day 60 dividend guard preserves min_cash floor")

func _t3_3() -> void:
	_current_case = "T3_3"
	var w = _new_world("e2e-t3-3")
	var info := _create_player_station_firm(w, "持久化司")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 10000
	CorporateFinance.issue_bond(w, fid, 2000, 45)
	var p_res := CorporateFinance.pledge_shares(w, fid, 1)
	check(bool(p_res.get("ok", false)), "pledge active before save")
	var snap: Dictionary = w.snapshot()
	check(CorporateEquity.valid(snap), "snapshot with active bond & pledge passes valid()")
	var restored = WorldScript.new()
	if check(restored.load_state(snap), "load_state restores active bond & pledge"):
		restored.active().wallet = 50000
		restored.tick(90)
		var rf: Dictionary = restored.firms.get(fid, {})
		check(rf.get("bonds", []).is_empty() and rf.get("pledges", []).is_empty() and CorporateEquity.valid(restored.snapshot()), "bond & pledge settle cleanly after reload")
	else:
		check(false, "bond & pledge settle cleanly after reload")

func _t3_4() -> void:
	_current_case = "T3_4"
	var w = _new_world("e2e-t3-4")
	var info := _create_player_station_firm(w, "间谍战甲")
	var src: int = info.firm_id
	w.firms[src].treasury = 25000
	var tgt := _ensure_pure_rival_firm(w, src, "目标商社")
	check(Society.corporate_scheme(w, tgt, "trade_espionage", src), "espionage started")
	check(Society.fund_scheme(w), "espionage funded")
	w.campaign.schemes[w.player].stage = 3
	check(Society.resolve_scheme(w), "espionage resolved")
	w.tick(5)
	check(w.campaign.get("casus_belli", {}).has("firm:%d:%d" % [src, tgt]), "firm pretext persists across 5-day tick")
	var dw := CompanyWars.declare_firm_war(w, src, tgt)
	check(bool(dw.get("ok", false)) and not CompanyWars.active_wars_for_firm(w, src).is_empty(), "firm war declared after espionage pretext")
	var st := CompanyWars.settle_firm_war(w, src, tgt, "white")
	check(bool(st.get("ok", false)), "firm war settled with white peace")
	CompanyWars.grant_firm_pretext(w, src, tgt)
	check(not bool(CompanyWars.declare_firm_war(w, src, tgt).get("ok", true)), "truce blocks immediate re-war")

func _t3_5() -> void:
	_current_case = "T3_5"
	var w = _new_world("e2e-t3-5")
	var info := _create_player_station_firm(w, "海盗联合")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	w.firms[fid].treasury = 30000
	w.active().stats.martial = 16
	Executives.appoint(w, fid, "admiral", w.player)
	CompanyOps.set_station_policy(w, fid, pid, "fortress")
	check(int(Executives.bonuses(w, fid).fleet_power_pct) > 0 and w.ports[pid].company_policy == "fortress", "Admiral + fortress configured")
	CompanyWars.grant_pretext(w, fid, 0)
	var dw := CompanyWars.declare_war(w, fid, 0)
	check(bool(dw.get("ok", false)) and not CompanyWars.opponent_name(w, dw.get("war", {})).is_empty(), "privateer war active and opponent_name safe")
	var flagship: Dictionary = w.ride()
	w.depart(flagship)
	var priv_id: int = w.ship(0, 0, _find_adult_npc(w, [w.player]), w.NEUTRAL, flagship.system, flagship.pos + Vector2(20, 0))
	w.ships[priv_id].firm = fid
	w.ships[priv_id]["privateer_firm"] = fid
	w.ships[priv_id]["company_mode"] = "patrol"
	w.ships[priv_id]["disabled"] = true
	w.ships[priv_id].owner = w.player
	check(w.board_ship(priv_id) and not w.ships[priv_id].has("privateer_firm") and not w.ships[priv_id].has("company_mode"), "board_ship strips privateer_firm & company_mode")
	check(bool(CompanyWars.sign_peace(w, fid, 0, "white").get("ok", false)), "privateer peace settled")

func _t3_6() -> void:
	_current_case = "T3_6"
	var w = _new_world("e2e-t3-6")
	var rival := _find_rival_firm(w, 0)
	var firm: Dictionary = w.firms[rival]
	firm.treasury = 100
	firm.satisfaction = 35
	CorporateFinance.ensure_firm(firm)
	firm.bonds.append({"id": w.uid(), "principal": 2000, "coupon_pct": 8, "due_day": w.day + 1})
	var voter := _find_adult_npc(w, [w.player, firm.director])
	w.active().shares[rival] = 2
	w.people[voter].shares[rival] = 2
	firm.issued += 4
	w.active().hooks[voter] = {"kind": "trade_secret", "strength": 2, "expires": w.day + 100}
	w.tick(1) # bond defaults -> satisfaction drops < 30
	check(int(firm.satisfaction) < 30, "bond default drops satisfaction into crisis")
	var coerce_res := Relations.coerce_support(w, rival, voter)
	check(bool(coerce_res.get("accepted", false)), "coerce_support succeeds for shareholding actor during board crisis")
	# Restore sufficient treasury (> 2500) so CompanyAI actually hires executives over 45 days
	firm.treasury = 10000
	firm.executives = {}
	w.tick(45)
	var seen := {}
	var dup := false
	for eid: int in firm.get("executives", {}).values():
		if seen.has(eid):
			dup = true
		seen[eid] = true
	check(not firm.get("executives", {}).is_empty(), "CompanyAI appoints executives when rival treasury > 2500")
	check(not dup and CorporateEquity.valid(w.snapshot()), "45 days of CompanyAI + board crisis maintains valid state and unique executives")

func _t3_7() -> void:
	_current_case = "T3_7"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	bridge.execute_direct("new_game", {"seed": "e2e-t3-7", "name": "全桥商战", "systems": 12, "factions": 3}, {"state_mode": "none"})
	var w = game.world
	var info := _create_player_station_firm(w, "全桥甲")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 30000
	var rival := _ensure_pure_rival_firm(w, fid, "全桥乙")
	w.firms[rival].treasury = 20000
	check(bool(bridge.execute_direct("start_corporate_scheme", {"target_firm": rival, "kind": "trade_espionage", "sponsor_firm": fid}, {"state_mode": "none"}).get("ok", false)), "bridge start_corporate_scheme ok")
	check(bool(bridge.execute_direct("fund_scheme", {}, {"state_mode": "none"}).get("ok", false)), "bridge fund_scheme ok")
	if w.campaign.schemes.has(w.player):
		w.campaign.schemes[w.player].stage = 3
	check(bool(bridge.execute_direct("resolve_scheme", {}, {"state_mode": "none"}).get("ok", false)), "bridge resolve_scheme ok")
	check(bool(bridge.execute_direct("declare_firm_war", {"firm": fid, "target_firm": rival}, {"state_mode": "none"}).get("ok", false)), "bridge declare_firm_war ok")
	var st: Dictionary = bridge.execute_direct("settle_firm_war", {"firm": fid, "target_firm": rival, "winner": "white"}, {"state_mode": "none"})
	check(bool(st.get("ok", false)) and int(st.get("result", {}).get("reparations", -1)) == 0, "bridge settle_firm_war(white) transfers 0 reparations")
	await _teardown_game(ctx)

func _t3_8() -> void:
	_current_case = "T3_8"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t3-8", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "董事表决"}})
	var info := _create_player_station_firm(w, "表决航运")
	var fid: int = info.firm_id
	w.firms[fid].treasury = 20000
	w.berth(w.ride(), info.port_id)
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	game.hud.equity.hub_tab = 3
	game.refresh()
	await process_frame
	await _click_button(game, _find_button(game.body, "任命"))
	var vote_btn := _find_button(game.body, "投董事长票")
	await _click_button(game, vote_btn)
	w.day = 29
	w.tick(1) # day 30 salary deducted
	await _click_button(game, _find_button(game.body, CompanyHub.TABS[0]))
	check(game.hud.equity.hub_tab == 0, "clicking TABS[0] switches hub_tab to 0")
	check(_contains_label_text(game.body, "高管薪资"), "Tab 0 company_report reflects Tab 3 appointed executive salaries after day 30")
	await _teardown_game(ctx)

# ==============================================================================
# TIER 4 — REAL-WORLD APPLICATION SCENARIOS (5 CAMPAIGNS)
# ==============================================================================

func _t4_1() -> void:
	_current_case = "T4_1"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t4-1", "systems": 12, "factions": 3, "avatar": {"name": "帝国总裁"}})
	var info := _create_player_station_firm(w, "星河集团")
	var fid: int = info.firm_id
	var pid: int = info.port_id
	w.firms[fid].treasury = 25000
	w.firms[fid].operating_profit = 3000
	var c1 := _find_adult_npc(w, [w.player])
	var c2 := _find_adult_npc(w, [w.player, c1])
	var merch: int = w.ship(0, 0, c1, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[merch].firm = fid
	w.ships[merch].job = {"kind": "停泊待命", "source": pid, "system": w.ports[pid].system}
	var liner: int = w.ship(0, 0, c2, w.NEUTRAL, w.ports[pid].system, w.ports[pid].pos, pid)
	w.ships[liner].firm = fid
	w.ships[liner].job = {"kind": "客运", "home_port": pid, "route": [pid]}
	Executives.appoint(w, fid, "cfo", w.player)
	Executives.appoint(w, fid, "coo", c1)
	CompanyOps.configure_autopilot(w, fid, true, "balanced", 3000, true)
	CompanyOps.set_station_policy(w, fid, pid, "trade_hub")
	w.tick(60)
	check(w.ships[liner].job.kind == "客运", "T4_1 passenger liner preserved across 60-day autopilot")
	check(w.ships[merch].job.kind == "贸易", "T4_1 idle merchant dispatched by autopilot")
	check(int(w.firms[fid].last_dividend_day) > 0 and int(w.firms[fid].treasury) >= 3000, "T4_1 min_cash respected and dividends settled during 60-day campaign")
	check(not str(w.firms[fid].get("last_briefing", "")).is_empty(), "T4_1 60-day briefing generated")
	check(CorporateEquity.valid(w.snapshot()), "T4_1 snapshot valid after 60-day campaign")
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", fid)
	await process_frame
	for i in range(CompanyHub.TABS.size()):
		if i != 0:
			await _click_button(game, _find_button(game.body, CompanyHub.TABS[i]))
		check(game.hud.equity.hub_tab == i, "T4_1 UI renders tab %d cleanly" % i)
	await _teardown_game(ctx)

func _t4_2() -> void:
	_current_case = "T4_2"
	var ctx := await _setup_game(false, false)
	var game = ctx.game
	var w = game.world
	w.new_game({"seed": "e2e-t4-2", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "并购大鳄"}})
	var info := _create_player_station_firm(w, "吞并资本")
	var acq: int = info.firm_id
	w.firms[acq].treasury = 600000
	var tgt := _find_rival_firm(w, acq)
	var price := int(CorporateEquity.overview(w, tgt).unit_price)
	var ma := CorporateFinance.tender_offer(w, acq, tgt, price * 2)
	check(bool(ma.get("ok", false)) and int(w.firms[tgt].director) == w.player and int(w.firms[tgt].get("parent_firm", 0)) == acq, "T4_2 hostile takeover secures control and sets parent_firm")
	var snap: Dictionary = w.snapshot()
	var restored = WorldScript.new()
	check(CorporateEquity.valid(snap) and restored.load_state(snap) and int(restored.firms[tgt].get("parent_firm", 0)) == acq, "T4_2 parent_firm & takeover survive save/load")
	game.run_bridge()
	await process_frame
	game.hud.equity.open(game, "company", tgt)
	await process_frame
	await _click_button(game, _find_button(game.body, CompanyHub.TABS[3]))
	check(_contains_label_text(game.body, w.active().name), "T4_2 UI Tab 3 reflects new director")
	await _teardown_game(ctx)

func _t4_3() -> void:
	_current_case = "T4_3"
	var w = _new_world("e2e-t4-3")
	var info := _create_player_station_firm(w, "危机实业")
	var fid: int = info.firm_id
	var firm: Dictionary = w.firms[fid]
	firm.treasury = 500
	firm.satisfaction = 35
	w.day = 0
	var b_ok: Dictionary = CorporateFinance.issue_bond(w, fid, 2000, 30)
	check(bool(b_ok.get("ok", false)), "T4_3 30-day bond issued")
	CorporateFinance.pledge_shares(w, fid, 1)
	firm.pledges[0].margin_price = 999999999
	firm.treasury = 100
	var snap: Dictionary = w.snapshot()
	check(CorporateEquity.valid(snap), "T4_3 mid-crisis snapshot valid")
	var restored = WorldScript.new()
	if check(restored.load_state(snap), "T4_3 load_state succeeds mid-crisis"):
		restored.tick(30)
		var rf: Dictionary = restored.firms.get(fid, {})
		check(rf.get("pledges", []).is_empty() and rf.get("bonds", []).is_empty(), "T4_3 margin call & bond default resolve")
		check(rf.get("exec_alerts", []).size() <= 8 and int(rf.get("satisfaction", 100)) < 30, "T4_3 alerts capped <= 8 and satisfaction crisis triggered")
		check(CorporateEquity.valid(restored.snapshot()), "T4_3 share conservation remains valid post-crisis")
	else:
		check(false, "T4_3 margin call & bond default resolve")
		check(false, "T4_3 alerts capped <= 8 and satisfaction crisis triggered")
		check(false, "T4_3 share conservation remains valid post-crisis")

func _t4_4() -> void:
	_current_case = "T4_4"
	var w = _new_world("e2e-t4-4")
	var info := _create_player_station_firm(w, "决战商社")
	var pf: int = info.firm_id
	w.firms[pf].treasury = 40000
	var rf := _ensure_pure_rival_firm(w, pf, "对手联合")
	w.firms[rf].treasury = 20000
	w.tick(30) # CompanyAI runs on days 15, 30
	var r_execs := {}
	var dup := false
	for eid: int in w.firms[rf].get("executives", {}).values():
		if r_execs.has(eid):
			dup = true
		r_execs[eid] = true
	check(not dup, "T4_4 CompanyAI maintains unique executives across 30 days")
	check(Society.corporate_scheme(w, rf, "trade_espionage", pf), "T4_4 espionage started")
	Society.fund_scheme(w)
	w.campaign.schemes[w.player].stage = 3
	Society.resolve_scheme(w)
	check(bool(CompanyWars.declare_firm_war(w, pf, rf).get("ok", false)), "T4_4 firm war declared")
	w.tick(18)
	check(bool(CompanyWars.settle_firm_war(w, pf, rf, "white").get("ok", false)), "T4_4 firm war settled")
	CompanyWars.grant_firm_pretext(w, pf, rf)
	check(not bool(CompanyWars.declare_firm_war(w, pf, rf).get("ok", true)), "T4_4 truce blocks counter-war")

func _t4_5() -> void:
	_current_case = "T4_5"
	var ctx := await _setup_game(true, true)
	var game = ctx.game
	var bridge = ctx.bridge
	check(bool(bridge.execute_direct("new_game", {"seed": "e2e-t4-5", "name": "全栈总裁", "systems": 12, "factions": 3}, {"state_mode": "summary"}).get("ok", false)), "T4_5 new_game ok")
	var w = game.world
	w.active().wallet = 300000
	var base_p := int(w.active().loc)
	var p1: int = int(w.port(w.ports[base_p].system, "全栈枢纽", Vector2(w.ports[base_p].pos) + Vector2(1800, 1200), w.NEUTRAL, w.player, 0, true))
	var r_inc: Dictionary = bridge.execute_direct("incorporate_station", {"port": p1, "name": "全栈航运"}, {"state_mode": "none"})
	var fid := int(r_inc.get("result", {}).get("firm", 0))
	check(bool(r_inc.get("ok", false)) and fid > 0, "T4_5 incorporate_station ok")
	var rival := _ensure_pure_rival_firm(w, fid, "全栈竞对")
	check(bool(bridge.execute_direct("appoint_executive", {"firm": fid, "role": "cfo", "person": w.player}, {"state_mode": "none"}).get("ok", false)), "T4_5 appoint_executive ok")
	check(bool(bridge.execute_direct("configure_autopilot", {"firm": fid, "enabled": true, "risk": "balanced", "min_cash": 1000, "auto_dividend": true}, {"state_mode": "none"}).get("ok", false)), "T4_5 configure_autopilot ok")
	check(bool(bridge.execute_direct("issue_company_bond", {"firm": fid, "principal": 3000, "term_days": 60}, {"state_mode": "none"}).get("ok", false)), "T4_5 issue_company_bond ok")
	check(bool(bridge.execute_direct("company_buyback", {"firm": fid, "shares": 1}, {"state_mode": "none"}).get("ok", false)), "T4_5 company_buyback ok")
	check(bool(bridge.execute_direct("start_corporate_scheme", {"target_firm": rival, "kind": "trade_espionage", "sponsor_firm": fid}, {"state_mode": "none"}).get("ok", false)), "T4_5 start_corporate_scheme ok")
	check(bool(bridge.execute_direct("fund_scheme", {}, {"state_mode": "none"}).get("ok", false)), "T4_5 fund_scheme ok")
	if w.campaign.schemes.has(w.player):
		w.campaign.schemes[w.player].stage = 3
	check(bool(bridge.execute_direct("resolve_scheme", {}, {"state_mode": "none"}).get("ok", false)), "T4_5 resolve_scheme ok")
	check(bool(bridge.execute_direct("declare_firm_war", {"firm": fid, "target_firm": rival}, {"state_mode": "none"}).get("ok", false)), "T4_5 declare_firm_war ok")
	check(bool(bridge.execute_direct("settle_firm_war", {"firm": fid, "target_firm": rival, "winner": "white"}, {"state_mode": "none"}).get("ok", false)), "T4_5 settle_firm_war ok")
	var obs: Dictionary = bridge.execute_direct("observe", {"scope": ["equity"]}, {"state_mode": "scoped"})
	check(bool(obs.get("ok", false)) and not obs.get("state", {}).get("firms", []).is_empty() and not obs.get("state", {}).get("shares", {}).is_empty(), "T4_5 observe equity ok")
	game.hud.equity.open(game, "company", fid)
	await process_frame
	for i in range(CompanyHub.TABS.size()):
		if i != 0:
			await _click_button(game, _find_button(game.body, CompanyHub.TABS[i]))
		check(game.hud.equity.hub_tab == i, "T4_5 UI renders tab %d cleanly" % i)
	await _teardown_game(ctx)

# ==============================================================================
# RUNNER ENTRYPOINT
# ==============================================================================

func _run_tier(tier_num: int) -> void:
	_tier_checks = 0
	_tier_failures = 0
	match tier_num:
		1:
			await _t1_a1()
			await _t1_a2()
			await _t1_a3()
			await _t1_a4()
			await _t1_a5()
			await _t1_b1()
			await _t1_b2()
			await _t1_b3()
			await _t1_b4()
			await _t1_b5()
			await _t1_b6()
			_t1_c1()
			_t1_c2()
			_t1_c3()
			_t1_c4()
			_t1_c5()
			_t1_d1()
			_t1_d2()
			_t1_d3()
			_t1_d4()
			_t1_d5()
			_t1_e1()
			_t1_e2()
			_t1_e3()
			_t1_e4()
			_t1_e5()
			_t1_f1()
			_t1_f2()
			_t1_f3()
			_t1_f4()
			_t1_f5()
		2:
			await _t2_a1()
			await _t2_a2()
			await _t2_a3()
			await _t2_a4()
			await _t2_a5()
			await _t2_b1()
			await _t2_b2()
			await _t2_b3()
			await _t2_b4()
			await _t2_b5()
			await _t2_b6()
			_t2_c1()
			_t2_c2()
			_t2_c3()
			_t2_c4()
			_t2_c5()
			_t2_d1()
			_t2_d2()
			_t2_d3()
			_t2_d4()
			_t2_d5()
			_t2_e1()
			_t2_e2()
			_t2_e3()
			_t2_e4()
			_t2_e5()
			_t2_f1()
			_t2_f2()
			_t2_f3()
			_t2_f4()
			_t2_f5()
		3:
			await _t3_1()
			_t3_2()
			_t3_3()
			_t3_4()
			_t3_5()
			_t3_6()
			await _t3_7()
			await _t3_8()
		4:
			await _t4_1()
			await _t4_2()
			_t4_3()
			_t4_4()
			await _t4_5()
	print("E2E Tier %d: %d/%d" % [tier_num, _tier_checks - _tier_failures, _tier_checks])

func _run() -> void:
	var tiers := _parse_tiers()
	if tiers.is_empty():
		return
	for t in tiers:
		await _run_tier(t)
	print("E2E Company Management %d/%d" % [total_checks - total_failures, total_checks])
	quit(1 if total_failures > 0 else 0)
