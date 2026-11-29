extends RefCounted

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Defenses = preload("res://scripts/battle/defenses.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")

const MAX_REACH := 1900.0
const BERTH_RANGE := 75.0
static var layout_cache: Dictionary = _init_cache()

static func _init_cache() -> Dictionary:
	ContentRegistry.subscribe("station_geometry", refresh, 85)
	return {}

static func refresh() -> void:
	layout_cache.clear()

static func _profiles() -> Dictionary:
	return ContentRegistry.get_data("economy.station_layouts", {})

static func make(berth: Vector2, heading: float, span: float, skin: int) -> Dictionary:
	var size := Vector2(span, span * 0.9)
	var outward := Vector2.from_angle(heading)
	var angle := heading - PI * 0.5
	var center := berth - outward * (size.y * 0.5 + 24.0)
	var bounds := Transform2D(angle, center) * Rect2(-size * 0.5, size)
	return {"center": center, "berth": berth, "angle": angle, "outward": outward, "span": span,
		"size": size, "bounds": bounds, "skin": skin, "solids": [Rect2(-size * 0.5, size)]}

static func layout(station: Dictionary, _unused: Array = []) -> Dictionary:
	var heading := float(station.get("berth_heading", float(absi(hash([station.get("system", 0), station.get("id", 0)])) % 360) * PI / 180.0))
	var outward := Vector2.from_angle(heading)
	var angle := heading - PI * 0.5
	var model_id := Catalog.model_of(station)
	var level := Catalog.level_of(station)
	var pending: bool = int(station.get("build", 0)) > 0
	var upgrading: bool = int(station.get("upgrade_days", 0)) > 0
	var geometry := local_geometry(model_id, level, pending, upgrading).duplicate(true)
	var center: Vector2 = Vector2(station.pos) - outward * float(geometry.berth_offset)
	var transform := Transform2D(angle, center)
	geometry.angle = angle
	geometry.outward = outward
	geometry.berth = Vector2(station.pos)
	geometry.design_origin = center
	geometry.center = center
	geometry.bounds = transform * Rect2(-Vector2(geometry.size) * 0.5, Vector2(geometry.size))
	return geometry

static func berth_for_core(station: Dictionary, core_position: Vector2, heading: float) -> Vector2:
	var level := Catalog.level_of(station)
	var span := float(Catalog.tier_spec(level).span)
	var clearance := float(_profiles().get("berth_clearance", 26.0))
	return core_position + Vector2.from_angle(heading) * (span * 0.5 + clearance)

static func local_geometry(model_id: String, level: int, pending: bool = false, upgrading: bool = false) -> Dictionary:
	var shape := [model_id, level, pending, upgrading]
	if layout_cache.has(shape):
		return layout_cache[shape]
	var tier := Catalog.tier_spec(level)
	var model := Catalog.model_spec(model_id)
	var span := float(tier.span)
	var canvas := int(tier.canvas)
	var clearance := float(_profiles().get("berth_clearance", 26.0))
	var size := Vector2(span, span)
	var node_specs := Catalog.defense_node_specs(model_id, level)
	var parts: Array = []
	var sections: Array = [Rect2(-size * 0.44, size * 0.88)]
	for spec: Dictionary in node_specs:
		var part_center: Vector2 = Vector2(spec.norm_pos) * span
		var part_size: Vector2 = Vector2(spec.norm_size) * span
		var role: String = String(spec.role)
		parts.append({
			"index": int(spec.index),
			"kind": -1 if role == "core" else 3,
			"role": role,
			"label": String(spec.label),
			"hull": String(spec.hull),
			"center": part_center,
			"size": part_size,
			"station_model": model_id,
			"level": level,
			"station_size": size,
			"pending": pending,
		})
		sections.append(Rect2(part_center - part_size * 0.5, part_size))
	var result := {
		"signature": hash(shape),
		"station_model": model_id,
		"level": level,
		"span": span,
		"canvas": canvas,
		"size": size,
		"skin": int(model.skin),
		"core_pos": Vector2.ZERO,
		"berth_offset": span * 0.5 + clearance,
		"parts": parts,
		"solids": sections,
		"pending": pending,
		"upgrading": upgrading,
	}
	if layout_cache.size() >= 128:
		layout_cache.clear()
	layout_cache[shape.duplicate(true)] = result
	return result

static func outpost(base: Dictionary) -> Dictionary:
	var spec := Catalog.outpost_spec(String(base.get("group", "rift_pirates")))
	var model_id := String(base.get("station_model", spec.get("model", "truss")))
	var level := clampi(int(base.get("level", spec.get("level", 2))), Catalog.LEVEL_MIN, Catalog.LEVEL_MAX)
	var heading := float(base.get("berth_heading", float(absi(hash([base.get("group", ""), base.get("pos", Vector2.ZERO)])) % 360) * PI / 180.0))
	var outward := Vector2.from_angle(heading)
	var angle := heading - PI * 0.5
	var geometry := local_geometry(model_id, level, false, false).duplicate(true)
	var center: Vector2 = Vector2(base.pos) - outward * float(geometry.berth_offset)
	var transform := Transform2D(angle, center)
	geometry.angle = angle
	geometry.outward = outward
	geometry.berth = Vector2(base.pos)
	geometry.center = center
	geometry.bounds = transform * Rect2(-Vector2(geometry.size) * 0.5, Vector2(geometry.size))
	geometry.outpost_tint = Color(String(spec.get("tint", "#b85a4a")))
	return geometry

static func docking_range(kind: int) -> float:
	return BERTH_RANGE + float(Defenses.geometry(kind).radius)

static func intersects_body(geom: Dictionary, body: Dictionary) -> bool:
	var local := (Vector2(body.pos) - Vector2(geom.center)).rotated(-geom.angle)
	var radius_sq := float(body.radius) * float(body.radius)
	for section: Rect2 in geom.solids:
		if local.distance_squared_to(local.clamp(section.position, section.end)) <= radius_sq:
			return true
	return false

static func protected_sections(geom: Dictionary, pose: Transform2D) -> Array:
	var result: Array = geom.solids.duplicate()
	var berth: Vector2 = pose.affine_inverse() * geom.berth
	result.append(Rect2(berth - Vector2(75, 0), Vector2(150, 150)))
	return result

static func overlaps(a: Dictionary, b: Dictionary) -> bool:
	if not Rect2(a.bounds).grow(180.0).intersects(Rect2(b.bounds).grow(180.0), true):
		return false
	var a_pose := Transform2D(a.angle, a.center)
	var b_pose := Transform2D(b.angle, b.center)
	var a_sections := protected_sections(a, a_pose)
	var b_sections := protected_sections(b, b_pose)
	var relative := a_pose.affine_inverse() * b_pose
	var ax := relative.x.abs()
	var ay := relative.y.abs()
	for first: Rect2 in a_sections:
		var half := first.size * 0.5
		for second: Rect2 in b_sections:
			var other_half := second.size * 0.5
			var delta := relative * second.get_center() - first.get_center()
			var extent := half + ax * other_half.x + ay * other_half.y
			var other_extent := other_half + Vector2(ax.dot(half), ay.dot(half))
			var other_delta := Vector2(delta.dot(relative.x), delta.dot(relative.y))
			if absf(delta.x) <= extent.x and absf(delta.y) <= extent.y and absf(other_delta.x) <= other_extent.x and absf(other_delta.y) <= other_extent.y:
				return true
	return false

static func departure(station: Dictionary, kind: int, wing: int = -1) -> Vector2:
	var radius := float(Defenses.geometry(kind).radius)
	var heading := float(station.get("berth_heading", float(absi(hash([station.get("system", 0), station.get("id", 0)])) % 360) * PI / 180.0))
	var outward := Vector2.from_angle(heading)
	if wing < 0:
		return station.pos + outward * (radius + 35.0)
	var rank := floori(wing / 2.0) + 1
	var side := -1.0 if wing % 2 == 0 else 1.0
	return station.pos + outward * (radius + 70.0 + rank * 35.0) + outward.orthogonal() * side * (rank * 98.0 + radius)
