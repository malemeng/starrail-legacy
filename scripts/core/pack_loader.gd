extends RefCounted

const PatchEngine = preload("res://scripts/core/patch_engine.gd")
const SchemaValidator = preload("res://scripts/core/schema_validator.gd")

const DEFAULT_ROOT := "user://mods"
const LOAD_ORDER_FILE := "load_order.json"

## Maps relative path under <pack>/data/ to catalog key and patch mode.
## Modes:
## - "dict": keyed Dictionary of records (PatchEngine.apply_dict_ops)
## - "doc": singleton config Dictionary (PatchEngine.apply_document_patch)
## - "industry": economy.industry (wares/modules/storage arrays + doc fields)
## - "station_layouts": economy.station_layouts (models/levels arrays + doc fields)
## - "sector_traits": patches campaign.sector.traits array
## - "hulls_array": fleet.hulls.models array (add/override/patch)
const DOMAIN_FILES := {
	"fleet/weapons.json": {"catalog": "fleet.weapons", "mode": "dict"},
	"fleet/ship_systems.json": {"catalog": "fleet.ship_systems", "mode": "dict"},
	"fleet/mount_families.json": {"catalog": "fleet.mount_families", "mode": "dict"},
	"fleet/hulls.json": {"catalog": "fleet.hulls", "mode": "hulls_array"},
	"economy/industry.json": {"catalog": "economy.industry", "mode": "industry"},
	"economy/station_layouts.json": {"catalog": "economy.station_layouts", "mode": "station_layouts"},
	"economy/station_mounts.json": {"catalog": "economy.station_mounts", "mode": "doc"},
	"economy/arms_market.json": {"catalog": "economy.arms_market", "mode": "doc"},
	"events/responses.json": {"catalog": "events.responses", "mode": "dict"},
	"campaign/crisis_rules.json": {"catalog": "events.crisis_rules", "mode": "doc"},
	"campaign/sector.json": {"catalog": "campaign.sector", "mode": "doc"},
	"campaign/planet_ports.json": {"catalog": "campaign.planet_ports", "mode": "dict"},
	"campaign/outlaws.json": {"catalog": "campaign.outlaws", "mode": "dict"},
	"campaign/securities_laws.json": {"catalog": "campaign.securities_laws", "mode": "doc"},
	"campaign/orbits.json": {"catalog": "campaign.orbits", "mode": "doc"},
	"campaign/hyperspace.json": {"catalog": "campaign.hyperspace", "mode": "doc"},
	"campaign/glossary.json": {"catalog": "campaign.glossary", "mode": "dict"},
	"society/traits.json": {"catalog": "campaign.sector", "mode": "sector_traits"},
}

static func parse_semver(ver: Variant) -> Array:
	if not ver is String:
		return []
	var parts := String(ver).strip_edges().split(".")
	if parts.size() < 2 or parts.size() > 3:
		return []
	var nums: Array = []
	for p in parts:
		if not p.is_valid_int() or int(p) < 0:
			return []
		nums.append(int(p))
	while nums.size() < 3:
		nums.append(0)
	return nums

static func semver_gte(actual: String, required: String) -> bool:
	var a := parse_semver(actual)
	var b := parse_semver(required)
	if a.is_empty() or b.is_empty():
		return false
	for i in range(3):
		if int(a[i]) != int(b[i]):
			return int(a[i]) > int(b[i])
	return true

static func read_load_order(mods_root: String) -> Dictionary:
	var path := mods_root.path_join(LOAD_ORDER_FILE)
	if not FileAccess.file_exists(path):
		return {}
	var parsed := JSON.new()
	if parsed.parse(FileAccess.get_file_as_string(path)) != OK or not parsed.data is Dictionary:
		return {}
	return parsed.data

static func write_load_order(mods_root: String, config: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(mods_root))
	var path := mods_root.path_join(LOAD_ORDER_FILE)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(config, "  "))
	f.close()
	return true

static func discover(mods_root: String = DEFAULT_ROOT) -> Array:
	var folder := DirAccess.open(mods_root)
	if folder == null:
		return []
	var dirs := folder.get_directories()
	dirs.sort()
	var packs: Array = []
	for dir_name in dirs:
		var pack_dir := mods_root.path_join(dir_name)
		var mod_json_path := pack_dir.path_join("mod.json")
		var fleet_json_path := pack_dir.path_join("fleet.json")
		if FileAccess.file_exists(mod_json_path):
			packs.append(_parse_modern_manifest(dir_name, pack_dir, mod_json_path))
		elif FileAccess.file_exists(fleet_json_path):
			packs.append(_parse_legacy_manifest(dir_name, pack_dir, fleet_json_path))
	return packs

static func _parse_modern_manifest(dir_name: String, pack_dir: String, manifest_path: String) -> Dictionary:
	var errors: Array = []
	var parsed := JSON.new()
	if parsed.parse(FileAccess.get_file_as_string(manifest_path)) != OK or not parsed.data is Dictionary:
		return {
			"folder": dir_name, "dir": pack_dir, "format": "modern", "id": dir_name,
			"name": dir_name, "version": "0.0.0", "valid": false,
			"errors": [{"file": "mod.json", "path": "$", "message": "Invalid JSON at line %d" % parsed.get_error_line()}],
		}
	var m: Dictionary = parsed.data
	var pack_id: Variant = m.get("id")
	if not PatchEngine.valid_id(pack_id):
		errors.append({"file": "mod.json", "path": "id", "message": "Missing or invalid ASCII identifier 'id'"})
	var version: String = str(m.get("version", ""))
	if parse_semver(version).is_empty():
		errors.append({"file": "mod.json", "path": "version", "message": "Invalid SemVer version '%s' (expected X.Y.Z)" % version})
	var name: String = str(m.get("name", str(pack_id))).strip_edges()
	if name.is_empty():
		name = dir_name
	var deps := _normalize_deps(m.get("dependencies", []), "dependencies", errors)
	var opt_deps := _normalize_deps(m.get("optional_dependencies", []), "optional_dependencies", errors)
	var load_after := _normalize_id_list(m.get("load_after", []), "load_after", errors)
	var load_before := _normalize_id_list(m.get("load_before", []), "load_before", errors)
	return {
		"folder": dir_name,
		"dir": pack_dir,
		"format": "modern",
		"id": str(pack_id) if PatchEngine.valid_id(pack_id) else dir_name,
		"name": name,
		"version": version if not parse_semver(version).is_empty() else "0.0.0",
		"author": str(m.get("author", "")),
		"description": str(m.get("description", "")),
		"game_version": str(m.get("game_version", "")),
		"dependencies": deps,
		"optional_dependencies": opt_deps,
		"load_after": load_after,
		"load_before": load_before,
		"has_legacy_fleet": FileAccess.file_exists(pack_dir.path_join("fleet.json")),
		"valid": errors.is_empty(),
		"errors": errors,
	}

static func _parse_legacy_manifest(dir_name: String, pack_dir: String, fleet_path: String) -> Dictionary:
	var parsed := JSON.new()
	if parsed.parse(FileAccess.get_file_as_string(fleet_path)) != OK or not parsed.data is Dictionary:
		return {
			"folder": dir_name, "dir": pack_dir, "format": "legacy_fleet", "id": dir_name,
			"name": dir_name, "version": "0.0.0", "valid": false,
			"errors": [{"file": "fleet.json", "path": "$", "message": "Invalid JSON at line %d" % parsed.get_error_line()}],
		}
	var pack_id: Variant = parsed.data.get("id")
	if not PatchEngine.valid_id(pack_id):
		return {
			"folder": dir_name, "dir": pack_dir, "format": "legacy_fleet", "id": dir_name,
			"name": dir_name, "version": "0.0.0", "valid": false,
			"errors": [{"file": "fleet.json", "path": "id", "message": "Missing or invalid ASCII identifier 'id'"}],
		}
	return {
		"folder": dir_name,
		"dir": pack_dir,
		"format": "legacy_fleet",
		"id": str(pack_id),
		"name": str(parsed.data.get("name", pack_id)),
		"version": str(parsed.data.get("version", "0.0.0")),
		"author": str(parsed.data.get("author", "")),
		"description": str(parsed.data.get("description", "")),
		"game_version": "",
		"dependencies": [],
		"optional_dependencies": [],
		"load_after": [],
		"load_before": [],
		"has_legacy_fleet": true,
		"valid": true,
		"errors": [],
	}

static func _normalize_deps(raw: Variant, field: String, errors: Array) -> Array:
	if not raw is Array:
		errors.append({"file": "mod.json", "path": field, "message": "Expected Array"})
		return []
	var out: Array = []
	for i in range(raw.size()):
		var item: Variant = raw[i]
		if item is String and PatchEngine.valid_id(item):
			out.append({"id": item, "min_version": ""})
		elif item is Dictionary and PatchEngine.valid_id(item.get("id")):
			var mv: String = str(item.get("min_version", ""))
			if not mv.is_empty() and parse_semver(mv).is_empty():
				errors.append({"file": "mod.json", "path": "%s[%d].min_version" % [field, i], "message": "Invalid SemVer '%s'" % mv})
				continue
			out.append({"id": str(item.id), "min_version": mv})
		else:
			errors.append({"file": "mod.json", "path": "%s[%d]" % [field, i], "message": "Invalid dependency entry"})
	return out

static func _normalize_id_list(raw: Variant, field: String, errors: Array) -> Array:
	if not raw is Array:
		errors.append({"file": "mod.json", "path": field, "message": "Expected Array"})
		return []
	var out: Array = []
	for i in range(raw.size()):
		if raw[i] is String and PatchEngine.valid_id(raw[i]):
			out.append(String(raw[i]))
		else:
			errors.append({"file": "mod.json", "path": "%s[%d]" % [field, i], "message": "Invalid pack id"})
	return out

## Resolve enabled set, dependencies, and deterministic topological load order.
static func resolve_order(discovered: Array, load_order: Dictionary = {}) -> Dictionary:
	var reports: Dictionary = {}
	var by_id: Dictionary = {}
	var disabled_set := {}
	for d in load_order.get("disabled", []):
		disabled_set[String(d)] = true
	var has_explicit_enabled: bool = load_order.has("enabled") and load_order.enabled is Array
	var enabled_set := {}
	if has_explicit_enabled:
		for e in load_order.enabled:
			enabled_set[String(e)] = true

	var user_rank := {}
	var order_list: Array = load_order.get("order", [])
	for i in range(order_list.size()):
		user_rank[String(order_list[i])] = i

	var active_candidates: Array = []
	for pack: Dictionary in discovered:
		var pid: String = pack.id
		if not pack.valid:
			reports[pid] = {"id": pid, "name": pack.name, "version": pack.version, "folder": pack.folder, "status": "error", "errors": pack.errors.duplicate(true), "warnings": []}
			continue
		if by_id.has(pid):
			var dup_err := [{"file": "mod.json", "path": "id", "message": "Duplicate pack id '%s' (already defined in '%s')" % [pid, by_id[pid].folder]}]
			reports[pid + "@" + pack.folder] = {"id": pid, "name": pack.name, "version": pack.version, "folder": pack.folder, "status": "error", "errors": dup_err, "warnings": []}
			continue
		var is_disabled := disabled_set.has(pid) or (has_explicit_enabled and not enabled_set.has(pid))
		if is_disabled:
			reports[pid] = {"id": pid, "name": pack.name, "version": pack.version, "folder": pack.folder, "status": "disabled", "errors": [], "warnings": []}
			continue
		by_id[pid] = pack
		active_candidates.append(pack)

	# Iteratively prune packs with unsatisfied required dependencies
	var changed := true
	while changed:
		changed = false
		for pid in by_id.keys():
			var pack: Dictionary = by_id[pid]
			var dep_errors: Array = []
			for dep: Dictionary in pack.dependencies:
				if not by_id.has(dep.id):
					dep_errors.append({"file": "mod.json", "path": "dependencies", "message": "Missing required dependency '%s'" % dep.id})
				elif not dep.min_version.is_empty() and not semver_gte(by_id[dep.id].version, dep.min_version):
					dep_errors.append({"file": "mod.json", "path": "dependencies", "message": "Dependency '%s' requires >= %s (found %s)" % [dep.id, dep.min_version, by_id[dep.id].version]})
			if not dep_errors.is_empty():
				reports[pid] = {"id": pid, "name": pack.name, "version": pack.version, "folder": pack.folder, "status": "error", "errors": dep_errors, "warnings": []}
				by_id.erase(pid)
				changed = true

	# Build directed edges: u -> v means u must load BEFORE v
	var edges: Dictionary = {}
	var indegree: Dictionary = {}
	for pid in by_id:
		edges[pid] = {}
		indegree[pid] = 0

	for pid in by_id:
		var pack: Dictionary = by_id[pid]
		for dep: Dictionary in pack.dependencies:
			if by_id.has(dep.id) and dep.id != pid and not edges[dep.id].has(pid):
				edges[dep.id][pid] = true
				indegree[pid] += 1
		for opt: Dictionary in pack.optional_dependencies:
			if by_id.has(opt.id) and opt.id != pid and not edges[opt.id].has(pid):
				edges[opt.id][pid] = true
				indegree[pid] += 1
		for after_id in pack.load_after:
			if by_id.has(after_id) and after_id != pid and not edges[after_id].has(pid):
				edges[after_id][pid] = true
				indegree[pid] += 1
		for before_id in pack.load_before:
			if by_id.has(before_id) and before_id != pid and not edges[pid].has(before_id):
				edges[pid][before_id] = true
				indegree[before_id] += 1

	var ready: Array = []
	for pid in indegree:
		if indegree[pid] == 0:
			ready.append(pid)

	var sort_cmp := func(a: String, b: String) -> bool:
		var ra: int = int(user_rank.get(a, 1000000))
		var rb: int = int(user_rank.get(b, 1000000))
		if ra != rb:
			return ra < rb
		return String(by_id[a].folder) < String(by_id[b].folder)

	var ordered_packs: Array = []
	while not ready.is_empty():
		ready.sort_custom(sort_cmp)
		var current: String = ready.pop_front()
		ordered_packs.append(by_id[current])
		for nxt in edges[current]:
			indegree[nxt] -= 1
			if indegree[nxt] == 0:
				ready.append(nxt)

	# Any remaining node is part of a dependency cycle
	for pid in by_id:
		if indegree[pid] > 0:
			var pack: Dictionary = by_id[pid]
			reports[pid] = {
				"id": pid, "name": pack.name, "version": pack.version, "folder": pack.folder,
				"status": "error",
				"errors": [{"file": "mod.json", "path": "dependencies", "message": "Circular dependency or load order cycle involving '%s'" % pid}],
				"warnings": [],
			}

	return {"ordered": ordered_packs, "reports": reports}

## Apply all enabled packs atomically to `catalogs` (Dictionary of catalog_key -> data).
## Returns {"pack_reports": Dictionary, "active_mods": Array, "legacy_fleet_packs": Array, "errors": Array, "warnings": Array}.
static func apply_packs(catalogs: Dictionary, mods_root: String = DEFAULT_ROOT, load_order_override: Dictionary = {}) -> Dictionary:
	var discovered := discover(mods_root)
	var load_order := load_order_override if not load_order_override.is_empty() else read_load_order(mods_root)
	var resolved := resolve_order(discovered, load_order)
	var pack_reports: Dictionary = resolved.reports
	var active_mods: Array = []
	var legacy_fleet_packs: Array = []
	var all_errors: Array = []
	var all_warnings: Array = []

	for pid in pack_reports:
		for err in pack_reports[pid].errors:
			all_errors.append({"pack": pid, "file": err.get("file", ""), "path": err.get("path", ""), "message": err.get("message", "")})

	for pack: Dictionary in resolved.ordered:
		var res := _apply_single_pack(catalogs, pack)
		pack_reports[pack.id] = {
			"id": pack.id,
			"name": pack.name,
			"version": pack.version,
			"folder": pack.folder,
			"format": pack.format,
			"status": "loaded" if res.ok else "error",
			"errors": res.errors,
			"warnings": res.warnings,
		}
		if res.ok:
			active_mods.append({"id": pack.id, "version": pack.version, "name": pack.name, "dir": pack.dir})
			if pack.has_legacy_fleet:
				legacy_fleet_packs.append({"id": pack.id, "version": pack.version, "path": pack.dir.path_join("fleet.json")})
			for w in res.warnings:
				all_warnings.append({"pack": pack.id, "message": str(w)})
		else:
			for err in res.errors:
				all_errors.append({"pack": pack.id, "file": err.get("file", ""), "path": err.get("path", ""), "message": err.get("message", "")})
			push_warning("扩展包 '%s' 校验失败，已跳过（共 %d 条错误）" % [pack.id, res.errors.size()])

	return {
		"pack_reports": pack_reports,
		"active_mods": active_mods,
		"legacy_fleet_packs": legacy_fleet_packs,
		"errors": all_errors,
		"warnings": all_warnings,
	}

static func _apply_single_pack(catalogs: Dictionary, pack: Dictionary) -> Dictionary:
	var errors: Array = []
	var warnings: Array = []
	var data_root: String = pack.dir.path_join("data")
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(data_root)):
		# Pure legacy fleet.json pack (or asset-only pack) has no data/ folder.
		return {"ok": true, "errors": errors, "warnings": warnings}

	var staged: Dictionary = {}
	var touched: Array = []

	for rel_path in DOMAIN_FILES:
		var full_path := data_root.path_join(rel_path)
		if not FileAccess.file_exists(full_path):
			continue
		var parsed := JSON.new()
		if parsed.parse(FileAccess.get_file_as_string(full_path)) != OK:
			errors.append({"file": "data/" + rel_path, "path": "$", "message": "JSON parse error at line %d" % parsed.get_error_line()})
			continue
		var spec: Dictionary = DOMAIN_FILES[rel_path]
		var cat_key: String = spec.catalog
		if not staged.has(cat_key):
			staged[cat_key] = catalogs.get(cat_key).duplicate(true) if catalogs.has(cat_key) else {}
		if cat_key not in touched:
			touched.append(cat_key)
		_apply_domain_file(staged, cat_key, spec.mode, parsed.data, pack.id, "data/" + rel_path, errors)

	# Scan data/events/*.json (excluding responses.json which is handled above)
	var events_dir_path := data_root.path_join("events")
	var events_dir := DirAccess.open(events_dir_path)
	if events_dir != null:
		var ev_files := events_dir.get_files()
		ev_files.sort()
		for fname in ev_files:
			if not String(fname).ends_with(".json") or String(fname) == "responses.json":
				continue
			var full_path := events_dir_path.path_join(String(fname))
			var parsed := JSON.new()
			if parsed.parse(FileAccess.get_file_as_string(full_path)) != OK:
				errors.append({"file": "data/events/" + String(fname), "path": "$", "message": "JSON parse error at line %d" % parsed.get_error_line()})
				continue
			if not parsed.data is Array:
				errors.append({"file": "data/events/" + String(fname), "path": "$", "message": "Event file must be a JSON Array"})
				continue
			if not staged.has("events.authored"):
				staged["events.authored"] = catalogs.get("events.authored", []).duplicate(true)
			if "events.authored" not in touched:
				touched.append("events.authored")
			var res := PatchEngine.apply_array_ops(staged["events.authored"], parsed.data, pack.id, "id", true)
			if not res.ok:
				for e in res.errors:
					errors.append({"file": "data/events/" + String(fname), "path": e.path, "message": e.message})
			else:
				staged["events.authored"] = res.data

	if not errors.is_empty():
		return {"ok": false, "errors": errors, "warnings": warnings}

	# Validate all touched catalogs against cross-domain integrity rules before committing
	var validation_view := {}
	for k in catalogs:
		validation_view[k] = staged[k] if staged.has(k) else catalogs[k]
	var val_errors := SchemaValidator.validate_catalogs(validation_view, touched)
	if not val_errors.is_empty():
		return {"ok": false, "errors": val_errors, "warnings": warnings}

	# Commit staged catalogs atomically
	for k in staged:
		catalogs[k] = staged[k]
	return {"ok": true, "errors": errors, "warnings": warnings}

static func _apply_domain_file(staged: Dictionary, cat_key: String, mode: String, payload: Variant, pack_id: String, file_label: String, errors: Array) -> void:
	match mode:
		"dict":
			if not payload is Dictionary:
				errors.append({"file": file_label, "path": "$", "message": "Expected top-level Dictionary"})
				return
			var res := PatchEngine.apply_dict_ops(staged[cat_key], payload, pack_id, true)
			if not res.ok:
				for e in res.errors:
					errors.append({"file": file_label, "path": e.path, "message": e.message})
			else:
				staged[cat_key] = res.data
		"doc":
			if not payload is Dictionary:
				errors.append({"file": file_label, "path": "$", "message": "Expected top-level Dictionary"})
				return
			var res := PatchEngine.apply_document_patch(staged[cat_key], payload, "$")
			if not res.ok:
				for e in res.errors:
					errors.append({"file": file_label, "path": e.path, "message": e.message})
			else:
				staged[cat_key] = res.data
		"industry":
			if not payload is Dictionary:
				errors.append({"file": file_label, "path": "$", "message": "Expected top-level Dictionary"})
				return
			var doc: Dictionary = staged[cat_key]
			for list_field in ["storage", "wares", "modules"]:
				if payload.has(list_field):
					if not payload[list_field] is Array:
						errors.append({"file": file_label, "path": list_field, "message": "Expected Array"})
						continue
					var res := PatchEngine.apply_array_ops(doc[list_field], payload[list_field], pack_id, "id", true)
					if not res.ok:
						for e in res.errors:
							errors.append({"file": file_label, "path": "%s.%s" % [list_field, e.path], "message": e.message})
					else:
						doc[list_field] = res.data
			var extra := {}
			for key in payload:
				if key not in ["storage", "wares", "modules"]:
					extra[key] = payload[key]
			if not extra.is_empty():
				var dres := PatchEngine.apply_document_patch(doc, extra, "$")
				if not dres.ok:
					for e in dres.errors:
						errors.append({"file": file_label, "path": e.path, "message": e.message})
				else:
					doc = dres.data
			SchemaValidator.normalize_industry_slots(doc)
			staged[cat_key] = doc
		"station_layouts":
			if not payload is Dictionary:
				errors.append({"file": file_label, "path": "$", "message": "Expected top-level Dictionary"})
				return
			var doc: Dictionary = staged[cat_key]
			if payload.has("models"):
				if not payload.models is Array:
					errors.append({"file": file_label, "path": "models", "message": "Expected Array"})
				else:
					var res := PatchEngine.apply_array_ops(doc.models, payload.models, pack_id, "id", true)
					if not res.ok:
						for e in res.errors:
							errors.append({"file": file_label, "path": "models." + e.path, "message": e.message})
					else:
						doc.models = res.data
			if payload.has("levels"):
				if not payload.levels is Array:
					errors.append({"file": file_label, "path": "levels", "message": "Expected Array"})
				else:
					var res := PatchEngine.apply_array_ops(doc.levels, payload.levels, pack_id, "level", false)
					if not res.ok:
						for e in res.errors:
							errors.append({"file": file_label, "path": "levels." + e.path, "message": e.message})
					else:
						doc.levels = res.data
			var extra := {}
			for key in payload:
				if key not in ["models", "levels"]:
					extra[key] = payload[key]
			if not extra.is_empty():
				var dres := PatchEngine.apply_document_patch(doc, extra, "$")
				if not dres.ok:
					for e in dres.errors:
						errors.append({"file": file_label, "path": e.path, "message": e.message})
				else:
					doc = dres.data
			staged[cat_key] = doc
		"hulls_array":
			var ops: Variant = payload.get("models") if payload is Dictionary else payload
			if not ops is Array:
				errors.append({"file": file_label, "path": "$", "message": "Expected Array or Dictionary with 'models' Array"})
				return
			var doc: Dictionary = staged[cat_key]
			var res := PatchEngine.apply_array_ops(doc.models, ops, pack_id, "id", true)
			if not res.ok:
				for e in res.errors:
					errors.append({"file": file_label, "path": "models." + e.path, "message": e.message})
			else:
				doc.models = res.data
				staged[cat_key] = doc
		"sector_traits":
			if not payload is Array:
				errors.append({"file": file_label, "path": "$", "message": "Expected Array of traits"})
				return
			var doc: Dictionary = staged[cat_key]
			var res := PatchEngine.apply_array_ops(doc.traits, payload, pack_id, "id", true)
			if not res.ok:
				for e in res.errors:
					errors.append({"file": file_label, "path": "traits." + e.path, "message": e.message})
			else:
				doc.traits = res.data
				staged[cat_key] = doc
