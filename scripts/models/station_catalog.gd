extends RefCounted

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Industry = preload("res://scripts/economy/industry.gd")

const LEVEL_MIN := 1
const LEVEL_MAX := 5
const DEFAULT_MODEL := "truss"

static var MODEL_BY_ID: Dictionary = _init_models()
static var MODEL_IDS: Array = _model_ids()

static func _profiles() -> Dictionary:
	return ContentRegistry.get_data("economy.station_layouts", {})

static func _init_models() -> Dictionary:
	ContentRegistry.subscribe("station_catalog", refresh, 20)
	return _index_models()

static func refresh() -> void:
	MODEL_BY_ID = _index_models()
	MODEL_IDS = _model_ids()

static func _index_models() -> Dictionary:
	var out := {}
	for row: Dictionary in _profiles().models:
		out[String(row.id)] = row
	return out

static func _model_ids() -> Array:
	var out: Array = []
	for row: Dictionary in _profiles().models:
		out.append(String(row.id))
	return out

static func valid_model(model_id: String) -> bool:
	return MODEL_BY_ID.has(model_id)

static func valid_level(level: int) -> bool:
	return level >= LEVEL_MIN and level <= LEVEL_MAX

static func model_spec(model_id: String) -> Dictionary:
	return MODEL_BY_ID.get(model_id, MODEL_BY_ID[DEFAULT_MODEL])

static func tier_spec(level: int) -> Dictionary:
	var levels: Array = _profiles().levels
	var idx := clampi(level - 1, 0, levels.size() - 1)
	return levels[idx]

static func default_model_for_module(module_kind: int) -> String:
	match module_kind:
		Industry.Module.HABITAT, Industry.Module.SOLAR:
			return "ring"
		Industry.Module.YARD:
			return "drydock"
		Industry.Module.DEFENSE:
			return "fortress"
		Industry.Module.ELECTRONICS, Industry.Module.COMPONENTS, Industry.Module.CHEMICAL:
			return "spindle"
	return "truss"

static func model_of(station: Dictionary) -> String:
	var id := String(station.get("station_model", ""))
	if valid_model(id):
		return id
	return default_model_for_module(int(station.get("module", 0)))

static func level_of(station: Dictionary) -> int:
	if station.has("level"):
		return clampi(int(station.level), LEVEL_MIN, LEVEL_MAX)
	if station.get("capital_yard", false):
		return 5
	var mods: int = station.get("modules", []).size()
	if mods >= 8:
		return 5
	if mods >= 6:
		return 4
	if mods >= 4:
		return 3
	if mods >= 2:
		return 2
	return 1

static func tier_title(station: Dictionary) -> String:
	var lv := level_of(station)
	var m := model_spec(model_of(station))
	var t := tier_spec(lv)
	return "Lv%d %s · %s" % [lv, String(t.name), String(m.name)]

static func slot_cap(station: Dictionary) -> int:
	if station.has("planet_index"):
		return 3
	return int(tier_spec(level_of(station)).slots)

static func habitat_bonus(station: Dictionary) -> int:
	var count := 0
	for mod in station.get("modules", []):
		if int(mod) == Industry.Module.HABITAT:
			count += 1
	if count == 0:
		return 0
	var base_pop := int(tier_spec(level_of(station)).pop_cap)
	return count * maxi(150, roundi(float(base_pop) * 0.15))

static func defense_building_count(station: Dictionary) -> int:
	var count := 0
	for mod in station.get("modules", []):
		if int(mod) == Industry.Module.DEFENSE:
			count += 1
	return count

static func pop_cap(station: Dictionary) -> int:
	if station.has("planet_index"):
		return maxi(320, int(station.get("pop_cap", 900)))
	var lv := level_of(station)
	var base_pop := int(tier_spec(lv).pop_cap)
	var mult := float(model_spec(model_of(station)).pop_mult)
	return maxi(100, roundi(float(base_pop) * mult) + habitat_bonus(station))

static func storage_caps(station: Dictionary) -> Array:
	var lv := level_of(station)
	var tier_mult := float(tier_spec(lv).storage_mult)
	var model_mult := float(model_spec(model_of(station)).storage_mult)
	var total_mult := tier_mult * model_mult
	var caps: Array = []
	for base_cap in Industry.STORAGE_CAPS:
		caps.append(maxi(100, roundi(float(base_cap) * total_mult)))
	return caps

static func production_multiplier(station: Dictionary, module_kind: int) -> float:
	if station.has("planet_index"):
		return 1.0
	var spec := model_spec(model_of(station))
	match module_kind:
		Industry.Module.MINE, Industry.Module.REFINERY, Industry.Module.RECYCLER:
			return float(spec.get("industry_mult", 1.0))
		Industry.Module.ELECTRONICS, Industry.Module.COMPONENTS, Industry.Module.CHEMICAL:
			return float(spec.get("hightech_mult", 1.0))
		Industry.Module.YARD:
			return float(spec.get("yard_mult", 1.0))
	return 1.0

static func shield_multiplier(station: Dictionary) -> float:
	if station.has("planet_index"):
		return 1.0
	var base_mult := float(model_spec(model_of(station)).get("shield_mult", 1.0))
	return base_mult * (1.0 + 0.15 * float(defense_building_count(station)))

static func build_terms(level: int) -> Dictionary:
	var t := tier_spec(clampi(level, LEVEL_MIN, LEVEL_MAX))
	return {
		"level": int(t.level),
		"credits": int(t.build_credits),
		"days": int(t.build_days),
		"bill": Industry.materials(t.build_bill)
	}

static func upgrade_terms(current_level: int) -> Dictionary:
	if current_level >= LEVEL_MAX:
		return {}
	var next_lv := clampi(current_level + 1, LEVEL_MIN + 1, LEVEL_MAX)
	var t := tier_spec(next_lv)
	return {
		"target": next_lv,
		"credits": int(t.upgrade_credits),
		"days": int(t.upgrade_days),
		"bill": Industry.materials(t.upgrade_bill)
	}

static func building_terms() -> Dictionary:
	var raw: Dictionary = Industry.CONSTRUCTION.expansion
	return {
		"credits": int(raw.credits),
		"days": int(raw.days),
		"bill": Industry.materials(raw.bill)
	}

static func sync_station_stats(station: Dictionary) -> void:
	if station.has("planet_index"):
		return
	station.station_model = model_of(station)
	station.level = level_of(station)
	if not station.has("upgrade_days"):
		station.upgrade_days = 0
	if not station.has("upgrade_target"):
		station.upgrade_target = 0
	station.pop_cap = pop_cap(station)
	if station.has("pop"):
		station.pop = mini(int(station.pop), int(station.pop_cap))
	if station.has("storage_cap"):
		station.storage_cap = storage_caps(station)

static func defense_node_specs(model_id: String, level: int) -> Array:
	var m := model_spec(model_id)
	var t := tier_spec(level)
	var outer_count := int(t.node_count)
	var extra := int(m.get("extra_nodes", 0))
	if extra > 0:
		outer_count += extra if level >= 2 else 1
	var nodes: Array = [
		{
			"index": 0,
			"role": "core",
			"label": "指挥核心",
			"norm_pos": Vector2.ZERO,
			"norm_size": Vector2(0.56, 0.56),
			"hull": String(t.core_hull),
		}
	]
	var anchor_list := _outer_anchors(model_id, outer_count)
	var node_hull := String(t.node_hull)
	var roles := ["turret", "shield", "turret", "hangar", "turret", "shield", "turret", "hangar", "turret", "shield"]
	var role_names := {"turret": "炮塔节点", "shield": "盾阵节点", "hangar": "机库节点"}
	for i in range(anchor_list.size()):
		var role: String = roles[i % roles.size()]
		var hull := node_hull
		if role == "hangar" and level >= 3:
			hull = "heron"
		elif role == "shield" and level >= 4:
			hull = "mora"
		nodes.append({
			"index": i + 1,
			"role": role,
			"label": "%d号%s" % [i + 1, role_names[role]],
			"norm_pos": anchor_list[i],
			"norm_size": Vector2(0.24, 0.24),
			"hull": hull,
		})
	return nodes

static func _outer_anchors(model_id: String, count: int) -> Array:
	var pts: Array = []
	if count <= 0:
		return pts
	match model_id:
		"ring":
			for i in range(count):
				var ang := -PI * 0.5 + float(i) * TAU / float(count)
				pts.append(Vector2.from_angle(ang) * 0.36)
		"truss":
			var grid := [
				Vector2(-0.38, -0.16), Vector2(0.38, -0.16),
				Vector2(-0.38, 0.18), Vector2(0.38, 0.18),
				Vector2(0.0, -0.40), Vector2(-0.24, 0.26),
				Vector2(0.24, 0.26), Vector2(0.0, 0.36),
				Vector2(-0.32, -0.28), Vector2(0.32, -0.28),
			]
			for i in range(mini(count, grid.size())):
				pts.append(grid[i])
		"drydock":
			var gantry := [
				Vector2(-0.36, -0.26), Vector2(0.36, -0.26),
				Vector2(-0.36, 0.08), Vector2(0.36, 0.08),
				Vector2(-0.26, -0.38), Vector2(0.26, -0.38),
				Vector2(-0.36, 0.30), Vector2(0.36, 0.30),
				Vector2(0.0, -0.36), Vector2(0.0, 0.30),
			]
			for i in range(mini(count, gantry.size())):
				pts.append(gantry[i])
		"fortress":
			var diamond := [
				Vector2(0.0, -0.38), Vector2(-0.38, 0.0),
				Vector2(0.38, 0.0), Vector2(-0.27, -0.27),
				Vector2(0.27, -0.27), Vector2(-0.27, 0.27),
				Vector2(0.27, 0.27), Vector2(0.0, 0.36),
				Vector2(-0.38, -0.18), Vector2(0.38, -0.18),
			]
			for i in range(mini(count, diamond.size())):
				pts.append(diamond[i])
		"spindle":
			var spire := [
				Vector2(-0.28, -0.16), Vector2(0.28, -0.16),
				Vector2(-0.36, 0.0), Vector2(0.36, 0.0),
				Vector2(-0.28, 0.16), Vector2(0.28, 0.16),
				Vector2(0.0, -0.38), Vector2(0.0, 0.36),
				Vector2(-0.34, -0.12), Vector2(0.34, -0.12),
			]
			for i in range(mini(count, spire.size())):
				pts.append(spire[i])
		_:
			for i in range(count):
				var ang := -PI * 0.5 + float(i) * TAU / float(count)
				pts.append(Vector2.from_angle(ang) * 0.36)
	return pts

static func outpost_spec(group: String) -> Dictionary:
	return _profiles().outposts.get(group, {"model": "truss", "level": 2, "tint": "#b85a4a"})
