extends RefCounted

const PatchEngine = preload("res://scripts/core/patch_engine.gd")

const WEAPON_FAMILIES := ["ballistic", "energy", "missile", "builtin"]
const EVENT_ACTIONS := ["on_dock_regular_port", "on_dock_wild_port", "on_trade", "on_monthly_pulse",
	"on_battle_victory", "on_ship_captured", "on_succession", "on_hyperspace_jump"]
const LEGACY_HOOKS := ["dock", "jump", "monthly", "battle", "trade", "succession"]
const LEGACY_EFFECTS := ["aid", "risk", "work", "study", "investigate"]

static func _finite(val: Variant) -> bool:
	return typeof(val) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(val))

static func _int_range(val: Variant, low: int, high: int) -> bool:
	return _finite(val) and float(val) == floorf(float(val)) and int(val) >= low and int(val) <= high

static func _nonempty_str(val: Variant) -> bool:
	return val is String and not String(val).strip_edges().is_empty()

static func validate_weapons(weapons: Variant, errors: Array, file_label: String = "fleet.weapons") -> void:
	if not weapons is Dictionary:
		errors.append({"file": file_label, "path": "$", "message": "Expected Dictionary"})
		return
	for wid in weapons:
		var w: Variant = weapons[wid]
		var prefix := "weapons.%s" % str(wid)
		if not w is Dictionary:
			errors.append({"file": file_label, "path": prefix, "message": "Weapon entry must be a Dictionary"})
			continue
		if not _nonempty_str(w.get("name")):
			errors.append({"file": file_label, "path": prefix + ".name", "message": "Missing non-empty weapon name"})
		if not w.get("family") is String or String(w.family) not in WEAPON_FAMILIES:
			errors.append({"file": file_label, "path": prefix + ".family", "message": "Invalid weapon family '%s'" % str(w.get("family"))})
		if not _int_range(w.get("type"), 0, 3):
			errors.append({"file": file_label, "path": prefix + ".type", "message": "Damage type must be integer 0..3"})
		if not _int_range(w.get("mount"), 1, 3):
			errors.append({"file": file_label, "path": prefix + ".mount", "message": "Mount size must be integer 1..3"})
		if not _int_range(w.get("op"), 0, 1000):
			errors.append({"file": file_label, "path": prefix + ".op", "message": "OP cost must be integer >= 0"})
		for num_field in ["damage", "flux", "cool", "speed", "range", "turn_rate"]:
			if not _finite(w.get(num_field)) or float(w[num_field]) < 0.0:
				errors.append({"file": file_label, "path": "%s.%s" % [prefix, num_field], "message": "Must be finite number >= 0"})

static func validate_ship_systems(systems: Variant, errors: Array, file_label: String = "fleet.ship_systems") -> void:
	if not systems is Dictionary:
		errors.append({"file": file_label, "path": "$", "message": "Expected Dictionary"})
		return
	for sid in systems:
		var sys: Variant = systems[sid]
		var prefix := "ship_systems.%s" % str(sid)
		if not sys is Dictionary:
			errors.append({"file": file_label, "path": prefix, "message": "Ship system entry must be a Dictionary"})
			continue
		if not _nonempty_str(sys.get("label", sys.get("name", ""))):
			errors.append({"file": file_label, "path": prefix + ".label", "message": "Missing label or name"})
		for num_field in ["duration", "cool", "flux"]:
			if sys.has(num_field) and (not _finite(sys[num_field]) or float(sys[num_field]) < 0.0):
				errors.append({"file": file_label, "path": "%s.%s" % [prefix, num_field], "message": "Must be finite number >= 0"})

static func validate_station_layouts(layouts: Variant, errors: Array, file_label: String = "economy.station_layouts") -> void:
	if not layouts is Dictionary:
		errors.append({"file": file_label, "path": "$", "message": "Expected Dictionary"})
		return
	var models: Variant = layouts.get("models")
	if not models is Array or models.is_empty():
		errors.append({"file": file_label, "path": "models", "message": "Expected non-empty Array"})
	else:
		var seen := {}
		for i in range(models.size()):
			var m: Variant = models[i]
			var prefix := "models[%d]" % i
			if not m is Dictionary or not PatchEngine.valid_id(m.get("id")):
				errors.append({"file": file_label, "path": prefix + ".id", "message": "Invalid model id"})
				continue
			if seen.has(m.id):
				errors.append({"file": file_label, "path": prefix + ".id", "message": "Duplicate station model id '%s'" % m.id})
			seen[m.id] = true
			if not _nonempty_str(m.get("name")):
				errors.append({"file": file_label, "path": prefix + ".name", "message": "Missing station model name"})
			for mult in ["pop_mult", "storage_mult", "yard_mult", "industry_mult", "hightech_mult", "shield_mult"]:
				if m.has(mult) and (not _finite(m[mult]) or float(m[mult]) <= 0.0):
					errors.append({"file": file_label, "path": "%s.%s" % [prefix, mult], "message": "Multiplier must be > 0"})
	var levels: Variant = layouts.get("levels")
	if not levels is Array or levels.is_empty():
		errors.append({"file": file_label, "path": "levels", "message": "Expected non-empty Array"})
	else:
		for i in range(levels.size()):
			var lv: Variant = levels[i]
			var prefix := "levels[%d]" % i
			if not lv is Dictionary or not _int_range(lv.get("level"), 1, 20):
				errors.append({"file": file_label, "path": prefix + ".level", "message": "Invalid level integer"})
				continue
			for req in ["slots", "pop_cap", "span", "canvas"]:
				if not _finite(lv.get(req)) or float(lv[req]) <= 0.0:
					errors.append({"file": file_label, "path": "%s.%s" % [prefix, req], "message": "Must be positive number"})

static func normalize_industry_slots(industry: Dictionary) -> void:
	for category in ["wares", "modules", "storage"]:
		var rows: Variant = industry.get(category)
		if not rows is Array:
			continue
		var max_slot := -1
		for row in rows:
			if row is Dictionary and row.has("slot") and _finite(row.slot):
				max_slot = maxi(max_slot, int(row.slot))
		for row in rows:
			if row is Dictionary and not row.has("slot"):
				max_slot += 1
				row.slot = max_slot

static func validate_industry(industry: Variant, errors: Array, file_label: String = "economy.industry") -> void:
	if not industry is Dictionary:
		errors.append({"file": file_label, "path": "$", "message": "Expected Dictionary"})
		return
	normalize_industry_slots(industry)
	var storage_ids := {}
	var ware_ids := {}
	var storage_rows: Variant = industry.get("storage")
	if not storage_rows is Array or storage_rows.is_empty():
		errors.append({"file": file_label, "path": "storage", "message": "Expected non-empty Array"})
	else:
		for i in range(storage_rows.size()):
			var s: Variant = storage_rows[i]
			if not s is Dictionary or not PatchEngine.valid_id(s.get("id")) or storage_ids.has(s.id):
				errors.append({"file": file_label, "path": "storage[%d]" % i, "message": "Invalid or duplicate storage id"})
				continue
			storage_ids[s.id] = true
			if not _finite(s.get("capacity")) or int(s.capacity) <= 0:
				errors.append({"file": file_label, "path": "storage[%d].capacity" % i, "message": "Capacity must be > 0"})

	var ware_rows: Variant = industry.get("wares")
	if not ware_rows is Array or ware_rows.is_empty():
		errors.append({"file": file_label, "path": "wares", "message": "Expected non-empty Array"})
	else:
		for i in range(ware_rows.size()):
			var w: Variant = ware_rows[i]
			if not w is Dictionary or not PatchEngine.valid_id(w.get("id")) or ware_ids.has(w.id):
				errors.append({"file": file_label, "path": "wares[%d]" % i, "message": "Invalid or duplicate ware id"})
				continue
			ware_ids[w.id] = true
			if not _nonempty_str(w.get("name")):
				errors.append({"file": file_label, "path": "wares[%d].name" % i, "message": "Missing ware name"})
			if not storage_ids.has(w.get("storage", "")):
				errors.append({"file": file_label, "path": "wares[%d].storage" % i, "message": "Unknown storage group '%s'" % str(w.get("storage"))})
			if not _finite(w.get("price")) or int(w.price) <= 0:
				errors.append({"file": file_label, "path": "wares[%d].price" % i, "message": "Price must be > 0"})

	var module_rows: Variant = industry.get("modules")
	if not module_rows is Array or module_rows.is_empty():
		errors.append({"file": file_label, "path": "modules", "message": "Expected non-empty Array"})
	else:
		var mod_ids := {}
		for i in range(module_rows.size()):
			var m: Variant = module_rows[i]
			if not m is Dictionary or not PatchEngine.valid_id(m.get("id")) or mod_ids.has(m.id):
				errors.append({"file": file_label, "path": "modules[%d]" % i, "message": "Invalid or duplicate module id"})
				continue
			mod_ids[m.id] = true
			if not _nonempty_str(m.get("name")):
				errors.append({"file": file_label, "path": "modules[%d].name" % i, "message": "Missing module name"})
			for r_idx in range(m.get("recipes", []).size()):
				var rec: Variant = m.recipes[r_idx]
				var rpath := "modules[%d].recipes[%d]" % [i, r_idx]
				if not rec is Dictionary or not rec.get("in") is Dictionary or not ware_ids.has(rec.get("out", "")):
					errors.append({"file": file_label, "path": rpath, "message": "Invalid recipe or unknown output ware"})
					continue
				for in_ware in rec["in"]:
					if not ware_ids.has(in_ware):
						errors.append({"file": file_label, "path": "%s.in.%s" % [rpath, str(in_ware)], "message": "Unknown input ware '%s'" % str(in_ware)})

static func validate_events(events: Variant, errors: Array, file_label: String = "events.authored") -> void:
	if not events is Array:
		errors.append({"file": file_label, "path": "$", "message": "Expected Array"})
		return
	var seen := {}
	for i in range(events.size()):
		var ev: Variant = events[i]
		var prefix := "events[%d]" % i
		if not ev is Dictionary or not PatchEngine.valid_id(ev.get("id")):
			errors.append({"file": file_label, "path": prefix + ".id", "message": "Invalid or missing event id"})
			continue
		if seen.has(ev.id):
			errors.append({"file": file_label, "path": prefix + ".id", "message": "Duplicate event id '%s'" % ev.id})
		seen[ev.id] = true
		for key in ["title", "body"]:
			if not _nonempty_str(ev.get(key)):
				errors.append({"file": file_label, "path": "%s.%s" % [prefix, key], "message": "Missing non-empty '%s'" % key})
		if ev.has("on_action"):
			if String(ev.on_action) not in EVENT_ACTIONS:
				errors.append({"file": file_label, "path": prefix + ".on_action", "message": "Unknown on_action '%s'" % str(ev.on_action)})
			if not ev.get("options") is Array or ev.options.is_empty():
				errors.append({"file": file_label, "path": prefix + ".options", "message": "Event must have non-empty options Array"})
		else:
			if String(ev.get("hook", "")) not in LEGACY_HOOKS:
				errors.append({"file": file_label, "path": prefix + ".hook", "message": "Unknown legacy hook '%s'" % str(ev.get("hook"))})
			if String(ev.get("effect", "")) not in LEGACY_EFFECTS:
				errors.append({"file": file_label, "path": prefix + ".effect", "message": "Unknown legacy effect '%s'" % str(ev.get("effect"))})

static func validate_sector(sector: Variant, errors: Array, file_label: String = "campaign.sector") -> void:
	if not sector is Dictionary:
		errors.append({"file": file_label, "path": "$", "message": "Expected Dictionary"})
		return
	var traits: Variant = sector.get("traits")
	if not traits is Array or traits.is_empty():
		errors.append({"file": file_label, "path": "traits", "message": "Expected non-empty traits Array"})
		return
	var seen := {}
	for i in range(traits.size()):
		var t: Variant = traits[i]
		var prefix := "traits[%d]" % i
		if not t is Dictionary or not PatchEngine.valid_id(t.get("id")) or seen.has(t.id):
			errors.append({"file": file_label, "path": prefix + ".id", "message": "Invalid or duplicate trait id"})
			continue
		seen[t.id] = true
		if not t.get("stats") is Array or not t.get("vector") is Array:
			errors.append({"file": file_label, "path": prefix, "message": "Trait must include 'stats' and 'vector' Arrays"})

static func validate_catalogs(catalogs: Dictionary, touched_keys: Array = []) -> Array:
	var errors: Array = []
	var check_all := touched_keys.is_empty()
	if check_all or "fleet.weapons" in touched_keys:
		validate_weapons(catalogs.get("fleet.weapons"), errors)
	if check_all or "fleet.ship_systems" in touched_keys:
		validate_ship_systems(catalogs.get("fleet.ship_systems"), errors)
	if check_all or "economy.station_layouts" in touched_keys:
		validate_station_layouts(catalogs.get("economy.station_layouts"), errors)
	if check_all or "economy.industry" in touched_keys:
		validate_industry(catalogs.get("economy.industry"), errors)
	if check_all or "events.authored" in touched_keys:
		validate_events(catalogs.get("events.authored"), errors)
	if check_all or "campaign.sector" in touched_keys:
		validate_sector(catalogs.get("campaign.sector"), errors)
	return errors
