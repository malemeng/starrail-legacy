extends RefCounted

const OperatingArea = preload("res://scripts/economy/operating_area.gd")
const Hulls = preload("res://hull_catalog.gd")

const FLEET_MODES := {
	"auto_trade": "自动跑商",
	"auto_mine": "自动采矿",
	"patrol": "护航巡逻",
	"manual": "停泊待命",
}

const RISK_LEVELS := {
	"conservative": "保守稳健",
	"balanced": "平衡经营",
	"aggressive": "激进扩张",
}

const STATION_POLICIES := {
	"balanced": "平衡发展",
	"trade_hub": "商业减税",
	"fortress": "军事要塞",
}

static func configure_autopilot(world, firm_id: int, enabled: bool, risk: String = "balanced", min_cash: int = 1000, auto_dividend: bool = true) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty():
		return {"ok": false, "reason": "未找到目标公司。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可设置公司托管授权。"}
	if not RISK_LEVELS.has(risk):
		return {"ok": false, "reason": "无效的风险偏好设置。"}
	world.Executives.ensure_firm(firm)
	firm.policies["autopilot"] = enabled
	firm.policies["risk"] = risk
	firm.policies["min_cash"] = maxi(0, min_cash)
	firm.policies["auto_dividend"] = auto_dividend
	var state_text := "已开启“甩手掌柜”全权托管（%s）" % RISK_LEVELS[risk] if enabled else "已切换为董事长手动管理"
	return {"ok": true, "reason": state_text}

static func _is_protected_fleet_ship(world, firm_id: int, vessel: Dictionary) -> bool:
	if int(vessel.get("firm", 0)) != firm_id:
		return true
	var cap_id: int = int(vessel.get("captain", 0))
	if cap_id == 0 or world.controls_person(cap_id) or not bool(world.people.get(cap_id, {}).get("alive", false)):
		return true
	if int(vessel.get("privateer_firm", 0)) != 0 or vessel.has("construction_contract"):
		return true
	if str(vessel.get("job", {}).get("kind", "")) in ["私掠", "客运", "工程承包", "施工配送"]:
		return true
	return false

static func _apply_ship_mode(world, firm: Dictionary, vessel: Dictionary, ship_id: int, mode: String) -> Dictionary:
	if not FLEET_MODES.has(mode):
		return {"ok": false, "reason": "未知的舰队指令模式。"}
	var cap_id: int = int(vessel.get("captain", 0))
	if world.controls_person(cap_id):
		return {"ok": false, "reason": "玩家亲自驾驶的旗舰不受托管模式覆盖。"}
	if cap_id == 0 or not bool(world.people.get(cap_id, {}).get("alive", false)):
		return {"ok": false, "reason": "该舰船未配备有效船长，无法执行托管调度。"}
	world.Economy.release_reservation(world, vessel)
	vessel.travel = {}
	vessel.order_queue = []
	for transient_key in ["commander_id", "fleet_role", "mimic_template", "resume_job", "last_order", "route_hold"]:
		vessel.erase(transient_key)
	var hq: int = int(firm.get("hq", 0))
	if not world.ports.has(hq):
		var dock_id: int = int(vessel.get("dock", 0))
		if world.ports.has(dock_id):
			hq = dock_id
		else:
			var sys_idx: int = int(vessel.get("system", 0))
			var sys_ports: Array = world.systems[sys_idx].ports if sys_idx in range(world.systems.size()) else []
			hq = int(sys_ports[0]) if not sys_ports.is_empty() else (int(world.ports.keys()[0]) if not world.ports.is_empty() else 0)
	var hq_sys: int = int(world.ports[hq].system) if world.ports.has(hq) else int(vessel.get("system", 0))
	match mode:
		"auto_trade":
			vessel.job = {"kind": "贸易", "automatic": true, "label": "自动贸易", "phase": 0}
		"auto_mine":
			vessel.job = {"kind": "采矿", "automatic": true, "label": "自动采矿", "phase": 0}
		"patrol":
			vessel.job = {"kind": "巡逻", "source": hq, "system": hq_sys, "label": "巡逻"}
		"manual":
			vessel.job = {"kind": "停泊待命", "source": hq, "system": hq_sys, "label": "停泊待命"}
	if world.ports.has(hq):
		var prev_area: Dictionary = vessel.get("operating_area", {})
		var anchored := {"port": hq, "system": hq_sys}
		if prev_area.has("jumps"):
			anchored["jumps"] = clampi(int(prev_area.jumps), 0, int(world.Industry.RULES.operating_area.maximum_jumps))
		vessel["operating_area"] = anchored
		vessel.erase("next_operating_area")
	else:
		OperatingArea.apply_next(vessel)
		OperatingArea.anchor(world, vessel)
	vessel["company_mode"] = mode
	vessel.default_behavior = vessel.job.duplicate(true)
	return {"ok": true, "reason": "舰船 #%d 已切换为「%s」。" % [ship_id, FLEET_MODES[mode]]}

static func set_ship_mode(world, firm_id: int, ship_id: int, mode: String) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	var vessel: Dictionary = world.ships.get(ship_id, {})
	if firm.is_empty() or vessel.is_empty() or int(vessel.get("firm", 0)) != firm_id:
		return {"ok": false, "reason": "该舰船不属于本公司。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可调度公司舰队。"}
	return _apply_ship_mode(world, firm, vessel, ship_id, mode)

static func batch_fleet_mode(world, firm_id: int, mode: String) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not world.oversees(firm.director):
		return {"ok": false, "reason": "无权批量调度该公司舰队。"}
	if not FLEET_MODES.has(mode):
		return {"ok": false, "reason": "未知的舰队指令模式。"}
	var updated := 0
	for ship_id: int in world.ships:
		var vessel: Dictionary = world.ships[ship_id]
		if _is_protected_fleet_ship(world, firm_id, vessel):
			continue
		if set_ship_mode(world, firm_id, ship_id, mode).ok:
			updated += 1
	return {"ok": true, "count": updated, "reason": "已将 %d 艘公司舰船批量指派为「%s」。" % [updated, FLEET_MODES[mode]]}

static func set_station_policy(world, firm_id: int, port_id: int, policy: String) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	var site: Dictionary = world.ports.get(port_id, {})
	if firm.is_empty() or site.is_empty() or int(site.get("firm", 0)) != firm_id:
		return {"ok": false, "reason": "本公司未直辖该空间站。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可调整空间站运营策略。"}
	if not STATION_POLICIES.has(policy):
		return {"ok": false, "reason": "无效的空间站策略。"}
	site["company_policy"] = policy
	return {"ok": true, "reason": "%s 运营策略已设为「%s」。" % [site.name, STATION_POLICIES[policy]]}

static func invest_station(world, firm_id: int, port_id: int, amount: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	var site: Dictionary = world.ports.get(port_id, {})
	if firm.is_empty() or site.is_empty() or int(site.get("firm", 0)) != firm_id:
		return {"ok": false, "reason": "本公司未直辖该空间站。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可审批站点注资。"}
	if int(site.get("build", 0)) != 0 or bool(site.get("landing_only", false)):
		return {"ok": false, "reason": "仅已完工的正式空间站可接收注资。"}
	if amount <= 0 or int(firm.get("treasury", 0)) < amount:
		return {"ok": false, "reason": "公司流动资金不足。"}
	if not world.Treasury.post(world, site, amount, "企业注资", false):
		return {"ok": false, "reason": "站点金库入账失败。"}
	firm.treasury = int(firm.treasury) - amount
	world.Finances.record(world, firm.director, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "站点注资", -amount, false, true)
	return {"ok": true, "reason": "已向 %s 注资 ¢%d。" % [site.name, amount]}

static func daily(world) -> void:
	for fid: int in world.firms:
		var firm: Dictionary = world.firms[fid]
		world.Executives.ensure_firm(firm)
		var policies: Dictionary = firm.policies
		if not bool(policies.get("autopilot", false)):
			continue
		if not world.controls_person(int(firm.get("director", 0))):
			continue
		var at_war: bool = not world.CompanyWars.active_wars_for_firm(world, fid).is_empty()
		var risk: String = str(policies.get("risk", "balanced"))
		var max_jumps: int = int(world.Industry.RULES.operating_area.maximum_jumps)
		for ship_id: int in world.ships:
			var vessel: Dictionary = world.ships[ship_id]
			if _is_protected_fleet_ship(world, fid, vessel):
				continue
			if not vessel.get("order_queue", []).is_empty() or vessel.has("commander_id"):
				continue
			var cur_kind: String = str(vessel.get("job", {}).get("kind", ""))
			if cur_kind.is_empty() or cur_kind == "停泊待命":
				var hp_ratio: float = float(vessel.get("hp", 1.0)) / maxf(1.0, float(Hulls.MODELS[vessel.kind].hp))
				var cargo_cap: int = int(Hulls.MODELS[vessel.kind].cargo)
				if risk == "conservative":
					if hp_ratio < 0.70:
						continue
					if at_war or int(firm.get("treasury", 0)) < int(policies.get("min_cash", 1000)):
						_apply_ship_mode(world, firm, vessel, ship_id, "patrol")
					else:
						if _apply_ship_mode(world, firm, vessel, ship_id, "auto_trade").ok and vessel.get("operating_area") is Dictionary:
							vessel.operating_area["jumps"] = mini(int(vessel.operating_area.get("jumps", 1)), 1)
				elif risk == "aggressive":
					if at_war or cargo_cap < 15:
						_apply_ship_mode(world, firm, vessel, ship_id, "patrol")
					else:
						if _apply_ship_mode(world, firm, vessel, ship_id, "auto_trade").ok and vessel.get("operating_area") is Dictionary:
							vessel.operating_area["jumps"] = max_jumps
				else:
					if at_war and cargo_cap < 20:
						_apply_ship_mode(world, firm, vessel, ship_id, "patrol")
					else:
						_apply_ship_mode(world, firm, vessel, ship_id, "auto_trade")
		if world.day % 30 == 0 and bool(policies.get("auto_dividend", true)):
			var terms: Dictionary = world.Dividends.company_statement(world, fid)
			var min_cash: int = int(policies.get("min_cash", 1000))
			if risk == "conservative":
				min_cash = min_cash * 150 / 100
			if int(terms.get("payable", 0)) > 0 and int(firm.get("treasury", 0)) - int(terms.payable) >= min_cash:
				world.Dividends.settle_company(world, fid)
		if world.day % 30 == 0:
			var rep: Dictionary = world.Finances.company_report(world, fid, 30)
			firm["last_briefing"] = "第 %d 天托管简报：近30天净现金流 %+d ¢，公司金库 ¢%d。" % [world.day, rep.net, int(firm.get("treasury", 0))]
