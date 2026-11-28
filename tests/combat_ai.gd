extends SceneTree

const World = preload("res://world.gd")
const Battle = preload("res://combat.gd")
const Flight = preload("res://flight.gd")
const ShipAI = preload("res://scripts/battle/ship_ai.gd")
const Hulls = preload("res://hull_catalog.gd")
const Economy = preload("res://economy.gd")
const Industry = Economy.Industry
const Security = preload("res://scripts/economy/merchant_security.gd")

var checks := 0
var failures := 0

class DummyGame:
	extends RefCounted
	var world
	var selected_target := 0
	var speed := 1
	var autopilot := false
	var combat_tactic := 1
	var waypoint_live := false
	var galaxy := false
	var watch_ship_id := 0
	var audio = null
	func say(_msg: String) -> void:
		pass

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)

func _initialize() -> void:
	run.call_deferred()

func make_ship(world, ref: String, flag: int, pos: Vector2, heading: float = 0.0) -> Dictionary:
	var kind := Hulls.kind_for_reference(ref)
	var id: int = world.ship(kind, 0, 0, flag, 0, pos)
	var ship: Dictionary = world.ships[id]
	ship.heading = heading
	ship.locked = true
	Battle.ensure_state(ship)
	return ship

func run() -> void:
	test_broadside_and_carrier()
	test_turn_cost_and_fleet_coordination()
	test_safe_vent_and_fire_discipline()
	test_wings_ai()
	test_economy_ai()
	print("Combat & Economy AI %d/%d checks" % [checks - failures, checks])
	quit(1 if failures > 0 else 0)

func test_broadside_and_carrier() -> void:
	var world := World.new()
	world.new_game({"seed": "ai-broadside", "systems": 12, "factions": 3})
	world.ships.clear()
	var conquest := make_ship(world, "conquest", world.NEUTRAL, Vector2.ZERO, 0.0)
	var offset := ShipAI.optimal_facing_offset(conquest)
	check(absf(offset) > deg_to_rad(30.0), "Conquest broadside capital computes a broadside facing offset")
	var hammerhead := make_ship(world, "hammerhead", world.NEUTRAL, Vector2(0, 120), 0.0)
	check(is_zero_approx(ShipAI.optimal_facing_offset(hammerhead)), "Hammerhead bow-mounted destroyer stays bow-on")
	var condor := make_ship(world, "condor", world.NEUTRAL, Vector2(0, 240), 0.0)
	check(ShipAI.is_standoff_carrier(condor), "Condor is recognized as a standoff carrier")
	check(Battle.preferred_range(condor, 2) >= 240.0, "Standoff carrier holds back at wing operation range")

func test_turn_cost_and_fleet_coordination() -> void:
	var world := World.new()
	world.new_game({"seed": "ai-fleet-coord", "systems": 12, "factions": 3})
	world.ships.clear()
	var g := DummyGame.new()
	g.world = world
	var flight := Flight.new()
	flight.game = g
	var cap := make_ship(world, "onslaught", world.NEUTRAL, Vector2.ZERO, 0.0)
	var front_foe := make_ship(world, "dominator", world.RAIDERS, Vector2(280, 0), PI)
	var rear_foe := make_ship(world, "kite", world.RAIDERS, Vector2(-240, 0), 0.0)
	flight.fleet_context = ShipAI.build_fleet_context(world, 0, Battle)
	var picked := flight.ai_target(cap, 600.0)
	check(picked == front_foe.id, "Heavy capital prefers enemy in front firing arc over slightly closer rear frigate")
	# Anti-overkill: 2 allies already targeting a dying frigate; 3rd ally should switch to healthy enemy.
	var ally1 := make_ship(world, "hammerhead", world.NEUTRAL, Vector2(-100, 120), 0.0)
	var ally2 := make_ship(world, "hammerhead", world.NEUTRAL, Vector2(-100, -120), 0.0)
	var ally3 := make_ship(world, "hammerhead", world.NEUTRAL, Vector2(0, 150), 0.0)
	rear_foe.hp = Hulls.MODELS[rear_foe.kind].hp * 0.15
	ally1.battle.target_id = rear_foe.id
	ally2.battle.target_id = rear_foe.id
	var ctx := ShipAI.build_fleet_context(world, 0, Battle)
	var mult_piled := ShipAI.fleet_target_multiplier(ally3, rear_foe, ctx)
	var mult_fresh := ShipAI.fleet_target_multiplier(ally3, front_foe, ctx)
	check(mult_piled < 0.8 and mult_fresh >= 1.0, "Fleet blackboard suppresses overkill pile-ups on dying frigates")
	flight.fleet_context = {}

func test_safe_vent_and_fire_discipline() -> void:
	var world := World.new()
	world.new_game({"seed": "ai-vent-fire", "systems": 12, "factions": 3})
	world.ships.clear()
	var g := DummyGame.new()
	g.world = world
	var flight := Flight.new()
	flight.game = g
	var ship := make_ship(world, "hammerhead", world.NEUTRAL, Vector2.ZERO, 0.0)
	var far_foe := make_ship(world, "hammerhead", world.RAIDERS, Vector2(310, 0), PI)
	var close_flanker := make_ship(world, "wolf", world.RAIDERS, Vector2(0, 140), -PI * 0.5)
	ship.battle.hard_flux = Hulls.capacity(ship) * 0.85
	ship.battle.shield = false
	flight._engage_target(ship, far_foe, 0.1)
	check(not ship.battle.vent, "AI refuses to vent when a secondary flanker is dangerously close")
	world.ships.erase(close_flanker.id)
	ship.battle.shield = false
	flight._engage_target(ship, far_foe, 0.1)
	check(ship.battle.vent, "AI safely vents once nearby flanker threat is gone")
	# Damage-type fire discipline: high-flux ship holds direct-fire HE against shielded low-flux enemy.
	var gunner := make_ship(world, "dominator", world.NEUTRAL, Vector2(0, 500), 0.0)
	var shielded_foe := make_ship(world, "dominator", world.RAIDERS, Vector2(220, 500), PI)
	Battle.shield(shielded_foe, true)
	Battle.tick(shielded_foe, 1.0)
	Battle.train(gunner, shielded_foe.pos, 2.0)
	gunner.battle.soft_flux = Hulls.capacity(gunner) * 0.65
	world.projectiles.clear()
	Battle.auto_fire(world, gunner, shielded_foe)
	var he_direct_fired := false
	for shot: Dictionary in world.projectiles:
		if shot.ship == gunner.id and not shot.missile and int(shot.type) == 1:
			he_direct_fired = true
	check(not he_direct_fired, "Elevated-flux AI holds inefficient direct-fire HE cannons against low-flux shields")

func test_wings_ai() -> void:
	var world := World.new()
	world.new_game({"seed": "ai-wings", "systems": 12, "factions": 3})
	world.ships.clear()
	var carrier := make_ship(world, "condor", world.NEUTRAL, Vector2.ZERO, 0.0)
	carrier.fit.wings[0] = "cobra_wing"
	var phased_foe := make_ship(world, "doom", world.RAIDERS, Vector2(200, 0), PI)
	Battle.shield(phased_foe, true)
	Battle.Wings.advance(world, carrier, phased_foe, 0.1, Battle)
	var wing: Dictionary = carrier.battle.fighter_wings[0]
	for unit: Dictionary in wing.craft:
		unit.sortie = true
		unit.pos = phased_foe.pos - Vector2(70, 0)
		unit.heading = 0.0
		unit.cool = 0.0
	world.projectiles.clear()
	Battle.Wings.advance(world, carrier, phased_foe, 0.05, Battle)
	check(world.projectiles.is_empty(), "Bombers hold torpedoes instead of wasting them on a phased ship")
	# Interceptor prioritizes enemy bomber over fighter.
	var defender := make_ship(world, "condor", world.RAIDERS, Vector2(400, 0), PI)
	defender.fit.wings[0] = "wasp_wing"
	Battle.Wings.advance(world, defender, carrier, 0.1, Battle)
	var interceptor_unit: Dictionary = defender.battle.fighter_wings[0].craft[0]
	interceptor_unit.sortie = true
	interceptor_unit.pos = Vector2(180, 0)
	var picked_air := Battle.Wings.air_superiority_target(world, defender, interceptor_unit, 300.0)
	check(not picked_air.is_empty() and picked_air.get("role", "") == "bomber", "Air-superiority search locks onto incoming enemy bomber")

func test_economy_ai() -> void:
	var world := World.new()
	world.new_game({"seed": "ai-econ", "systems": 12, "factions": 3})
	var home: Dictionary = world.ports[world.ride().dock]
	home.stock[Industry.Ware.FUEL] = 80
	home.treasury = 5000
	var captain := world.random_person(world.NEUTRAL, home.id)
	world.people[captain].wallet = 2000
	var trader_id := world.ship(1, captain, captain, world.NEUTRAL, home.system, home.pos, home.id)
	var trader: Dictionary = world.ships[trader_id]
	trader.job = {"kind": "贸易", "automatic": true}
	trader.operating_area = {"port": home.id, "system": home.system, "jumps": 0}
	trader.fuel = 5.0
	Economy.step_ship(world, trader)
	check(trader.fuel > 5.0, "Idle low-fuel automatic trader proactively refuels at port instead of deadlocking")
	# Mining anti-herding: if another miner already claims all ore in system 0, second miner does not double-book it.
	world.systems[0].ore = 20
	home.modules.append(Industry.Module.REFINERY)
	var miner1_id := world.ship(1, captain, captain, world.NEUTRAL, 0, home.pos, home.id)
	var miner2_id := world.ship(1, captain, captain, world.NEUTRAL, 0, home.pos, home.id)
	var miner1: Dictionary = world.ships[miner1_id]
	var miner2: Dictionary = world.ships[miner2_id]
	miner1.job = {"kind": "采矿", "automatic": true, "source": home.id, "target": home.id, "phase": 0, "quantity": 20}
	miner2.job = {"kind": "采矿", "automatic": true}
	miner2.operating_area = {"port": home.id, "system": 0, "jumps": 0}
	var plan2 := Economy.mining_plan(world, miner2)
	check(plan2.is_empty(), "Second miner avoids herding into an asteroid field already fully claimed by another miner")
	# Recent attack risk factor.
	world.campaign.trade_incidents = {0: {"day": world.day, "ships": ["货船"], "message": "遇袭"}}
	check(Security.system_risk_factor(world, 0) < 1.0, "Recently raided system gets a commercial risk discount")
