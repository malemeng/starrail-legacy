extends SceneTree

const World = preload("res://world.gd")
const Economy = preload("res://economy.gd")
const Area = Economy.OperatingArea
const Industry = Economy.Industry
var checks := 0
var failures := 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ",label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var world := World.new()
	world.new_game({"seed":"fixed-homeport","systems":12,"factions":3})
	var home: Dictionary = world.ports[world.ride().dock]
	var other: Dictionary = world.ports[world.systems[1].ports[0]]
	var local: Dictionary = world.ports[world.systems[0].planets[0].port_id]
	var worker := world.random_person(world.NEUTRAL,home.id)
	var ship: Dictionary = world.ships[world.ship(1,world.player,worker,world.NEUTRAL,0,home.pos,home.id)]
	world.active().wallet += 2000
	world.people[worker].employer = world.player
	world.mark_seen(1)
	for p: Dictionary in world.ports.values():
		p.exports = []
		p.imports = []
	for region: Dictionary in world.systems:
		region.ore = 0
	other.stock[0] = 0
	home.stock[0] = 200
	home.exports = [0]
	other.imports = [0]
	check(Economy.assign(world,ship.id,worker,"自动贸易") and Area.settings(world,ship).port == home.id,"enabling automatic trade anchors the ship at its actual base")
	check(Area.configure(world,ship.id,home.id,0) and Area.coverage(world,ship).keys() == [0] and Economy.trade_plan(world,ship).is_empty(),"a same-system trader declines the only profitable sale across one jump")
	check(Area.configure(world,ship.id,home.id,1) and Economy.trade_plan(world,ship).get("target",0) == other.id,"one jump unlocks a profitable route without expanding the hold")
	check_private_trade(world,ship,home,other)
	world.berth(ship,other.id)
	check(Area.settings(world,ship).port == home.id and Area.settings(world,ship).system == 0,"landing at another market never moves the home port")
	var reachable := Economy.reachable_systems(world,0,1,[])
	var far: Dictionary = {}
	for p: Dictionary in world.ports.values():
		if not reachable.has(p.system):
			far = p
			break
	check(not far.is_empty() and Economy.trip_plan(world,ship,1,ship.pos,false,far).is_empty(),"an automatic voyage cannot target an out-of-area system")
	world.berth(ship,home.id)
	ship.job.merge({"source":home.id,"target":other.id,"ware":0,"phase":0},true)
	check(Economy.reserve(world,ship,home,other,0,3) and Economy.exchange(world,ship,home,0,3),"confirmed freight physically loads before a radius change")
	ship.job.phase = 1
	check(Area.configure(world,ship.id,home.id,0) and Area.settings(world,ship).jumps == 1 and ship.next_operating_area.jumps == 0 and other.inbound.has(ship.id),"shrinking the radius preserves the existing freight and its delivery booking")
	world.berth(ship,other.id)
	Economy.step_ship(world,ship)
	Economy.step_ship(world,ship)
	check(ship.cargo[0] == 0 and not other.inbound.has(ship.id) and Area.settings(world,ship).jumps == 0 and not ship.has("next_operating_area"),"after delivering the reserved cargo the next decision uses the new fixed radius")
	world.systems[1].ore = 200
	local.modules.append(Industry.Module.REFINERY)
	check(Economy.assign(world,ship.id,worker,"自动采矿") and Economy.mining_plan(world,ship).is_empty(),"mining checks both the extraction and sale systems against the home radius")
	check(Area.configure(world,ship.id,home.id,1) and not Economy.mining_plan(world,ship).is_empty(),"a mine within one safe jump becomes available")
	check_private_mining(world,ship.id)
	home.owner = world.player
	check(Economy.assign_station_duty(world,ship.id,home.id,"站属采矿") and not Area.configure(world,ship.id,other.id,1),"station-owned work uses the assigned port as its center")
	check(Area.configure(world,ship.id,home.id,0) and Economy.station_mining_plan(world,ship,home).is_empty(),"station miners also honor a same-system restriction")
	var restored := World.new()
	check(restored.load_state(world.snapshot()) and Area.settings(restored,restored.ships[ship.id]) == Area.settings(world,ship),"operating radius and home port survive a campaign reload")
	check(not Area.configure(world,ship.id,home.id,-1) and not Area.configure(world,ship.id,home.id,int(Industry.RULES.operating_area.maximum_jumps)+1),"invalid work radii cannot change the policy")
	print("Automatic trade and mining ranges ",checks-failures,"/",checks)
	quit(1 if failures else 0)

func check_private_mining(baseline: World, ship_id: int) -> void:
	var world := World.new()
	if not world.load_state(baseline.snapshot()):
		check(false,"can resume a private mining assignment")
		return
	var ship: Dictionary = world.ships[ship_id]
	var available: int = world.systems[1].ore
	var consumed := 0.0
	for day in 500:
		if not ship.travel.is_empty():
			var before: float = ship.fuel
			Economy.fly_leg(world,ship,world.ports[ship.travel.port],1.0)
			consumed += before - float(ship.fuel)
		elif day % 6 == 0:
			Economy.step_ship(world,ship)
		if ship.has("last_trade"):
			break
	var sale: Dictionary = ship.get("last_trade",{})
	if sale.is_empty():
		check(false,"a private miner harvests, flies to the refinery and records its sale")
		return
	check(sale.kind == "采矿" and sale.purchase == 0 and sale.quantity == available-int(world.systems[1].ore), "self-mined ore has zero purchase cost and records the quantity physically mined")
	check(sale.sales > 0 and is_equal_approx(sale.fuel,consumed) and sale.profit == sale.sales+sale.subsidy-ceili(consumed) and ship.cargo[0] == 0, "mining profit uses sale proceeds and fuel burned")

func check_private_trade(baseline: World, original: Dictionary, origin: Dictionary, destination: Dictionary) -> void:
	var world := World.new()
	if not world.load_state(baseline.snapshot()):
		check(false,"can reproduce the private ship's actual starting state")
		return
	var ship: Dictionary = world.ships[original.id]
	var sender: Dictionary = world.ports[origin.id]
	var receiver: Dictionary = world.ports[destination.id]
	var wallet: int = world.active().wallet
	world.active().wallet = 0
	Economy.step_ship(world,ship)
	check(Economy.Diagnostics.status(world,ship).contains("资金") and ship.job.retry_day > world.day,"idle private ship explains insufficient funds and its next search date")
	world.active().wallet = wallet
	check(Economy.retry_auto_trade(world,ship.id) and not Economy.retry_auto_trade(world,ship.id) and world.active().wallet == wallet,"retry once without charging, moving cargo or advancing the clock")
	Economy.step_ship(world,ship)
	var qty: int = ship.cargo[0]
	if qty <= 0 or not ship.job.has("trade_book"):
		check(false,"a new private order loads a real purchased lot")
		return
	var purchase := wallet - int(world.active().wallet)
	check(not Economy.retry_auto_trade(world,ship.id) and ship.job.trade_book.purchase == purchase,"booked cargo keeps the settled purchase cost and rejects duplicate searches")
	Economy.step_ship(world,ship)
	var mid_trip := World.new()
	if not mid_trip.load_state(world.snapshot()):
		check(false,"can save and resume an active trade")
		return
	world = mid_trip
	ship = world.ships[original.id]
	receiver = world.ports[destination.id]
	var old_save := World.new()
	old_save.load_state(world.snapshot())
	old_save.ships[ship.id].job.erase("trade_book")
	var initial_fuel: float = ship.fuel
	for day in 100:
		if ship.travel.is_empty():
			break
		Economy.fly_leg(world,ship,receiver,1.0)
	var actual_fuel: float = initial_fuel - ship.fuel
	var before_sale: int = world.active().wallet
	Economy.step_ship(world,ship)
	var receipt: Dictionary = ship.get("last_trade",{})
	if receipt.is_empty():
		check(false,"delivery completes the order receipt")
		return
	check(receipt.ship == ship.id and receipt.source == sender.id and receipt.target == receiver.id and receipt.quantity == qty and ship.cargo[0] == 0,"receipt identifies the ship and physical delivery")
	check(receipt.purchase == purchase and receipt.sales + receipt.subsidy == world.active().wallet - before_sale and is_equal_approx(receipt.fuel,actual_fuel),"invoice uses actual traded cash and fuel burned")
	check(receipt.profit == receipt.sales + receipt.subsidy - purchase - ceili(actual_fuel) and receipt.profit > 0 and ship.first_profitable_trade == receipt,"first profitable delivery uses voyage margin")
	var stored := World.new()
	check(stored.load_state(world.snapshot()) and stored.ships[ship.id].last_trade == receipt and stored.ships[ship.id].first_profitable_trade == receipt,"completed receipt and first profitable trip survive reload")
	var legacy: Dictionary = old_save.ships[ship.id]
	old_save.berth(legacy,destination.id)
	legacy.travel = {}
	Economy.step_ship(old_save,legacy)
	check(legacy.cargo[0] == 0 and not legacy.has("last_trade"),"legacy cargo still settles without inventing a purchase cost")
