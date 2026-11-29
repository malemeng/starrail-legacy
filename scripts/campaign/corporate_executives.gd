extends RefCounted

const ROLES := {
	"cfo": {"label": "首席财务官 (CFO)", "primary": "stewardship", "secondary": "learning", "base_salary": 45, "desc": "降低融资成本与税负，提升财务效率"},
	"coo": {"label": "首席运营官 (COO)", "primary": "stewardship", "secondary": "diplomacy", "base_salary": 45, "desc": "提升公司舰队跑商与空间站运营收益"},
	"admiral": {"label": "舰队司令", "primary": "martial", "secondary": "stewardship", "base_salary": 55, "desc": "增强公司舰队与私掠船战力，降低战损"},
	"counsel": {"label": "法务与公关总监", "primary": "diplomacy", "secondary": "intrigue", "base_salary": 40, "desc": "加速商业借口积累、股东游说与防挖角"},
}

const ROLE_ORDER := ["cfo", "coo", "admiral", "counsel"]

static func ensure_firm(firm: Dictionary) -> Dictionary:
	if firm.is_empty():
		return firm
	if not firm.has("executives") or not firm.executives is Dictionary:
		firm["executives"] = {}
	if not firm.has("policies") or not firm.policies is Dictionary:
		firm["policies"] = {"autopilot": false, "risk": "balanced", "min_cash": 1000, "auto_dividend": true}
	else:
		if not firm.policies.has("autopilot") or not firm.policies.autopilot is bool:
			firm.policies["autopilot"] = false
		if not firm.policies.has("risk") or not firm.policies.risk is String:
			firm.policies["risk"] = "balanced"
		if not firm.policies.has("min_cash") or not (firm.policies.min_cash is int or firm.policies.min_cash is float):
			firm.policies["min_cash"] = 1000
		else:
			firm.policies["min_cash"] = maxi(0, int(firm.policies["min_cash"]))
		if not firm.policies.has("auto_dividend") or not firm.policies.auto_dividend is bool:
			firm.policies["auto_dividend"] = true
	if not firm.has("satisfaction") or not (firm.satisfaction is int or firm.satisfaction is float):
		firm["satisfaction"] = 75
	if not firm.has("bonds") or not firm.bonds is Array:
		firm["bonds"] = []
	if not firm.has("pledges") or not firm.pledges is Array:
		firm["pledges"] = []
	if not firm.has("exec_alerts") or not firm.exec_alerts is Array:
		firm["exec_alerts"] = []
	if not firm.has("last_briefing") or not firm.last_briefing is String:
		firm["last_briefing"] = ""
	if not firm.has("parent_firm") or not firm.parent_firm is int:
		firm["parent_firm"] = 0
	return firm

static func _prune_firm_execs(world, firm: Dictionary) -> void:
	var execs: Variant = firm.get("executives", null)
	if not execs is Dictionary:
		return
	for role in execs.keys():
		var pid: int = int(execs[role])
		if pid <= 0 or not world.people.has(pid) or not bool(world.people[pid].get("alive", false)):
			execs.erase(role)

static func _push_alert(firm: Dictionary, msg: String) -> void:
	var alerts: Array = firm.get_or_add("exec_alerts", [])
	alerts.append(msg)
	while alerts.size() > 8:
		alerts.pop_front()

static func _apply_dismiss_penalty(world, firm: Dictionary, pid: int, delta: int = 10) -> void:
	var dir_id: int = int(firm.get("director", 0))
	if pid != 0 and world.people.has(pid) and pid != world.player and pid != dir_id and not world.oversees(pid):
		var person: Dictionary = world.people[pid]
		var opinions: Dictionary = person.get_or_add("opinions", {})
		opinions[dir_id] = maxi(-100, int(opinions.get(dir_id, 0)) - delta)

static func _person_stat(person: Dictionary, key: String) -> int:
	var stats = person.get("stats", null)
	if stats == null:
		return 5
	if stats is Dictionary:
		return int(stats.get(key, 5))
	var val = stats.get(key)
	return int(val) if val != null else 5

static func role_score(world, role: String, person_id: int) -> int:
	if not ROLES.has(role) or not world.people.has(person_id):
		return 0
	var person: Dictionary = world.people[person_id]
	if not person.get("alive", false):
		return 0
	var spec: Dictionary = ROLES[role]
	var score: int = _person_stat(person, spec.primary) * 2 + _person_stat(person, spec.secondary)
	var traits: Array = person.get("ck_traits", [])
	if "勤勉" in traits:
		score += 3
	if "聪慧" in traits:
		score += 3
	if "懒惰" in traits:
		score -= 3
	if role == "cfo" and "贪婪" in traits:
		score += 2
	if role == "counsel" and ("狡诈" in traits or "魅力非凡" in traits):
		score += 2
	return maxi(1, score)

static func salary(world, role: String, person_id: int) -> int:
	if not ROLES.has(role) or not world.people.has(person_id) or not bool(world.people[person_id].get("alive", false)):
		return 0
	var base: int = int(ROLES[role].base_salary)
	var score: int = role_score(world, role, person_id)
	return base + score * 3

static func employed_firm(world, person_id: int) -> int:
	for fid: int in world.firms:
		var firm: Dictionary = world.firms[fid]
		var execs: Variant = firm.get("executives", {})
		if not execs is Dictionary:
			continue
		for role: String in execs:
			if int(execs[role]) == person_id:
				return fid
	return 0

static func bonuses(world, firm_id: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	var out := {
		"cost_reduction_pct": 0,
		"ops_bonus_pct": 0,
		"fleet_power_pct": 0,
		"diplomacy_bonus_pct": 0,
		"monthly_salary": 0,
		"roles": {},
	}
	if firm.is_empty():
		return out
	ensure_firm(firm)
	var execs: Dictionary = firm.executives
	for role: String in ROLE_ORDER:
		var pid: int = int(execs.get(role, 0))
		if pid == 0 or not world.people.has(pid) or not world.people[pid].get("alive", false):
			continue
		var sc: int = role_score(world, role, pid)
		var sal: int = salary(world, role, pid)
		out.monthly_salary += sal
		out.roles[role] = {"person_id": pid, "name": world.name_of(pid), "score": sc, "salary": sal}
		match role:
			"cfo":
				out.cost_reduction_pct = mini(30, sc)
			"coo":
				out.ops_bonus_pct = mini(40, sc * 2)
			"admiral":
				out.fleet_power_pct = mini(40, sc * 2)
			"counsel":
				out.diplomacy_bonus_pct = mini(40, sc * 2)
	return out

static func candidates(world, firm_id: int, role: String) -> Array:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not ROLES.has(role):
		return []
	var list := []
	for pid: int in world.people:
		var person: Dictionary = world.people[pid]
		if not world.Equity.adult(world, person):
			continue
		var current_firm: int = employed_firm(world, pid)
		if current_firm != 0 and current_firm != firm_id:
			continue
		var share_units: int = int(person.get("shares", {}).get(firm_id, 0))
		var same_flag: bool = firm.get("flag", -1) >= 0 and person.get("flag", -1) == firm.flag
		var player_side: bool = world.oversees(pid) or person.get("employer", 0) == world.player
		if share_units > 0 or same_flag or player_side or pid == firm.director:
			list.append({"id": pid, "name": world.name_of(pid), "score": role_score(world, role, pid), "salary": salary(world, role, pid)})
	list.sort_custom(func(a, b): return a.score > b.score)
	return list

static func appoint(world, firm_id: int, role: String, person_id: int) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not ROLES.has(role):
		return {"ok": false, "reason": "无效的公司或职位。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可任免公司高管。"}
	var person: Dictionary = world.people.get(person_id, {})
	if person.is_empty() or not world.Equity.adult(world, person):
		return {"ok": false, "reason": "目标人物不符合任职资格。"}
	var other_firm: int = employed_firm(world, person_id)
	if other_firm != 0 and other_firm != firm_id:
		return {"ok": false, "reason": "该人物已在其他公司任职。"}
	ensure_firm(firm)
	_prune_firm_execs(world, firm)
	var prev_pid: int = int(firm.executives.get(role, 0))
	if prev_pid != 0 and prev_pid != person_id:
		_apply_dismiss_penalty(world, firm, prev_pid, 10)
	for existing_role: String in firm.executives.keys():
		if int(firm.executives[existing_role]) == person_id and existing_role != role:
			firm.executives.erase(existing_role)
	firm.executives[role] = person_id
	return {"ok": true, "reason": "已任命 %s 为 %s。" % [world.name_of(person_id), ROLES[role].label]}

static func dismiss(world, firm_id: int, role: String) -> Dictionary:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty() or not ROLES.has(role):
		return {"ok": false, "reason": "无效的公司或职位。"}
	if not world.oversees(firm.director):
		return {"ok": false, "reason": "仅董事长可任免公司高管。"}
	ensure_firm(firm)
	if not firm.executives.has(role):
		return {"ok": false, "reason": "该职位当前空缺。"}
	var pid: int = int(firm.executives[role])
	firm.executives.erase(role)
	_apply_dismiss_penalty(world, firm, pid, 10)
	return {"ok": true, "reason": "已解除 %s 的 %s 职务。" % [world.name_of(pid), ROLES[role].label]}

static func audit_executives(world, firm_id: int) -> Array:
	var firm: Dictionary = world.firms.get(firm_id, {})
	if firm.is_empty():
		return []
	ensure_firm(firm)
	_prune_firm_execs(world, firm)
	var new_alerts := []
	var counsel_id: int = int(firm.executives.get("counsel", 0))
	var defense: int = _person_stat(world.people[counsel_id], "intrigue") if counsel_id != 0 and world.people.has(counsel_id) and bool(world.people[counsel_id].get("alive", false)) else 0
	var autopilot_risk: int = 8 if bool(firm.policies.get("autopilot", false)) else 0
	for role: String in firm.executives.keys():
		var pid: int = int(firm.executives[role])
		if pid == 0 or pid == firm.director or world.oversees(pid) or not world.people.has(pid):
			continue
		var person: Dictionary = world.people[pid]
		if not world.Equity.adult(world, person):
			continue
		var opinion: int = int(person.get("opinions", {}).get(firm.director, 0))
		var traits: Array = person.get("ck_traits", [])
		var risk := autopilot_risk
		if opinion < -15:
			risk += 12
		if "贪婪" in traits and opinion < 20:
			risk += 10
		if "狡诈" in traits and opinion < 10:
			risk += 8
		if "诚实" in traits:
			risk -= 15
		if risk <= 0:
			continue
		if defense > risk and counsel_id != pid:
			var opinions: Dictionary = person.get_or_add("opinions", {})
			opinions[firm.director] = maxi(-100, int(opinions.get(firm.director, 0)) - 5)
			var caught := "第 %d 天：%s 企图违规挪用公款，已被法务总监 %s 及时拦截。" % [world.day, world.name_of(pid), world.name_of(counsel_id)]
			new_alerts.append(caught)
			_push_alert(firm, caught)
		elif int(firm.get("treasury", 0)) > 500:
			var loss: int = mini(int(firm.treasury) / 20, 500 + risk * 25)
			firm.treasury = int(firm.treasury) - loss
			world.credit(pid, loss)
			if world.controls_person(firm.director):
				world.Finances.record(world, firm.director, {"id": -firm_id, "name": firm.name, "ledger_type": "company"}, "高管违规损耗", -loss)
			var msg := "第 %d 天：%s 涉嫌侵占公司资金 ¢%d（风险值 %d）。" % [world.day, world.name_of(pid), loss, risk]
			new_alerts.append(msg)
			_push_alert(firm, msg)
	return new_alerts

static func poach(world, from_firm_id: int, role: String, to_firm_id: int, offer_bonus: int) -> Dictionary:
	var src: Dictionary = world.firms.get(from_firm_id, {})
	var dst: Dictionary = world.firms.get(to_firm_id, {})
	if src.is_empty() or dst.is_empty() or from_firm_id == to_firm_id or not ROLES.has(role):
		return {"ok": false, "reason": "无效的挖角目标。"}
	if not world.oversees(dst.director):
		return {"ok": false, "reason": "仅目标公司董事长可批准挖角预算。"}
	ensure_firm(src)
	ensure_firm(dst)
	var pid: int = int(src.executives.get(role, 0))
	if pid != 0 and (not world.people.has(pid) or not bool(world.people[pid].get("alive", false))):
		src.executives.erase(role)
		return {"ok": false, "reason": "对方该职位无可挖角高管。"}
	if pid == 0 or pid == int(src.get("director", 0)) or world.oversees(pid) or not world.Equity.adult(world, world.people[pid]):
		return {"ok": false, "reason": "对方该职位无可挖角高管。"}
	if employed_firm(world, pid) == to_firm_id or pid in dst.get("executives", {}).values():
		return {"ok": false, "reason": "该高管已在本公司任职。"}
	if offer_bonus < 200 or int(dst.get("treasury", 0)) < offer_bonus:
		return {"ok": false, "reason": "签字费至少 ¢200 且需公司资金充足。"}
	var person: Dictionary = world.people[pid]
	var loyalty: int = int(person.get("opinions", {}).get(src.director, 0))
	var src_counsel: int = int(src.executives.get("counsel", 0))
	var dst_counsel: int = int(dst.executives.get("counsel", 0))
	var dst_intrigue: int = _person_stat(world.people[dst_counsel], "intrigue") if dst_counsel != 0 and world.people.has(dst_counsel) and bool(world.people[dst_counsel].get("alive", false)) else 5
	var src_intrigue: int = _person_stat(world.people[src_counsel], "intrigue") if src_counsel != 0 and world.people.has(src_counsel) and bool(world.people[src_counsel].get("alive", false)) else 3
	var attack: int = offer_bonus / 100 + dst_intrigue
	var defend: int = maxi(0, loyalty / 5) + src_intrigue
	if attack <= defend:
		return {"ok": false, "reason": "挖角失败：%s 拒绝了 ¢%d 签字费，对方公司保留了该高管。" % [world.name_of(pid), offer_bonus]}
	dst.treasury = int(dst.treasury) - offer_bonus
	world.Finances.record(world, dst.director, {"id": -to_firm_id, "name": dst.name, "ledger_type": "company"}, "高管挖角签字费", -offer_bonus)
	if dst.executives.has(role):
		var prev_dst: int = int(dst.executives[role])
		if prev_dst != 0 and prev_dst != pid:
			_apply_dismiss_penalty(world, dst, prev_dst, 10)
	src.executives.erase(role)
	for existing_role: String in dst.executives.keys():
		if int(dst.executives[existing_role]) == pid and existing_role != role:
			dst.executives.erase(existing_role)
	dst.executives[role] = pid
	world.credit(pid, offer_bonus)
	return {"ok": true, "reason": "挖角成功！%s 已带着 ¢%d 签字费跳槽至 %s 出任 %s。" % [world.name_of(pid), offer_bonus, dst.name, ROLES[role].label]}

static func daily(world) -> void:
	for fid: int in world.firms:
		var firm: Dictionary = world.firms[fid]
		ensure_firm(firm)
		_prune_firm_execs(world, firm)
		if world.day % 30 == 0 and not firm.executives.is_empty():
			var info: Dictionary = bonuses(world, fid)
			var total_pay: int = int(info.monthly_salary)
			if total_pay > 0:
				var paid: int = mini(maxi(0, int(firm.get("treasury", 0))), total_pay)
				firm.treasury = int(firm.get("treasury", 0)) - paid
				var shares := []
				var distributed := 0
				for role: String in ROLE_ORDER:
					if not info.roles.has(role):
						continue
					var entry: Dictionary = info.roles[role]
					var sal: int = int(entry.salary)
					var weighted: int = sal * paid
					var base_pay: int = weighted / total_pay
					var rem: int = weighted % total_pay
					distributed += base_pay
					shares.append({"role": role, "person_id": int(entry.person_id), "salary": sal, "pay": base_pay, "rem": rem})
				var leftover: int = paid - distributed
				if leftover > 0 and not shares.is_empty():
					var order := range(shares.size())
					order.sort_custom(func(a, b):
						if shares[a].rem != shares[b].rem:
							return shares[a].rem > shares[b].rem
						return shares[a].person_id < shares[b].person_id
					)
					for idx in range(mini(leftover, order.size())):
						shares[order[idx]].pay += 1
				var dir_id: int = int(firm.get("director", 0))
				for p: Dictionary in shares:
					if p.pay > 0 and world.people.has(p.person_id):
						world.credit(p.person_id, p.pay)
					if p.pay < p.salary and p.person_id != dir_id and not world.oversees(p.person_id) and world.people.has(p.person_id):
						var person: Dictionary = world.people[p.person_id]
						var opinions: Dictionary = person.get_or_add("opinions", {})
						var penalty := 12 if p.pay == 0 else 6
						var new_op: int = maxi(-100, int(opinions.get(dir_id, 0)) - penalty)
						opinions[dir_id] = new_op
						if (p.pay == 0 and new_op <= -35) or new_op <= -45:
							firm.executives.erase(p.role)
							_push_alert(firm, "第 %d 天：因薪资拖欠（实发 ¢%d/应发 ¢%d），%s 辞去了 %s 职务。" % [world.day, p.pay, p.salary, world.name_of(p.person_id), ROLES[p.role].label])
						else:
							_push_alert(firm, "第 %d 天：公司资金不足，%s 仅领到薪资 ¢%d/¢%d，忠诚度下降。" % [world.day, world.name_of(p.person_id), p.pay, p.salary])
				if paid > 0 and world.controls_person(dir_id):
					world.Finances.record(world, dir_id, {"id": -fid, "name": firm.name, "ledger_type": "company"}, "高管薪资", -paid)
			audit_executives(world, fid)
