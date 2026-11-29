extends RefCounted

const PERIODS := [7,30,90]
const RETENTION := 90

## Keep settled cash separate from the gross value of goods exchanged at a port.
static func record(world, principal: int, asset: Dictionary, category: String, amount: int, market: bool = false, financing: bool = false) -> void:
	if amount == 0 or asset.is_empty():
		return
	if not world.controls_person(principal) and asset.get("firm",0) != 0 and principal == asset.owner and category != "股息到账":
		principal = world.firms.get(asset.firm,{}).get("director",0)
	# A hired player can settle a sale on the owner's behalf. Keep the owner's receipt.
	if not world.controls_person(principal) and not (principal != 0 and asset.get("captain",0) == world.player):
		return
	var ledger: Dictionary = world.campaign.get_or_add("financial_days",{})
	var day_book: Dictionary = ledger.get_or_add(world.day,{})
	var account: Dictionary = day_book.get_or_add(principal,{})
	var id: int = asset.id
	var cur_firm: int = int(asset.get("firm", 0))
	var acct_key: Variant = id
	if account.has(acct_key) and int(account[acct_key].get("firm", 0)) != cur_firm:
		acct_key = "%s:%d" % [str(id), cur_firm]
	if not account.has(acct_key):
		var ship := asset.has("hull_id")
		var label: String = world.HULLS[asset.kind] if ship else asset.name
		account[acct_key] = {"id":id,"label":label,"type":asset.get("ledger_type","ship" if ship else "station"),"firm":cur_firm,"lines":{},"sales":0,"purchases":0}
	var row: Dictionary = account[acct_key]
	if market:
		row["sales" if amount > 0 else "purchases"] += absi(amount)
		return
	var line: Dictionary = row.lines.get_or_add(category,{"income":0,"expense":0,"financing":financing})
	line["income" if amount > 0 else "expense"] += absi(amount)

static func expire(world) -> void:
	if world.campaign.has("financial_days"):
		world.campaign.financial_days.erase(world.day - RETENTION)

static func report(world, days: int = 30) -> Dictionary:
	var start := maxi(0,world.day-clampi(days,1,RETENTION)+1)
	var result := {"from_day":start,"through_day":world.day,"income":0,"expense":0,"net":0,
		"ship":{"income":0,"expense":0,"net":0},"station":{"income":0,"expense":0,"net":0},"company":{"income":0,"expense":0,"net":0},"capital_in":0,"capital_out":0,"dividends":0,
		"company_receipts":0,"company_distributions":0,"received_dividends":0,"assets":[]}
	var assets := {}
	var ledger: Dictionary = world.campaign.get("financial_days",{})
	for date: int in ledger:
		if date < start or date > world.day:
			continue
		for principal: int in ledger[date]:
			if not world.oversees(principal):
				continue
			for entry: Dictionary in ledger[date][principal].values():
				var row: Dictionary = assets.get_or_add(entry.id,{"id":entry.id,"label":entry.label,"type":entry.type,"income":0,"expense":0,"net":0,"sales":0,"purchases":0,"lines":{},
					"capital_in":0,"capital_out":0,"dividends":0,"company_receipts":0,"company_distributions":0,"received_dividends":0})
				row.sales += entry.sales
				row.purchases += entry.purchases
				for category in entry.lines:
					var financing: bool = entry.lines[category].get("financing",false)
					var line: Dictionary = row.lines.get_or_add(category,{"income":0,"expense":0,"financing":financing})
					for key in ["income","expense"]:
						var value: int = entry.lines[category][key]
						line[key] += value
						if financing:
							var flow := "capital_in" if key == "income" else "capital_out"
							if category == "分红":
								flow = "dividends"
							elif category == "股息到账":
								flow = "received_dividends"
							elif category == "公司派息":
								flow = "company_distributions"
							elif category == "公司收到站点股息":
								flow = "company_receipts"
							row[flow] += value
							result[flow] += value
							continue
						row[key] += value
						result[row.type][key] += value
						result[key] += value
				row.net = row.income - row.expense
	for key in ["ship","station","company"]:
		result[key].net = result[key].income - result[key].expense
	result.net = result.income - result.expense
	result.assets = assets.values()
	result.assets.sort_custom(func(a,b): return a.id < b.id)
	return result

static func company_report(world, firm_id: int, days: int = 30) -> Dictionary:
	var start := maxi(0,world.day-clampi(days,1,RETENTION)+1)
	var out := {"from_day": start, "through_day": world.day, "income": 0, "expense": 0, "net": 0,
		"ship": {"income": 0, "expense": 0, "net": 0}, "station": {"income": 0, "expense": 0, "net": 0},
		"company": {"income": 0, "expense": 0, "net": 0}, "capital_in": 0, "capital_out": 0, "dividends": 0,
		"company_receipts": 0, "company_distributions": 0, "received_dividends": 0, "assets": [], "categories": {}}
	if firm_id <= 0:
		return out
	var assets := {}
	var ledger: Dictionary = world.campaign.get("financial_days",{})
	for date: int in ledger:
		if date < start or date > world.day:
			continue
		for principal: int in ledger[date]:
			if not world.controls_person(principal):
				continue
			for entry: Dictionary in ledger[date][principal].values():
				var belongs := false
				if entry.type == "company" and (int(entry.id) == firm_id or int(entry.id) == -firm_id):
					belongs = true
				elif entry.has("firm"):
					belongs = int(entry.firm) == firm_id
				elif entry.type == "ship":
					belongs = world.ships.has(entry.id) and int(world.ships[entry.id].get("firm", 0)) == firm_id
				elif entry.type == "station":
					belongs = world.ports.has(entry.id) and int(world.ports[entry.id].get("firm", 0)) == firm_id
				if not belongs:
					continue
				var row: Dictionary = assets.get_or_add(entry.id,{"id":entry.id,"label":entry.label,"type":entry.type,"income":0,"expense":0,"net":0,"sales":0,"purchases":0,"lines":{},
					"capital_in":0,"capital_out":0,"dividends":0,"company_receipts":0,"company_distributions":0,"received_dividends":0})
				row.sales += entry.sales
				row.purchases += entry.purchases
				for category in entry.lines:
					var financing: bool = entry.lines[category].get("financing",false)
					var line: Dictionary = row.lines.get_or_add(category,{"income":0,"expense":0,"financing":financing})
					for key in ["income","expense"]:
						var value: int = entry.lines[category][key]
						line[key] += value
						if financing:
							var flow := "capital_in" if key == "income" else "capital_out"
							if category == "分红":
								flow = "dividends"
							elif category == "股息到账":
								flow = "received_dividends"
							elif category == "公司派息":
								flow = "company_distributions"
							elif category == "公司收到站点股息":
								flow = "company_receipts"
							row[flow] += value
							out[flow] += value
							continue
						row[key] += value
						if out.has(row.type):
							out[row.type][key] += value
						out[key] += value
						var cat_line: Dictionary = out.categories.get_or_add(category, {"income": 0, "expense": 0})
						cat_line[key] += value
				row.net = row.income - row.expense
	for key in ["ship", "station", "company"]:
		out[key].net = out[key].income - out[key].expense
	out.net = out.income - out.expense
	out.assets = assets.values()
	out.assets.sort_custom(func(a,b): return a.id < b.id)
	return out
