extends RefCounted

## Scoped observation builder & delta generator for Agent Bridge Protocol 3.
## Keeps default action receipts compact (~1-2 KB) while exposing full domain views on demand.

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")
const Industry = preload("res://scripts/economy/industry.gd")

const VALID_SCOPES := ["summary", "market", "fleet", "stations", "catalog", "politics", "equity", "mods", "full"]

static func _pick(source: Dictionary, keys: Array) -> Dictionary:
	var out := {}
	for k in keys:
		if source.has(k):
			out[k] = source[k]
	return out

static func build_summary(full_state: Dictionary, seq: int = 0) -> Dictionary:
	if full_state.get("screen", "") in ["title", "succession"]:
		var base := full_state.duplicate(true)
		base["seq"] = seq
		return base

	var out := {
		"seq": seq,
		"protocol": full_state.get("protocol", 3),
		"screen": full_state.get("screen", ""),
		"day": full_state.get("day", 0),
		"actor": _pick(full_state.get("actor", {}), ["id", "name", "credits", "faction", "port", "port_name", "stress", "focus", "noble"]),
		"system": _pick(full_state.get("system", {}), ["id", "name"]),
		"objective": full_state.get("objective", ""),
		"notice": full_state.get("notice", ""),
		"allow_cheats": full_state.get("allow_cheats", false),
	}

	var ship: Dictionary = full_state.get("ship", {})
	if not ship.is_empty():
		out["ship"] = _pick(ship, ["id", "hull_id", "model", "owner", "firm", "pos", "dock", "hp", "max_hp", "fuel", "crew", "cargo", "free_cargo", "locked", "shield", "group", "autopilot", "charter"])
	else:
		out["ship"] = {}

	for opt_key in ["waypoint", "jump_allowed", "contract", "event", "passenger_trip", "construction_contract"]:
		if full_state.has(opt_key) and not _is_empty_val(full_state[opt_key]):
			out[opt_key] = full_state[opt_key]

	var targets: Array = full_state.get("targets", [])
	if not targets.is_empty():
		out["targets"] = targets.slice(0, 12)

	var events: Array = full_state.get("events", [])
	if not events.is_empty():
		out["pending_event_count"] = events.size()

	var current_port_id := int(out.actor.get("port", 0))
	if current_port_id != 0:
		for p in full_state.get("ports", []):
			if p is Dictionary and int(p.get("id", 0)) == current_port_id:
				out["current_port"] = _pick(p, ["id", "name", "faction", "owner", "level", "station_model", "tier_title", "treasury", "build", "upgrade_days", "builder_offer"])
				break

	var managed: Array = full_state.get("managed_ports", [])
	if not managed.is_empty():
		out["managed_port_ids"] = managed.map(func(m): return int(m.get("id", 0)) if m is Dictionary else int(m))

	return out

static func build_scoped(full_state: Dictionary, world, scopes: Array, seq: int = 0) -> Dictionary:
	if scopes.is_empty() or "full" in scopes:
		var copy := full_state.duplicate(true)
		copy["seq"] = seq
		return copy

	var out := build_summary(full_state, seq)
	out["scopes"] = scopes.duplicate()

	for s in scopes:
		match String(s):
			"summary":
				pass
			"market":
				var port_id := int(full_state.get("actor", {}).get("port", 0))
				out["wares"] = full_state.get("wares", [])
				if port_id != 0:
					for p in full_state.get("ports", []):
						if p is Dictionary and int(p.get("id", 0)) == port_id:
							out["market"] = _pick(p, ["id", "name", "stock", "ask", "bid", "black_ask", "black_bid", "hull_prices", "wing_catalog"])
							break
			"fleet":
				out["fleet"] = full_state.get("fleet", [])
				out["contacts"] = full_state.get("contacts", [])
				out["passenger_liners"] = full_state.get("passenger_liners", [])
			"stations":
				out["managed_ports"] = full_state.get("managed_ports", [])
				out["ports"] = full_state.get("ports", []).map(func(p):
					return _pick(p, ["id", "name", "system", "faction", "owner", "level", "station_model", "build", "upgrade_days", "pop", "pop_cap"]))
				if world != null:
					out["station_models"] = StationCatalog.MODEL_IDS.duplicate()
			"catalog":
				out["wares"] = full_state.get("wares", [])
				out["ship_catalog"] = full_state.get("ship_catalog", [])
				out["station_models"] = StationCatalog.MODEL_IDS.duplicate()
			"politics":
				out["organizations"] = full_state.get("organizations", [])
				out["events"] = full_state.get("events", [])
				out["factions"] = full_state.get("factions", [])
			"equity":
				out["firms"] = full_state.get("firms", [])
				out["shares"] = full_state.get("shares", {})
			"mods":
				out["mods"] = {
					"generation": ContentRegistry.generation(),
					"active": ContentRegistry.active_mods(),
				}
	return out

static func compute_delta(prev_summary: Dictionary, next_summary: Dictionary) -> Dictionary:
	if prev_summary.is_empty():
		return next_summary.duplicate(true)
	var changed := {}
	for key in next_summary:
		if key == "seq":
			continue
		if not prev_summary.has(key) or prev_summary[key] != next_summary[key]:
			changed[key] = next_summary[key]
	return changed

static func _is_empty_val(val: Variant) -> bool:
	if val == null:
		return true
	if val is Dictionary or val is Array or val is String:
		return val.is_empty()
	return false
