extends SceneTree

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const World = preload("res://world.gd")
const Hulls = preload("res://hull_catalog.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")
const StationGeometry = preload("res://scripts/models/station_geometry.gd")
const Abilities = preload("res://scripts/battle/abilities.gd")
const EventEngine = preload("res://scripts/campaign/event_engine.gd")
const Crises = preload("res://scripts/campaign/crises.gd")
const Outlaws = preload("res://scripts/campaign/outlaws.gd")
const Society = preload("res://scripts/campaign/society.gd")
const Celestial = preload("res://celestial.gd")
const Hyperspace = preload("res://scripts/campaign/hyperspace.gd")

var checks := 0
var failures := 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: ", label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	test_all_domains_loaded()
	test_reload_and_overrides()
	test_save_catalog_meta_and_remapping()
	test_ship_mount_patch_compatibility()
	print("ContentRegistry Phase 1 %d/%d" % [checks - failures, checks])
	quit(1 if failures > 0 else 0)

func test_all_domains_loaded() -> void:
	var report := ContentRegistry.last_report()
	check(report.get("ok", false), "registry initial load succeeds with no errors")
	check(report.get("errors", []).is_empty(), "registry reports zero errors")
	# Domain 1: Fleet & Combat
	check(Hulls.MODELS.size() > 0 and Hulls.WEAPONS.size() > 0, "fleet hulls and weapons loaded via registry")
	check(Abilities.profiles.size() > 0 and Abilities.by_hull.size() == Hulls.MODELS.size(), "ship systems loaded via registry")
	# Domain 2: Station & Economy
	check(Industry.WARES.size() >= 16 and Industry.MODULES.size() >= 10, "industry wares and modules loaded via registry")
	check(StationCatalog.MODEL_IDS.size() >= 5, "station models loaded via registry")
	# Domain 3: Events & Crises
	check(EventEngine.authored().size() > 0 and not EventEngine.Responses.data.is_empty(), "events and responses loaded via registry")
	check(not Crises.rules.is_empty(), "crisis rules loaded via registry")
	# Domain 4: Sector & Factions
	check(not Outlaws.groups.is_empty(), "outlaws loaded via registry")
	check(Celestial.Fields.data.size() > 0 and not Celestial.Scale.data.is_empty(), "celestial catalogs loaded via registry")
	check(float(Hyperspace.Rules.data.cruise_speed) > 0.0, "hyperspace rules loaded via registry")
	# Domain 5: Society & Characters
	check(not Society.rules.is_empty(), "society rules loaded via registry")
	check(ContentRegistry.get_data("society.traits", []).size() > 0, "society.traits derived view populated")

func test_reload_and_overrides() -> void:
	var gen_before := ContentRegistry.generation()
	var custom_layouts: Dictionary = ContentRegistry.get_copy("economy.station_layouts")
	custom_layouts.models.append({
		"id": "test_spire",
		"name": "测试尖塔",
		"short": "尖塔",
		"summary": "测试重载用空间站构型",
		"pop_mult": 1.1,
		"storage_mult": 1.2,
		"yard_mult": 1.0,
		"industry_mult": 1.0,
		"hightech_mult": 1.0,
		"shield_mult": 1.0,
		"extra_nodes": 0,
		"skin": 0,
	})
	var report := ContentRegistry.refresh({"economy.station_layouts": custom_layouts})
	check(report.ok and ContentRegistry.generation() == gen_before + 1, "refresh increments generation")
	check(StationCatalog.valid_model("test_spire"), "StationCatalog picks up overridden station model on refresh")
	check(StationGeometry.layout_cache.is_empty(), "StationGeometry cache cleared on refresh")

	# Restore clean built-in state
	var restored := ContentRegistry.refresh()
	check(restored.ok and not StationCatalog.valid_model("test_spire"), "refresh restores clean built-in catalogs")
	check(Abilities.by_hull.size() == Hulls.MODELS.size(), "Abilities stays synced with HullCatalog after refresh")

func test_save_catalog_meta_and_remapping() -> void:
	var world := World.new()
	check(world.new_game({"seed": "registry-phase1", "systems": 16, "factions": 4,
		"avatar": {"name": "沈澜", "house": "断航", "noble": true}}), "new game created")
	var snap := world.snapshot()
	check(snap.has("catalog_meta"), "snapshot includes catalog_meta")
	check(snap.catalog_meta.ware_ids == Industry.ware_ids(), "catalog_meta records ware_ids")
	check(snap.catalog_meta.module_ids == Industry.module_ids(), "catalog_meta records module_ids")

	# Legacy v7 save without catalog_meta still loads
	var legacy := snap.duplicate(true)
	legacy.erase("catalog_meta")
	var w_legacy := World.new()
	check(w_legacy.load_state(legacy), "legacy v7 save without catalog_meta still loads")

	# Simulate a save where ware 0 (ore) and ware 1 (alloy) were swapped in the saved catalog_meta
	var reordered := snap.duplicate(true)
	var saved_wares: Array = reordered.catalog_meta.ware_ids
	var w0: String = saved_wares[0]
	var w1: String = saved_wares[1]
	saved_wares[0] = w1
	saved_wares[1] = w0
	var test_port_id: int = reordered.ports.keys()[0]
	var orig_ore: int = int(reordered.ports[test_port_id].stock[0])
	var orig_alloy: int = int(reordered.ports[test_port_id].stock[1])
	# In the reordered save, index 0 holds alloy and index 1 holds ore
	reordered.ports[test_port_id].stock[0] = orig_alloy
	reordered.ports[test_port_id].stock[1] = orig_ore
	# Also test module_ids reordering on the same port
	var saved_mods: Array = reordered.catalog_meta.module_ids
	var m0: String = saved_mods[0]
	var m1: String = saved_mods[1]
	saved_mods[0] = m1
	saved_mods[1] = m0
	var orig_modules: Array = reordered.ports[test_port_id].modules.duplicate()
	var swapped_modules: Array = []
	for m in orig_modules:
		if int(m) == 0:
			swapped_modules.append(1)
		elif int(m) == 1:
			swapped_modules.append(0)
		else:
			swapped_modules.append(m)
	reordered.ports[test_port_id].modules = swapped_modules
	var w_remap := World.new()
	check(w_remap.load_state(reordered), "reordered ware/module catalog save decodes cleanly")
	check(w_remap.ports[test_port_id].stock[0] == orig_ore and w_remap.ports[test_port_id].stock[1] == orig_alloy,
		"port ware stock remapped back to current indices")
	check(w_remap.ports[test_port_id].modules == orig_modules,
		"port modules remapped back to current indices")

func test_ship_mount_patch_compatibility() -> void:
	var world := World.new()
	world.new_game({"seed": "mount-compat", "systems": 16, "factions": 4,
		"avatar": {"name": "沈澜", "house": "断航", "noble": true}})
	var snap := world.snapshot()
	var ship_id: int = world.ride().id
	var mounts: Dictionary = snap.ships[ship_id].fit.mounts
	if mounts.size() > 0:
		var removed_slot: String = mounts.keys()[0]
		mounts.erase(removed_slot)
		mounts["obsolete_removed_slot"] = {"weapon": "rail_00", "group": 1, "cooldown": 0.0}
		var w_loaded := World.new()
		check(w_loaded.load_state(snap), "ship with added/removed mount slots still decodes cleanly")
