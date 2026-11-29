extends RefCounted

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Hulls = preload("res://hull_catalog.gd")
const Economy = preload("res://economy.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")
const Art = preload("res://scripts/ui/station_art.gd")

static var outlines: Dictionary = _init_outlines()

static func _init_outlines() -> Dictionary:
	ContentRegistry.subscribe("station_armament", refresh, 85)
	return {}

static func refresh() -> void:
	outlines.clear()

static func node_specs(site: Dictionary) -> Array:
	return Catalog.defense_node_specs(Catalog.model_of(site), Catalog.level_of(site))

static func node_count(site: Dictionary) -> int:
	if site.is_empty() or site.get("landing_only", false):
		return 0
	return node_specs(site).size()

static func node_spec(site: Dictionary, index: int) -> Dictionary:
	var specs := node_specs(site)
	if index < 0 or index >= specs.size():
		return {}
	return specs[index]

## Use ship fitting profiles so mount families, weapon IDs, magazines and OP retain
## their normal meanings. Indices follow defense nodes: 0 = core, 1..N = outer nodes.
static func profile(site: Dictionary, index: int) -> int:
	var spec := node_spec(site, index)
	if spec.is_empty():
		return Hulls.kind_for_reference("enforcer")
	return Hulls.kind_for_reference(String(spec.hull))

static func _solid_armor_pixel(im: Image, px: int, py: int) -> bool:
	var w := im.get_width()
	var h := im.get_height()
	if px < 2 or py < 2 or px >= w - 2 or py >= h - 2:
		return false
	if im.get_pixel(px, py).a < 0.85:
		return false
	for dy in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if im.get_pixel(px + dx, py + dy).a < 0.6:
				return false
	return true

static func _snap_to_station_hull(im: Image, part: Dictionary, off: Vector2) -> Vector2:
	var st_size: Vector2 = Vector2(part.get("station_size", Vector2.ZERO))
	if st_size.x <= 0.0 or st_size.y <= 0.0:
		return off
	var center: Vector2 = Vector2(part.get("center", Vector2.ZERO))
	var w := im.get_width()
	var h := im.get_height()
	var uv: Vector2 = (center + off) / st_size + Vector2(0.5, 0.5)
	var px := clampi(roundi(uv.x * float(w)), 0, w - 1)
	var py := clampi(roundi(uv.y * float(h)), 0, h - 1)
	if _solid_armor_pixel(im, px, py):
		return off
	var best := Vector2i(-1, -1)
	var best_d := 1e12
	var max_r := maxi(w, h)
	for r in range(1, max_r):
		var found := false
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var nx := px + dx
				var ny := py + dy
				if _solid_armor_pixel(im, nx, ny):
					var d := float(dx * dx + dy * dy)
					if d < best_d:
						best_d = d
						best = Vector2i(nx, ny)
						found = true
		if found:
			break
	if best.x < 0:
		return off
	var snapped_uv := Vector2((float(best.x) + 0.5) / float(w), (float(best.y) + 0.5) / float(h))
	return (snapped_uv - Vector2(0.5, 0.5)) * st_size - center

static func mount_offsets(part: Dictionary) -> PackedVector2Array:
	var key: String = "core" if String(part.get("role", "core")) == "core" else "defense"
	var im: Image = null
	if part.has("station_model") and part.has("station_size"):
		im = Art.station_image(String(part.station_model), int(part.get("level", 1)), Color.WHITE)
	var points := PackedVector2Array()
	for pixel in ContentRegistry.get_data("economy.station_mounts", {})[key]:
		var off := ((Vector2(pixel[0], pixel[1]) + Vector2(0.5, 0.5)) / 80.0 - Vector2(0.5, 0.5)) * Vector2(part.size)
		if im != null:
			off = _snap_to_station_hull(im, part, off)
		points.append(off)
	return points

static func module_outline(part: Dictionary) -> PackedVector2Array:
	var mask_kind: int = -1 if String(part.get("role", "core")) == "core" else Industry.Module.DEFENSE
	if not outlines.has(mask_kind):
		var mask := Art.module_image(mask_kind, Color.WHITE)
		var vertices := PackedVector2Array()
		for y in mask.get_height():
			var left := mask.get_width()
			var right := -1
			for x in mask.get_width():
				if mask.get_pixel(x, y).a >= 0.5:
					left = mini(left, x)
					right = x
			if right >= 0:
				for edge in [left, right + 1]:
					for height in [y, y + 1]:
						vertices.append(Vector2(edge, height) / Vector2(mask.get_size()) - Vector2(0.5, 0.5))
		var hull := Geometry2D.convex_hull(vertices)
		hull.remove_at(hull.size() - 1)
		outlines[mask_kind] = hull
	return Transform2D(0.0, part.size, 0.0, Vector2.ZERO) * PackedVector2Array(outlines[mask_kind])

static func label(_world, site: Dictionary, index: int) -> String:
	var spec := node_spec(site, index)
	if spec.is_empty():
		return "防御节点 %d" % index
	return String(spec.label)

static func fitting(site: Dictionary, index: int) -> Hulls.Fitting:
	var kind := profile(site, index)
	var fit := Hulls.stock_fitting(kind)
	var spec := node_spec(site, index)
	var role := String(spec.get("role", "core"))
	var level := Catalog.level_of(site)
	var def_count := Catalog.defense_building_count(site)
	if role == "core":
		var base_wings := ["wasp_wing", "talon_wing", "thunder_wing", "wasp_wing", "claw_wing", "dagger_wing", "broadsword_wing", "thunder_wing"]
		var count := clampi(level + 1 + def_count, 2, base_wings.size())
		var assigned: Array[String] = []
		for wi in range(count):
			assigned.append(base_wings[wi])
		fit.wings.assign(assigned)
	elif role == "hangar":
		fit.wings.assign(["broadsword_wing", "talon_wing", "dagger_wing"])
	elif role == "shield" and def_count > 0:
		fit.wings.assign(["wasp_wing"])
	var weapons: Dictionary = site.get("module_armaments", {}).get(index, {})
	for slot in fit.weapons.size():
		var id: String = Hulls.slot_spec(kind, slot).id
		if weapons.get(id) is String and Hulls.weapon_compatible(kind, slot, weapons[id]):
			fit.weapons[slot] = weapons[id]
	return fit if Hulls.fitting_cost(kind, fit) >= 0 else Hulls.stock_fitting(kind)

static func valid_module(site: Dictionary, index: int) -> bool:
	return not site.is_empty() and not site.get("landing_only", false) and int(site.get("build", 0)) == 0 and index >= 0 and index < node_count(site)

static func inspect(world, site: Dictionary, index: int = -1, slot: int = -1) -> Dictionary:
	if not valid_module(site, 0):
		return {"ok": false, "reason": "本站尚无可用的站防武备。"}
	var info := {"ok": true, "port": site.id, "modules": []}
	var shield_mult := Catalog.shield_multiplier(site)
	for i in range(node_count(site)):
		var k := profile(site, i)
		var fit := fitting(site, i)
		var aircraft := 0
		for id in fit.wings:
			aircraft += int(Hulls.wing_spec(id).count)
		info.modules.append({
			"module": i,
			"name": label(world, site, i),
			"shield": roundi(float(Hulls.capacity({"kind": k, "fit": fit})) * shield_mult),
			"slots": fit.weapons.size(),
			"wings": fit.wings.duplicate(),
			"aircraft": aircraft,
		})
	if index == -1:
		return info
	if not valid_module(site, index):
		return {"ok": false, "reason": "无此防御节点。"}
	var kind := profile(site, index)
	var fit := fitting(site, index)
	info.module = index
	info.mounts = []
	info.op = Hulls.COMBAT[kind].op
	info.used_op = Hulls.fitting_cost(kind, fit)
	for i in fit.weapons.size():
		var mount := Hulls.slot_spec(kind, i)
		info.mounts.append({"slot": i, "id": mount.id, "family": mount.family, "size": mount.size, "builtin": mount.builtin, "weapon": fit.weapons[i]})
	if slot >= 0 and slot < fit.weapons.size():
		info.offers = Economy.station_weapons(world, site).filter(func(key): return Hulls.weapon_compatible(kind, slot, key))
		if not Hulls.slot_spec(kind, slot).builtin and fit.weapons[slot] != "":
			info.offers.append("")
	return info

static func quote(world, site: Dictionary, index: int, slot: int, weapon: String) -> Dictionary:
	if not valid_module(site, index) or not world.Dividends.can_manage(world, site) or world.active().loc != site.id:
		return {"ok": false, "reason": "须在所管理的空间站内进行换装。"}
	if site.has("assault"):
		return {"ok": false, "reason": "交战期间不能更换防御节点武器。"}
	return Economy.weapon_refit_quote(world, site, profile(site, index), fitting(site, index), slot, weapon, false, int(world.active().wallet))

static func refit(world, site: Dictionary, index: int, slot: int, weapon: String, expected: Variant = null) -> Dictionary:
	var offer := quote(world, site, index, slot, weapon)
	if not offer.ok:
		return offer
	if expected != null and expected != offer.current:
		return {"ok": false, "reason": "原武器已变更，请重新查看挂点。"}
	if weapon != "" and not Industry.consume(site, Economy.weapon_materials(weapon)):
		return {"ok": false, "reason": "本站制造材料不足。"}
	world.credit(world.player, -int(offer.net))
	world.Treasury.post(world, site, int(offer.net), "站防节点换装")
	var fit: Dictionary = site.get_or_add("module_armaments", {}).get_or_add(index, {})
	fit[Hulls.slot_spec(profile(site, index), slot).id] = weapon
	return {"ok": true, "port": site.id, "module": index, "slot": slot, "weapon": weapon, "net": offer.net}
