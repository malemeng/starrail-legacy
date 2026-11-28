extends RefCounted

const PackLoader = preload("res://scripts/core/pack_loader.gd")

class CatalogView extends RefCounted:
	var _getter: Callable

	func _init(getter: Callable) -> void:
		_getter = getter

	var data: Variant:
		get:
			return _getter.call()

const BUILTIN_FILES := {
	# Fleet & Combat
	"fleet.size_classes": "res://data/fleet/size_classes.json",
	"fleet.mount_families": "res://data/fleet/mount_families.json",
	"fleet.weapons": "res://data/fleet/weapons.json",
	"fleet.hulls": "res://data/fleet/fleet.json",
	"fleet.local_ships": "res://data/fleet/local_ships.json",
	"fleet.wing_loadouts": "res://data/fleet/wing_loadouts.json",
	"fleet.manifest": "res://data/fleet/manifest.json",
	"fleet.ship_systems": "res://scripts/battle/ship_systems.json",
	# Station & Economy
	"economy.industry": "res://data/economy/industry.json",
	"economy.arms_market": "res://data/economy/arms_market.json",
	"economy.station_layouts": "res://data/economy/station_layouts.json",
	"economy.station_mounts": "res://data/economy/station_mounts.json",
	# Events & Crises
	"events.responses": "res://data/campaign/event_responses.json",
	"events.crisis_rules": "res://scripts/campaign/crisis_rules.json",
	# Sector & Factions
	"campaign.sector": "res://data/campaign/sector.json",
	"campaign.planet_ports": "res://data/campaign/planet_ports.json",
	"campaign.outlaws": "res://data/campaign/outlaws.json",
	"campaign.securities_laws": "res://data/campaign/securities_laws.json",
	"campaign.orbits": "res://data/campaign/orbits.json",
	"campaign.hyperspace": "res://data/campaign/hyperspace.json",
	"campaign.starfields": "res://data/campaign/starfields.json",
	"campaign.stellar_scale": "res://data/campaign/stellar_scale.json",
	"campaign.glossary": "res://data/campaign/glossary.json",
}

const BUILTIN_DIRS := {
	"events.authored": "res://data/events",
}

static var _catalogs: Dictionary = {}
static var _loaded: bool = false
static var _reloading: bool = false
static var _generation: int = 0
static var _subscribers: Array = []
static var _active_mods: Array = []
static var _legacy_fleet_packs: Array = []
static var _pack_reports: Dictionary = {}
static var _mods_root: String = "user://mods"
static var _last_report: Dictionary = {}

static func ensure_loaded() -> void:
	if not _loaded and not _reloading:
		refresh()

static func _read_json_file(path: String, errors: Array) -> Variant:
	if not FileAccess.file_exists(path):
		var resource := ResourceLoader.load(path)
		if resource is JSON:
			return _clone(resource.data)
		errors.append({"source": path, "message": "Catalog file not found"})
		push_error("ContentRegistry: 无法找到数据文件 %s" % path)
		return null
	var text := FileAccess.get_file_as_string(path)
	var parsed := JSON.new()
	if parsed.parse(text) != OK:
		var msg := "JSON parse error at line %d: %s" % [parsed.get_error_line(), parsed.get_error_message()]
		errors.append({"source": path, "message": msg})
		push_error("ContentRegistry: 无法解析 %s（第 %d 行）" % [path, parsed.get_error_line()])
		return null
	return parsed.data

static func _read_json_dir_array(dir_path: String, errors: Array) -> Array:
	var rows: Array = []
	var files := ResourceLoader.list_directory(dir_path)
	files.sort()
	for file in files:
		if not String(file).ends_with(".json"):
			continue
		var full_path := dir_path.path_join(String(file))
		var data: Variant = _read_json_file(full_path, errors)
		if data is Array:
			rows.append_array(data)
		elif data != null:
			errors.append({"source": full_path, "message": "Expected top-level JSON Array"})
	return rows

static func _clone(value: Variant) -> Variant:
	if value is Dictionary or value is Array:
		return value.duplicate(true)
	return value

static func refresh(overrides: Dictionary = {}, mods_root: String = "user://mods", load_order: Dictionary = {}) -> Dictionary:
	_reloading = true
	var next_catalogs: Dictionary = {}
	var errors: Array = []
	var warnings: Array = []
	_active_mods = []
	_legacy_fleet_packs = []
	_pack_reports = {}
	_mods_root = mods_root

	for key in BUILTIN_FILES:
		var data: Variant = _read_json_file(BUILTIN_FILES[key], errors)
		if data != null:
			next_catalogs[key] = data

	for key in BUILTIN_DIRS:
		next_catalogs[key] = _read_json_dir_array(BUILTIN_DIRS[key], errors)

	if not mods_root.is_empty():
		var pack_res := PackLoader.apply_packs(next_catalogs, mods_root, load_order)
		_active_mods = pack_res.active_mods
		_legacy_fleet_packs = pack_res.legacy_fleet_packs
		_pack_reports = pack_res.pack_reports
		errors.append_array(pack_res.errors)
		warnings.append_array(pack_res.warnings)

	for key in overrides:
		next_catalogs[String(key)] = _clone(overrides[key])

	# Derived Society domain views from campaign.sector unless explicitly overridden.
	var sector: Variant = next_catalogs.get("campaign.sector", {})
	if sector is Dictionary:
		if not next_catalogs.has("society.traits"):
			next_catalogs["society.traits"] = _clone(sector.get("traits", []))
		if not next_catalogs.has("society.personality"):
			next_catalogs["society.personality"] = _clone(sector.get("personality", []))
		if not next_catalogs.has("society.stats"):
			next_catalogs["society.stats"] = _clone(sector.get("stats", []))

	_catalogs = next_catalogs
	_loaded = true
	_generation += 1
	_last_report = {
		"ok": errors.is_empty(),
		"generation": _generation,
		"catalog_count": _catalogs.size(),
		"mods_root": mods_root,
		"errors": errors,
		"warnings": warnings,
		"pack_reports": _pack_reports.duplicate(true),
		"active_mods": _active_mods.duplicate(true),
	}
	_reloading = false
	_notify_subscribers()
	_last_report.active_mods = _active_mods.duplicate(true)
	_last_report.pack_reports = _pack_reports.duplicate(true)
	_last_report.ok = _last_report.errors.is_empty()
	return _last_report

static func _notify_subscribers() -> void:
	var ordered := _subscribers.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.priority) != int(b.priority):
			return int(a.priority) < int(b.priority)
		return String(a.key) < String(b.key)
	)
	for entry: Dictionary in ordered:
		var cb: Callable = entry.callback
		if cb.is_valid():
			cb.call()

static func subscribe(key: String, callback: Callable, priority: int = 100) -> void:
	for i in range(_subscribers.size()):
		if _subscribers[i].key == key:
			_subscribers[i] = {"key": key, "callback": callback, "priority": priority}
			return
	_subscribers.append({"key": key, "callback": callback, "priority": priority})

static func unsubscribe(key: String) -> void:
	for i in range(_subscribers.size() - 1, -1, -1):
		if _subscribers[i].key == key:
			_subscribers.remove_at(i)

static func get_data(key: String, default_value: Variant = null) -> Variant:
	ensure_loaded()
	return _catalogs.get(key, default_value)

static func get_copy(key: String, default_value: Variant = null) -> Variant:
	ensure_loaded()
	if not _catalogs.has(key):
		return default_value
	return _clone(_catalogs[key])

static func has_catalog(key: String) -> bool:
	ensure_loaded()
	return _catalogs.has(key)

static func catalog_keys() -> Array:
	ensure_loaded()
	var keys := _catalogs.keys()
	keys.sort()
	return keys

static func set_active_mods(mods: Array) -> void:
	_active_mods = mods.duplicate(true)
	if not _last_report.is_empty():
		_last_report.active_mods = _active_mods.duplicate(true)

static func register_active_mod(id: String, version: String = "0.0.0") -> void:
	for entry: Dictionary in _active_mods:
		if String(entry.get("id", "")) == id:
			entry.version = version
			return
	_active_mods.append({"id": id, "version": version})
	if not _last_report.is_empty():
		_last_report.active_mods = _active_mods.duplicate(true)

static func active_mods() -> Array:
	ensure_loaded()
	return _active_mods.duplicate(true)

static func legacy_fleet_packs() -> Array:
	ensure_loaded()
	return _legacy_fleet_packs.duplicate(true)

static func mods_root() -> String:
	return _mods_root

static func pack_reports() -> Dictionary:
	ensure_loaded()
	return _pack_reports.duplicate(true)

static func report_legacy_pack_error(pack_id: String, message: String) -> void:
	var err := {"pack": pack_id, "file": "fleet.json", "path": "$", "message": message}
	if not _last_report.is_empty():
		_last_report.errors.append(err)
		_last_report.ok = false
	if _pack_reports.has(pack_id):
		_pack_reports[pack_id].status = "error"
		_pack_reports[pack_id].errors.append({"file": "fleet.json", "path": "$", "message": message})
	for i in range(_active_mods.size() - 1, -1, -1):
		if String(_active_mods[i].get("id", "")) == pack_id:
			_active_mods.remove_at(i)

static func generation() -> int:
	ensure_loaded()
	return _generation

static func last_report() -> Dictionary:
	ensure_loaded()
	return _last_report.duplicate(true)

static func view(key: String) -> CatalogView:
	return CatalogView.new(get_data.bind(key))
