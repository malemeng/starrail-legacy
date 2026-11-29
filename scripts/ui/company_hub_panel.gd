extends RefCounted

const Relations = preload("res://scripts/campaign/shareholder_relations.gd")
const CapitalView = preload("res://scripts/ui/capital_panel.gd")

const TABS := ["总览与财报", "舰队与航线", "站点与产业", "高管与董事会", "资本与商业战"]

static func _flow(parent: Node) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	parent.add_child(flow)
	return flow

static func _styled_choice(game, parent: Node, items: Array, selected: int = 0) -> OptionButton:
	var opt: OptionButton = game.choice(parent, items, selected)
	opt.clip_text = true
	opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	opt.custom_minimum_size.x = 120
	return opt

static func _effective_ship_mode(ship: Dictionary) -> String:
	var job: Variant = ship.get("job", {})
	if not job is Dictionary:
		return ""
	var kind: String = str(job.get("kind", ""))
	if kind == "贸易" and bool(job.get("automatic", false)):
		return "auto_trade"
	if kind == "采矿" and bool(job.get("automatic", false)):
		return "auto_mine"
	if kind == "巡逻":
		return "patrol"
	if kind == "停泊待命" or kind.is_empty():
		return "manual"
	return ""

static func paint(game, body: Node, page, id: int) -> void:
	var world = game.world
	var info: Dictionary = world.Equity.overview(world, id)
	var firm: Dictionary = world.firms.get(id, {})
	if info.is_empty() or firm.is_empty():
		return
	world.Executives.ensure_firm(firm)
	var group: String = world.flag_name(info.flag) if info.flag >= 0 else "独立公司"
	var hq_name: String = str(world.ports.get(info.hq, {}).get("name", "未知总部"))
	game.hud.hint(body, "%s　董事长 %s　总部 %s" % [group, world.name_of(info.director), hq_name])
	game.title(body, "你的公司股　%d 股 · 占表决权 %.2f%%" % [info.owned, 100.0 * info.owned / maxi(1, info.issued - info.treasury_shares)], 17, game.GOLD)
	game.hud.hint(body, "参考估值 ¢%d/股　公司资金 ¢%d　未分配收益 ¢%d" % [info.unit_price, firm.treasury, firm.operating_profit])

	var at_market: bool = world.Equity.at_market(world)
	var market_bar = _flow(body)
	game.button(market_bar, "进入股票市场", func(): game.open_share_market("company", id), at_market)
	game.button(market_bar, "联系股东洽谈", func(): game.open_equity_trade("company", id), at_market)
	if not at_market:
		game.hud.hint(body, "停靠营业港后可进入股票市场、联络股东。")

	var sub_nav = _flow(body)
	var active_tab: int = clampi(int(page.hub_tab), 0, TABS.size() - 1)
	for i in range(TABS.size()):
		game.button(sub_nav, TABS[i], func(): page.hub_tab = i; page.board_message = ""; page.capital_message = ""; game.refresh(), active_tab != i)

	match active_tab:
		0:
			_paint_overview(game, body, page, id, info, firm)
		1:
			_paint_fleet(game, body, page, id, info, firm)
		2:
			_paint_stations(game, body, page, id, info, firm)
		3:
			_paint_board_and_execs(game, body, page, id, info, firm, at_market)
		4:
			_paint_capital_and_wars(game, body, page, id, firm)

static func _paint_overview(game, body: Node, page, id: int, info: Dictionary, firm: Dictionary) -> void:
	var world = game.world
	game.hud.heading(body, "公司财务简报")
	var days_bar = _flow(body)
	for period: int in world.Finances.PERIODS:
		game.button(days_bar, "近 %d 天" % period, func(): page.report_days = period; game.refresh(), int(page.report_days) != period)
	var rep: Dictionary = world.Finances.company_report(world, id, int(page.report_days))
	game.title(body, "净现金流 %+d ¢　（收入 ¢%d · 支出 ¢%d）" % [rep.net, rep.income, rep.expense], 15, game.GOLD if rep.net >= 0 else game.INK, true)
	game.hud.hint(body, "舰队净额 %+d ¢ · 站点净额 %+d ¢ · 公司管理 %+d ¢" % [rep.ship.net, rep.station.net, rep.company.net])
	for cat: String in rep.categories:
		var line: Dictionary = rep.categories[cat]
		game.hud.hint(body, "· %s：收入 ¢%d / 支出 ¢%d" % [cat, line.income, line.expense])
	if rep.categories.is_empty():
		game.hud.hint(body, "统计周期内暂无本公司托管/直辖收支记录。")

	var exec_bonuses: Dictionary = world.Executives.bonuses(world, id)
	game.hud.heading(body, "高管加成与月度薪资")
	game.hud.hint(body, "月度高管薪资 ¢%d · 成本减免 %d%% · 运营增益 +%d%% · 舰队战力 +%d%% · 外交/风控 +%d%%" % [
		exec_bonuses.monthly_salary, exec_bonuses.cost_reduction_pct, exec_bonuses.ops_bonus_pct, exec_bonuses.fleet_power_pct, exec_bonuses.diplomacy_bonus_pct])

	if world.oversees(firm.director):
		game.hud.heading(body, "“甩手掌柜”全权托管")
		var policies: Dictionary = firm.policies
		var autopilot_on: bool = bool(policies.get("autopilot", false))
		var auto_div: bool = bool(policies.get("auto_dividend", true))
		var cur_risk: String = str(policies.get("risk", "balanced"))
		var risk_keys: Array = world.CompanyOps.RISK_LEVELS.keys()
		var risk_row = _flow(body)
		game.title(risk_row, "偏好", 13, game.DIM)
		var risk_sel = _styled_choice(game, risk_row, risk_keys.map(func(k): return world.CompanyOps.RISK_LEVELS[k]), maxi(0, risk_keys.find(cur_risk)))
		game.title(risk_row, "留存底线 ¢", 13, game.DIM)
		var min_cash_field = game.field(risk_row, str(int(policies.get("min_cash", 1000))), 8)
		min_cash_field.custom_minimum_size.x = 72
		game.button(risk_row, "关闭全权托管" if autopilot_on else "开启全权托管", func():
			if not min_cash_field.text.is_valid_int() or min_cash_field.text.to_int() < 0:
				game.hud.result(false, "", "留存底线须为非负整数。")
				return
			var cash_val: int = min_cash_field.text.to_int()
			var res: Dictionary = world.CompanyOps.configure_autopilot(world, id, not autopilot_on, risk_keys[risk_sel.selected], cash_val, auto_div)
			game.hud.result(res.ok, res.reason, res.reason))
		var ap_actions = _flow(body)
		game.button(ap_actions, "应用托管参数", func():
			if not min_cash_field.text.is_valid_int() or min_cash_field.text.to_int() < 0:
				game.hud.result(false, "", "留存底线须为非负整数。")
				return
			var cash_val: int = min_cash_field.text.to_int()
			var res: Dictionary = world.CompanyOps.configure_autopilot(world, id, autopilot_on, risk_keys[risk_sel.selected], cash_val, auto_div)
			game.hud.result(res.ok, res.reason, res.reason))
		game.button(ap_actions, "自动分红：开" if auto_div else "自动分红：关", func():
			if not min_cash_field.text.is_valid_int() or min_cash_field.text.to_int() < 0:
				game.hud.result(false, "", "留存底线须为非负整数。")
				return
			var cash_val: int = min_cash_field.text.to_int()
			var res: Dictionary = world.CompanyOps.configure_autopilot(world, id, autopilot_on, risk_keys[risk_sel.selected], cash_val, not auto_div)
			game.hud.result(res.ok, res.reason, res.reason))
		if not str(firm.get("last_briefing", "")).is_empty():
			game.hud.hint(body, str(firm.last_briefing))

		game.hud.heading(body, "分红与留存政策")
		var terms: Dictionary = world.Dividends.company_statement(world, id)
		var policy = _flow(body)
		game.title(policy, "分红 %", 13, game.DIM)
		var percent = game.field(policy, str(terms.percent), 3)
		percent.custom_minimum_size.x = 48
		game.title(policy, "留存 ¢", 13, game.DIM)
		var reserve = game.field(policy, str(terms.reserve), 10)
		reserve.custom_minimum_size.x = 72
		game.button(policy, "保存", func(): game.hud.result(percent.text.is_valid_int() and reserve.text.is_valid_int() and world.Dividends.configure_company(world, id, percent.text.to_int(), reserve.text.to_int()), "公司分红政策已保存。", "分红比例须在 0% 至 100% 之间，留存须 ≥ 0。"))
		game.button(body, "公司派息　¢%d" % terms.payable, func(): game.hud.result(world.Dividends.settle_company(world, id) > 0, "公司分红已派发。", "当前不满足派息条件。"), terms.payable > 0)
		if terms.payable <= 0 and not str(terms.get("blocked_reason", "")).is_empty():
			game.hud.hint(body, str(terms.blocked_reason))

static func _paint_fleet(game, body: Node, page, id: int, info: Dictionary, firm: Dictionary) -> void:
	var world = game.world
	game.hud.heading(body, "公司舰队（共 %d 艘）" % info.ships.size())
	if world.oversees(firm.director) and not info.ships.is_empty():
		var batch = _flow(body)
		for mode_key: String in world.CompanyOps.FLEET_MODES:
			game.button(batch, "全员" + world.CompanyOps.FLEET_MODES[mode_key], func():
				var res: Dictionary = world.CompanyOps.batch_fleet_mode(world, id, mode_key)
				game.hud.result(res.ok, res.reason, res.reason))
	if info.ships.is_empty():
		game.hud.hint(body, "公司名下暂无舰船。")
		return
	for ship_id: int in info.ships:
		var ship: Dictionary = world.ships.get(ship_id, {})
		if ship.is_empty():
			continue
		var kind_idx: int = int(ship.get("kind", -1))
		var hull_name: String = str(world.HULLS[kind_idx]) if kind_idx in range(world.HULLS.size()) else "未知舰型"
		var job_dict: Dictionary = ship.get("job", {}) if ship.get("job") is Dictionary else {}
		var job_label: String = str(job_dict.get("label", job_dict.get("kind", "待命")))
		var caption := "公司舰船 #%d　%s（%s）" % [ship_id, hull_name, job_label]
		if world.can_operate(ship):
			game.button(body, caption, func(): game.hud.open_diagnostics(ship_id))
		else:
			game.hud.hint(body, caption)
		if world.oversees(firm.director):
			var cap_id: int = int(ship.get("captain", 0))
			var cap_alive: bool = cap_id != 0 and bool(world.people.get(cap_id, {}).get("alive", false))
			if cap_id == world.player:
				game.hud.hint(body, "玩家亲自驾驶旗舰，不受托管模式覆盖。")
			elif not cap_alive:
				game.hud.hint(body, "未分配船长，无法执行托管调度。")
			else:
				var job_kind: String = str(job_dict.get("kind", ""))
				if int(ship.get("privateer_firm", 0)) != 0 or ship.has("construction_contract") or job_kind in ["私掠", "客运", "工程承包", "施工配送"]:
					game.hud.hint(body, "当前执行特殊任务（批量调度将跳过此船）。")
				var cur_mode: String = _effective_ship_mode(ship)
				var s_row = _flow(body)
				for mode_key: String in world.CompanyOps.FLEET_MODES:
					game.button(s_row, world.CompanyOps.FLEET_MODES[mode_key], func():
						var res: Dictionary = world.CompanyOps.set_ship_mode(world, id, ship_id, mode_key)
						game.hud.result(res.ok, res.reason, res.reason), cur_mode != mode_key)

static func _paint_stations(game, body: Node, page, id: int, info: Dictionary, firm: Dictionary) -> void:
	var world = game.world
	var entries: Array[Dictionary] = []
	var seen := {}
	for holding in info.get("holdings", []):
		var pid: int = int(holding.get("port", 0))
		if pid <= 0 or seen.has(pid):
			continue
		seen[pid] = true
		entries.append({"port": pid, "units": int(holding.get("units", 0))})
	for pid_raw in info.get("ports", []):
		var pid: int = int(pid_raw)
		if pid <= 0 or seen.has(pid):
			continue
		seen[pid] = true
		entries.append({"port": pid, "units": 0})
	game.hud.heading(body, "参股与直辖空间站（共 %d 处）" % entries.size())
	if entries.is_empty():
		game.hud.hint(body, "公司暂未持有或直辖任何空间站。")
		return
	for entry in entries:
		var site: Dictionary = world.ports.get(int(entry.port), {})
		if site.is_empty():
			continue
		var units: int = int(entry.units)
		var table: Dictionary = world.StationEquity.cap_table(world, site)
		var caption := "%s　公司 %d 股 · 你直接 %d 股" % [site.name, units, int(table.get("people", {}).get(world.player, 0))]
		if units == 0 and int(site.get("firm", 0)) == id:
			caption += "（直辖）"
		game.button(body, caption, func(): page.open(game, "station", site.id))
		if int(site.get("firm", 0)) == id and world.oversees(firm.director):
			var cur_pol: String = str(site.get("company_policy", "balanced"))
			var p_row = _flow(body)
			for p_key: String in world.CompanyOps.STATION_POLICIES:
				game.button(p_row, world.CompanyOps.STATION_POLICIES[p_key], func():
					var res: Dictionary = world.CompanyOps.set_station_policy(world, id, site.id, p_key)
					game.hud.result(res.ok, res.reason, res.reason), cur_pol != p_key)
			var can_invest: bool = int(firm.get("treasury", 0)) >= 1000 and int(site.get("build", 0)) == 0 and not bool(site.get("landing_only", false))
			game.button(p_row, "注资 ¢1000", func():
				var res: Dictionary = world.CompanyOps.invest_station(world, id, site.id, 1000)
				game.hud.result(res.ok, res.reason, res.reason), can_invest)

static func _paint_board_and_execs(game, body: Node, page, id: int, info: Dictionary, firm: Dictionary, at_market: bool) -> void:
	var world = game.world
	game.hud.heading(body, "高管团队任免")
	if not page.board_message.is_empty():
		game.title(body, page.board_message, 14, game.GOLD, true)
	var can_manage: bool = world.oversees(firm.director)
	for role: String in world.Executives.ROLE_ORDER:
		var spec: Dictionary = world.Executives.ROLES[role]
		var holder_id: int = int(firm.executives.get(role, 0))
		var holder_text := "空缺"
		var holder_alive: bool = holder_id != 0 and world.people.has(holder_id) and bool(world.people[holder_id].get("alive", false))
		if holder_alive:
			var sal: int = world.Executives.salary(world, role, holder_id)
			var sc: int = world.Executives.role_score(world, role, holder_id)
			holder_text = "%s（评分 %d · 月薪 ¢%d）" % [world.name_of(holder_id), sc, sal]
		game.title(body, "%s：%s" % [spec.label, holder_text], 14, game.INK, true)
		game.hud.hint(body, spec.desc)
		if can_manage:
			var cands: Array = world.Executives.candidates(world, id, role)
			var row = _flow(body)
			if not cands.is_empty():
				var labels: Array = cands.map(func(c): return "%s (评%d/¢%d)" % [c.name, c.score, c.salary])
				var sel = _styled_choice(game, row, labels)
				game.button(row, "任命", func():
					if sel.selected < 0 or sel.selected >= cands.size():
						return
					var res: Dictionary = world.Executives.appoint(world, id, role, cands[sel.selected].id)
					page.board_message = res.reason
					game.refresh())
			if holder_alive:
				game.button(row, "解职", func():
					var res: Dictionary = world.Executives.dismiss(world, id, role)
					page.board_message = res.reason
					game.refresh())

	if can_manage:
		var poach_targets: Array[Dictionary] = []
		var cur_exec_dict: Variant = firm.get("executives", {})
		var cur_exec_ids: Array = cur_exec_dict.values() if cur_exec_dict is Dictionary else []
		for src_fid in world.firms:
			if int(src_fid) == id:
				continue
			var src: Dictionary = world.firms[src_fid]
			var src_execs: Variant = src.get("executives", {})
			if not src_execs is Dictionary:
				continue
			var src_dir: int = int(src.get("director", 0))
			for role_key: String in world.Executives.ROLE_ORDER:
				var pid: int = int(src_execs.get(role_key, 0))
				if pid == 0 or pid == src_dir or world.oversees(pid):
					continue
				if not world.people.has(pid) or not world.Equity.adult(world, world.people[pid]):
					continue
				if world.Executives.employed_firm(world, pid) == id or pid in cur_exec_ids:
					continue
				poach_targets.append({
					"from_fid": int(src_fid),
					"firm_name": str(src.get("name", "公司")),
					"role": role_key,
					"role_label": str(world.Executives.ROLES[role_key].label),
					"person_id": pid,
					"person_name": world.name_of(pid),
				})
		if not poach_targets.is_empty():
			game.hud.heading(body, "挖角竞争公司高管")
			var poach_row = _flow(body)
			var poach_labels: Array = poach_targets.map(func(t): return "%s·%s·%s" % [t.firm_name, t.role_label, t.person_name])
			var poach_pick = _styled_choice(game, poach_row, poach_labels)
			var bonus_opts := [500, 1000, 2000, 5000]
			var bonus_pick = _styled_choice(game, poach_row, bonus_opts.map(func(b): return "签字费 ¢%d" % b), 1)
			game.button(poach_row, "挖角高管", func():
				if poach_pick.selected < 0 or poach_pick.selected >= poach_targets.size():
					return
				var tgt: Dictionary = poach_targets[poach_pick.selected]
				var bonus: int = bonus_opts[clampi(bonus_pick.selected, 0, bonus_opts.size() - 1)]
				var res: Dictionary = world.Executives.poach(world, tgt.from_fid, tgt.role, id, bonus)
				page.board_message = str(res.get("reason", ""))
				game.refresh())

	var alerts: Array = firm.get("exec_alerts", [])
	if not alerts.is_empty():
		game.hud.heading(body, "风控与高管事件")
		for idx in range(alerts.size() - 1, maxi(-1, alerts.size() - 4), -1):
			game.hud.hint(body, str(alerts[idx]))

	game.hud.heading(body, "股东名册与董事会表决（满意度 %d/100）" % int(firm.get("satisfaction", 75)))
	var ballot := []
	for holder: Dictionary in info.holders:
		game.hud.hint(body, "%s　%d 股　董事会支持票 %d" % [world.name_of(holder.person), holder.shares, holder.votes])
		var person: int = holder.person
		var actions = game.hbox(body)
		actions.set_meta("shareholder", person)
		game.button(actions, "人物档案", func(): game.hud.dossier.open(game, person))
		if world.people.has(person) and world.Equity.adult(world, world.people[person]):
			ballot.append(person)
			if person != world.player and info.owned > 0 and not world.oversees(person):
				game.button(actions, "争取董事会支持", func():
					page.board_message = Relations.request_support(world, id, person).reason
					game.refresh(), at_market)
				if world.active().get("hooks", {}).has(person):
					game.button(actions, "动用把柄胁迫改票", func():
						page.board_message = Relations.coerce_support(world, id, person).reason
						game.refresh())
	if info.owned > 0 and not ballot.is_empty():
		var vote_row = _flow(body)
		var candidate = _styled_choice(game, vote_row, ballot.map(func(person): return world.name_of(person)))
		game.button(vote_row, "投董事长票", func():
			if candidate.selected < 0 or candidate.selected >= ballot.size():
				return
			game.hud.result(world.Equity.vote(world, id, ballot[candidate.selected]), "表决已登记。", "表决失败。"))

static func _paint_capital_and_wars(game, body: Node, page, id: int, firm: Dictionary) -> void:
	var world = game.world
	world.CorporateFinance.ensure_firm(firm)
	if not page.capital_message.is_empty():
		game.title(body, page.capital_message, 14, game.GOLD, true)
	if world.oversees(firm.director):
		game.hud.heading(body, "金融工具与资本运作")
		var f_row = _flow(body)
		game.button(f_row, "董事长注资 ¢1000", func():
			var res: Dictionary = world.CorporateFinance.inject_capital(world, id, 1000)
			page.capital_message = res.reason
			game.refresh(), int(world.active().get("wallet", 0)) >= 1000)
		game.button(f_row, "回购 1 股", func():
			var res: Dictionary = world.CorporateFinance.buyback(world, id, 1)
			page.capital_message = res.reason
			game.refresh())
		game.button(f_row, "发行 ¢2000 债券", func():
			var res: Dictionary = world.CorporateFinance.issue_bond(world, id, 2000, 90)
			page.capital_message = res.reason
			game.refresh())
		if int(world.active().get("shares", {}).get(id, 0)) > 0:
			game.button(f_row, "质押 1 股融资", func():
				var res: Dictionary = world.CorporateFinance.pledge_shares(world, id, 1)
				page.capital_message = res.reason
				game.refresh())
		if not firm.bonds.is_empty():
			game.hud.hint(body, "存续债券：%d 笔" % firm.bonds.size())
		if not firm.pledges.is_empty():
			game.hud.hint(body, "存续质押：%d 笔" % firm.pledges.size())

		var ma_targets: Array[Dictionary] = []
		for tfid in world.firms:
			if int(tfid) == id:
				continue
			var tf: Dictionary = world.firms[tfid]
			if tf.is_empty():
				continue
			var t_ov: Dictionary = world.Equity.overview(world, int(tfid))
			var t_price: int = maxi(1, int(t_ov.get("unit_price", 1)))
			ma_targets.append({"id": int(tfid), "name": str(tf.get("name", "公司")), "price": t_price})
		if not ma_targets.is_empty():
			game.hud.heading(body, "要约收购 (M&A)")
			var ma_row = _flow(body)
			var ma_pick = _styled_choice(game, ma_row, ma_targets.map(func(t): return "%s (¢%d/股)" % [t.name, t.price]))
			var mults := [1.0, 1.2, 1.5, 2.0]
			var mult_pick = _styled_choice(game, ma_row, ["1.0x 参考价", "1.2x 溢价", "1.5x 溢价", "2.0x 溢价"], 1)
			game.button(ma_row, "发起要约收购", func():
				if ma_pick.selected < 0 or ma_pick.selected >= ma_targets.size():
					return
				var tgt: Dictionary = ma_targets[ma_pick.selected]
				var mult: float = mults[clampi(mult_pick.selected, 0, mults.size() - 1)]
				var offer_price: int = maxi(1, ceili(float(tgt.price) * mult))
				var res: Dictionary = world.CorporateFinance.tender_offer(world, id, tgt.id, offer_price)
				page.capital_message = str(res.get("reason", ""))
				game.refresh())
	else:
		game.hud.heading(body, "商战密谋（针对该公司）")
		var sponsor_ids: Array[int] = [0]
		var sponsor_labels: Array[String] = ["个人行动（无赞助公司）"]
		for sfid in world.firms:
			if int(sfid) == id:
				continue
			var sf: Dictionary = world.firms[sfid]
			if world.oversees(int(sf.get("director", 0))):
				sponsor_ids.append(int(sfid))
				sponsor_labels.append("赞助：%s" % str(sf.get("name", "公司")))
		var sponsor_pick: OptionButton = null
		if sponsor_ids.size() > 1:
			var sp_row = _flow(body)
			sponsor_pick = _styled_choice(game, sp_row, sponsor_labels, 1)
		var s_row = _flow(body)
		for kind_pair in [["short_rumor", "造谣做空"], ["trade_espionage", "商业窃密"], ["turn_exec", "策反高管"]]:
			var skind: String = kind_pair[0]
			game.button(s_row, kind_pair[1], func():
				var sponsor_id: int = sponsor_ids[sponsor_pick.selected] if sponsor_pick != null and sponsor_pick.selected in range(sponsor_ids.size()) else 0
				var ok: bool = world.Society.corporate_scheme(world, id, skind, sponsor_id)
				page.capital_message = "已启动商战密谋：%s（可在事务面板推进）。" % kind_pair[1] if ok else "当前已有进行中的密谋或条件不符。"
				game.refresh(), not world.campaign.schemes.has(world.player))

	var wars: Array = world.CompanyWars.active_wars_for_firm(world, id)
	game.hud.heading(body, "商业战与资产冲突")
	if wars.is_empty():
		game.hud.hint(body, "当前无进行中的企业战争或资产冲突。")
	else:
		var war_dict: Dictionary = world.campaign.get("company_wars", {})
		for war: Dictionary in wars:
			var opp_name: String = world.CompanyWars.opponent_name(world, war, id)
			var war_key := ""
			for k in war_dict:
				if war_dict[k] == war:
					war_key = str(k)
					break
			if not war.has("opponent_kind"):
				var tflag: int = int(war.get("target_flag", -1))
				game.hud.hint(body, "交战方（私掠）：%s · 战分 %.0f:%.0f · 劫掠 %d 次" % [
					opp_name, float(war.get("firm_score", 0.0)), float(war.get("target_score", 0.0)), int(war.get("raids", 0))])
				if world.oversees(firm.director):
					var pw_row = _flow(body)
					game.button(pw_row, "私掠停战", func():
						var res: Dictionary = world.CompanyWars.director_action(world, "sign_company_peace", id, tflag)
						page.capital_message = str(res.get("reason", "已签署私掠停战协议。"))
						game.refresh())
			elif str(war.get("opponent_kind", "")) == "company":
				var war_fid: int = int(war.get("firm_id", 0))
				var war_opp: int = int(war.get("opponent", 0))
				var other_fid: int = war_fid if war_opp == id else war_opp
				var my_score: float = float(war.get("firm_score", 0.0)) if war_fid == id else float(war.get("target_score", 0.0))
				var opp_score: float = float(war.get("target_score", 0.0)) if war_fid == id else float(war.get("firm_score", 0.0))
				game.hud.hint(body, "交战方：%s · 冲突强度 %d · 战分 %.0f:%.0f" % [opp_name, int(war.get("intensity", 1)), my_score, opp_score])
				if bool(war.get("commercial_war", false)):
					var oversees_firm: bool = world.oversees(int(firm.get("director", 0)))
					var oversees_other: bool = world.oversees(int(world.firms.get(other_fid, {}).get("director", 0)))
					var can_settle: bool = oversees_firm or oversees_other
					if can_settle:
						var cw_row = _flow(body)
						game.button(cw_row, "白和平停战", func():
							var res: Dictionary = world.CompanyWars.settle_firm_war(world, id, other_fid, "white")
							page.capital_message = str(res.get("reason", ""))
							game.refresh())
						if oversees_firm and (oversees_other or my_score >= opp_score + 4.0):
							game.button(cw_row, "停战索赔", func():
								var res: Dictionary = world.CompanyWars.settle_firm_war(world, id, other_fid, "firm")
								page.capital_message = str(res.get("reason", ""))
								game.refresh())
				elif not war_key.is_empty() and world.CompanyWars.can_end_asset_war(world, war):
					var aw_row = _flow(body)
					game.button(aw_row, "结束资产战争", func():
						var ok: bool = world.CompanyWars.end_asset_war(world, war_key)
						page.capital_message = "资产战争已结束。" if ok else "当前无法结束该资产战争。"
						game.refresh())
			else:
				game.hud.hint(body, "交战方：%s · 冲突强度 %d" % [opp_name, int(war.get("intensity", 1))])
				if not war_key.is_empty() and world.CompanyWars.can_end_asset_war(world, war):
					var aw_row2 = _flow(body)
					game.button(aw_row2, "结束资产战争", func():
						var ok: bool = world.CompanyWars.end_asset_war(world, war_key)
						page.capital_message = "资产战争已结束。" if ok else "当前无法结束该资产战争。"
						game.refresh())

	if world.oversees(firm.director) and world.CompanyWars.is_pure_company(world, id):
		var rival_ids: Array[int] = []
		var rival_labels: Array[String] = []
		var cbs: Dictionary = world.campaign.get("casus_belli", {})
		for rfid in world.firms:
			var r_int: int = int(rfid)
			if r_int == id:
				continue
			var rf: Dictionary = world.firms[rfid]
			if rf.is_empty():
				continue
			var cb: Dictionary = cbs.get("firm:%d:%d" % [id, r_int], {})
			var has_cb: bool = bool(cb.get("ready", false)) and int(cb.get("expires_day", cb.get("expires", 0))) >= int(world.day)
			rival_ids.append(r_int)
			rival_labels.append("%s%s" % [str(rf.get("name", "公司")), " [有借口]" if has_cb else ""])
		if not rival_ids.is_empty():
			var war_decl_row = _flow(body)
			var rival_pick = _styled_choice(game, war_decl_row, rival_labels)
			game.button(war_decl_row, "发起商业战争", func():
				if rival_pick.selected < 0 or rival_pick.selected >= rival_ids.size():
					return
				var res: Dictionary = world.CompanyWars.declare_firm_war(world, id, rival_ids[rival_pick.selected])
				page.capital_message = str(res.get("reason", ""))
				game.refresh())

	CapitalView.paint(game, body, page, "company", id)
