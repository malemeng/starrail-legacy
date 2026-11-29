extends RefCounted

static func ensure_firm(firm: Dictionary) -> Dictionary:
	if firm.is_empty():
		return firm
	if not firm.has("bonds") or not firm.bonds is Array:
		firm["bonds"] = []
	if not firm.has("pledges") or not firm.pledges is Array:
		firm["pledges"] = []
	if not firm.has("exec_alerts") or not firm.exec_alerts is Array:
		firm["exec_alerts"] = []
	if not firm.has("parent_firm") or not firm.parent_firm is int:
		firm["parent_firm"] = 0
	return firm

static func _append_alert(firm: Dictionary, message: String) -> void:
	var alerts: Array = firm.get_or_add("exec_alerts", [])
	alerts.append(message)
	while alerts.size() > 8:
		alerts.pop_front()

static func inject_capital(world, firm_id: int, amount: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可向本公司注资。"}
	var actor: Dictionary = world.active()
	if amount <= 0 or int(actor.get("wallet", 0)) < amount:
		return {"ok": false, "reason": "个人可用资金不足。"}
	world.credit(actor.id, -amount)
	firm.treasury = int(firm.get("treasury", 0)) + amount
	world.Finances.record(world, actor.id, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "董事长注资", amount, false, true)
	return {"ok": true, "reason": "已向 %s 注资 ¢%d。" % [firm.name, amount]}

static func buyback(world, firm_id: int, shares: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可批准股票回购。"}
	if int(firm.get("satisfaction", 75)) < 25:
		return {"ok": false, "reason": "股东满意度过低，董事会否决了本次资本操作。"}
	var info: Dictionary = world.Equity.overview(world, firm_id)
	var price: int = int(info.unit_price)
	if shares <= 0 or shares > 2147483647 or shares > int(firm.get("treasury", 0)) / maxi(1, price):
		return {"ok": false, "reason": "回购股数无效或公司资金不足。"}
	var remaining := shares
	for holder: Dictionary in info.holders:
		if remaining <= 0:
			break
		var pid: int = int(holder.person)
		if pid == firm.director:
			continue
		var held: int = int(world.people[pid].get("shares", {}).get(firm_id, 0))
		var reserved: int = world.DiplomaticTrade.reserved_shares(world, "company", firm_id, pid)
		var take: int = mini(remaining, maxi(0, held - reserved))
		if take > 0:
			world.people[pid].shares[firm_id] = held - take
			if int(world.people[pid].shares[firm_id]) <= 0:
				world.people[pid].shares.erase(firm_id)
			world.credit(pid, take * price)
			remaining -= take
	if remaining > 0:
		var dir_shares: int = int(world.people[firm.director].get("shares", {}).get(firm_id, 0))
		var dir_reserved: int = world.DiplomaticTrade.reserved_shares(world, "company", firm_id, firm.director)
		var take_dir: int = mini(remaining, maxi(0, dir_shares - maxi(1, dir_reserved)))
		if take_dir > 0:
			world.people[firm.director].shares[firm_id] = dir_shares - take_dir
			if int(world.people[firm.director].shares[firm_id]) <= 0:
				world.people[firm.director].shares.erase(firm_id)
			world.credit(firm.director, take_dir * price)
			remaining -= take_dir
	var bought: int = shares - remaining
	if bought <= 0:
		return {"ok": false, "reason": "市场上没有可回购的在外流通股。"}
	firm.treasury = int(firm.treasury) - bought * price
	firm.treasury_shares = int(firm.get("treasury_shares", 0)) + bought
	var cur_epoch := int(world.day) / 30
	if int(firm.get("buyback_sat_epoch", -1)) != cur_epoch:
		firm["buyback_sat_epoch"] = cur_epoch
		firm["buyback_sat_gained"] = 0
	var already_gained: int = int(firm.get("buyback_sat_gained", 0))
	var outstanding_before: int = maxi(1, int(info.issued) - int(info.treasury_shares))
	var raw_gain: int = clampi(maxi(1, bought * 25 / outstanding_before), 1, 6)
	var gain: int = mini(raw_gain, maxi(0, 6 - already_gained))
	if gain > 0:
		firm["satisfaction"] = mini(100, int(firm.get("satisfaction", 75)) + gain)
		firm["buyback_sat_gained"] = already_gained + gain
	world.Finances.record(world, firm.director, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "股票回购", -(bought * price), false, true)
	world.Politics.board(world, firm_id)
	world.EquityOrders.audit(world, "company", firm_id)
	world.ShareExchange.audit(world)
	world.Capital.audit(world)
	return {"ok": true, "bought": bought, "reason": "已用 ¢%d 回购 %d 股转为库存股。" % [bought * price, bought]}

static func issue_bond(world, firm_id: int, principal: int, term_days: int = 90) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可批准发行公司债券。"}
	if int(firm.get("satisfaction", 75)) < 30:
		return {"ok": false, "reason": "股东满意度过低，董事会否决了发债提案。"}
	if principal < 500 or principal > 2147483647 or term_days < 30 or term_days > 3600:
		return {"ok": false, "reason": "债券本金需在 ¢500 至 ¢2147483647 之间，期限需在 30 至 3600 天之间。"}
	ensure_firm(firm)
	var existing_debt := 0
	for b in firm.bonds:
		if b is Dictionary:
			existing_debt += maxi(0, int(b.get("principal", 0)))
	var equity_base: int = maxi(0, int(world.Equity.overview(world, firm_id).get("net_assets", 0)))
	if principal > equity_base - existing_debt:
		return {"ok": false, "reason": "发债额度超出公司净资产上限（当前可发债上限 ¢%d）。" % maxi(0, equity_base - existing_debt)}
	var bonuses: Dictionary = world.Executives.bonuses(world, firm_id)
	var coupon_pct: int = maxi(4, 12 - int(bonuses.cost_reduction_pct) / 4)
	firm.bonds.append({
		"id": world.uid(),
		"principal": principal,
		"coupon_pct": coupon_pct,
		"due_day": world.day + term_days,
	})
	firm.treasury = int(firm.get("treasury", 0)) + principal
	world.Finances.record(world, firm.director, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "发行公司债券", principal, false, true)
	return {"ok": true, "coupon_pct": coupon_pct, "reason": "成功发行 ¢%d 公司债券（票息 %d%%，%d 天后到期）。" % [principal, coupon_pct, term_days]}

static func pledge_shares(world, firm_id: int, shares: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	var actor: Dictionary = world.active()
	if firm.is_empty() or actor.is_empty() or not world.Equity.adult(world, actor):
		return {"ok": false, "reason": "仅在世成年股东可办理股权质押。"}
	if shares <= 0 or shares > 2147483647:
		return {"ok": false, "reason": "质押股数无效。"}
	var held: int = int(actor.get("shares", {}).get(firm_id, 0))
	var reserved: int = world.DiplomaticTrade.reserved_shares(world, "company", firm_id, actor.id)
	if held - reserved < shares:
		return {"ok": false, "reason": "可用持股数量不足（部分股份可能已挂牌或协议预留）。"}
	ensure_firm(firm)
	var unit_price: int = int(world.Equity.overview(world, firm_id).unit_price)
	if unit_price <= 0 or unit_price > 9223372036854775807 / 70 or shares > (9223372036854775807 / 70) / maxi(1, unit_price):
		return {"ok": false, "reason": "质押股数超出融资额度上限。"}
	var loan: int = maxi(1, unit_price * shares * 60 / 100)
	var margin_price: int = maxi(1, unit_price * 70 / 100)
	var bonuses: Dictionary = world.Executives.bonuses(world, firm_id)
	var interest_pct: int = maxi(3, 8 - int(bonuses.cost_reduction_pct) / 5)
	var repay: int = loan + loan * interest_pct / 100
	actor.shares[firm_id] = held - shares
	if int(actor.shares[firm_id]) <= 0:
		actor.shares.erase(firm_id)
	firm.pledges.append({
		"id": world.uid(),
		"person_id": actor.id,
		"shares": shares,
		"loan": loan,
		"interest_pct": interest_pct,
		"repay": repay,
		"due_day": world.day + 90,
		"margin_price": margin_price,
	})
	world.credit(actor.id, loan)
	world.Finances.record(world, actor.id, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "股权质押融资", loan, false, true)
	world.Politics.board(world, firm_id)
	world.EquityOrders.audit(world, "company", firm_id)
	return {"ok": true, "loan": loan, "repay": repay, "interest_pct": interest_pct, "margin_price": margin_price, "reason": "已质押 %d 股融得 ¢%d（到期需还 ¢%d，平仓线 ¢%d/股）。" % [shares, loan, repay, margin_price]}

static func tender_offer(world, acquirer_firm_id: int, target_firm_id: int, offer_price: int) -> Dictionary:
	var acq: Dictionary = world.firms.get(acquirer_firm_id, {})
	var tgt: Dictionary = world.firms.get(target_firm_id, {})
	if acq.is_empty() or tgt.is_empty() or acquirer_firm_id == target_firm_id:
		return {"ok": false, "reason": "无效的并购目标。"}
	if not world.oversees(acq.director) or not world.Equity.adult(world, world.people.get(acq.director, {})):
		return {"ok": false, "reason": "仅收购方在世成年董事长可发起要约收购。"}
	var cur_parent: int = int(acq.get("parent_firm", 0))
	var hop := 0
	while cur_parent != 0 and hop < 64:
		if cur_parent == target_firm_id:
			return {"ok": false, "reason": "子公司不能反收购母公司。"}
		cur_parent = int(world.firms.get(cur_parent, {}).get("parent_firm", 0))
		hop += 1
	var info: Dictionary = world.Equity.overview(world, target_firm_id)
	var market_price: int = int(info.unit_price)
	if offer_price < market_price or offer_price > 2147483647:
		return {"ok": false, "reason": "要约报价必须在市场参考价 ¢%d 至 ¢2147483647 之间。" % market_price}
	var premium_price: int = ceili(float(market_price) * 1.2)
	var acquired := 0
	var spent := 0
	for holder: Dictionary in info.holders:
		var pid: int = int(holder.person)
		if pid == acq.director:
			continue
		var willing: bool = offer_price >= premium_price or pid != tgt.director
		if not willing:
			continue
		var units: int = int(world.people.get(pid, {}).get("shares", {}).get(target_firm_id, 0))
		var reserved: int = world.DiplomaticTrade.reserved_shares(world, "company", target_firm_id, pid)
		var sellable: int = maxi(0, units - reserved)
		var affordable: int = mini(sellable, int(acq.get("treasury", 0)) / maxi(1, offer_price))
		if affordable <= 0:
			continue
		world.people[pid].shares[target_firm_id] = units - affordable
		if int(world.people[pid].shares[target_firm_id]) <= 0:
			world.people[pid].shares.erase(target_firm_id)
		world.people[acq.director].shares[target_firm_id] = int(world.people[acq.director].shares.get(target_firm_id, 0)) + affordable
		acq.treasury = int(acq.treasury) - affordable * offer_price
		world.credit(pid, affordable * offer_price)
		acquired += affordable
		spent += affordable * offer_price
	if acquired > 0:
		world.StockPrices.record(world, "company", target_firm_id, acquired, spent)
		world.Finances.record(world, acq.director, {"id": -acquirer_firm_id, "name": acq.name, "ledger_type": "company"}, "要约收购支出", -spent, false, true)
	var outstanding: int = maxi(1, int(tgt.issued) - int(tgt.get("treasury_shares", 0)))
	var owned_after: int = int(world.people[acq.director].shares.get(target_firm_id, 0))
	var controlled: bool = owned_after * 2 > outstanding
	if controlled:
		tgt.ballots.erase(acq.director)
		tgt["parent_firm"] = acquirer_firm_id
		world.Politics.board(world, target_firm_id)
	elif acquired > 0:
		world.Politics.board(world, target_firm_id)
	if acquired > 0 or controlled:
		world.EquityOrders.audit(world, "company", target_firm_id)
		world.ShareExchange.audit(world)
		world.Capital.audit(world)
	if controlled:
		return {"ok": true, "acquired": acquired, "controlled": true, "reason": "要约收购大获成功！共购入 %d 股（耗资 ¢%d），已绝对控股并接管 %s 董事长席位。" % [acquired, spent, tgt.name]}
	return {"ok": acquired > 0, "acquired": acquired, "controlled": false, "reason": "要约购入 %d 股（耗资 ¢%d），当前持股 %.1f%%，尚未达到控股线。" % [acquired, spent, 100.0 * owned_after / outstanding]}

static func daily(world) -> void:
	for fid: int in world.firms:
		var firm: Dictionary = world.firms[fid]
		ensure_firm(firm)
		# Bond maturity check
		var remaining_bonds := []
		for bond: Dictionary in firm.bonds:
			if world.day >= int(bond.due_day):
				var principal_amt: int = int(bond.principal)
				var due: int = principal_amt + principal_amt * int(bond.coupon_pct) / 100
				if int(firm.get("treasury", 0)) >= due:
					firm.treasury = int(firm.treasury) - due
					world.Finances.record(world, firm.director, {"id": -fid, "name": firm.name, "ledger_type": "company"}, "偿还公司债券本金", -principal_amt, false, true)
					var interest_amt: int = due - principal_amt
					if interest_amt > 0:
						world.Finances.record(world, firm.director, {"id": -fid, "name": firm.name, "ledger_type": "company"}, "公司债券利息", -interest_amt, false, false)
				else:
					var seized: int = int(firm.get("treasury", 0))
					firm.treasury = 0
					firm["satisfaction"] = maxi(0, int(firm.get("satisfaction", 75)) - 25)
					world.Finances.record(world, firm.director, {"id": -fid, "name": firm.name, "ledger_type": "company"}, "债券违约清偿", -(seized if seized > 0 else due), false, true)
					_append_alert(firm, "第 %d 天：公司债券违约（应兑付 ¢%d），股东满意度大幅下跌！" % [world.day, due])
			else:
				remaining_bonds.append(bond)
		firm.bonds = remaining_bonds
		# Share pledge margin check
		if not firm.pledges.is_empty():
			var price: int = int(world.Equity.overview(world, fid).unit_price)
			var remaining_pledges := []
			var pledges_changed := false
			for pledge: Dictionary in firm.pledges:
				var pid: int = int(pledge.person_id)
				var p_shares: int = int(pledge.shares)
				if not world.people.has(pid) or not bool(world.people[pid].get("alive", false)):
					firm.treasury_shares = int(firm.get("treasury_shares", 0)) + p_shares
					_append_alert(firm, "第 %d 天：原质押股东已故或失联，质押的 %d 股已收归库存股。" % [world.day, p_shares])
					pledges_changed = true
				elif price < int(pledge.margin_price):
					firm.treasury_shares = int(firm.get("treasury_shares", 0)) + p_shares
					_append_alert(firm, "第 %d 天：股价跌破 ¢%d 平仓线，质押的 %d 股已被强制平仓。" % [world.day, int(pledge.margin_price), p_shares])
					pledges_changed = true
				elif world.day >= int(pledge.due_day):
					var repay: int = int(pledge.get("repay", pledge.loan))
					if int(world.people[pid].get("wallet", 0)) >= repay:
						world.credit(pid, -repay)
						world.people[pid].shares[fid] = int(world.people[pid].shares.get(fid, 0)) + p_shares
						world.Finances.record(world, pid, {"id": -fid, "name": firm.name, "ledger_type": "company"}, "股权质押赎回", -repay, false, true)
					else:
						firm.treasury_shares = int(firm.get("treasury_shares", 0)) + p_shares
						_append_alert(firm, "第 %d 天：股权质押到期未偿还 ¢%d，质押的 %d 股已被清算。" % [world.day, repay, p_shares])
					pledges_changed = true
				else:
					remaining_pledges.append(pledge)
			firm.pledges = remaining_pledges
			if pledges_changed:
				world.Politics.board(world, fid)
				world.EquityOrders.audit(world, "company", fid)
