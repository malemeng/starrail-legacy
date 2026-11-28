extends SceneTree

const World = preload("res://world.gd")
const Economy = preload("res://economy.gd")
const Hulls = preload("res://hull_catalog.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const FreightNotice = preload("res://scripts/economy/freight_notice.gd")
const StationDividends = preload("res://scripts/economy/station_dividends.gd")
const Politics = preload("res://politics.gd")
const Crises = preload("res://scripts/campaign/crises.gd")
const Game = preload("res://game.tscn")
const Agent = preload("res://agent_bridge.gd")

var checks := 0
var failures := 0

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)

func _initialize() -> void:
	call_deferred("run_all")

func make_world(seed_text: String = "progression-mechanics") -> World:
	var world := World.new()
	world.new_game({"seed": seed_text, "systems": 14, "factions": 3, "avatar": {"name": "测航舰长", "noble": false}})
	return world

func test_charter_financing() -> void:
	var world := make_world("charter-financing")
	var actor: Dictionary = world.active()
	var ship: Dictionary = world.ride()
	var home_id: int = int(ship.dock)
	var home: Dictionary = world.ports[home_id]

	var q0 := Economy.charter_quote(world, ship.id)
	var expected_deposit := ceili(float(q0.price) * float(Industry.RULES.ship_market.charter_deposit_share))
	expect(not q0.financed and q0.price > 0 and q0.locked_price == q0.price and q0.remaining == q0.price,
		"unfinanced charter quote reports full buyout as locked_price and remaining")
	expect(q0.deposit == expected_deposit and expected_deposit > 0 and expected_deposit < q0.price,
		"charter deposit equals 30% ceiling of buyout price")

	# Boundary: insufficient wallet for deposit
	actor.wallet = q0.deposit - 1
	var q_poor := Economy.charter_quote(world, ship.id)
	expect(not q_poor.can_deposit and not Economy.pay_charter_deposit(world, ship.id),
		"deposit rejected when wallet is 1 credit short")
	expect(actor.wallet == q0.deposit - 1 and not ship.charter.has("locked_price"),
		"failed deposit leaves wallet and charter untouched")

	# Boundary: undocked cannot pay deposit
	actor.wallet = q0.deposit + 500
	world.depart(ship)
	var q_away := Economy.charter_quote(world, ship.id)
	expect(not q_away.can_deposit and q_away.reason == "人和船都须在登记港" and not Economy.pay_charter_deposit(world, ship.id),
		"deposit rejected when ship is not berthed at registry port")
	world.berth(ship, home_id)

	# Boundary: mismatched expected_deposit
	expect(not Economy.pay_charter_deposit(world, ship.id, q0.deposit + 1),
		"deposit rejected when expected_deposit mismatches quoted deposit")

	# Positive: pay 30% deposit to lock buyout price
	var treasury_before: int = int(home.treasury)
	var day_signed: int = world.day
	var wallet_before: int = actor.wallet
	expect(Economy.pay_charter_deposit(world, ship.id, q0.deposit),
		"paying exact charter deposit succeeds at registry")
	expect(actor.wallet == wallet_before - q0.deposit and int(home.treasury) == treasury_before + q0.deposit,
		"deposit transfers credits from player wallet to registry treasury")

	var q1 := Economy.charter_quote(world, ship.id)
	var expected_rem: int = q0.price - q0.deposit
	var expected_fee := maxi(1, ceili(float(expected_rem) * float(Industry.RULES.ship_market.charter_monthly_fee_rate)))
	expect(q1.financed and q1.locked_price == q0.price and q1.paid == q0.deposit and q1.remaining == expected_rem and q1.price == expected_rem,
		"financed quote locks buyout price and tracks paid/remaining balance")
	expect(q1.deposit == 0 and not q1.can_deposit and q1.monthly_fee == expected_fee and q1.next_fee_day == day_signed + 30 and q1.arrears == 0,
		"financed quote exposes 3% monthly fee, 30-day due date, and zero arrears")
	expect(not Economy.pay_charter_deposit(world, ship.id),
		"second deposit call is rejected once charter is financed")

	# Price lock invariance: spike local shipyard material costs
	home.stock[Industry.Ware.ALLOY] = 0
	home.stock[Industry.Ware.HULL_PARTS] = 0
	home.stock[Industry.Ware.ELECTRONICS] = 0
	var q_spiked := Economy.charter_quote(world, ship.id)
	expect(q_spiked.replacement_price > q0.replacement_price and q_spiked.locked_price == q0.price and q_spiked.remaining == expected_rem,
		"locked charter price and remaining balance stay immune to shipyard price spikes")

	# Installment boundaries
	expect(Economy.pay_charter_installment(world, ship.id, 0) == 0 and Economy.pay_charter_installment(world, ship.id, -50) == 0,
		"non-positive installment amounts are rejected")
	world.depart(ship)
	expect(Economy.pay_charter_installment(world, ship.id, 200) == 0,
		"installment rejected when away from registry port")
	world.berth(ship, home_id)
	actor.wallet = 0
	expect(Economy.pay_charter_installment(world, ship.id, 200) == 0,
		"installment rejected when wallet is empty")

	# Positive partial installment & wallet cap
	actor.wallet = 800
	var paid1 := Economy.pay_charter_installment(world, ship.id, 500)
	expect(paid1 == 500 and actor.wallet == 300 and int(ship.charter.remaining) == expected_rem - 500 and int(ship.charter.paid) == q0.deposit + 500,
		"partial installment deducts exact requested amount and updates paid/remaining")
	expect(ship.owner == 0 and ship.has("charter"),
		"partial installment keeps hull under charter until paid in full")
	var paid2 := Economy.pay_charter_installment(world, ship.id, 1000)
	expect(paid2 == 300 and actor.wallet == 0 and int(ship.charter.remaining) == expected_rem - 800,
		"installment caps payment at available wallet balance")

	# Monthly 3% financing fee: no charge before day 30, charged on day 30 when solvent
	var rem_before_fee: int = int(ship.charter.remaining)
	var fee1 := maxi(1, ceili(float(rem_before_fee) * 0.03))
	actor.wallet = fee1
	world.tick(29)
	expect(actor.wallet == fee1 and int(ship.charter.remaining) == rem_before_fee and int(ship.charter.arrears) == 0,
		"financing fee is not charged before the 30-day period elapses")
	var port_cash_before_fee: int = int(home.treasury)
	world.tick(1)
	expect(actor.wallet == 0 and int(ship.charter.remaining) == rem_before_fee and int(ship.charter.arrears) == 0,
		"solvent monthly financing fee deducts 3% from wallet without raising principal")
	expect(int(home.treasury) >= port_cash_before_fee and int(ship.charter.next_fee_day) == world.day + 30,
		"paid monthly financing fee advances next_fee_day by 30 days")

	# Monthly 3% financing fee: insolvent rolls fee into remaining & arrears
	actor.wallet = fee1 - 1
	world.tick(30)
	expect(actor.wallet == fee1 - 1 and int(ship.charter.remaining) == rem_before_fee + fee1 and int(ship.charter.arrears) == fee1,
		"insolvent monthly financing fee rolls into remaining principal and arrears")
	expect(int(ship.charter.next_fee_day) == world.day + 30,
		"rolled-over financing fee still schedules next_fee_day 30 days later")

	# Save/load consistency of financed charter
	var snap: Dictionary = world.snapshot()
	var loaded := World.new()
	expect(loaded.load_state(snap), "world snapshot with financed charter loads cleanly")
	var q_orig := Economy.charter_quote(world, ship.id)
	var q_load := Economy.charter_quote(loaded, ship.id)
	expect(q_load.financed == q_orig.financed and q_load.locked_price == q_orig.locked_price and q_load.paid == q_orig.paid
		and q_load.remaining == q_orig.remaining and q_load.next_fee_day == q_orig.next_fee_day and q_load.arrears == q_orig.arrears,
		"financed charter fields (locked_price, paid, remaining, next_fee_day, arrears) survive save/load")

	# Final payoff via overpay installment transfers title cleanly without overcharging
	var rem_final: int = int(ship.charter.remaining)
	actor.wallet = rem_final + 450
	var paid_final := Economy.pay_charter_installment(world, ship.id, rem_final + 450)
	expect(paid_final == rem_final and actor.wallet == 450 and ship.owner == world.player and not ship.has("charter"),
		"overpaying final installment charges only remaining balance and transfers ownership")
	expect(Economy.pay_charter_installment(world, ship.id, 100) == 0,
		"installment returns 0 after hull is already owned")

func test_charter_bridge_actions() -> void:
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	var api := Agent.new()
	api.game = game
	var launch := api.dispatch("new_game", {"seed": "charter-bridge", "name": "分期舰长"})
	expect(launch.ok, "agent_bridge launches game for charter financing test")
	var world: World = game.world
	var ship: Dictionary = world.ride()
	var q0 := Economy.charter_quote(world, ship.id)
	world.active().wallet = q0.price + 500

	var bad_dep := api.dispatch("pay_charter_deposit", {"ship": ship.id, "expected_deposit": q0.deposit + 99})
	expect(not bad_dep.ok and bad_dep.error == "charter_deposit_rejected",
		"agent_bridge pay_charter_deposit rejects mismatched expected_deposit")
	var ok_dep := api.dispatch("pay_charter_deposit", {"ship": ship.id, "expected_deposit": q0.deposit})
	expect(ok_dep.ok and ok_dep.result.charter.financed and int(ok_dep.result.charter.paid) == q0.deposit,
		"agent_bridge pay_charter_deposit locks charter and returns updated quote")

	var bad_inst := api.dispatch("pay_charter_installment", {"ship": ship.id, "amount": 0})
	expect(not bad_inst.ok and bad_inst.error == "charter_installment_rejected",
		"agent_bridge pay_charter_installment rejects zero amount")
	var ok_inst := api.dispatch("pay_charter_installment", {"ship": ship.id, "amount": 400})
	var rem_after_inst: int = q0.price - q0.deposit - 400
	expect(ok_inst.ok and int(ok_inst.result.paid) == 400 and int(ok_inst.result.charter.remaining) == rem_after_inst,
		"agent_bridge pay_charter_installment deducts installment and returns updated quote")

	# Mid-installment lump-sum buyout pays exact remaining balance and transfers ownership
	var bad_buyout := api.dispatch("buyout_charter", {"ship": ship.id, "expected_price": rem_after_inst + 1})
	expect(not bad_buyout.ok and bad_buyout.error == "charter_buyout_rejected",
		"mid-installment buyout_charter rejects mismatched expected_price")
	var wallet_before_buyout: int = int(world.active().wallet)
	var ok_buyout := api.dispatch("buyout_charter", {"ship": ship.id, "expected_price": rem_after_inst})
	expect(ok_buyout.ok and int(world.active().wallet) == wallet_before_buyout - rem_after_inst and int(ship.owner) == world.player and not ship.has("charter"),
		"mid-installment lump-sum buyout pays remaining balance and transfers ship title")

	game.free()

func setup_stackable_freight_ports(world: World) -> Dictionary:
	var ship: Dictionary = world.ride()
	var source: Dictionary = world.ports[ship.dock]
	var dest_a: Dictionary = {}
	var dest_b: Dictionary = {}
	for port: Dictionary in world.ports.values():
		if port.id == source.id or port.build > 0:
			continue
		if not Economy.allowed(world, ship, port):
			continue
		if dest_a.is_empty():
			dest_a = port
		elif port.system == dest_a.system and port.id != dest_a.id:
			dest_b = port
			break
	# Ensure source exports ORE (0) and SILICON (2) with ample stock and fuel, and dest_a imports both with deficit & cash
	for w: int in [Industry.Ware.ORE, Industry.Ware.SILICON]:
		if w not in source.exports:
			source.exports.append(w)
		source.stock[w] = 120
		if w not in dest_a.imports:
			dest_a.imports.append(w)
		dest_a.stock[w] = 0
		dest_a.inbound.clear()
	source.stock[Industry.Ware.FUEL] = 150
	dest_a.treasury = 60000
	if not dest_b.is_empty():
		if Industry.Ware.WATER not in source.exports:
			source.exports.append(Industry.Ware.WATER)
		source.stock[Industry.Ware.WATER] = 120
		if Industry.Ware.WATER not in dest_b.imports:
			dest_b.imports.append(Industry.Ware.WATER)
		dest_b.stock[Industry.Ware.WATER] = 0
		dest_b.inbound.clear()
		dest_b.treasury = 60000
	world.active().wallet = 20000
	ship.fuel = 100.0
	return {"source": source, "dest_a": dest_a, "dest_b": dest_b}

func test_freight_stacking_and_bridge() -> void:
	# 1. target_lot_size scaling & clamping
	var w_lot := make_world("freight-lot-scale")
	var starter: Dictionary = w_lot.ride()
	var cap_starter: int = int(w_lot.HULL_CARGO[starter.kind])
	var expected_starter := clampi(roundi(float(cap_starter) * 0.55), 8, 24)
	expect(FreightNotice.target_lot_size(w_lot, starter) == expected_starter,
		"target_lot_size scales starter ship cargo by cargo_fraction (0.55)")
	var big_kind := -1
	for k in w_lot.HULL_CARGO.size():
		if int(w_lot.HULL_CARGO[k]) >= 60:
			big_kind = k
			break
	if big_kind >= 0:
		var big_ship := {"kind": big_kind}
		expect(FreightNotice.target_lot_size(w_lot, big_ship) == 24,
			"target_lot_size clamps large freighter lot to max_lot_size (24)")
		expect(FreightNotice.target_lot_size(w_lot, big_ship, 10) == 10,
			"target_lot_size respects free_cap when stacking")

	# 2. Full stacking workflow via agent_bridge + direct FreightNotice API
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	var api := Agent.new()
	api.game = game
	expect(api.dispatch("new_game", {"seed": "freight-stacking", "name": "叠单货商"}).ok,
		"agent_bridge launches game for freight stacking test")
	var world: World = game.world
	var ship: Dictionary = world.ride()
	# Give ship a larger cargo hull so two stacked lots easily fit
	for k in world.HULL_CARGO.size():
		if int(world.HULL_CARGO[k]) >= 40:
			ship.kind = k
			break
	var env := setup_stackable_freight_ports(world)
	var source: Dictionary = env.source
	var dest_a: Dictionary = env.dest_a

	expect(FreightNotice.can_stack(world) and FreightNotice.active_list(world).is_empty(),
		"fresh captain has no active freight notices and can_stack is true")
	var first_query := api.dispatch("freight_offer", {})
	var first_offers: Array = first_query.get("result", {}).get("offers", [])
	expect(first_query.ok and first_query.result.has("offer") and first_query.result.has("offers") and first_offers.size() >= 2,
		"agent_bridge freight_offer returns both primary offer and offers list")

	# Find an offer targeting dest_a
	var order1 := {}
	for candidate: Dictionary in first_offers:
		if int(candidate.target) == dest_a.id:
			order1 = candidate
			break
	expect(not order1.is_empty(), "ranked offers include target port dest_a")

	# Tampered offer rejected
	var tampered := order1.duplicate()
	tampered.fee = int(order1.fee) + 100
	var bad_accept := api.dispatch("accept_freight", {"offer": tampered})
	expect(not bad_accept.ok and bad_accept.error == "freight_offer_changed",
		"agent_bridge accept_freight rejects tampered offer fields")

	# Accept 1st offer
	var acc1 := api.dispatch("accept_freight", {"offer": order1})
	expect(acc1.ok and int(acc1.result.active_count) == 1 and FreightNotice.active_list(world).size() == 1 and FreightNotice.can_stack(world),
		"accepting 1st freight notice leaves room for stacking a 2nd")

	# Query 2nd offers: all must be same system as dest_a and not duplicate (target, ware)
	var second_query := api.dispatch("freight_offer", {})
	var second_offers: Array = second_query.get("result", {}).get("offers", [])
	expect(second_query.ok and second_offers.size() >= 1,
		"stackable 2nd offers are available in the same destination system")
	var all_same_dir := true
	var no_dup := true
	for candidate: Dictionary in second_offers:
		var cand_port: Dictionary = world.ports[int(candidate.target)]
		if int(cand_port.system) != int(dest_a.system):
			all_same_dir = false
		if int(candidate.target) == int(order1.target) and int(candidate.ware) == int(order1.ware):
			no_dup = false
	expect(all_same_dir and no_dup,
		"all stackable 2nd offers share the primary destination system and exclude duplicate (target, ware)")

	# Pick a 2nd offer targeting the same port dest_a (which should also sort first due to same_port priority)
	var order2: Dictionary = second_offers[0]
	expect(int(order2.target) == dest_a.id and int(order2.ware) != int(order1.ware),
		"same-port stackable offer sorts first with a distinct ware")
	var acc2 := api.dispatch("accept_freight", {"offer": order2})
	expect(acc2.ok and int(acc2.result.active_count) == 2 and FreightNotice.active_list(world).size() == 2,
		"accepting 2nd freight notice stacks it onto active_list")
	expect(not FreightNotice.can_stack(world) and FreightNotice.offers(world, source).is_empty(),
		"once max_stacked (2) is reached, can_stack is false and offers() returns empty")
	expect(not FreightNotice.accept(world, order2),
		"accept() rejects a 3rd notice when already at max_stacked")

	# Partial delivery: carry ONLY order2's ware, dock at dest_a, deliver order2 while order1 remains promoted
	ship.cargo.fill(0)
	ship.cargo[int(order2.ware)] = int(order2.quantity)
	world.depart(ship)
	ship.system = dest_a.system
	ship.pos = dest_a.pos
	world.berth(ship, dest_a.id)

	var chk_partial := FreightNotice.delivery_check(world, dest_a)
	expect(chk_partial.ok and chk_partial.get("ready", []) == [1],
		"delivery_check identifies only the ready stacked order when first order cargo is missing")
	var paid_partial := FreightNotice.deliver(world, dest_a)
	expect(paid_partial > 0 and FreightNotice.active_list(world).size() == 1 and int(FreightNotice.active_list(world)[0].ware) == int(order1.ware),
		"partial deliver settles only the ready order and keeps the unfinished order active")

	# Re-stack a 2nd order at dest_a? Better: return to source, re-stack 2nd order to dest_a, and deliver BOTH in one call
	world.depart(ship)
	ship.system = source.system
	ship.pos = source.pos
	world.berth(ship, source.id)
	dest_a.stock[int(order2.ware)] = 0
	var restack_list := FreightNotice.offers(world, source)
	expect(not restack_list.is_empty() and FreightNotice.accept(world, restack_list[0]),
		"can re-stack a 2nd order after partial settlement")
	var active_pair := FreightNotice.active_list(world)
	expect(active_pair.size() == 2, "two orders active for simultaneous delivery")
	var target_both_id: int = int(active_pair[0].target)
	if int(active_pair[1].target) == target_both_id:
		ship.cargo.fill(0)
		for ord: Dictionary in active_pair:
			ship.cargo[int(ord.ware)] += int(ord.quantity)
		world.depart(ship)
		var dest_both: Dictionary = world.ports[target_both_id]
		ship.system = dest_both.system
		ship.pos = dest_both.pos
		world.berth(ship, target_both_id)
		var chk_both := FreightNotice.delivery_check(world, dest_both)
		expect(chk_both.ok and chk_both.get("ready", []).size() == 2,
			"delivery_check marks both stacked orders ready when cargo for both is aboard")
		var paid_both := FreightNotice.deliver(world, dest_both)
		expect(paid_both > 0 and FreightNotice.active_list(world).is_empty() and not world.contracts.has(world.player),
			"single deliver call settles both stacked orders and clears contracts")

	# Non-freight contract blocks stacking
	world.contracts[world.player] = {"type": 1, "target": dest_a.id}
	expect(FreightNotice.active_list(world).is_empty() and not FreightNotice.can_stack(world),
		"non-freight contract yields empty active_list and disables freight stacking")

	game.free()

func test_dividend_blocked_reasons() -> void:
	var world := make_world("dividend-reasons")
	var port: Dictionary = {}
	for candidate: Dictionary in world.ports.values():
		if int(candidate.build) == 0 and not candidate.get("landing_only", false) and world.factions.has(int(candidate.flag)):
			port = candidate
			break
	expect(not port.is_empty(), "found an eligible faction station for dividend blocked_reason tests")
	var period: int = int(Industry.RULES.dividends.period_days)

	# 1. Not eligible (under construction)
	port.build = 5
	var s_inelig := StationDividends.statement(world, port)
	expect(s_inelig.payable == 0 and "不可分红" in s_inelig.blocked_reason,
		"dividend blocked_reason explains ineligible / under-construction station")
	port.build = 0

	# 2. Before next eligible day
	port.last_dividend_day = world.day
	port.operating_profit = 5000
	port.treasury = 50000
	port.dividend_policy = {"percent": 50, "reserve": 1000}
	var s_early := StationDividends.statement(world, port)
	expect(s_early.payable == 0 and "未到分红日" in s_early.blocked_reason and str(world.day + period) in s_early.blocked_reason,
		"dividend blocked_reason reports next eligible day when period has not elapsed")

	# Advance past period
	port.last_dividend_day = world.day - period

	# 3. Percent == 0
	port.dividend_policy = {"percent": 0, "reserve": 1000}
	var s_zero_pct := StationDividends.statement(world, port)
	expect(s_zero_pct.payable == 0 and "分红比例为 0%" in s_zero_pct.blocked_reason,
		"dividend blocked_reason explains 0% payout ratio")

	# 4. Retained operating profit <= 0
	port.dividend_policy = {"percent": 50, "reserve": 1000}
	port.operating_profit = 0
	var s_no_profit := StationDividends.statement(world, port)
	expect(s_no_profit.payable == 0 and "未分配经营净收益不足" in s_no_profit.blocked_reason,
		"dividend blocked_reason explains zero/negative operating profit")

	# 5. Available <= reserve
	port.operating_profit = 5000
	var avail_now: int = int(world.Treasury.available(port))
	port.dividend_policy = {"percent": 50, "reserve": avail_now + 100}
	var s_reserve := StationDividends.statement(world, port)
	expect(s_reserve.payable == 0 and "可用资金扣除留存后不足" in s_reserve.blocked_reason,
		"dividend blocked_reason explains available cash below reserve")

	# 6. Rounded payout < 1 credit (e.g. retained = 1, percent = 10 -> 1 * 10 / 100 == 0)
	port.operating_profit = 1
	port.dividend_policy = {"percent": 10, "reserve": 0}
	var s_tiny := StationDividends.statement(world, port)
	expect(s_tiny.payable == 0 and "不足 ¢1" in s_tiny.blocked_reason,
		"dividend blocked_reason explains sub-1-credit rounded payout")

	# 7. Payable > 0 -> blocked_reason is empty
	port.operating_profit = 2000
	port.dividend_policy = {"percent": 50, "reserve": 0}
	var s_ok := StationDividends.statement(world, port)
	expect(s_ok.payable > 0 and s_ok.blocked_reason == "",
		"dividend blocked_reason is empty when dividend is payable")

	# 8. Company statement also populates blocked_reason
	if not world.firms.is_empty():
		var firm_id: int = world.firms.keys()[0]
		var firm: Dictionary = world.firms[firm_id]
		firm.last_dividend_day = world.day - period
		firm.operating_profit = 0
		firm.treasury = 10000
		firm.dividend_policy = {"percent": 50, "reserve": 0}
		var cs_blocked := StationDividends.company_statement(world, firm_id)
		expect(cs_blocked.payable == 0 and "未分配经营净收益不足" in cs_blocked.blocked_reason,
			"company_statement reports blocked_reason when operating profit is zero")
		firm.operating_profit = 1000
		var cs_ok := StationDividends.company_statement(world, firm_id)
		expect(cs_ok.payable > 0 and cs_ok.blocked_reason == "",
			"company_statement clears blocked_reason when company dividend is payable")

func test_manager_rejection_and_bridge() -> void:
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	var api := Agent.new()
	api.game = game
	expect(api.dispatch("new_game", {"seed": "manager-reject", "name": "应聘站长"}).ok,
		"agent_bridge launches game for manager rejection test")
	var world: World = game.world
	var actor: Dictionary = world.active()
	var ship: Dictionary = world.ride()

	# Find a faction-owned completed port not managed by its faction leader
	var target_port: Dictionary = {}
	var leader_port: Dictionary = {}
	for port: Dictionary in world.ports.values():
		if port.build != 0 or int(port.flag) < 0 or not world.factions.get(int(port.flag), {}).get("alive", false):
			continue
		var leader_id: int = int(world.factions[int(port.flag)].leader)
		if int(port.manager) == leader_id and leader_port.is_empty():
			leader_port = port
		elif int(port.manager) != leader_id and target_port.is_empty():
			target_port = port
	expect(not target_port.is_empty(), "found a faction station eligible for manager application tests")
	var flag: int = int(target_port.flag)
	var leader_id: int = int(world.factions[flag].leader)

	# 1. Under construction
	target_port.build = 3
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "当前站点不可受雇出任站长。",
		"manager_rejection blocks under-construction station")
	target_port.build = 0

	# 2. Neutral / no living faction
	var saved_flag: int = target_port.flag
	target_port.flag = world.NEUTRAL
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "该站无所属存续阵营，无法受雇。",
		"manager_rejection blocks neutral station")
	target_port.flag = saved_flag

	# 3. Not a member of the station's faction (also verify via agent_bridge)
	actor.flag = world.NEUTRAL
	var rej_faction := Politics.manager_rejection(world, world.player, target_port.id)
	expect("需先加入" in rej_faction and world.flag_name(flag) in rej_faction,
		"manager_rejection requires joining the station's faction first")
	var br_rej := api.dispatch("apply_manager", {"port": target_port.id})
	expect(not br_rej.ok and br_rej.error == "apply_manager_rejected" and br_rej.detail == rej_faction,
		"agent_bridge apply_manager surfaces Politics.manager_rejection in detail")

	# 4. Player is faction leader
	actor.flag = flag
	world.factions[flag].leader = world.player
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "阵营领袖不可再受雇为单站站长。",
		"manager_rejection blocks faction leader from applying as station manager")
	world.factions[flag].leader = leader_id

	# 5. Low faction trust (<= -20)
	var trust_scores: Dictionary = actor.get_or_add("faction_trust", {})
	trust_scores[flag] = {"score": -20, "day": world.day, "change": -20, "reason": "test"}
	expect("信任度过低" in Politics.manager_rejection(world, world.player, target_port.id),
		"manager_rejection blocks applicant with faction trust <= -20")
	trust_scores[flag] = {"score": 20, "day": world.day, "change": 40, "reason": "test"}

	# 6. Station directly managed by faction leader
	var prev_mgr: int = int(target_port.manager)
	target_port.manager = leader_id
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "该站由阵营领袖直辖，不可顶替。",
		"manager_rejection blocks replacing faction leader's directly managed station")
	target_port.manager = prev_mgr

	# 7. Ship not docked at target port / locked in combat
	world.depart(ship)
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "需先在当前站点停靠并脱离交火才可下船任职。",
		"manager_rejection requires ship to be docked at target station")
	ship.system = target_port.system
	ship.pos = target_port.pos
	world.berth(ship, target_port.id)
	ship.locked = true
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "需先在当前站点停靠并脱离交火才可下船任职。",
		"manager_rejection blocks disembarking while ship is combat-locked")
	ship.locked = false

	# 8. Valid application succeeds via agent_bridge
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "",
		"manager_rejection returns empty string when all prerequisites are satisfied")
	var br_ok := api.dispatch("apply_manager", {"port": target_port.id})
	expect(br_ok.ok and int(target_port.manager) == world.player and int(actor.ship) == 0,
		"agent_bridge apply_manager appoints player as station manager and disembarks")
	expect(Politics.manager_rejection(world, world.player, target_port.id) == "" and Politics.employ_as_manager(world, world.player, target_port.id),
		"re-applying as existing manager remains idempotent")

	game.free()

func test_mining_fuel_days_and_crisis_heat() -> void:
	expect(int(Crises.rules.mining.threshold) == 48,
		"crisis_rules.json sets mining crisis threshold to 48")

	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	var api := Agent.new()
	api.game = game
	expect(api.dispatch("new_game", {"seed": "mining-heat", "name": "矿带勘探员"}).ok,
		"agent_bridge launches game for mining fuel/days/heat test")
	var world: World = game.world
	var ship: Dictionary = world.ride()

	# Pick a system with system_id >= 2 and ample ore (systems 0/1 are safe core systems excluded from mining_heat)
	var sys_id := -1
	for i in range(2, world.systems.size()):
		if int(world.systems[i].ore) >= 60:
			sys_id = i
			break
	expect(sys_id >= 0, "found system with >= 60 ore for mining test")
	var region: Dictionary = world.systems[sys_id]
	world.depart(ship)
	ship.layer = false
	ship.system = sys_id
	ship.pos = region.field
	ship.galpos = region.pos
	game.galaxy = false
	region.mining_heat = 0
	region.erase("mine_signal")
	region.erase("recovery_until")

	# 1. Insufficient fuel blocks mining without spending fuel or advancing days
	ship.fuel = 1.0
	var day0: int = world.day
	var ore0: int = int(region.ore)
	var cargo0: int = int(ship.cargo[0])
	var dry_res := api.dispatch("mine_or_salvage", {})
	expect(not dry_res.ok and dry_res.error == "nothing_collected" and "燃料不足" in dry_res.detail,
		"mining rejected with fuel warning when fuel < max(2.0, moved * 0.25)")
	expect(is_equal_approx(float(ship.fuel), 1.0) and world.day == day0 and int(region.ore) == ore0 and int(ship.cargo[0]) == cargo0,
		"rejected mining leaves fuel, day, ore, and cargo unchanged")

	# 2. Sufficient fuel mines ore, spends max(2.0, moved * 0.25) fuel, advances 2 days, raises mining_heat
	ship.fuel = 50.0
	var mine1 := api.dispatch("mine_or_salvage", {})
	var moved1: int = int(ship.cargo[0]) - cargo0
	var expected_fuel1 := maxf(2.0, float(moved1) * 0.25)
	expect(mine1.ok and moved1 > 0, "mining succeeds with sufficient fuel")
	expect(is_equal_approx(float(ship.fuel), 50.0 - expected_fuel1),
		"mining deducts max(2.0, moved * 0.25) fuel")
	expect(world.day == day0 + 2, "mining advances campaign clock by 2 days")
	expect(int(region.ore) == ore0 - moved1 and int(region.get("mining_heat", 0)) > 0,
		"mining depletes system ore and increments mining_heat")

	# 3. Repeated mining crosses threshold (48) -> high-risk notice and active mine_signal
	var guard := 0
	while int(region.get("mining_heat", 0)) < 48 and guard < 20:
		ship.cargo[0] = 0
		ship.fuel = 50.0
		if int(region.ore) < 20:
			region.ore = 60
		api.dispatch("mine_or_salvage", {})
		guard += 1
	expect(int(region.get("mining_heat", 0)) >= 48,
		"repeated mining pushes region mining_heat past threshold 48")
	expect("高危预警" in str(game.notice_text),
		"mining at >= 75% crisis heat displays high-risk warning notice")
	world.tick(6)
	expect(region.get("mine_signal", "") == "active",
		"exceeding mining threshold 48 activates region mine_signal on daily tick")

	game.free()

func test_successor_ship_rescue() -> void:
	var world := make_world("successor-rescue")
	var heir_id: int = world.random_person(world.NEUTRAL, world.ride().dock)
	var heir: Dictionary = world.people[heir_id]
	heir.wallet = 100
	heir.ship = 0
	world.succession = true
	expect(Politics.choose(world, heir_id), "switching to shipless successor via Politics.choose succeeds")
	var new_ship: Dictionary = world.ride()
	expect(not new_ship.is_empty() and int(new_ship.charter.get("operator", 0)) == heir_id and int(heir.wallet) == 500,
		"shipless successor receives a starter chartered ship and wallet top-up to 500")

	# Wealthy shipless successor receives starter charter without altering wallet above 500
	var rich_id: int = world.random_person(world.NEUTRAL, new_ship.dock)
	var rich: Dictionary = world.people[rich_id]
	rich.wallet = 1200
	rich.ship = 0
	world.succession = true
	expect(Politics.choose(world, rich_id), "switching to wealthy shipless successor succeeds")
	var rich_ship: Dictionary = world.ride()
	expect(not rich_ship.is_empty() and int(rich_ship.charter.get("operator", 0)) == rich_id and int(rich.wallet) == 1200,
		"wealthy shipless successor receives starter charter while keeping wallet untouched")

	# Successor who already owns a ship does not receive an extra rescue ship
	var owner_id: int = world.random_person(world.NEUTRAL, rich_ship.dock)
	var owner_person: Dictionary = world.people[owner_id]
	owner_person.wallet = 100
	var own_ship_id: int = world.ship(0, owner_id, owner_id, world.NEUTRAL, world.ports[rich_ship.dock].system, world.ports[rich_ship.dock].pos, rich_ship.dock)
	owner_person.ship = own_ship_id
	var ship_count_before: int = world.ships.size()
	world.succession = true
	expect(Politics.choose(world, owner_id) and world.ships.size() == ship_count_before and int(owner_person.wallet) == 100,
		"successor who already owns a playable ship does not receive a duplicate rescue ship or top-up")

func run_all() -> void:
	test_charter_financing()
	test_charter_bridge_actions()
	test_freight_stacking_and_bridge()
	test_dividend_blocked_reasons()
	test_manager_rejection_and_bridge()
	test_mining_fuel_days_and_crisis_heat()
	test_successor_ship_rescue()
	print("Progression mechanics %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
