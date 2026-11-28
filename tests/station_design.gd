extends SceneTree

const World = preload("res://world.gd")
const Hulls = preload("res://hull_catalog.gd")
const Celestial = preload("res://celestial.gd")
const Economy = preload("res://economy.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")
const Geometry = preload("res://scripts/models/station_geometry.gd")
const Saves = preload("res://scripts/services/save_manager.gd")

var checks := 0
var failures := 0

func expect(condition: bool, label: String) -> bool:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)
	return condition

func assemble(world: World, station: Dictionary, ship: Dictionary, bill: Dictionary, cycles: int = 16) -> void:
	for ware: int in bill:
		ship.cargo[ware] = bill[ware]
	Economy.donate(world, station.id)
	for _shift in range(cycles):
		Economy.produce(world, station)

func check_leveled_stations() -> void:
	var world := World.new()
	world.new_game({"seed": "player-station-tiers", "systems": 12, "factions": 3})
	var ship: Dictionary = world.ride()
	var home: Dictionary = world.ports[ship.dock]
	expect(Catalog.valid_model(home.station_model) and Catalog.valid_level(home.level),
		"starting port has a valid station model and tier level")

	var region: Dictionary = world.systems[ship.system]
	var planet: Dictionary = region.planets[0]
	var actor := world.active()
	actor.wallet = 80000
	var site_position := Celestial.construction_point(region, planet, planet.pos + Vector2.RIGHT)
	var engineer := Hulls.kind_for_id("gantry_ca")
	var price: int = Economy.ship_quote(home, engineer).price
	actor.wallet += price
	var bought := Economy.buy_ship(world, home.id, engineer, price)
	if not expect(bought != 0 and world.pilot(bought), "buy and pilot engineering cruiser"):
		return

	ship = world.ride()
	world.depart(ship)
	ship.pos = site_position

	# Directly construct a Lv2 Ring station!
	var lv2_terms := Catalog.build_terms(2)
	var wallet_before := int(actor.wallet)
	var id := Economy.deploy(world, Economy.Industry.Module.HABITAT, ship.pos, "ring", 2)
	if not expect(id > 0, "directly construct a Lv2 Ring station with engineering ship on site"):
		return
	var site: Dictionary = world.ports[id]
	expect(site.station_model == "ring" and site.level == 2 and actor.wallet == wallet_before - int(lv2_terms.credits),
		"Lv2 Ring construction records model, level and charges Lv2 fee")
	expect(Catalog.slot_cap(site) == 3, "Lv2 station has 3 building slots")

	world.berth(ship, id)
	assemble(world, site, ship, lv2_terms.bill, 10)
	expect(site.build == 0 and site.modules == [Economy.Industry.Module.HABITAT],
		"Lv2 station completes with initial habitat building")
	var pop_with_habitat := int(site.pop_cap)
	expect(pop_with_habitat > roundi(700 * 1.25), "Ring model + Habitat building boosts population cap")

	# Build a second facility in an open slot without needing engineering ship
	var b_terms := Catalog.building_terms()
	expect(Economy.expand(world, id, Economy.Industry.Module.SOLAR) and site.expansion == int(b_terms.days),
		"build Solar in open building slot")
	assemble(world, site, ship, b_terms.bill, 6)
	expect(site.expansion == 0 and site.modules.size() == 2, "slot building completes cleanly")

	# Demolish the solar building
	expect(Economy.demolish_building(world, id, 1) and site.modules.size() == 1,
		"demolish building frees the slot")

	# Upgrade station from Lv2 -> Lv3 (requires engineering ship in flight within range)
	world.depart(ship)
	ship.pos = site.pos
	var up_terms := Catalog.upgrade_terms(2)
	expect(Economy.upgrade_issue(world, id).is_empty() and Economy.upgrade_station(world, id),
		"start Lv2 -> Lv3 upgrade with engineering ship on site")
	expect(int(site.upgrade_days) == int(up_terms.days) and int(site.upgrade_target) == 3,
		"upgrade state tracks target level and remaining days")

	# Save & reload round-trip mid-upgrade
	var from_save := World.new()
	var filename := "user://station-tier-%d.sav" % OS.get_process_id()
	expect(Saves.write(world, filename, false) and Saves.read(from_save, filename),
		"save and reload succeeds")
	var loaded: Dictionary = from_save.ports[id]
	expect(loaded.station_model == "ring" and loaded.level == 2 and int(loaded.upgrade_target) == 3,
		"reloaded station preserves model, level and upgrade target")
	DirAccess.remove_absolute(filename)

	# Finish upgrade
	world.berth(ship, id)
	for ware: int in up_terms.bill:
		ship.cargo[ware] = up_terms.bill[ware]
	Economy.donate(world, id)
	world.depart(ship)
	ship.pos = site.pos
	for _i in range(10):
		Economy.produce(world, site)
	expect(site.level == 3 and int(site.upgrade_days) == 0 and Catalog.slot_cap(site) == 5,
		"upgrade finishes at Lv3 with 5 building slots")
	expect(int(site.pop_cap) > pop_with_habitat, "Lv3 upgrade increases population cap")

func _initialize() -> void:
	check_leveled_stations()
	print("Station tier design %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
