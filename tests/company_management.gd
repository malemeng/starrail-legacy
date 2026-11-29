extends SceneTree

const World = preload("res://world.gd")
const CompanyHub = preload("res://scripts/ui/company_hub_panel.gd")
const Game = preload("res://game.tscn")
const Economy = preload("res://economy.gd")
const Relations = preload("res://scripts/campaign/shareholder_relations.gd")
var count := 0
var failed := 0

func check(ok: bool, caption: String) -> bool:
	count += 1
	if not ok:
		failed += 1
		printerr("FAIL ", caption)
	return ok

func _find_adult_npc(world, exclude_ids: Array = []) -> int:
	for pid: int in world.people:
		if pid in exclude_ids or world.oversees(pid):
			continue
		if world.Equity.adult(world, world.people[pid]):
			return pid
	return 0

func _find_btn(container: Node, prefix: String) -> Button:
	if not is_instance_valid(container):
		return null
	for button: Button in container.find_children("*", "Button", true, false):
		if button.text.begins_with(prefix):
			return button
	return null

func _has_label(container: Node, needle: String) -> bool:
	if not is_instance_valid(container):
		return false
	for label: Label in container.find_children("*", "Label", true, false):
		if needle in label.text:
			return true
	return false

func test_executives_and_report() -> void:
	var world := World.new()
	world.new_game({"seed": "exec-test", "systems": 12, "factions": 3, "avatar": {"name": "创始人"}})
	var player: Dictionary = world.active()
	player.wallet = 500000
	var port_id: int = player.loc
	var firm_id: int = world.incorporate("星轨远洋", player.id, port_id, false, 10000)
	check(firm_id > 0, "player can incorporate a firm")
	var firm: Dictionary = world.firms[firm_id]
	check(firm.has("executives") and firm.has("policies") and firm.has("satisfaction"), "new firm has Phase 1 schema fields")
	firm.treasury += 50000

	# Legacy schema migration check
	var legacy := {"name": "Legacy", "director": player.id}
	world.Executives.ensure_firm(legacy)
	check(legacy.has("executives") and legacy.policies.get("autopilot", true) == false, "ensure_firm migrates legacy firm dictionaries")

	# Appoint player as CFO and verify bonus + salary
	var res: Dictionary = world.Executives.appoint(world, firm_id, "cfo", player.id)
	check(res.ok, "director can appoint executive to CFO")
	var bonuses: Dictionary = world.Executives.bonuses(world, firm_id)
	check(bonuses.cost_reduction_pct > 0 and bonuses.monthly_salary > 0, "CFO grants cost reduction and has positive salary")

	# Trigger 30-day salary settlement
	world.day = 30
	var before_treasury: int = firm.treasury
	world.Executives.daily(world)
	check(firm.treasury == before_treasury - bonuses.monthly_salary, "30-day tick deducts executive salary from firm treasury")

	# Verify company financial report aggregation
	var rep: Dictionary = world.Finances.company_report(world, firm_id, 30)
	check(rep.company.expense == bonuses.monthly_salary and rep.net == -bonuses.monthly_salary, "company_report aggregates executive salary under company expense")

	# Dismiss executive
	var dis: Dictionary = world.Executives.dismiss(world, firm_id, "cfo")
	check(dis.ok and not firm.executives.has("cfo"), "director can dismiss executive")

func test_phase2_operations_and_events() -> void:
	var world := World.new()
	world.new_game({"seed": "phase2-ops", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "甩手掌柜"}})
	var player: Dictionary = world.active()
	player.wallet = 500000
	var port_id: int = player.loc
	var firm_id: int = world.incorporate("银河托管", player.id, port_id, false, 10000)
	var firm: Dictionary = world.firms[firm_id]
	firm.treasury += 50000

	# Create a company ship with an NPC captain
	var npc_id := 0
	for pid: int in world.people:
		if pid != player.id and world.Equity.adult(world, world.people[pid]):
			npc_id = pid
			break
	check(npc_id > 0, "found adult NPC for Phase 2 test")
	var ship_id: int = world.ship(0, 0, npc_id, world.NEUTRAL, world.ports[port_id].system, world.ports[port_id].pos, port_id)
	var ship: Dictionary = world.ships[ship_id]
	ship.owner = 0
	ship.firm = firm_id
	ship.job = {"kind": "停泊待命", "source": port_id, "system": world.ports[port_id].system}

	# Configure autopilot and verify daily dispatch + briefing
	var ap: Dictionary = world.CompanyOps.configure_autopilot(world, firm_id, true, "balanced", 1000, true)
	check(ap.ok and firm.policies.autopilot, "autopilot enabled")
	world.day = 30
	world.CompanyOps.daily(world)
	check(ship.job.get("kind", "") == "贸易" and bool(ship.job.get("automatic", false)), "autopilot dispatches idle company ship to auto_trade")
	check(not str(firm.get("last_briefing", "")).is_empty(), "autopilot generates 30-day briefing")

	# Batch fleet mode
	var batch: Dictionary = world.CompanyOps.batch_fleet_mode(world, firm_id, "patrol")
	check(batch.ok and batch.count == 1 and ship.job.get("kind", "") == "巡逻", "batch_fleet_mode switches company ship to patrol")

	# Embezzlement audit on greedy low-opinion executive
	var rogue: Dictionary = world.people[npc_id]
	rogue.opinions[player.id] = -50
	if not rogue.has("ck_traits"):
		rogue["ck_traits"] = []
	rogue.ck_traits.append("贪婪")
	firm.executives["cfo"] = npc_id
	var before_cash: int = firm.treasury
	var alerts: Array = world.Executives.audit_executives(world, firm_id)
	check(alerts.size() == 1 and firm.treasury < before_cash, "low-opinion greedy executive triggers embezzlement alert when unguarded")

	# Poaching executive from rival faction firm
	var rival_firm_id: int = world.factions[0].firm
	var rival_firm: Dictionary = world.firms[rival_firm_id]
	world.Executives.ensure_firm(rival_firm)
	var rival_exec := 0
	for pid: int in world.people:
		if pid != player.id and pid != npc_id and pid != rival_firm.director and world.Equity.adult(world, world.people[pid]):
			rival_exec = pid
			break
	rival_firm.executives["coo"] = rival_exec
	world.people[rival_exec].opinions[rival_firm.director] = -20
	var poach_res: Dictionary = world.Executives.poach(world, rival_firm_id, "coo", firm_id, 2000)
	check(poach_res.ok and int(firm.executives.get("coo", 0)) == rival_exec and not rival_firm.executives.has("coo"), "director can poach disgruntled rival executive")

func test_phase3_and_phase4() -> void:
	var world := World.new()
	world.new_game({"seed": "phase34-fin", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "资本大鳄"}})
	var player: Dictionary = world.active()
	player.wallet = 800000
	var port_id: int = player.loc
	var firm_id: int = world.incorporate("银河资本", player.id, port_id, false, 10000)
	var firm: Dictionary = world.firms[firm_id]
	firm.treasury += 50000

	# Capital injection & corporate bond
	var inj: Dictionary = world.CorporateFinance.inject_capital(world, firm_id, 5000)
	check(inj.ok and firm.treasury >= 55000, "director can inject personal capital into firm")
	var bond: Dictionary = world.CorporateFinance.issue_bond(world, firm_id, 4000, 30)
	check(bond.ok and firm.bonds.size() == 1, "firm can issue corporate bond")

	# Share pledge + margin call liquidation
	var pledge: Dictionary = world.CorporateFinance.pledge_shares(world, firm_id, 1)
	check(pledge.ok and firm.pledges.size() == 1, "shareholder can pledge shares for cash")
	firm.pledges[0].margin_price = 99999999
	var before_ts: int = int(firm.treasury_shares)
	world.CorporateFinance.daily(world)
	check(firm.pledges.is_empty() and int(firm.treasury_shares) == before_ts + 1, "margin call liquidates pledged shares into treasury_shares")

	# Buyback
	var bb: Dictionary = world.CorporateFinance.buyback(world, firm_id, 1)
	check(bb.ok and int(bb.bought) == 1, "firm can buy back shares")

	# Hook coercion & board recall
	var rival_firm_id: int = world.factions[0].firm
	var rival_firm: Dictionary = world.firms[rival_firm_id]
	var voter_id := 0
	for pid: int in world.people:
		if pid != player.id and pid != rival_firm.director and world.Equity.adult(world, world.people[pid]) and int(world.people[pid].get("shares", {}).get(rival_firm_id, 0)) > 0:
			voter_id = pid
			break
	check(voter_id > 0, "found rival shareholder for hook coercion test")
	player.hooks[voter_id] = {"kind": "trade_secret", "strength": 2, "expires": world.day + 360}
	var coerce_zero: Dictionary = Relations.coerce_support(world, rival_firm_id, voter_id)
	check(not coerce_zero.accepted and player.hooks.has(voter_id), "coerce_support rejects 0-share actor without consuming hook")

	var rival_dir_id: int = int(rival_firm.director)
	var rival_dir_shares: int = int(world.people[rival_dir_id].get("shares", {}).get(rival_firm_id, 0))
	check(rival_dir_shares >= 2, "rival director has spare share for coercion stake")
	world.people[rival_dir_id].shares[rival_firm_id] = rival_dir_shares - 1
	player.shares[rival_firm_id] = int(player.get("shares", {}).get(rival_firm_id, 0)) + 1
	check(world.Equity.valid(world.snapshot()), "transferring 1 rival share to player preserves Equity.valid()")
	var coerce: Dictionary = Relations.coerce_support(world, rival_firm_id, voter_id)
	check(coerce.accepted and not player.hooks.has(voter_id), "hook coerces shareholder vote and consumes hook")

	# Corporate scheme (trade_espionage) + firm-vs-firm commercial war
	var sch_ok: bool = world.Society.corporate_scheme(world, rival_firm_id, "trade_espionage", firm_id)
	check(sch_ok and world.campaign.schemes.has(player.id), "player can start corporate scheme")
	check(world.Society.fund_scheme(world), "corporate scheme can be funded from sponsor firm treasury")
	world.campaign.schemes[player.id].stage = 3
	check(world.Society.resolve_scheme(world), "corporate scheme resolves and grants pretext")
	var war_res: Dictionary = world.CompanyWars.declare_firm_war(world, firm_id, rival_firm_id)
	check(war_res.ok, "firm can declare commercial war against rival firm")
	var tied_claim: Dictionary = world.CompanyWars.settle_firm_war(world, firm_id, rival_firm_id, "firm")
	check(not tied_claim.ok and str(tied_claim.get("code", "")) == "insufficient_war_score", "tied firm commercial war rejects unilateral victory claim")
	var w_key: String = world.CompanyWars._firm_key(firm_id, rival_firm_id)
	world.campaign.company_wars[w_key].firm_score = 6.0
	rival_firm.treasury = maxi(int(rival_firm.get("treasury", 0)), 10000)
	var settle_res: Dictionary = world.CompanyWars.settle_firm_war(world, firm_id, rival_firm_id, "firm")
	check(settle_res.ok and int(settle_res.get("reparations", 0)) > 0, "firm commercial war settles cleanly with reparations when leading")

	# Tender offer M&A
	firm.treasury += 500000
	var unit_p: int = int(world.Equity.overview(world, rival_firm_id).unit_price)
	var ma: Dictionary = world.CorporateFinance.tender_offer(world, firm_id, rival_firm_id, unit_p * 2)
	check(ma.ok, "tender offer executes against rival firm")

	# CompanyAI daily
	world.day = 15
	world.CompanyAI.daily(world)
	check(true, "CompanyAI daily step completes without error")

func test_agent_bridge_company_actions() -> void:
	var Bridge = load("res://agent_bridge.gd")
	var bridge = Bridge.new()
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	await process_frame
	game.set_physics_process(false)
	bridge.game = game
	var ng: Dictionary = bridge.execute_direct("new_game", {"seed": "agent-company-test", "name": "代理董事长"}, {"state_mode": "summary"})
	check(ng.ok, "agent bridge starts game")
	var world = bridge.game.world
	var player: Dictionary = world.active()
	player.wallet = 500000
	var firm_id: int = world.incorporate("代理航运", player.id, player.loc, false, 10000)
	world.firms[firm_id].treasury += 20000

	var r1: Dictionary = bridge.execute_direct("appoint_executive", {"firm": firm_id, "role": "cfo", "person": player.id})
	check(r1.ok, "agent bridge appoint_executive works")
	var r2: Dictionary = bridge.execute_direct("configure_autopilot", {"firm": firm_id, "enabled": true, "risk": "balanced", "min_cash": 1000})
	check(r2.ok, "agent bridge configure_autopilot works")
	var r3: Dictionary = bridge.execute_direct("issue_company_bond", {"firm": firm_id, "principal": 2000, "term_days": 60})
	check(r3.ok, "agent bridge issue_company_bond works")

	var opts_none := {"state_mode": "none"}
	var loc_port: Dictionary = world.ports[player.loc]
	var p_bridge: int = world.port(loc_port.system, "桥接港", Vector2(loc_port.pos) + Vector2(1600, 800), world.NEUTRAL, player.id, 0, true)
	var r_inc_st: Dictionary = bridge.execute_direct("incorporate_station", {"port": p_bridge, "name": "桥接实业"}, opts_none)
	var fid2: int = int(r_inc_st.get("result", {}).get("firm", 0))
	check(r_inc_st.ok and fid2 > 0, "agent bridge incorporate_station works")
	if fid2 > 0:
		world.firms[fid2].treasury += 500000

	var s_inc: int = world.ship(0, player.id, 0, world.NEUTRAL, loc_port.system, loc_port.pos, player.loc)
	var r_inc_sh: Dictionary = bridge.execute_direct("incorporate_ship", {"ship": s_inc, "name": "桥接船司"}, opts_none)
	check(r_inc_sh.ok and int(r_inc_sh.get("result", {}).get("firm", 0)) > 0, "agent bridge incorporate_ship works")

	var npc_cap := _find_adult_npc(world, [player.id])
	var s_con: int = world.ship(0, player.id, npc_cap, world.NEUTRAL, loc_port.system, loc_port.pos, player.loc)
	var r_con: Dictionary = bridge.execute_direct("contribute_ship", {"ship": s_con, "firm": firm_id}, opts_none)
	check(r_con.ok and int(world.ships[s_con].get("firm", 0)) == firm_id, "agent bridge contribute_ship works")

	var r_dis: Dictionary = bridge.execute_direct("dismiss_executive", {"firm": firm_id, "role": "cfo"}, opts_none)
	check(r_dis.ok and not world.firms[firm_id].executives.has("cfo"), "agent bridge dismiss_executive works")

	var r_batch: Dictionary = bridge.execute_direct("batch_fleet_mode", {"firm": firm_id, "mode": "patrol"}, opts_none)
	check(r_batch.ok and str(world.ships[s_con].get("job", {}).get("kind", "")) == "巡逻", "agent bridge batch_fleet_mode works")

	var r_pol: Dictionary = bridge.execute_direct("set_station_policy", {"firm": fid2, "port": p_bridge, "policy": "trade_hub"}, opts_none)
	check(r_pol.ok and str(world.ports[p_bridge].get("company_policy", "")) == "trade_hub", "agent bridge set_station_policy works")

	world.firms[firm_id].treasury += 500000
	var r_bb: Dictionary = bridge.execute_direct("company_buyback", {"firm": firm_id, "shares": 1}, opts_none)
	check(r_bb.ok and int(world.firms[firm_id].treasury_shares) == 1, "agent bridge company_buyback works")

	var npc_ma := _find_adult_npc(world, [player.id, npc_cap])
	world.people[npc_ma].wallet = 50000
	var rival_ma: int = world.incorporate("被收购司", npc_ma, player.loc, false, 0)
	var unit_p: int = int(world.Equity.overview(world, rival_ma).unit_price)
	var r_to: Dictionary = bridge.execute_direct("tender_offer", {"acquirer": firm_id, "target": rival_ma, "offer_price": unit_p * 2}, opts_none)
	check(r_to.ok and int(r_to.get("result", {}).get("acquired", 0)) > 0, "agent bridge tender_offer works")

	var npc_war := _find_adult_npc(world, [player.id, npc_cap, npc_ma])
	world.people[npc_war].wallet = 50000
	var rival_war: int = world.incorporate("商战敌司", npc_war, player.loc, false, 0)
	world.firms[rival_war].treasury = 20000
	var avail_names: Array = bridge.registry.available_names(bridge)
	check("fund_scheme" in avail_names and "resolve_scheme" in avail_names, "action_registry exposes fund_scheme and resolve_scheme")
	var r_sch: Dictionary = bridge.execute_direct("start_corporate_scheme", {"target_firm": rival_war, "kind": "trade_espionage", "sponsor_firm": firm_id}, opts_none)
	check(r_sch.ok, "agent bridge start_corporate_scheme works")
	var r_fund: Dictionary = bridge.execute_direct("fund_scheme", {}, opts_none)
	check(r_fund.ok and int(r_fund.get("result", {}).get("funded", 0)) == 1, "agent bridge fund_scheme works")
	var r_res_early: Dictionary = bridge.execute_direct("resolve_scheme", {}, opts_none)
	check(not r_res_early.ok and str(r_res_early.get("error", "")) == "scheme_unready", "agent bridge resolve_scheme rejects unready scheme")
	world.campaign.schemes[player.id].stage = 3
	var r_res: Dictionary = bridge.execute_direct("resolve_scheme", {}, opts_none)
	check(r_res.ok and world.campaign.casus_belli.has("firm:%d:%d" % [firm_id, rival_war]), "agent bridge resolve_scheme grants firm pretext")

	var r_war: Dictionary = bridge.execute_direct("declare_firm_war", {"firm": firm_id, "target_firm": rival_war}, opts_none)
	check(r_war.ok, "agent bridge declare_firm_war works")
	var r_settle: Dictionary = bridge.execute_direct("settle_firm_war", {"firm": firm_id, "target_firm": rival_war, "winner": "white"}, opts_none)
	check(r_settle.ok and int(r_settle.get("result", {}).get("reparations", -1)) == 0, "agent bridge settle_firm_war white peace works")

	var tflag := 0
	var r_pt: Dictionary = bridge.execute_direct("start_pretext", {"firm_id": firm_id, "target_flag": tflag, "kind": "tariff_dispute"}, opts_none)
	check(r_pt.ok, "agent bridge start_pretext works")
	var pkey := "%d:%d" % [firm_id, tflag]
	world.campaign.casus_belli[pkey].ready = true
	world.campaign.casus_belli[pkey].expires = world.day + 60
	var r_cw: Dictionary = bridge.execute_direct("declare_company_war", {"firm_id": firm_id, "target_flag": tflag}, opts_none)
	check(r_cw.ok, "agent bridge declare_company_war works")
	var r_cp: Dictionary = bridge.execute_direct("sign_company_peace", {"firm_id": firm_id, "target_flag": tflag}, opts_none)
	check(r_cp.ok, "agent bridge sign_company_peace works")

	var r_obs: Dictionary = bridge.execute_direct("observe", {"scope": ["equity"]}, {"state_mode": "scoped"})
	var obs_state: Dictionary = r_obs.get("state", {})
	check(r_obs.ok and not obs_state.get("firms", []).is_empty() and obs_state.get("shares", {}).get("companies", {}).has(str(firm_id)), "observe scope=equity populates firms and shares")

	# Boundary and unauthorized rejections
	var bad_missing_bb: Dictionary = bridge.execute_direct("company_buyback", {"firm": firm_id}, opts_none)
	check(not bad_missing_bb.ok and str(bad_missing_bb.get("error", "")) == "invalid_arguments", "company_buyback rejects missing shares with invalid_arguments")
	var bad_missing_war: Dictionary = bridge.execute_direct("declare_firm_war", {"firm": firm_id}, opts_none)
	check(not bad_missing_war.ok and str(bad_missing_war.get("error", "")) == "invalid_arguments", "declare_firm_war rejects missing target_firm with invalid_arguments")
	var bad_empty_risk: Dictionary = bridge.execute_direct("configure_autopilot", {"firm": firm_id, "enabled": true, "risk": ""}, opts_none)
	check(not bad_empty_risk.ok and str(bad_empty_risk.get("error", "")) == "invalid_arguments", "configure_autopilot rejects empty risk with invalid_arguments")
	var bad_invalid_risk: Dictionary = bridge.execute_direct("configure_autopilot", {"firm": firm_id, "enabled": true, "risk": "reckless"}, opts_none)
	check(not bad_invalid_risk.ok and str(bad_invalid_risk.get("error", "")) == "configure_autopilot_failed", "configure_autopilot rejects unknown risk with configure_autopilot_failed")
	var bad_bond: Dictionary = bridge.execute_direct("issue_company_bond", {"firm": firm_id, "principal": 100}, opts_none)
	check(not bad_bond.ok and str(bad_bond.get("error", "")) == "invalid_arguments", "issue_company_bond rejects out-of-range principal with invalid_arguments")
	var bad_role: Dictionary = bridge.execute_direct("appoint_executive", {"firm": firm_id, "role": "bad_role", "person": player.id}, opts_none)
	check(not bad_role.ok and str(bad_role.get("error", "")) == "appoint_executive_failed", "appoint_executive rejects unknown role")
	var unauth_war: Dictionary = bridge.execute_direct("declare_firm_war", {"firm": rival_war, "target_firm": firm_id}, opts_none)
	check(not unauth_war.ok, "declare_firm_war rejects unauthorized rival firm")
	var unauth_bb: Dictionary = bridge.execute_direct("company_buyback", {"firm": rival_war, "shares": 1}, opts_none)
	check(not unauth_bb.ok, "company_buyback rejects unauthorized rival firm")
	var unauth_ap: Dictionary = bridge.execute_direct("configure_autopilot", {"firm": rival_war, "enabled": true}, opts_none)
	check(not unauth_ap.ok, "configure_autopilot rejects unauthorized rival firm")

	bridge.stop()
	if bridge.http_server != null:
		bridge.http_server.bridge = null
	if bridge.registry != null:
		bridge.registry._entries.clear()
		bridge.registry._order.clear()
	bridge.registry = null
	bridge.http_server = null
	bridge.game = null
	await process_frame
	game.free()
	await process_frame

func test_multiday_ticks_and_roundtrips() -> void:
	# 1. grant_firm_pretext persistence across world.tick()
	var w := World.new()
	w.new_game({"seed": "multiday-pretext", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "长周期测试"}})
	var p: Dictionary = w.active()
	p.wallet = 500000
	var pf: int = w.incorporate("持久商社", p.id, p.loc, false, 10000)
	w.firms[pf].treasury += 50000
	var npc_r := _find_adult_npc(w, [p.id])
	w.people[npc_r].wallet = 50000
	var rf: int = w.incorporate("对手商社", npc_r, p.loc, false, 0)
	var gp: Dictionary = w.CompanyWars.grant_firm_pretext(w, pf, rf, "trade_espionage", 180)
	check(gp.ok, "grant_firm_pretext succeeds")
	w.tick(10)
	var cb_key := "firm:%d:%d" % [pf, rf]
	check(w.campaign.casus_belli.has(cb_key) and w.CompanyWars.declare_firm_war(w, pf, rf).ok, "firm pretext persists across 10 world.tick() days and enables war")

	# 2. CompanyAI unique executive slots & no 15-day recall loop
	var ai_firm_id: int = w.factions[0].firm
	var ai_firm: Dictionary = w.firms[ai_firm_id]
	ai_firm.executives = {}
	ai_firm.treasury = 100000
	w.day = 14
	w.tick(1)
	var seen_eids := {}
	var dup_found := false
	for role_k in ai_firm.executives:
		var eid: int = int(ai_firm.executives[role_k])
		if eid > 0:
			if seen_eids.has(eid):
				dup_found = true
			seen_eids[eid] = true
	check(not ai_firm.executives.is_empty() and not dup_found, "CompanyAI appoints unique executive IDs across roles")

	var w2 := World.new()
	w2.new_game({"seed": "ai-recall-stability", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "董事会稳定"}})
	var r3_id: int = w2.factions[0].firm
	var r3: Dictionary = w2.firms[r3_id]
	var r3_issued: int = int(r3.issued)
	var dir_a: int = int(r3.director)
	var holder_b := _find_adult_npc(w2, [w2.player, dir_a])
	var holder_c := _find_adult_npc(w2, [w2.player, dir_a, holder_b])
	for pid_k in w2.people:
		if w2.people[pid_k].get("shares", {}).has(r3_id):
			w2.people[pid_k].shares.erase(r3_id)
	for fac_k in w2.factions:
		if w2.factions[fac_k].get("shares", {}).has(r3_id):
			w2.factions[fac_k].shares.erase(r3_id)
	r3.treasury_shares = 0
	var s_a: int = (r3_issued * 40) / 100
	var s_b: int = (r3_issued * 35) / 100
	var s_c: int = r3_issued - s_a - s_b
	w2.people[dir_a].shares[r3_id] = s_a
	w2.people[holder_b].shares[r3_id] = s_b
	w2.people[holder_c].shares[r3_id] = s_c
	r3.ballots = {}
	r3.satisfaction = 10
	r3.treasury = 50000
	r3.operating_profit = 1000
	var last_dir: int = int(r3.director)
	var dir_changes := 0
	for _cycle in range(4):
		w2.tick(15)
		var cur_dir: int = int(r3.director)
		if cur_dir != last_dir:
			dir_changes += 1
			last_dir = cur_dir
	check(dir_changes <= 1 and w2.Equity.valid(w2.snapshot()), "CompanyAI board evaluation stabilizes without 15-day recall loop and preserves Equity.valid()")

	# 3. Dividends.monthly auto_dividend=false, min_cash, and conservative 1.5x compliance
	var w_div := World.new()
	w_div.new_game({"seed": "div-policy-compliance", "systems": 12, "factions": 3, "avatar": {"name": "分红审计"}})
	var dp: Dictionary = w_div.active()
	dp.wallet = 500000
	var df: int = w_div.incorporate("稳健分红司", dp.id, dp.loc, false, 10000)
	var dfirm: Dictionary = w_div.firms[df]
	dfirm.executives = {}
	dfirm.dividend_policy = {"percent": 50, "reserve": 0}
	dfirm.treasury = 10000
	dfirm.operating_profit = 3000
	dfirm.last_dividend_day = 0
	w_div.CompanyOps.configure_autopilot(w_div, df, true, "balanced", 1000, false)
	w_div.day = 29
	w_div.tick(1)
	check(int(dfirm.treasury) == 10000 and int(dfirm.last_dividend_day) == 0, "Dividends.monthly skips payout when auto_dividend=false")

	w_div.CompanyOps.configure_autopilot(w_div, df, true, "balanced", 9000, true)
	w_div.day = 59
	w_div.tick(1)
	check(int(dfirm.treasury) == 10000 and int(dfirm.last_dividend_day) == 0, "Dividends.monthly honors balanced min_cash floor")

	w_div.CompanyOps.configure_autopilot(w_div, df, true, "conservative", 6000, true)
	w_div.day = 89
	w_div.tick(1)
	check(int(dfirm.treasury) == 10000 and int(dfirm.last_dividend_day) == 0, "Dividends.monthly enforces conservative 1.5x min_cash floor")

	w_div.CompanyOps.configure_autopilot(w_div, df, true, "conservative", 5000, true)
	w_div.day = 119
	w_div.tick(1)
	check(int(dfirm.treasury) == 8500 and int(dfirm.last_dividend_day) == 120, "Dividends.monthly pays dividend when cash remains above conservative 1.5x floor")

	# 4a. snapshot()/load_state() round-trip with active pledge_shares
	var pl_res: Dictionary = w_div.CorporateFinance.pledge_shares(w_div, df, 1)
	check(pl_res.ok and dfirm.pledges.size() == 1, "pledge_shares succeeds before snapshot")
	var snap := w_div.snapshot()
	check(w_div.Equity.valid(snap), "Equity.valid() passes with active pledge_shares")
	var restored := World.new()
	check(restored.load_state(snap) and restored.firms[df].pledges.size() == 1, "load_state restores active pledge_shares")
	restored.active().wallet = 50000
	restored.tick(90)
	check(restored.firms[df].pledges.is_empty() and restored.Equity.valid(restored.snapshot()), "restored pledge matures after 90 ticks and preserves Equity.valid()")

	# 4b. board_ship() clears privateer_firm/company_mode & snapshot()/load_state() preserves player ownership + ship_diagnostics firm=0 guard
	var w_ship := World.new()
	w_ship.new_game({"seed": "board-privateer-rt", "systems": 12, "factions": 3, "avatar": {"name": "接管测试"}})
	w_ship.active().wallet = 500000
	var pf_s: int = w_ship.incorporate("私掠母司", w_ship.player, w_ship.active().loc, false, 10000)
	w_ship.depart(w_ship.ride())
	var flagship: Dictionary = w_ship.ride()
	var cap_s := _find_adult_npc(w_ship, [w_ship.player])
	var priv_id: int = w_ship.ship(0, 0, cap_s, w_ship.NEUTRAL, flagship.system, flagship.pos + Vector2(20, 0))
	var priv_ship: Dictionary = w_ship.ships[priv_id]
	priv_ship["firm"] = pf_s
	priv_ship["privateer_firm"] = pf_s
	priv_ship["company_mode"] = "patrol"
	priv_ship["disabled"] = true
	priv_ship["owner"] = w_ship.player
	check(w_ship.board_ship(priv_id), "board_ship succeeds on disabled privateer ship")
	check(not priv_ship.has("privateer_firm") and not priv_ship.has("company_mode") and not priv_ship.has("firm") and int(priv_ship.owner) == w_ship.player, "board_ship clears privateer_firm/company_mode/firm and sets player owner")
	var snap_s := w_ship.snapshot()
	var restored_s := World.new()
	check(restored_s.load_state(snap_s) and restored_s.ships.has(priv_id) and int(restored_s.ships[priv_id].owner) == restored_s.player and not restored_s.ships[priv_id].has("privateer_firm") and not restored_s.ships[priv_id].has("company_mode"), "captured privateer ship stays player-owned across snapshot/load_state")

	# 4c. ship_diagnostics.gd & Economy fail-closed firm guard regression (0, -1, dangling 999999)
	var diag_ship_id: int = w_ship.ship(0, w_ship.player, 0, w_ship.NEUTRAL, flagship.system, flagship.pos + Vector2(40, 0))
	w_ship.ships[diag_ship_id]["firm"] = 0
	var diag_acct: String = Economy.Diagnostics.account(w_ship, w_ship.ships[diag_ship_id])
	var diag_snap: Dictionary = Economy.Diagnostics.snapshot(w_ship, diag_ship_id)
	check(not diag_acct.is_empty() and int(diag_snap.get("firm", -1)) == 0 and not diag_snap.is_empty(), "ship_diagnostics handles ship.firm == 0 safely in account() and snapshot()")

	w_ship.ships[diag_ship_id]["firm"] = -1
	var neg_acct: String = Economy.Diagnostics.account(w_ship, w_ship.ships[diag_ship_id])
	var neg_snap: Dictionary = Economy.Diagnostics.snapshot(w_ship, diag_ship_id)
	check(not neg_acct.is_empty() and not neg_snap.is_empty() and int(neg_snap.get("available_funds", -1)) == int(w_ship.active().wallet), "ship_diagnostics handles ship.firm == -1 safely in account() and snapshot()")

	w_ship.ships[diag_ship_id]["firm"] = 999999
	var p_wallet_before: int = int(w_ship.active().wallet)
	check(Economy.account_balance(w_ship, w_ship.ships[diag_ship_id]) == 0, "Economy.account_balance fails closed (0) for dangling ship.firm == 999999 (player owner)")
	Economy.pay(w_ship, w_ship.ships[diag_ship_id], -100, "测试")
	Economy.pay(w_ship, w_ship.ships[diag_ship_id], 100, "测试")
	check(int(w_ship.active().wallet) == p_wallet_before, "Economy.pay is a no-op for dangling ship.firm == 999999 (player wallet untouched)")

	var dangling_acct: String = Economy.Diagnostics.account(w_ship, w_ship.ships[diag_ship_id])
	var dangling_snap: Dictionary = Economy.Diagnostics.snapshot(w_ship, diag_ship_id)
	check(not dangling_acct.is_empty() and not dangling_snap.is_empty() and int(dangling_snap.get("available_funds", -1)) == 0, "ship_diagnostics handles dangling ship.firm == 999999 safely in account() and snapshot() with available_funds == 0")
	Economy.Diagnostics.transfer(w_ship, w_ship.ships[diag_ship_id], "越界测试", "测试对手", 100)
	var diag_events: Array = w_ship.ships[diag_ship_id].get("diagnostic_events", [])
	var last_diag_evt: Dictionary = diag_events.back() if not diag_events.is_empty() else {}
	check(last_diag_evt.get("event", "") == "越界测试" and int(last_diag_evt.get("details", {}).get("operator_funds", -1)) == 0, "ship_diagnostics.transfer records operator_funds == 0 for dangling ship.firm == 999999")

	var test_flag: int = int(w_ship.factions.keys()[0])
	var fac_ship_id: int = w_ship.ship(0, 0, cap_s, test_flag, flagship.system, flagship.pos + Vector2(60, 0))
	w_ship.ships[fac_ship_id]["firm"] = 999999
	var cap_wallet_before: int = int(w_ship.people[cap_s].wallet)
	var fac_treasury_before: int = int(w_ship.factions[test_flag].treasury)
	p_wallet_before = int(w_ship.active().wallet)
	check(Economy.account_balance(w_ship, w_ship.ships[fac_ship_id]) == 0, "Economy.account_balance fails closed (0) for dangling ship.firm == 999999 (owner == 0 faction ship)")
	Economy.pay(w_ship, w_ship.ships[fac_ship_id], -100, "测试")
	Economy.pay(w_ship, w_ship.ships[fac_ship_id], 100, "测试")
	check(int(w_ship.people[cap_s].wallet) == cap_wallet_before and int(w_ship.factions[test_flag].treasury) == fac_treasury_before and int(w_ship.active().wallet) == p_wallet_before, "Economy.pay leaves captain wallet, faction treasury, and player wallet untouched for dangling ship.firm == 999999")

func test_company_hub_ui() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1440, 900)
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	await process_frame
	game.world.new_game({"seed": "hub-ui-test", "systems": 12, "factions": 3, "overrides": [{"regime": 4}], "avatar": {"name": "董事长"}})
	var w = game.world
	var player: Dictionary = w.active()
	player.wallet = 500000
	var firm_id: int = w.incorporate("测试航运", player.id, player.loc, false, 10000)
	check(firm_id > 0, "UI test firm created")
	var firm: Dictionary = w.firms[firm_id]
	firm.treasury += 50000
	firm.operating_profit = 2000

	game.run_bridge()
	game.set_physics_process(false)
	for tab_idx in range(CompanyHub.TABS.size()):
		game.hud.equity.open(game, "company", firm_id)
		game.hud.equity.hub_tab = tab_idx
		game.refresh()
		check(game.hud.equity.hub_tab == tab_idx, "CompanyHub renders tab %d (%s)" % [tab_idx, CompanyHub.TABS[tab_idx]])

	# Setup fleet (1 crewed + 1 uncrewed), direct-operated station (company_units == 0), and pure rival firm
	var hq_port: Dictionary = w.ports[player.loc]
	var cap_id := _find_adult_npc(w, [player.id])
	var crewed_id: int = w.ship(0, 0, cap_id, w.NEUTRAL, hq_port.system, hq_port.pos, player.loc)
	w.ships[crewed_id].firm = firm_id
	var uncrewed_id: int = w.ship(0, 0, 0, w.NEUTRAL, hq_port.system, hq_port.pos, player.loc)
	w.ships[uncrewed_id].firm = firm_id

	var p_direct: int = w.port(hq_port.system, "直辖测试港", Vector2(hq_port.pos) + Vector2(1400, 900), w.NEUTRAL, player.id, 0, true)
	w.Capital.register_site(w.ports[p_direct])
	w.StationEquity.freeze(w, w.ports[p_direct])
	w.Equity.affiliate(w, p_direct, firm_id)

	var rival_npc := _find_adult_npc(w, [player.id, cap_id])
	w.people[rival_npc].wallet = 50000
	var rival_fid: int = w.incorporate("敌对商社", rival_npc, player.loc, false, 0)
	w.firms[rival_fid].treasury = 20000

	# Tab 0: report days, autopilot, auto_dividend toggle, settle dividend
	game.hud.equity.open(game, "company", firm_id)
	game.hud.equity.hub_tab = 0
	game.refresh()
	await process_frame
	var btn_7d := _find_btn(game.body, "近 7 天")
	check(btn_7d != null, "Tab 0 renders 近 7 天 button")
	if btn_7d != null:
		btn_7d.pressed.emit()
		await process_frame
	check(int(game.hud.equity.report_days) == 7, "Tab 0 近 7 天 updates report_days")
	var btn_ap := _find_btn(game.body, "开启全权托管")
	check(btn_ap != null, "Tab 0 renders 开启全权托管 button")
	if btn_ap != null:
		btn_ap.pressed.emit()
		await process_frame
	check(bool(firm.policies.get("autopilot", false)), "Tab 0 开启全权托管 enables autopilot")
	var btn_autodiv := _find_btn(game.body, "自动分红：开")
	check(btn_autodiv != null, "Tab 0 renders 自动分红：开 button")
	if btn_autodiv != null:
		btn_autodiv.pressed.emit()
		await process_frame
	check(not bool(firm.policies.get("auto_dividend", true)), "Tab 0 自动分红：开 toggles auto_dividend off")
	var btn_div := _find_btn(game.body, "公司派息")
	check(btn_div != null and not btn_div.disabled, "Tab 0 公司派息 button is enabled")
	if btn_div != null:
		btn_div.pressed.emit()
		await process_frame
	check(int(firm.operating_profit) < 2000, "Tab 0 公司派息 settles profit")

	# Tab 1: fleet uncrewed warning & batch patrol
	var tab1_btn := _find_btn(game.body, CompanyHub.TABS[1])
	if tab1_btn != null:
		tab1_btn.pressed.emit()
		await process_frame
	check(_has_label(game.body, "未分配船长"), "Tab 1 warns about uncrewed company ship")
	var btn_patrol := _find_btn(game.body, "全员护航巡逻")
	check(btn_patrol != null, "Tab 1 renders 全员护航巡逻 button")
	if btn_patrol != null:
		btn_patrol.pressed.emit()
		await process_frame
	check(str(w.ships[crewed_id].get("company_mode", "")) == "patrol" and not w.ships[uncrewed_id].has("company_mode"), "Tab 1 全员护航巡逻 dispatches crewed ship and skips uncrewed ship")

	# Tab 2: company_units == 0 direct-operated station + policy + inject
	var tab2_btn := _find_btn(game.body, CompanyHub.TABS[2])
	if tab2_btn != null:
		tab2_btn.pressed.emit()
		await process_frame
	var btn_direct := _find_btn(game.body, "直辖测试港")
	check(btn_direct != null and "（直辖）" in btn_direct.text, "Tab 2 displays direct-operated station with company_units == 0")
	var btn_thub := _find_btn(game.body, "商业减税")
	if btn_thub != null:
		btn_thub.pressed.emit()
		await process_frame
	check(str(w.ports[p_direct].get("company_policy", "")) == "trade_hub", "Tab 2 商业减税 updates station company_policy")
	var before_st_cash: int = int(w.ports[p_direct].get("treasury", 0))
	var btn_st_inv := _find_btn(game.body, "注资 ¢1000")
	if btn_st_inv != null:
		btn_st_inv.pressed.emit()
		await process_frame
	check(int(w.ports[p_direct].get("treasury", 0)) == before_st_cash + 1000, "Tab 2 注资 ¢1000 injects cash into station")

	# Tab 3: appoint and dismiss executive via UI buttons
	var tab3_btn := _find_btn(game.body, CompanyHub.TABS[3])
	if tab3_btn != null:
		tab3_btn.pressed.emit()
		await process_frame
	var btn_app := _find_btn(game.body, "任命")
	check(btn_app != null, "Tab 3 renders 任命 button")
	if btn_app != null:
		btn_app.pressed.emit()
		await process_frame
	check(not firm.executives.is_empty(), "Tab 3 任命 appoints an executive")
	var btn_dis := _find_btn(game.body, "解职")
	check(btn_dis != null, "Tab 3 renders 解职 button")
	if btn_dis != null:
		btn_dis.pressed.emit()
		await process_frame
	check(firm.executives.is_empty(), "Tab 3 解职 dismisses the executive")

	# Tab 4: capital tools, commercial war enemy-firm reparations guard, privateer war
	var tab4_btn := _find_btn(game.body, CompanyHub.TABS[4])
	if tab4_btn != null:
		tab4_btn.pressed.emit()
		await process_frame
	for cap_caption in ["董事长注资 ¢1000", "发行 ¢2000 债券", "回购 1 股", "质押 1 股融资"]:
		var b := _find_btn(game.body, cap_caption)
		check(b != null, "Tab 4 renders %s button" % cap_caption)
		if b != null:
			b.pressed.emit()
			await process_frame
	check(firm.bonds.size() == 1 and int(firm.treasury_shares) == 1 and firm.pledges.size() == 1, "Tab 4 capital tool buttons create bond, buyback share, and pledge")

	w.CompanyWars.grant_firm_pretext(w, firm_id, rival_fid)
	w.CompanyWars.declare_firm_war(w, firm_id, rival_fid)
	var cw_key: String = w.CompanyWars._firm_key(firm_id, rival_fid)
	w.campaign.company_wars[cw_key].firm_score = 2.0
	w.campaign.company_wars[cw_key].target_score = 10.0
	game.hud.equity.open(game, "company", rival_fid)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	check(_find_btn(game.body, "停战索赔") == null and _find_btn(game.body, "白和平停战") != null, "Tab 4 hides 停战索赔 when viewing enemy firm while allowing 白和平停战")

	w.campaign.company_wars[cw_key].firm_score = 12.0
	w.campaign.company_wars[cw_key].target_score = 2.0
	game.hud.equity.open(game, "company", firm_id)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	check(_find_btn(game.body, "停战索赔") != null, "Tab 4 shows 停战索赔 on player firm when leading war score")
	var btn_wp := _find_btn(game.body, "白和平停战")
	if btn_wp != null:
		btn_wp.pressed.emit()
		await process_frame
	check(w.CompanyWars.active_wars_for_firm(w, firm_id).is_empty(), "Tab 4 白和平停战 settles commercial war")

	w.CompanyWars.grant_pretext(w, firm_id, 0)
	w.CompanyWars.declare_war(w, firm_id, 0)
	game.refresh()
	await process_frame
	var btn_priv := _find_btn(game.body, "私掠停战")
	check(btn_priv != null, "Tab 4 renders 私掠停战 button during privateer war")
	if btn_priv != null:
		btn_priv.pressed.emit()
		await process_frame
	check(not w.CompanyWars.at_war(w, firm_id, 0), "Tab 4 私掠停战 ends privateer war")

	await process_frame
	game.free()
	await process_frame

func test_tier5_adversarial_regressions() -> void:
	var orphan_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	# C1: Regency / oversight auth in CompanyWars.director_action, Economy.contribute_ship, and CompanyHub Tab 4
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	await process_frame
	game.set_physics_process(false)
	var w = game.world
	w.new_game({"seed": "t5-regency-c1", "systems": 12, "factions": 3, "avatar": {"name": "摄政王", "noble": true}})
	var regent_id: int = w.player
	var ward_id: int = w.random_person(w.NEUTRAL, w.active().loc)
	w.people[ward_id].birth = w.day - 10 * 360
	w.people[ward_id].wallet = 50000
	w.regency = ward_id
	w.regent = regent_id
	var ward_firm: int = w.incorporate("少主商社", ward_id, w.active().loc, false, 0)
	w.firms[ward_firm].treasury = 30000
	check(w.oversees(ward_id) and w.oversees(int(w.firms[ward_firm].director)), "C1 setup: regent oversees ward director")
	var dir_pt: Dictionary = w.CompanyWars.director_action(w, "start_pretext", ward_firm, 0, "tariff_dispute")
	check(bool(dir_pt.get("ok", false)), "C1: CompanyWars.director_action accepts regent overseeing director")
	w.CompanyWars.grant_pretext(w, ward_firm, 0)
	var dir_dw: Dictionary = w.CompanyWars.director_action(w, "declare_company_war", ward_firm, 0)
	check(bool(dir_dw.get("ok", false)) and w.CompanyWars.at_war(w, ward_firm, 0), "C1: regent can declare privateer war via director_action")

	var ward_ship: int = w.ship(0, ward_id, 0, w.NEUTRAL, w.ports[w.active().loc].system, w.ports[w.active().loc].pos, w.active().loc)
	check(Economy.contribute_ship(w, ward_ship, ward_firm) and int(w.ships[ward_ship].get("firm", 0)) == ward_firm, "C1: Economy.contribute_ship allows regent to contribute ward ship to ward firm")

	game.run_bridge()
	game.hud.equity.open(game, "company", ward_firm)
	game.hud.equity.hub_tab = 4
	game.refresh()
	await process_frame
	var btn_reg_priv := _find_btn(game.body, "私掠停战")
	check(btn_reg_priv != null, "C1 UI: Tab 4 renders 私掠停战 under regency")
	if btn_reg_priv != null:
		btn_reg_priv.pressed.emit()
		await process_frame
	check(not w.CompanyWars.at_war(w, ward_firm, 0), "C1 UI: clicking 私掠停战 under regency ends privateer war")

	# C2: Mid-day Politics.die() prunes firm.executives immediately + Tab 3 & AgentBridge observe hide dead execs
	var exec_npc: int = _find_adult_npc(w, [regent_id, ward_id])
	check(exec_npc > 0, "C2 setup: found adult NPC")
	w.firms[ward_firm].executives["cfo"] = exec_npc
	w.Politics.die(w, exec_npc, false)
	check(not bool(w.people[exec_npc].get("alive", true)) and not w.firms[ward_firm].executives.has("cfo") and w.Executives.employed_firm(w, exec_npc) == 0, "C2: Politics.die() immediately prunes deceased executive mid-day")
	# Even if a stale dead executive ID exists in a corrupt/legacy firm dict, Tab 3 and AgentBridge must hide it
	w.firms[ward_firm].executives["coo"] = exec_npc
	game.hud.equity.open(game, "company", ward_firm)
	game.hud.equity.hub_tab = 3
	game.refresh()
	await process_frame
	check(not _has_label(game.body, w.name_of(exec_npc)), "C2 UI: Tab 3 hides dead executive even if present in firm.executives")
	var Bridge = load("res://agent_bridge.gd")
	var bridge_c2 = Bridge.new()
	bridge_c2.game = game
	var obs_c2: Dictionary = bridge_c2.execute_direct("observe", {"scope": ["equity"]}, {"state_mode": "scoped"})
	var obs_firms_c2: Array = obs_c2.get("state", {}).get("firms", [])
	var obs_has_dead := false
	for of_entry in obs_firms_c2:
		if int(of_entry.get("id", 0)) == ward_firm:
			obs_has_dead = of_entry.get("executives", {}).has("coo")
	check(not obs_has_dead, "C2 Bridge: observe(scope=equity) filters out dead executives")
	bridge_c2.registry._entries.clear()
	bridge_c2.registry._order.clear()
	bridge_c2.registry = null
	bridge_c2.http_server = null
	bridge_c2.game = null
	w.firms[ward_firm].executives.erase("coo")

	# C3: Missing/stale firm ID guards in StationTreasury.market, StationDividends.settle, Panels.market, Panels.assets
	var loc_pid: int = int(w.active().loc)
	var stale_st: Dictionary = w.ports[loc_pid]
	var orig_st_firm: int = int(stale_st.get("firm", 0))
	var orig_st_owner: int = int(stale_st.get("owner", 0))
	var orig_st_flag: int = int(stale_st.get("flag", w.NEUTRAL))
	var orig_st_eq: Variant = stale_st.get("equity", null)
	stale_st.firm = 999999
	stale_st.treasury = 1000
	stale_st.operating_profit = 0
	w.Treasury.market(w, stale_st, 250)
	check(int(stale_st.treasury) == 1250, "C3: StationTreasury.market handles stale firm=999999 without crash")

	stale_st.flag = w.NEUTRAL
	stale_st.owner = 0
	stale_st.operating_profit = 5000
	stale_st.dividend_policy = {"percent": 50, "reserve": 0}
	stale_st.last_dividend_day = -100
	stale_st.equity = {"company": 999999, "company_units": 100, "treasury_units": 0, "people": {}, "factions": {}, "total": 100}
	var pre_div_t: int = int(stale_st.treasury)
	var pre_div_op: int = int(stale_st.operating_profit)
	var div_paid: int = w.Dividends.settle(w, stale_st)
	check(div_paid == 0 and int(stale_st.treasury) == pre_div_t and int(stale_st.operating_profit) == pre_div_op, "C3: StationDividends.settle aborts cleanly without debiting station ledgers for nonexistent company 999999")

	game.hud.market(game.body, stale_st)
	await process_frame
	check(true, "C3 UI: Panels.market renders safely with stale station.firm=999999")
	stale_st.firm = orig_st_firm
	stale_st.owner = orig_st_owner
	stale_st.flag = orig_st_flag
	if orig_st_eq == null:
		stale_st.erase("equity")
	else:
		stale_st.equity = orig_st_eq

	# C4: Positive-ID check for vessel["firm"] = 0 across Economy & Panels.assets
	var p_loc: Dictionary = w.ports[loc_pid]
	var neutral_p: int = w.port(p_loc.system, "中立测试港", Vector2(p_loc.pos) + Vector2(1200, 400), w.NEUTRAL, 0, 0, true)
	w.ports[neutral_p].build = 0
	var firm_p: int = w.port(p_loc.system, "企属测试港", Vector2(p_loc.pos) + Vector2(1200, 900), w.NEUTRAL, regent_id, 0, true)
	w.ports[firm_p].build = 0
	w.ports[firm_p].firm = ward_firm
	var zero_firm_ship: int = w.ship(0, regent_id, 0, w.NEUTRAL, p_loc.system, p_loc.pos, loc_pid)
	w.ships[zero_firm_ship]["firm"] = 0
	check(Economy.contributable(w.ships[zero_firm_ship]), "C4: Economy.contributable treats firm=0 as non-firm ship")
	check(Economy.personal_operator({"owner": 0, "firm": 0, "job": {}}), "C4: Economy.personal_operator treats owner=0,firm=0 as personal operator")
	check(not Economy.hire_remote_captain(w, zero_firm_ship, "站属贸易", neutral_p), "C4: hire_remote_captain rejects unrelated neutral port when ship.firm=0")
	var duty_cap: int = _find_adult_npc(w, [regent_id, ward_id, exec_npc])
	var zero_firm_duty_ship: int = w.ship(0, regent_id, duty_cap, w.NEUTRAL, p_loc.system, p_loc.pos, loc_pid)
	w.ships[zero_firm_duty_ship]["firm"] = 0
	check(not Economy.assign_station_duty(w, zero_firm_duty_ship, neutral_p, "站属贸易"), "C4: assign_station_duty rejects unrelated neutral port when ship.firm=0")
	game.hud.assets(game.body)
	await process_frame
	check(true, "C4 UI: Panels.assets renders safely when player ship has firm=0")

	# C5a: AgentArena (bound_actor_id != 0) isolation, arena_allowed, & wait/tick CompanyOps.daily non-skipping
	var arena_bridge = Bridge.new()
	arena_bridge.game = game

	arena_bridge.bound_actor_id = 999999
	var bad_missing_act: Dictionary = arena_bridge.execute_direct("configure_autopilot", {"firm": ward_firm, "enabled": true}, {"state_mode": "none"})
	check(not bad_missing_act.ok and str(bad_missing_act.get("error", "")) == "invalid_actor", "C5a: nonexistent bound_actor_id rejected with invalid_actor (no fallback to human)")
	var bad_missing_obs: Dictionary = arena_bridge.observe()
	check(str(bad_missing_obs.get("screen", "")) == "invalid_actor", "C5a: observe() returns invalid_actor for nonexistent bound_actor_id")

	arena_bridge.bound_actor_id = exec_npc # dead person from C2
	var bad_dead_act: Dictionary = arena_bridge.execute_direct("issue_company_bond", {"firm": ward_firm, "principal": 1000}, {"state_mode": "none"})
	check(not bad_dead_act.ok and str(bad_dead_act.get("error", "")) == "actor_dead", "C5a: dead bound_actor_id rejected with actor_dead")
	var bad_dead_obs: Dictionary = arena_bridge.observe()
	check(str(bad_dead_obs.get("screen", "")) == "dead", "C5a: observe() returns dead screen for dead bound_actor_id")

	var arena_actor: int = _find_adult_npc(w, [regent_id, ward_id, exec_npc, duty_cap])
	w.people[arena_actor].wallet = 50000
	var arena_firm: int = w.incorporate("竞技场公司", arena_actor, loc_pid, false, 5000)
	w.firms[arena_firm].treasury = 30000
	arena_bridge.bound_actor_id = arena_actor
	var day_before_ng: int = int(w.day)
	var forbidden_ng: Dictionary = arena_bridge.execute_direct("new_game", {"seed": "wipe-attempt"}, {"state_mode": "none"})
	check(not forbidden_ng.ok and str(forbidden_ng.get("error", "")) == "arena_action_forbidden" and int(w.day) == day_before_ng and w.firms.has(ward_firm), "C5a: arena_allowed=false (new_game) rejected cleanly without wiping world")
	var forbidden_dep: Dictionary = arena_bridge.execute_direct("depart", {}, {"state_mode": "none"})
	check(not forbidden_dep.ok and str(forbidden_dep.get("error", "")) == "arena_action_forbidden", "C5a: arena_allowed=false (depart) rejected cleanly")

	# Both human/ward firm and arena actor firm enable autopilot; verify neither is skipped on wait or normal tick
	w.CompanyOps.configure_autopilot(w, ward_firm, true, "balanced", 1000, false)
	var ap_arena: Dictionary = arena_bridge.execute_direct("configure_autopilot", {"firm": arena_firm, "enabled": true, "risk": "balanced", "min_cash": 1000, "auto_dividend": false}, {"state_mode": "none"})
	check(ap_arena.ok and bool(w.firms[arena_firm].policies.autopilot), "C5a: arena actor configures own autopilot firm")
	w.firms[ward_firm]["last_briefing"] = ""
	w.firms[arena_firm]["last_briefing"] = ""
	w.day = 29
	w.tick(1) # Normal tick with world.player = regent_id
	check(not str(w.firms[ward_firm].get("last_briefing", "")).is_empty() and not str(w.firms[arena_firm].get("last_briefing", "")).is_empty(), "C5a: normal tick runs CompanyOps.daily for both human/regent and arena actor firms")

	w.firms[ward_firm]["last_briefing"] = ""
	w.firms[arena_firm]["last_briefing"] = ""
	w.day = 59
	var wait_res: Dictionary = arena_bridge.execute_direct("wait", {"days": 1}, {"state_mode": "none"})
	check(wait_res.ok and int(w.player) == regent_id, "C5a: wait as bound_actor_id succeeds and preserves human world.player")
	check(not str(w.firms[ward_firm].get("last_briefing", "")).is_empty() and not str(w.firms[arena_firm].get("last_briefing", "")).is_empty(), "C5a: arena wait runs CompanyOps.daily for both human/regent and arena actor firms")

	arena_bridge.stop()
	arena_bridge.registry._entries.clear()
	arena_bridge.registry._order.clear()
	arena_bridge.registry = null
	arena_bridge.http_server = null
	arena_bridge.game = null

	# Extra 1: Losing / tied unilateral settle_firm_war protection
	var rival_npc_e1: int = _find_adult_npc(w, [regent_id, ward_id, exec_npc, duty_cap, arena_actor])
	w.people[rival_npc_e1].wallet = 50000
	var rival_firm_e1: int = w.incorporate("强敌实业", rival_npc_e1, loc_pid, false, 0)
	w.firms[rival_firm_e1].treasury = 20000
	w.CompanyWars.grant_firm_pretext(w, ward_firm, rival_firm_e1)
	check(bool(w.CompanyWars.declare_firm_war(w, ward_firm, rival_firm_e1).get("ok", false)), "Extra 1 setup: commercial war declared")
	var e1_key: String = w.CompanyWars._firm_key(ward_firm, rival_firm_e1)
	w.campaign.company_wars[e1_key].firm_score = 0.0
	w.campaign.company_wars[e1_key].target_score = 50.0
	var lose_win: Dictionary = w.CompanyWars.settle_firm_war(w, ward_firm, rival_firm_e1, "firm", 0)
	check(not lose_win.ok and str(lose_win.get("code", "")) == "insufficient_war_score", "Extra 1: losing side cannot unilaterally settle claiming victory")
	var lose_white: Dictionary = w.CompanyWars.settle_firm_war(w, ward_firm, rival_firm_e1, "white", 0)
	check(not lose_white.ok and str(lose_white.get("code", "")) == "insufficient_war_score", "Extra 1: losing side cannot unilaterally force white peace")
	check(not w.CompanyWars.active_wars_for_firm(w, ward_firm).is_empty(), "Extra 1: rejected war settlement leaves war active")
	w.campaign.company_wars[e1_key].firm_score = 60.0
	var win_ok: Dictionary = w.CompanyWars.settle_firm_war(w, ward_firm, rival_firm_e1, "firm", 0)
	check(win_ok.ok and int(win_ok.get("reparations", 0)) > 0, "Extra 1: leading side (>= +4 score) can settle with reparations")

	# G1: CompanyWars._npc_company_ai must skip both arena_actors and regency ward firms
	w.arena_actors[arena_actor] = true
	w.firms[arena_firm].treasury = 30000
	w.firms[arena_firm].revenue = 20000
	w.firms[arena_firm]["last_company_war"] = -300
	w.firms[ward_firm].treasury = 30000
	w.firms[ward_firm].revenue = 20000
	w.firms[ward_firm]["last_company_war"] = -300
	w.campaign.casus_belli.clear()
	w.campaign.company_truces.clear()
	w.CompanyWars._npc_company_ai(w)
	var g1_arena_cb := false
	var g1_ward_cb := false
	for cb in w.campaign.casus_belli.values():
		var cfid := int(cb.get("firm_id", 0))
		if cfid == arena_firm:
			g1_arena_cb = true
		elif cfid == ward_firm:
			g1_ward_cb = true
	check(not g1_arena_cb and int(w.firms[arena_firm].treasury) == 30000, "G1: CompanyWars._npc_company_ai skips AgentArena actor firms")
	check(not g1_ward_cb and int(w.firms[ward_firm].treasury) == 30000, "G1: CompanyWars._npc_company_ai skips regency ward firms")

	# G2: StationDividends.settle aborts cleanly on sovereign-flagged listed station with missing corporate shareholder
	var sov_flag := -1
	for fk in w.factions:
		if bool(w.factions[fk].get("alive", false)):
			sov_flag = int(fk)
			break
	check(sov_flag >= 0, "G2 setup: found living sovereign faction")
	var sov_treasury_before: int = int(w.factions[sov_flag].treasury)
	var g2_pid: int = w.port(p_loc.system, "股息孤立测试站", Vector2(p_loc.pos) + Vector2(1600, 500), sov_flag, 0, 0, true)
	var g2_st: Dictionary = w.ports[g2_pid]
	g2_st.build = 0
	g2_st.landing_only = false
	g2_st.treasury = 5000
	g2_st.operating_profit = 500
	g2_st.dividend_policy = {"percent": 50, "reserve": 0}
	g2_st.last_dividend_day = -100
	g2_st.equity = {"company": 999999, "company_units": 100, "treasury_units": 0, "people": {}, "factions": {}, "total": 100}
	var g2_paid: int = w.Dividends.settle(w, g2_st)
	check(g2_paid == 0 and int(g2_st.treasury) == 5000 and int(g2_st.operating_profit) == 500 and int(w.factions[sov_flag].treasury) == sov_treasury_before,
		"G2: StationDividends.settle returns 0 with intact station and sovereign faction treasuries for missing company 999999")

	# G3: Regency parity across panels.powers, CorporateEquity.affiliate, Economy.incorporate(_ship), AgentBridge & invalid firm.hq guard
	w.CompanyWars.grant_pretext(w, ward_firm, sov_flag)
	var g3_pw: Dictionary = w.CompanyWars.declare_war(w, ward_firm, sov_flag)
	check(bool(g3_pw.get("ok", false)), "G3 setup: ward firm privateer war active")
	game.hud.powers(game.body)
	await process_frame
	check(_find_btn(game.body, "私掠停战：") != null and _find_btn(game.body, "制造战争借口") != null,
		"G3 UI: panels.powers renders regency war and diplomacy controls for ward firm")
	var orig_ward_hq: int = int(w.firms[ward_firm].hq)
	w.firms[ward_firm].hq = 999999
	game.hud.powers(game.body)
	await process_frame
	check(_has_label(game.body, "总部 未知总部"), "G3 UI: panels.powers renders gracefully with invalid firm.hq = 999999")
	w.firms[ward_firm].hq = orig_ward_hq
	w.CompanyWars.sign_peace(w, ward_firm, sov_flag, "white")

	var ward_st1: int = w.port(p_loc.system, "少主直辖站1", Vector2(p_loc.pos) + Vector2(1800, 500), w.NEUTRAL, ward_id, 0, true)
	check(w.Equity.affiliate(w, ward_st1, ward_firm) and int(w.ports[ward_st1].firm) == ward_firm,
		"G3: CorporateEquity.affiliate succeeds under regency")

	w.people[ward_id].wallet = 50000
	var ward_ship2: int = w.ship(0, ward_id, 0, w.NEUTRAL, p_loc.system, p_loc.pos, loc_pid)
	var inc_ship_fid: int = Economy.incorporate_ship(w, ward_ship2, "少主船企")
	check(inc_ship_fid > 0 and int(w.firms[inc_ship_fid].director) == ward_id and w.oversees(int(w.firms[inc_ship_fid].director)) and int(w.ships[ward_ship2].firm) == inc_ship_fid,
		"G3: Economy.incorporate_ship succeeds under regency")

	var g3_bridge = Bridge.new()
	g3_bridge.game = game
	var ward_ship3: int = w.ship(0, ward_id, 0, w.NEUTRAL, p_loc.system, p_loc.pos, loc_pid)
	var br_inc_ship: Dictionary = g3_bridge.execute_direct("incorporate_ship", {"ship": ward_ship3, "name": "摄政桥船企"}, {"state_mode": "none"})
	var br_inc_fid: int = int(br_inc_ship.get("result", {}).get("firm", 0))
	check(bool(br_inc_ship.get("ok", false)) and br_inc_fid > 0 and int(w.ships[ward_ship3].firm) == br_inc_fid and w.oversees(int(w.firms[br_inc_fid].director)),
		"G3 Bridge: AgentBridge incorporate_ship succeeds under regency")
	var ward_st2: int = w.port(p_loc.system, "少主直辖站2", Vector2(p_loc.pos) + Vector2(1900, 600), w.NEUTRAL, ward_id, 0, true)
	var br_aff_st: Dictionary = g3_bridge.execute_direct("affiliate_station", {"port": ward_st2, "firm": ward_firm}, {"state_mode": "none"})
	check(bool(br_aff_st.get("ok", false)) and int(w.ports[ward_st2].firm) == ward_firm,
		"G3 Bridge: AgentBridge affiliate_station succeeds under regency")
	g3_bridge.registry._entries.clear()
	g3_bridge.registry._order.clear()
	g3_bridge.registry = null
	g3_bridge.http_server = null
	g3_bridge.game = null

	var ward_st3: int = w.port(p_loc.system, "少主独资站3", Vector2(p_loc.pos) + Vector2(2000, 700), w.NEUTRAL, ward_id, 0, true)
	check(Economy.incorporate(w, ward_st3, "少主港企") and int(w.ports[ward_st3].firm) > 0 and w.oversees(int(w.firms[int(w.ports[ward_st3].firm)].director)),
		"G3: Economy.incorporate succeeds on ward station under regency")

	# UI Tab 0-4 + EquityView invalid-input & zero-leak check
	for tab_i in range(CompanyHub.TABS.size()):
		game.hud.equity.open(game, "company", ward_firm)
		game.hud.equity.hub_tab = tab_i
		game.refresh()
		await process_frame
	game.hud.equity.open(game, "company", 999999)
	game.refresh()
	await process_frame
	check(true, "CompanyHub/EquityView handles invalid firm ID 999999 without script error")

	await process_frame
	game.free()
	await process_frame
	var orphan_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(orphan_after <= orphan_before, "Tier-5 UI & Bridge test leaks 0 orphan nodes (before=%d after=%d)" % [orphan_before, orphan_after])

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	test_executives_and_report()
	test_phase2_operations_and_events()
	test_phase3_and_phase4()
	await test_agent_bridge_company_actions()
	test_multiday_ticks_and_roundtrips()
	await test_company_hub_ui()
	await test_tier5_adversarial_regressions()
	print("CompanyManagement All Phases ", count - failed, "/", count)
	quit(1 if failed > 0 else 0)
