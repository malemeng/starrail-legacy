extends RefCounted

## Sandboxed expression runtime powered by Godot's built-in Expression class.
## Zero native dependencies, Windows/Android identical, read-only whitelisted context, no loops, no I/O.

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Industry = preload("res://scripts/economy/industry.gd")

const FORBIDDEN_TOKENS := [
	"OS", "FileAccess", "DirAccess", "Engine", "ResourceLoader", "ProjectSettings",
	"SceneTree", "JavaClassWrapper", "ClassDB", "DisplayServer", "RenderingServer",
	"load(", "preload(", "get_tree", "call(", "callv(", "set(", "get_script",
]

class ExprContext extends RefCounted:
	var _world: Variant
	var _actor: Dictionary
	var _ship: Dictionary
	var _station: Dictionary
	var _extra: Dictionary

	func _init(data: Dictionary) -> void:
		_world = data.get("world")
		_actor = data.get("actor", {}) if data.get("actor") is Dictionary else {}
		_ship = data.get("ship", {}) if data.get("ship") is Dictionary else {}
		_station = data.get("station", {}) if data.get("station") is Dictionary else {}
		_extra = data.get("vars", {}) if data.get("vars") is Dictionary else {}

	func stat(name: String) -> int:
		var s: Variant = _actor.get("stats")
		if s is Dictionary:
			return int(s.get(name, 0))
		if s is Object:
			var v: Variant = s.get(name)
			return int(v) if v != null else 0
		return 0

	func personality(name: String) -> int:
		var p: Variant = _actor.get("personality")
		if p is Dictionary:
			return int(p.get(name, 0))
		if p is Object:
			var v: Variant = p.get(name)
			return int(v) if v != null else 0
		return 0

	func has_trait(trait_id: String) -> bool:
		var traits: Array = ContentRegistry.get_data("campaign.sector", {}).get("traits", [])
		var idx: int = int(_actor.get("trait", -1))
		return idx >= 0 and idx < traits.size() and String(traits[idx].get("id", "")) == trait_id

	func credits() -> int:
		return int(_actor.get("wallet", 0))

	func stress() -> int:
		return int(_actor.get("stress", 0))

	func fuel() -> float:
		return float(_ship.get("fuel", 0.0))

	func hull_ratio() -> float:
		var hp := float(_ship.get("hp", 0.0))
		var max_hp := float(_extra.get("max_hp", maxf(hp, 1.0)))
		return clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)

	func cargo(ware_id: String) -> int:
		var wid: int = int(Industry.WARE_ID.get(ware_id, -1))
		var hold: Variant = _ship.get("cargo", [])
		if wid < 0 or not hold is Array or wid >= hold.size():
			return 0
		return int(hold[wid])

	func station_level() -> int:
		return int(_station.get("level", 0))

	func docked() -> bool:
		return int(_ship.get("dock", 0)) != 0

	func wild_system() -> bool:
		if _world != null and _ship.has("system"):
			var idx: int = int(_ship.system)
			if idx >= 0 and idx < _world.systems.size():
				return bool(_world.systems[idx].get("wild", false))
		return bool(_extra.get("wild_system", false))

	func day() -> int:
		return int(_world.day) if _world != null else int(_extra.get("day", 0))

	func var_num(name: String, default_val: float = 0.0) -> float:
		return float(_extra.get(name, default_val))

	func clamp_num(v: float, lo: float, hi: float) -> float:
		return clampf(v, lo, hi)

	func min_num(a: float, b: float) -> float:
		return minf(a, b)

	func max_num(a: float, b: float) -> float:
		return maxf(a, b)

	func round_num(v: float) -> int:
		return roundi(v)

static var _cache: Dictionary = _init_cache()

static func _init_cache() -> Dictionary:
	ContentRegistry.subscribe("expr_runtime", refresh, 80)
	return {}

static func refresh() -> void:
	_cache.clear()

static func _check_safe(formula: String) -> String:
	var trimmed := formula.strip_edges()
	if trimmed.is_empty():
		return "Expression cannot be empty"
	if trimmed.length() > 512:
		return "Expression exceeds maximum length (512)"
	for bad in FORBIDDEN_TOKENS:
		if trimmed.contains(bad):
			return "Forbidden identifier/token '%s' in expression" % bad
	return ""

static func validate(formula: Variant, input_names: PackedStringArray = PackedStringArray()) -> Dictionary:
	if not formula is String:
		return {"ok": false, "error": "Expression must be a String"}
	var safety_err := _check_safe(formula)
	if not safety_err.is_empty():
		return {"ok": false, "error": safety_err}
	var expr := Expression.new()
	var err := expr.parse(String(formula), input_names)
	if err != OK:
		return {"ok": false, "error": expr.get_error_text()}
	return {"ok": true, "error": ""}

static func _compile(formula: String, input_names: PackedStringArray) -> Expression:
	var cache_key := "%s|%s" % [formula, ",".join(input_names)]
	if _cache.has(cache_key):
		return _cache[cache_key]
	if not _check_safe(formula).is_empty():
		return null
	var expr := Expression.new()
	if expr.parse(formula, input_names) != OK:
		push_warning("ExprRuntime: 解析表达式失败 '%s': %s" % [formula, expr.get_error_text()])
		return null
	_cache[cache_key] = expr
	return expr

static func evaluate(formula: String, context_data: Dictionary = {}, default_value: Variant = null) -> Variant:
	var vars: Dictionary = context_data.get("vars", {}) if context_data.get("vars") is Dictionary else {}
	var names := PackedStringArray()
	var values: Array = []
	var sorted_keys := vars.keys()
	sorted_keys.sort()
	for k in sorted_keys:
		names.append(String(k))
		values.append(vars[k])
	var expr := _compile(formula, names)
	if expr == null:
		return default_value
	var ctx := ExprContext.new(context_data)
	var result: Variant = expr.execute(values, ctx, false)
	if expr.has_execute_failed():
		push_warning("ExprRuntime: 执行表达式失败 '%s': %s" % [formula, expr.get_error_text()])
		return default_value
	return result

static func eval_bool(formula: String, context_data: Dictionary = {}, default_value: bool = false) -> bool:
	var res: Variant = evaluate(formula, context_data, default_value)
	return bool(res) if res != null else default_value

static func eval_float(formula: String, context_data: Dictionary = {}, default_value: float = 0.0) -> float:
	var res: Variant = evaluate(formula, context_data, default_value)
	if typeof(res) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(res)):
		return float(res)
	return default_value
