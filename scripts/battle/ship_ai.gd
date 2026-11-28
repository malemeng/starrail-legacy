extends RefCounted

const Hulls = preload("res://hull_catalog.gd")
const Defenses = preload("res://scripts/battle/defenses.gd")
const Wings = preload("res://scripts/battle/wings.gd")

const BRAWLER_DPS_BY_SIZE := [28.0, 52.0, 85.0, 130.0]
static var _memory: Dictionary = {}

static func _memo(ship_id: int) -> Dictionary:
	if _memory.size() > 512:
		_memory.clear()
	if not _memory.has(ship_id):
		_memory[ship_id] = {}
	return _memory[ship_id]

## Estimate remaining armor ratio (0.0..1.0) in the four hull quadrants:
## 0 = front (+X), 1 = port (-Y), 2 = starboard (+Y), 3 = aft (-X).
static func armor_quadrants(vessel: Dictionary) -> PackedFloat32Array:
	var grid := Defenses.grid_for(vessel)
	var rating: float = maxf(1.0, float(Hulls.COMBAT[vessel.kind].armor))
	var cell_max: float = maxf(0.0001, rating * 4.0 / float(grid.size()))
	var sums := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var counts := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var cols: int = Defenses.GRID.x
	var rows: int = Defenses.GRID.y
	for y in rows:
		for x in cols:
			var val: float = grid[y * cols + x] / cell_max
			if x >= cols - 2:
				sums[0] += val
				counts[0] += 1.0
			if x <= 1:
				sums[3] += val
				counts[3] += 1.0
			if y <= 1:
				sums[1] += val
				counts[1] += 1.0
			if y >= rows - 2:
				sums[2] += val
				counts[2] += 1.0
	for i in 4:
		sums[i] = clampf(sums[i] / maxf(1.0, counts[i]), 0.0, 1.0)
	return sums

## Return the remaining armor ratio (0.0..1.0) facing a given world angle from the ship.
static func armor_ratio_toward(vessel: Dictionary, world_angle: float) -> float:
	var quads := armor_quadrants(vessel)
	var rel := angle_difference(float(vessel.heading), world_angle)
	var abs_rel := absf(rel)
	if abs_rel <= PI * 0.28:
		return quads[0]
	if abs_rel >= PI * 0.72:
		return quads[3]
	return quads[1] if rel < 0.0 else quads[2]

## Choose a heading that presents the healthiest armor quadrant toward threat_angle.
static func healthiest_armor_heading(vessel: Dictionary, threat_angle: float) -> float:
	var quads := armor_quadrants(vessel)
	var best_idx := 0
	var best_score := quads[0] + 0.08
	var offsets := [0.0, -PI * 0.5, PI * 0.5, PI]
	for i in range(1, 4):
		var target_heading := threat_angle - float(offsets[i])
		var turn_cost := absf(angle_difference(float(vessel.heading), target_heading)) / PI
		var score := quads[i] - turn_cost * 0.14
		if score > best_score:
			best_score = score
			best_idx = i
	return threat_angle - float(offsets[best_idx])

## True when a ship with fighter bays relies primarily on its wings rather than direct gun brawling.
static func is_standoff_carrier(vessel: Dictionary) -> bool:
	var model: Dictionary = Hulls.MODELS[vessel.kind]
	if int(model.get("fighter_bays", 0)) <= 0:
		return false
	if Wings.operation_range(vessel) <= 150.0:
		return false
	var state: Dictionary = vessel.battle
	var sustained_dps := 0.0
	for weapon: Dictionary in state.get("engagement_weapons", []):
		if state.disabled_slots[weapon.slot] > 0.55:
			continue
		if not weapon.ammo:
			sustained_dps += float(weapon.dps)
	var size_idx := clampi(int(model.size), 0, BRAWLER_DPS_BY_SIZE.size() - 1)
	return sustained_dps < float(BRAWLER_DPS_BY_SIZE[size_idx])

## Compute heading offset (added to aim_angle) so broadside ships present their main batteries
## while bow-focused ships point straight at the target.
static func optimal_facing_offset(vessel: Dictionary) -> float:
	var state: Dictionary = vessel.battle
	var mounts: Array = Hulls.MODELS[vessel.kind].mounts
	var front_dps := 0.0
	var port_dps := 0.0
	var starboard_dps := 0.0
	var port_angle_sum := 0.0
	var starboard_angle_sum := 0.0
	var front_limit := deg_to_rad(38.0)
	var rear_limit := deg_to_rad(145.0)
	for weapon: Dictionary in state.get("engagement_weapons", []):
		var slot: int = weapon.slot
		if state.disabled_slots[slot] > 0.55:
			continue
		if weapon.ammo and state.magazines[slot] < 1.0:
			continue
		var dps: float = maxf(1.0, float(weapon.dps))
		var mount: Dictionary = mounts[slot]
		var facing := deg_to_rad(float(mount.facing))
		var abs_f := absf(facing)
		if abs_f <= front_limit:
			front_dps += dps
		elif facing < -front_limit and abs_f <= rear_limit:
			port_dps += dps
			port_angle_sum += facing * dps
		elif facing > front_limit and abs_f <= rear_limit:
			starboard_dps += dps
			starboard_angle_sum += facing * dps
	var memo := _memo(int(vessel.id))
	var best_side := maxf(port_dps, starboard_dps)
	if best_side <= 0.0 or best_side <= front_dps * 1.15:
		memo.erase("broadside_side")
		return 0.0
	var chosen_side := 0
	if port_dps > starboard_dps * 1.2:
		chosen_side = -1
	elif starboard_dps > port_dps * 1.2:
		chosen_side = 1
	else:
		# Symmetric broadside hull (e.g. Conquest): prefer healthier armor side with hysteresis.
		var quads := armor_quadrants(vessel)
		var prev_side: int = int(memo.get("broadside_side", 0))
		var port_health := quads[1] + (0.12 if prev_side == -1 else 0.0)
		var stbd_health := quads[2] + (0.12 if prev_side == 1 else 0.0)
		if port_health > stbd_health + 0.02:
			chosen_side = -1
		elif stbd_health > port_health + 0.02:
			chosen_side = 1
		else:
			chosen_side = prev_side if prev_side != 0 else (-1 if int(vessel.id) % 2 == 0 else 1)
	memo.broadside_side = chosen_side
	var avg_facing := (port_angle_sum / port_dps) if chosen_side < 0 else (starboard_angle_sum / starboard_dps)
	# Clamp offset so the ship keeps a clean broadside angle without over-rotating backward.
	return -clampf(avg_facing, -PI * 0.55, PI * 0.55)

## Build a lightweight per-frame fleet blackboard for a single star system (O(N)).
static func build_fleet_context(world, system_id: int, battle_api) -> Dictionary:
	var focus_counts := {}
	var focus_power := {}
	var vips := {}
	var ships_by_flag := {}
	var player_ship_id: int = world.ride().get("id", 0) if world.has_method("ride") else 0
	for ship: Dictionary in world.ships.values():
		if not battle_api.available(ship, system_id):
			continue
		var flag: int = int(ship.flag)
		if not ships_by_flag.has(flag):
			ships_by_flag[flag] = []
			focus_counts[flag] = {}
			focus_power[flag] = {}
			vips[flag] = []
		ships_by_flag[flag].append(ship)
		var tid: int = int(ship.battle.get("target_id", 0))
		if tid != 0:
			focus_counts[flag][tid] = int(focus_counts[flag].get(tid, 0)) + 1
			var power := float(Hulls.MODELS[ship.kind].get("power", 10.0))
			focus_power[flag][tid] = float(focus_power[flag].get(tid, 0.0)) + power
		var model: Dictionary = Hulls.MODELS[ship.kind]
		var is_vip: bool = ship.id == player_ship_id or is_standoff_carrier(ship)
		if not is_vip and int(model.size) >= 2:
			var st: Dictionary = ship.battle
			if st.get("overload", 0.0) > 0.0 or st.get("vent", false) or st.get("ai", "") == "降盾散热":
				is_vip = true
		if is_vip:
			vips[flag].append(ship)
	return {
		"focus_counts": focus_counts,
		"focus_power": focus_power,
		"vips": vips,
		"ships_by_flag": ships_by_flag,
	}

## Fleet coordination target score multiplier: encourages smart focus fire on tough/overloaded
## targets while preventing overkill pile-ups on weak or nearly dead ships.
static func fleet_target_multiplier(vessel: Dictionary, candidate: Dictionary, fleet_ctx: Dictionary) -> float:
	if fleet_ctx.is_empty():
		return 1.0
	var flag: int = int(vessel.flag)
	var counts: Dictionary = fleet_ctx.get("focus_counts", {}).get(flag, {})
	var powers: Dictionary = fleet_ctx.get("focus_power", {}).get(flag, {})
	var others_targeting: int = int(counts.get(candidate.id, 0))
	if int(vessel.battle.get("target_id", 0)) == int(candidate.id) and others_targeting > 0:
		others_targeting -= 1
	var cand_model: Dictionary = Hulls.MODELS[candidate.kind]
	var cand_size: int = int(cand_model.size)
	var cand_hp_frac: float = float(candidate.hp) / maxf(1.0, float(cand_model.hp))
	var mult := 1.0
	# Anti-overkill: don't pile 3+ ships onto a dying or tiny target.
	var max_ideal := 1 if (cand_size == 0 or cand_hp_frac < 0.25) else (2 if cand_size == 1 else (3 if cand_size == 2 else 4))
	if others_targeting > 0 and others_targeting < max_ideal:
		# Mild focus fire bonus on heavy or overloaded targets to break shields fast.
		if cand_size >= 2 or candidate.battle.get("overload", 0.0) > 0.0:
			mult *= 1.18
	elif others_targeting >= max_ideal:
		var excess := others_targeting - max_ideal + 1
		var assigned_power := float(powers.get(candidate.id, 0.0))
		var cand_power := maxf(10.0, float(cand_model.get("power", 10.0)))
		if assigned_power > cand_power * (1.2 if cand_hp_frac < 0.35 else 2.0) or excess >= 1:
			mult *= clampf(1.0 / (1.0 + 0.42 * float(excess)), 0.32, 0.78)
	# Protect VIP allies: boost priority of enemies closing in on our carriers / overloaded capitals.
	var ally_vips: Array = fleet_ctx.get("vips", {}).get(flag, [])
	for vip: Dictionary in ally_vips:
		if vip.id == vessel.id:
			continue
		var d_sq: float = Vector2(candidate.pos).distance_squared_to(vip.pos)
		if d_sq < 320.0 * 320.0:
			mult *= 1.28
			break
	return mult

## Evaluate turn/arc penalty so heavy ships favor enemies near their primary firing arc
## instead of spinning endlessly after flanking frigates.
static func arc_turn_factor(vessel: Dictionary, candidate: Dictionary) -> float:
	var size: int = int(Hulls.MODELS[vessel.kind].size)
	if size <= 0:
		return 1.0
	var to_cand := (Vector2(candidate.pos) - Vector2(vessel.pos)).angle()
	var preferred_heading := to_cand + optimal_facing_offset(vessel)
	var diff := absf(angle_difference(float(vessel.heading), preferred_heading))
	var max_penalty := 0.14 if size == 1 else (0.34 if size == 2 else 0.46)
	return lerpf(1.0, 1.0 - max_penalty, clampf(diff / PI, 0.0, 1.0))

## Analyze incoming enemy projectiles for shield/phase/armor-tanking decisions and OMNI shield aim.
static func analyze_threats(world, vessel: Dictionary, projectiles: Array, scanning_threats: bool, fire_control: Variant) -> Dictionary:
	var imminent := false
	var he_or_missile := false
	var kinetic_threat := 0.0
	var heavy_threat := 0.0
	var weighted_dir := Vector2.ZERO
	var total_weight := 0.0
	var origin := Vector2(vessel.pos)
	var hull_radius: float = float(Defenses.geometry(vessel.kind).radius)
	var scan_radius := maxf(128.0, hull_radius + 110.0)
	var scan_radius_sq := scan_radius * scan_radius
	if scanning_threats and fire_control != null:
		imminent = fire_control.imminent(world, vessel, projectiles)
	if not scanning_threats or imminent:
		for projectile: Dictionary in projectiles:
			if projectile.system != vessel.system or not world.enemy(vessel, projectile):
				continue
			var to_self := origin - Vector2(projectile.pos)
			var dist_sq := to_self.length_squared()
			if dist_sq >= scan_radius_sq:
				continue
			var vel := Vector2(projectile.vel)
			var speed_sq := vel.length_squared()
			if speed_sq > 0.01:
				var approach := vel.dot(to_self)
				if approach <= 0.0:
					continue
				# Ignore shots clearly passing wide of the hull.
				var perp := absf(to_self.cross(vel)) / sqrt(speed_sq)
				if perp > hull_radius + 26.0:
					continue
			imminent = true
			var dist := maxf(12.0, sqrt(dist_sq))
			var dmg := float(projectile.get("damage", 10.0))
			var dtype := int(projectile.get("type", 2))
			var is_missile := bool(projectile.get("missile", false))
			var urgency := clampf(scan_radius / dist, 1.0, 4.0)
			var weight := maxf(4.0, dmg) * urgency
			if is_missile or dtype == 1:
				he_or_missile = true
				heavy_threat += dmg * urgency
				weight *= 1.8
			elif dtype == 0 or dtype == 3:
				kinetic_threat += dmg * urgency
			else:
				heavy_threat += dmg * urgency * 0.85
			weighted_dir += (Vector2(projectile.pos) - origin).normalized() * weight
			total_weight += weight
	var shield_aim := Vector2.INF
	if total_weight > 0.0 and weighted_dir.length_squared() > 0.0001:
		shield_aim = origin + weighted_dir.normalized() * 140.0
	return {
		"imminent": imminent,
		"he_or_missile": he_or_missile,
		"kinetic_only": imminent and not he_or_missile and heavy_threat < 18.0 and kinetic_threat > 0.0,
		"heavy_threat": heavy_threat,
		"shield_aim": shield_aim,
	}

## Scan secondary enemies to compute crossfire avoidance vector, dynamic strafe side (with hysteresis),
## and whether any hostile ship is dangerously close (for safe venting).
static func tactical_evasion(world, vessel: Dictionary, primary_foe: Dictionary, delta: float, battle_api, fleet_ctx: Dictionary = {}) -> Dictionary:
	var origin := Vector2(vessel.pos)
	var axis := (Vector2(primary_foe.pos) - origin).normalized()
	if axis.is_zero_approx():
		axis = Vector2.from_angle(float(vessel.heading))
	var right_perp := axis.orthogonal()
	var avoid := Vector2.ZERO
	var right_pressure := 0.0
	var left_pressure := 0.0
	var nearby_danger := false
	var scan_sq := 520.0 * 520.0
	for other: Dictionary in world.ships.values():
		if other.id == vessel.id or other.id == primary_foe.id or not battle_api.available(other, vessel.system):
			continue
		if not world.enemy(vessel, other):
			continue
		var diff := origin - Vector2(other.pos)
		var dist_sq := diff.length_squared()
		if dist_sq >= scan_sq or dist_sq < 0.01:
			continue
		var dist := sqrt(dist_sq)
		var threat_w := clampf((520.0 - dist) / 520.0, 0.0, 1.0) * (1.0 + 0.25 * float(Hulls.MODELS[other.kind].size))
		if dist < 245.0:
			nearby_danger = true
			avoid += (diff / dist) * threat_w * 0.85
		else:
			avoid += (diff / dist) * threat_w * 0.42
		var side_proj := (-diff).dot(right_perp)
		if side_proj > 0.0:
			right_pressure += threat_w
		else:
			left_pressure += threat_w
	var memo := _memo(int(vessel.id))
	var timer := float(memo.get("strafe_timer", 0.0)) - delta
	var strafe_side := float(memo.get("strafe_side", 1.0 if int(vessel.id) % 2 == 1 else -1.0))
	if timer <= 0.0:
		# Prefer strafing away from the higher secondary-enemy pressure side.
		if right_pressure > left_pressure + 0.22:
			strafe_side = -1.0
		elif left_pressure > right_pressure + 0.22:
			strafe_side = 1.0
		memo.strafe_side = strafe_side
		memo.strafe_timer = 1.25
	else:
		memo.strafe_timer = timer
	# Frontline / escort screening bias: position between VIP ally and primary_foe when appropriate.
	var screen_bias := Vector2.ZERO
	var role: String = str(vessel.get("fleet_role", ""))
	var is_escort_role := role in ["INTERCEPT", "DEFEND"] or (int(Hulls.MODELS[vessel.kind].size) <= 1 and not is_standoff_carrier(vessel))
	if is_escort_role and not fleet_ctx.is_empty():
		var ally_vips: Array = fleet_ctx.get("vips", {}).get(int(vessel.flag), [])
		var best_vip := {}
		var nearest_vip_sq := 460.0 * 460.0
		for vip: Dictionary in ally_vips:
			if vip.id == vessel.id:
				continue
			var d_sq := Vector2(vip.pos).distance_squared_to(primary_foe.pos)
			if d_sq < nearest_vip_sq:
				nearest_vip_sq = d_sq
				best_vip = vip
		if not best_vip.is_empty():
			var vip_pos := Vector2(best_vip.pos)
			var screen_spot := vip_pos + (Vector2(primary_foe.pos) - vip_pos).normalized() * minf(155.0, sqrt(nearest_vip_sq) * 0.45)
			var to_spot := screen_spot - origin
			if to_spot.length_squared() > 45.0 * 45.0:
				screen_bias = to_spot.normalized() * 0.35
	return {
		"avoid": avoid.limit_length(0.75),
		"lateral_sign": strafe_side,
		"nearby_danger": nearby_danger,
		"screen_bias": screen_bias,
	}

## Determine whether venting flux right now is safe (no imminent projectiles and no close flankers),
## or opportunistically advantageous (primary foe overloaded/venting while safe).
static func can_safe_vent(vessel: Dictionary, foe: Dictionary, foe_dist: float, threats: Dictionary, evasion: Dictionary, battle_api) -> bool:
	if threats.get("imminent", false):
		return false
	if evasion.get("nearby_danger", false):
		return false
	var flux: float = battle_api.fraction(vessel)
	var foe_helpless: bool = foe.battle.get("overload", 0.0) > 0.4 or foe.battle.get("vent", false)
	if foe_helpless and flux > 0.45 and foe_dist > 140.0:
		return true
	return foe_dist > 210.0 and flux > 0.38
