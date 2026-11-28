extends SceneTree

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const AssetLoader = preload("res://scripts/core/asset_loader.gd")
const ExprRuntime = preload("res://scripts/core/expr_runtime.gd")
const PackImporter = preload("res://scripts/core/pack_importer.gd")
const ModManager = preload("res://scripts/ui/mod_manager.gd")
const World = preload("res://world.gd")
const WorldState = preload("res://scripts/models/world_state.gd")
const Hulls = preload("res://hull_catalog.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")
const EventEngine = preload("res://scripts/campaign/event_engine.gd")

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

func _write_json(path: String, data: Variant) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to write " + path)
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
	var _h := Hulls.MODELS.size()
	var _s := StationCatalog.MODEL_IDS.size()

	tmp_root = OS.get_user_data_dir().path_join("test_phase3_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp_root)

	test_asset_loader_and_locale()
	test_expr_runtime_and_event_engine()
	test_save_mod_mismatch_and_fallback()
	test_zip_importer_and_mod_manager_ui()

	_remove_dir_recursive(tmp_root)
	ContentRegistry.refresh({}, "")
	print("Extensibility Phase 3 %d/%d" % [checks - failures, checks])
	quit(1 if failures > 0 else 0)

func test_asset_loader_and_locale() -> void:
	var mods_dir := tmp_root.path_join("assets_mods")
	var pack_dir := mods_dir.path_join("asset_mod")
	_write_json(pack_dir.path_join("mod.json"), {"id": "asset_mod", "name": "资产测试包", "version": "1.0.0"})
	_write_json(pack_dir.path_join("locale/zh_CN.json"), {"asset_mod.greeting": "欢迎来到边疆港"})
	DirAccess.make_dir_recursive_absolute(pack_dir.path_join("assets"))
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.6, 0.9, 1.0))
	check(img.save_png(pack_dir.path_join("assets/emblem.png")) == OK, "saved test PNG in mod assets")

	var report := ContentRegistry.refresh({}, mods_dir)
	check(report.ok, "asset_mod loaded cleanly")
	var tex := AssetLoader.load_texture("mod://asset_mod/assets/emblem.png")
	check(tex != null and tex.get_width() == 8 and tex.get_height() == 8, "AssetLoader loads external PNG as ImageTexture")
	check(AssetLoader.load_texture("mod://asset_mod/../secret.png") == null, "AssetLoader blocks path traversal")
	check(AssetLoader.tr_text("asset_mod.greeting", "fallback") == "欢迎来到边疆港", "AssetLoader loads locale override")
	check(AssetLoader.tr_text("unknown.key", "默认文本") == "默认文本", "AssetLoader falls back cleanly for missing keys")

func test_expr_runtime_and_event_engine() -> void:
	# Security checks
	check(not ExprRuntime.validate("OS.execute('cmd', [])").ok, "ExprRuntime blocks OS access")
	check(not ExprRuntime.validate("FileAccess.open('user://x', 1)").ok, "ExprRuntime blocks FileAccess")
	check(not ExprRuntime.validate("load('res://world.gd')").ok, "ExprRuntime blocks load()")
	check(ExprRuntime.validate("stat('learning') >= 8 and credits() >= 100").ok, "ExprRuntime accepts safe formula")

	# Live evaluation against a real World
	var world := World.new()
	world.new_game({"seed": "expr-test", "systems": 16, "factions": 4,
		"avatar": {"name": "沈澜", "house": "断航", "noble": true}})
	var actor: Dictionary = world.active()
	actor.stats["learning"] = 12
	actor.wallet = 500
	var ship: Dictionary = world.ride()
	ship.cargo[0] = 10

	var ctx := {"world": world, "actor": actor, "ship": ship}
	check(ExprRuntime.eval_bool("stat('learning') >= 10 and credits() >= 400 and cargo('ore') == 10", ctx),
		"ExprRuntime evaluates domain helpers accurately")
	check(is_equal_approx(ExprRuntime.eval_float("clamp_num(cargo('ore') * 2.5, 0, 20)", ctx), 20.0),
		"ExprRuntime evaluates float formulas with math helpers")

	# EventEngine integration
	check(EventEngine.valid_conditions({"expr": "stat('learning') >= 10"}), "EventEngine validates expr condition")
	check(not EventEngine.valid_conditions({"expr": "OS.get_name() == 'Windows'"}), "EventEngine rejects unsafe expr")
	check(EventEngine.unavailable(world, {}, {"expr": "stat('learning') >= 10 and credits() >= 100"}).is_empty(),
		"EventEngine passes satisfied expr predicate")
	check(not EventEngine.unavailable(world, {}, {"expr": "stat('learning') >= 99"}).is_empty(),
		"EventEngine blocks unsatisfied expr predicate")

func test_save_mod_mismatch_and_fallback() -> void:
	var mods_dir := tmp_root.path_join("fallback_mods")
	var pack_dir := mods_dir.path_join("temp_mod")
	_write_json(pack_dir.path_join("mod.json"), {"id": "temp_mod", "name": "临时包", "version": "1.0.0"})
	_write_json(pack_dir.path_join("data/economy/station_layouts.json"), {
		"models": [
			{"id": "temp_mod.bastion", "name": "临时堡垒", "short": "堡垒", "summary": "测试回退",
			 "pop_mult": 1.0, "storage_mult": 1.0, "yard_mult": 1.0, "industry_mult": 1.0,
			 "hightech_mult": 1.0, "shield_mult": 1.0, "extra_nodes": 0, "skin": 0}
		]
	})
	_write_json(pack_dir.path_join("data/fleet/weapons.json"), {
		"temp_mod.laser": {"name": "临时激光", "family": "energy", "type": 2, "damage": 10, "op": 2,
			"flux": 4, "cool": 0.4, "speed": 400, "range": 300, "mount": 1, "turn_rate": 120,
			"beam": false, "emp": 0, "ammo": 0, "ammo_per_sec": 0}
	})
	check(ContentRegistry.refresh({}, mods_dir).ok, "temp_mod loaded")

	var world := World.new()
	world.new_game({"seed": "fallback-test", "systems": 16, "factions": 4,
		"avatar": {"name": "沈澜", "house": "断航", "noble": true}})
	var port_id: int = world.ports.keys()[0]
	world.ports[port_id].station_model = "temp_mod.bastion"
	var snap := world.snapshot()
	# Simulate ship using removed modded hull & weapon
	var ship_id: int = world.ride().id
	snap.ships[ship_id].hull_id = "temp_mod.phantom_hull"
	snap.ships[ship_id].hull_base = "beacon_ff"
	if not snap.ships[ship_id].fit.mounts.is_empty():
		var first_slot: String = snap.ships[ship_id].fit.mounts.keys()[0]
		snap.ships[ship_id].fit.mounts[first_slot].weapon = "temp_mod.laser"

	# Now unload temp_mod
	ContentRegistry.refresh({}, "")
	var diff := WorldState.inspect_mods(snap)
	check(not diff.compatible and diff.missing.size() == 1 and diff.missing[0].id == "temp_mod",
		"WorldState.inspect_mods detects missing temp_mod")

	var strict_world := World.new()
	check(not strict_world.load_state(snap, false), "strict load rejects save with missing modded hull/station")

	var fallback_world := World.new()
	check(fallback_world.load_state(snap, true), "safe fallback load succeeds when mod is removed")
	check(fallback_world.ports[port_id].station_model == StationCatalog.DEFAULT_MODEL,
		"missing station_model falls back to DEFAULT_MODEL")
	check(fallback_world.ships[ship_id].hull_id == "beacon_ff",
		"missing modded hull falls back to hull_base")

func test_zip_importer_and_mod_manager_ui() -> void:
	var zips_dir := tmp_root.path_join("zips")
	var target_mods := tmp_root.path_join("imported_mods")
	DirAccess.make_dir_recursive_absolute(zips_dir)
	DirAccess.make_dir_recursive_absolute(target_mods)

	# 1. Valid zip with wrapper folder
	var good_zip := zips_dir.path_join("zip_demo.zip")
	var packer := ZIPPacker.new()
	check(packer.open(good_zip) == OK, "created valid test zip")
	packer.start_file("zip_demo/mod.json")
	packer.write_file(JSON.stringify({"id": "zip_demo", "name": "压缩包测试", "version": "1.0.0"}).to_utf8_buffer())
	packer.close_file()
	packer.start_file("zip_demo/data/economy/station_layouts.json")
	packer.write_file(JSON.stringify({"models": [
		{"id": "zip_demo.hub", "name": "压缩枢纽", "short": "枢纽", "summary": "来自 .zip 导入",
		 "pop_mult": 1.0, "storage_mult": 1.0, "yard_mult": 1.0, "industry_mult": 1.0,
		 "hightech_mult": 1.0, "shield_mult": 1.0, "extra_nodes": 0, "skin": 0}
	]}).to_utf8_buffer())
	packer.close_file()
	packer.close()

	var imp := PackImporter.import_zip(good_zip, target_mods)
	check(imp.ok and imp.pack_id == "zip_demo", "PackImporter imports valid wrapped .zip")

	# 2. Malicious zip-slip archive
	var bad_zip := zips_dir.path_join("evil.zip")
	var bad_packer := ZIPPacker.new()
	bad_packer.open(bad_zip)
	bad_packer.start_file("../escape.txt")
	bad_packer.write_file("nope".to_utf8_buffer())
	bad_packer.close_file()
	bad_packer.close()
	check(not PackImporter.import_zip(bad_zip, target_mods).ok, "PackImporter rejects zip-slip archive")

	# 3. ModManager UI instantiation + apply_and_reload
	var mgr := ModManager.new()
	mgr.mods_root = target_mods
	mgr.reload_list()
	check(mgr.pack_entries.size() == 1 and mgr.pack_entries[0].id == "zip_demo", "ModManager discovers imported zip pack")
	var rep := mgr.apply_and_reload()
	check(rep.ok and StationCatalog.valid_model("zip_demo.hub"), "ModManager apply_and_reload hot-loads imported pack")
	mgr.free()
