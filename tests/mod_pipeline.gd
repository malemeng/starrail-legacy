extends SceneTree

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const PackLoader = preload("res://scripts/core/pack_loader.gd")
const PatchEngine = preload("res://scripts/core/patch_engine.gd")
const Hulls = preload("res://hull_catalog.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")
const EventEngine = preload("res://scripts/campaign/event_engine.gd")
const Society = preload("res://scripts/campaign/society.gd")

var checks := 0
var failures := 0
var tmp_root := ""

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: ", label)

func _initialize() -> void:
	call_deferred("_run")

func _write_json(rel_path: String, data: Variant) -> void:
	var full := tmp_root.path_join(rel_path)
	DirAccess.make_dir_recursive_absolute(full.get_base_dir())
	var f := FileAccess.open(full, FileAccess.WRITE)
	assert(f != null, "Failed to write " + full)
	f.store_string(JSON.stringify(data, "  "))
	f.close()

func _remove_dir_recursive(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for file in d.get_files():
		d.remove(file)
	for sub in d.get_directories():
		_remove_dir_recursive(path.path_join(sub))
	DirAccess.remove_absolute(path)

func _run() -> void:
	# Ensure all domain singletons are subscribed before testing refresh
	var _h := Hulls.MODELS.size()
	var _i := Industry.WARES.size()
	var _s := StationCatalog.MODEL_IDS.size()
	var _soc := Society.rules.size()

	tmp_root = OS.get_user_data_dir().path_join("test_mod_pipeline_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp_root)

	test_patch_engine_primitives()
	test_multi_domain_and_dependency_order()
	test_invalid_packs_and_atomic_rollback()
	test_legacy_waypost_compatibility()

	# Clean up temp folder and restore clean built-in state
	_remove_dir_recursive(tmp_root)
	ContentRegistry.refresh({}, "")
	print("Mod Pipeline Phase 2 %d/%d" % [checks - failures, checks])
	quit(1 if failures > 0 else 0)

func test_patch_engine_primitives() -> void:
	var base := {
		"id": "demo",
		"stats": {"hp": 100, "cargo": 20},
		"tags": ["a", "b"],
		"slots": [{"id": "s1", "size": 1}, {"id": "s2", "size": 2}],
	}
	var res := PatchEngine.apply_record_patch(base, {
		"set": {"stats.cargo": 50},
		"append": {"tags": ["c"]},
		"remove": {"tags": ["a"]},
		"patch_item": {"slots": [{"id": "s2", "size": 3}]},
	})
	check(res.ok, "patch_engine primitives succeed")
	check(res.data.stats.cargo == 50 and res.data.stats.hp == 100, "dot-path set preserves sibling fields")
	check(res.data.tags == ["b", "c"], "append and remove work on arrays")
	check(res.data.slots[1].size == 3 and res.data.slots[0].size == 1, "patch_item updates matching array element by id")

func test_multi_domain_and_dependency_order() -> void:
	var root := tmp_root.path_join("multi")
	var prev_root := tmp_root
	tmp_root = root

	# Base mod: frontier_pack v1.2.0
	_write_json("z_frontier/mod.json", {
		"id": "frontier_pack",
		"name": "边疆扩展包",
		"version": "1.2.0",
		"author": "Test",
	})
	_write_json("z_frontier/data/fleet/weapons.json", {
		"frontier_pack.plasma_lance": {
			"name": "边疆等离子矛", "family": "energy", "type": 2, "damage": 40, "op": 9,
			"flux": 18, "cool": 0.9, "speed": 600, "range": 520, "mount": 2, "turn_rate": 90,
			"beam": false, "emp": 5, "ammo": 0, "ammo_per_sec": 0,
		}
	})
	_write_json("z_frontier/data/economy/station_layouts.json", {
		"models": [
			{
				"id": "frontier_pack.citadel", "name": "边疆要塞", "short": "要塞",
				"summary": "边疆重装甲空间站", "pop_mult": 1.0, "storage_mult": 1.1,
				"yard_mult": 1.0, "industry_mult": 1.0, "hightech_mult": 1.0,
				"shield_mult": 1.4, "extra_nodes": 2, "skin": 0,
			},
			{"id": "truss", "op": "patch", "set": {"storage_mult": 1.5}},
		]
	})
	_write_json("z_frontier/data/economy/industry.json", {
		"wares": [
			{"id": "frontier_pack.helium3", "name": "氦-3", "storage": "liquid", "price": 62},
		]
	})
	_write_json("z_frontier/data/events/frontier.json", [
		{
			"id": "frontier_pack.solar_flare",
			"on_action": "on_hyperspace_jump",
			"title": "耀斑警报",
			"body": "恒星耀斑干扰了跃迁信标。",
			"base_weight": 2,
			"cooldown_days": 60,
			"options": [
				{"label": "加固护盾", "effects": {"experience": 5}},
			],
		}
	])
	_write_json("z_frontier/data/society/traits.json", [
		{"id": "frontier_pack.voidborn", "stats": [0, 1, 0, 1, 0, 1], "vector": [10, 0, 5, 0, 0, 0, 0, 0]},
	])

	# Dependent mod: a_addon v1.0.0 (folder name sorts BEFORE z_frontier, must be reordered AFTER via dependency!)
	_write_json("a_addon/mod.json", {
		"id": "addon_pack",
		"name": "边疆增补",
		"version": "1.0.0",
		"dependencies": [{"id": "frontier_pack", "min_version": "1.0.0"}],
	})
	_write_json("a_addon/data/economy/station_layouts.json", {
		"models": [
			{"id": "truss", "op": "patch", "set": {"pop_mult": 1.15}},
			{"id": "frontier_pack.citadel", "op": "patch", "set": {"yard_mult": 1.25}},
		]
	})

	tmp_root = prev_root

	var report := ContentRegistry.refresh({}, root)
	check(report.ok, "multi-domain packs load cleanly with zero errors")
	check(report.active_mods.size() == 2, "both frontier_pack and addon_pack are active")
	check(report.active_mods[0].id == "frontier_pack" and report.active_mods[1].id == "addon_pack",
		"topological sort orders dependency frontier_pack before addon_pack despite folder names")

	# Verify all 5 domains propagated live
	check(Hulls.WEAPONS.has("frontier_pack.plasma_lance"), "new weapon loaded into HullCatalog.WEAPONS")
	check(StationCatalog.valid_model("frontier_pack.citadel"), "new station model loaded into StationCatalog")
	check(is_equal_approx(float(StationCatalog.model_spec("frontier_pack.citadel").yard_mult), 1.25),
		"addon_pack patched frontier_pack's custom station model")
	var truss := StationCatalog.model_spec("truss")
	check(is_equal_approx(float(truss.storage_mult), 1.5) and is_equal_approx(float(truss.pop_mult), 1.15),
		"two mods patched different fields of truss without clobbering each other")
	check(Industry.WARE_ID.has("frontier_pack.helium3"), "new ware added to Industry with auto-assigned slot")
	check(EventEngine.authored().any(func(e): return e.id == "frontier_pack.solar_flare"), "new event added to EventEngine")
	check(Society.rules.traits.any(func(t): return t.id == "frontier_pack.voidborn"), "new trait added to Society")

	# Verify disabling frontier_pack cascades to addon_pack
	var disabled_report := ContentRegistry.refresh({}, root, {"disabled": ["frontier_pack"]})
	check(disabled_report.pack_reports["frontier_pack"].status == "disabled", "frontier_pack disabled via load_order")
	check(disabled_report.pack_reports["addon_pack"].status == "error", "dependent addon_pack rejected when dependency is disabled")

func test_invalid_packs_and_atomic_rollback() -> void:
	var root := tmp_root.path_join("errors")
	var prev_root := tmp_root
	tmp_root = root

	# 1. Circular dependency
	_write_json("cycle_a/mod.json", {"id": "cycle_a", "version": "1.0.0", "dependencies": ["cycle_b"]})
	_write_json("cycle_b/mod.json", {"id": "cycle_b", "version": "1.0.0", "dependencies": ["cycle_a"]})

	# 2. Missing dependency
	_write_json("orphan/mod.json", {"id": "orphan", "version": "1.0.0", "dependencies": ["nonexistent_mod"]})

	# 3. Atomic rollback: valid station model + invalid weapon in same pack -> NEITHER should apply
	_write_json("broken_pack/mod.json", {"id": "broken_pack", "version": "1.0.0"})
	_write_json("broken_pack/data/economy/station_layouts.json", {
		"models": [
			{"id": "broken_pack.ghost_station", "name": "幽灵站", "short": "幽灵", "summary": "应被回滚",
			 "pop_mult": 1.0, "storage_mult": 1.0, "yard_mult": 1.0, "industry_mult": 1.0,
			 "hightech_mult": 1.0, "shield_mult": 1.0, "extra_nodes": 0, "skin": 0}
		]
	})
	_write_json("broken_pack/data/fleet/weapons.json", {
		"broken_pack.bad_gun": {"name": "坏炮", "family": "not_a_family", "type": 99, "mount": 1, "op": 1,
			"damage": 1, "flux": 1, "cool": 1, "speed": 1, "range": 1, "turn_rate": 1}
	})

	tmp_root = prev_root

	var report := ContentRegistry.refresh({}, root)
	check(not report.ok, "invalid packs produce non-ok report")
	check(report.pack_reports["cycle_a"].status == "error" and report.pack_reports["cycle_b"].status == "error",
		"circular dependency detected and rejected")
	check(report.pack_reports["orphan"].status == "error", "missing dependency rejected")
	check(report.pack_reports["broken_pack"].status == "error", "broken_pack rejected by schema validator")
	check(not StationCatalog.valid_model("broken_pack.ghost_station"),
		"atomic rollback prevented partial station model commit from broken_pack")

func test_legacy_waypost_compatibility() -> void:
	var report := ContentRegistry.refresh({}, "res://examples/mods")
	check(report.ok, "legacy examples/mods/waypost loads cleanly")
	check(Hulls.kind_for_id("waypost.dispatch") >= 0, "legacy waypost.dispatch hull registered in HullCatalog")
	check(Hulls.mod_events().any(func(e): return e.id == "waypost.timing"), "legacy waypost events registered")
