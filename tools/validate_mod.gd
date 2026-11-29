extends SceneTree

## Headless CLI validator for Starrail Legacy mod packs.
## Usage:
##   godot --headless --path . --script res://tools/validate_mod.gd -- <mods_root_dir> [--pack <id>] [--json]
## Example:
##   godot --headless --path . --script res://tools/validate_mod.gd -- res://examples/mods --pack frontier_guild

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Hulls = preload("res://hull_catalog.gd")
const Industry = preload("res://scripts/economy/industry.gd")
const StationCatalog = preload("res://scripts/models/station_catalog.gd")
const Society = preload("res://scripts/campaign/society.gd")

func _initialize() -> void:
	call_deferred("_run")

func _parse_args(user_args: PackedStringArray) -> Dictionary:
	var opts := {
		"target": "user://mods",
		"pack": "",
		"json": false,
	}
	var i := 0
	var positional_set := false
	while i < user_args.size():
		var arg := String(user_args[i])
		if arg == "--json":
			opts["json"] = true
		elif arg == "--pack" and i + 1 < user_args.size():
			i += 1
			opts["pack"] = String(user_args[i])
		elif arg.begins_with("--pack="):
			opts["pack"] = arg.substr(7)
		elif not arg.begins_with("-") and not positional_set:
			opts["target"] = arg
			positional_set = true
		i += 1
	return opts

func _run() -> void:
	var opts := _parse_args(OS.get_cmdline_user_args())
	var target: String = opts["target"]
	var filter_pack: String = opts["pack"]
	var json_mode: bool = opts["json"]

	# Ensure domain subscribers are initialized before refresh so all catalogs validate.
	var _h := Hulls.MODELS.size()
	var _i := Industry.WARES.size()
	var _s := StationCatalog.MODEL_IDS.size()
	var _soc := Society.rules.size()

	var report := ContentRegistry.refresh({}, target)
	var pack_reports: Dictionary = report.get("pack_reports", {})

	var filtered_packs := {}
	var ok := bool(report.get("ok", false))
	if filter_pack.is_empty():
		filtered_packs = pack_reports
	else:
		if pack_reports.has(filter_pack):
			var pr: Dictionary = pack_reports[filter_pack]
			filtered_packs[filter_pack] = pr
			ok = pr.get("errors", []).is_empty() and String(pr.get("status", "")) == "loaded"
		else:
			ok = false

	if json_mode:
		var out := {
			"ok": ok,
			"target": target,
			"filter_pack": filter_pack,
			"active_mods": report.get("active_mods", []),
			"packs": filtered_packs,
			"missing_filter_pack": (not filter_pack.is_empty() and not pack_reports.has(filter_pack)),
		}
		print(JSON.stringify(out, "  "))
		quit(0 if ok else 1)
		return

	print("=== Starrail Legacy Mod Validator ===")
	print("Target: %s" % target)
	if not filter_pack.is_empty():
		print("Filter pack: %s" % filter_pack)
	print("Packs discovered: %d | Active: %d | Errors: %d | Warnings: %d" % [
		pack_reports.size(),
		report.get("active_mods", []).size(),
		report.get("errors", []).size(),
		report.get("warnings", []).size(),
	])
	if not filter_pack.is_empty() and not pack_reports.has(filter_pack):
		printerr("  ERROR: Pack '%s' not found under %s" % [filter_pack, target])
	for pid in filtered_packs:
		var pr: Dictionary = filtered_packs[pid]
		print("  [%s] %s v%s (%s)" % [String(pr.status).to_upper(), pr.id, pr.version, pr.get("folder", "")])
		for err in pr.get("errors", []):
			printerr("    ERROR %s @ %s: %s" % [err.get("file", ""), err.get("path", ""), err.get("message", "")])
		for warn in pr.get("warnings", []):
			print("    WARN: %s" % str(warn))
	quit(0 if ok else 1)
