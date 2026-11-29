extends RefCounted

const Relations = preload("res://scripts/campaign/shareholder_relations.gd")

static func _is_unsuitable_exec(ep: Dictionary, dir_id: int) -> bool:
	if ep.is_empty():
		return true
	var opinions_val: Variant = ep.get("opinions", {})
	var opinion: int = int(opinions_val.get(dir_id, 0)) if opinions_val is Dictionary else 0
	var traits_val: Variant = ep.get("ck_traits", [])
	var traits: Array = traits_val if traits_val is Array else []
	var risky_traits: bool = ("贪婪" in traits or "狡诈" in traits) and not ("诚实" in traits)
	return opinion < -15 or (risky_traits and opinion < 0)

static func daily(world) -> void:
	if world.day % 15 != 0:
		return
	for fid: int in world.firms:
		var firm: Dictionary = world.firms[fid]
		world.Executives.ensure_firm(firm)
		world.CorporateFinance.ensure_firm(firm)
		Relations.evaluate_board(world, fid)
		Relations.recover_satisfaction(world, fid)
		if world.controls_person(int(firm.get("director", 0))):
			continue
		var dir_id: int = int(firm.get("director", 0))
		var dismissed := {}
		for role: String in firm.executives.keys():
			var eid: int = int(firm.executives[role])
			var ep: Dictionary = world.people.get(eid, {})
			if eid <= 0 or ep.is_empty() or not bool(ep.get("alive", false)):
				firm.executives.erase(role)
				continue
			if eid != dir_id and not world.oversees(eid) and _is_unsuitable_exec(ep, dir_id):
				firm.executives.erase(role)
				dismissed[eid] = true
				var opinions: Dictionary = ep.get_or_add("opinions", {})
				var opinion: int = int(opinions.get(dir_id, 0))
				opinions[dir_id] = maxi(-100, opinion - 10)
		var assigned := {}
		for eid_val in firm.executives.values():
			var eid: int = int(eid_val)
			if eid > 0:
				assigned[eid] = true
		var committed_salary: int = int(world.Executives.bonuses(world, fid).monthly_salary)
		var treasury: int = int(firm.get("treasury", 0))
		# NPC director auto-appoints vacant executive seats from unique eligible candidates with salary reserve
		for role: String in world.Executives.ROLE_ORDER:
			if firm.executives.has(role):
				continue
			var cands: Array = world.Executives.candidates(world, fid, role)
			for cand: Dictionary in cands:
				var cid: int = int(cand.id)
				if assigned.has(cid) or dismissed.has(cid) or world.oversees(cid):
					continue
				if _is_unsuitable_exec(world.people.get(cid, {}), dir_id):
					continue
				var sal: int = int(cand.salary)
				if treasury > 2500 + (committed_salary + sal) * 3:
					firm.executives[role] = cid
					assigned[cid] = true
					committed_salary += sal
					break
