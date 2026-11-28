extends RefCounted

## Modular Agent Bridge handler for tiered station catalog queries & upgrades.

const Economy = preload("res://economy.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")

static func register_into(registry, bridge) -> void:
	var cat_entry: Dictionary = registry.get_entry("station_catalog").duplicate(true)
	cat_entry["handler"] = Callable(load("res://scripts/agent/handlers/station_actions.gd"), "handle_station_catalog").bind(bridge)
	registry.register(cat_entry)

	var upg_entry: Dictionary = registry.get_entry("upgrade_station").duplicate(true)
	upg_entry["handler"] = Callable(load("res://scripts/agent/handlers/station_actions.gd"), "handle_upgrade_station").bind(bridge)
	registry.register(upg_entry)

static func handle_station_catalog(_args: Dictionary, bridge) -> Dictionary:
	var models: Array = []
	for mid in StationCatalog.MODEL_IDS:
		var spec: Dictionary = StationCatalog.model_spec(String(mid))
		models.append({
			"id": String(mid),
			"name": String(spec.get("name", mid)),
			"short": String(spec.get("short", "")),
			"summary": String(spec.get("summary", "")),
			"pop_mult": float(spec.get("pop_mult", 1.0)),
			"storage_mult": float(spec.get("storage_mult", 1.0)),
			"yard_mult": float(spec.get("yard_mult", 1.0)),
			"industry_mult": float(spec.get("industry_mult", 1.0)),
			"hightech_mult": float(spec.get("hightech_mult", 1.0)),
			"shield_mult": float(spec.get("shield_mult", 1.0)),
			"extra_nodes": int(spec.get("extra_nodes", 0)),
		})
	var levels: Array = []
	for lv in range(StationCatalog.LEVEL_MIN, StationCatalog.LEVEL_MAX + 1):
		var tier: Dictionary = StationCatalog.tier_spec(lv)
		var build := StationCatalog.build_terms(lv)
		var upg := StationCatalog.upgrade_terms(lv)
		levels.append({
			"level": lv,
			"name": String(tier.get("name", "")),
			"slots": int(tier.get("slots", 1)),
			"pop_cap": int(tier.get("pop_cap", 250)),
			"storage_mult": float(tier.get("storage_mult", 1.0)),
			"build_credits": int(build.get("credits", 0)),
			"build_days": int(build.get("days", 0)),
			"upgrade_credits": int(upg.get("credits", 0)) if not upg.is_empty() else 0,
			"upgrade_days": int(upg.get("days", 0)) if not upg.is_empty() else 0,
		})
	var modules: Array = []
	for i in range(Industry.MODULES.size()):
		modules.append({"index": i, "id": Industry.module_ids()[i], "name": Industry.MODULES[i]})
	return bridge.success({
		"models": models,
		"levels": levels,
		"modules": modules,
	})

static func handle_upgrade_station(args: Dictionary, bridge) -> Dictionary:
	if not bridge.game.playing:
		return bridge.failure("not_playing", "请先开始一局航程。")
	var world = bridge.game.world
	var port_id := int(args.get("port", 0))
	if not world.ports.has(port_id):
		return bridge.failure("station_not_found", "未找到港口 ID %d。" % port_id)
	var station: Dictionary = world.ports[port_id]
	if station.has("planet_index"):
		return bridge.failure("planet_port_cannot_upgrade", "行星地表港口不支持轨道站等级升级。")
	var lv := StationCatalog.level_of(station)
	var terms := StationCatalog.upgrade_terms(lv)
	if terms.is_empty():
		return bridge.failure("max_station_level", "该空间站已达最高等级（Lv%d）。" % lv)
	if int(station.get("build", 0)) > 0 or int(station.get("upgrade_days", 0)) > 0:
		return bridge.failure("already_upgrading", "该空间站正在施工或升级中。")
	var preview := bool(args.get("preview", false))
	var bill_by_name := {}
	for w in terms.bill:
		bill_by_name[Industry.ware_ids()[int(w)]] = int(terms.bill[w])
	if preview:
		return bridge.success({
			"port": port_id,
			"current_level": lv,
			"target_level": int(terms.target),
			"credits": int(terms.credits),
			"days": int(terms.days),
			"bill": bill_by_name,
			"preview": true,
		})
	if not Economy.upgrade_station(world, port_id):
		return bridge.failure("upgrade_rejected", "无法启动升级，请检查管理权限、资金余额与在库材料。")
	bridge.game.refresh()
	return bridge.success({
		"port": port_id,
		"current_level": lv,
		"target_level": int(station.get("upgrade_target", terms.target)),
		"upgrade_days": int(station.get("upgrade_days", terms.days)),
	})
