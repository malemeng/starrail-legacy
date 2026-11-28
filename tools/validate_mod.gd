extends SceneTree

## Headless CLI validator for Starrail Legacy mod packs.
## Usage:
##   godot --headless --path . --script res://tools/validate_mod.gd -- <mods_root_dir>
## Example:
##   godot --headless --path . --script res://tools/validate_mod.gd -- res://examples/mods

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const Hulls = preload("res://hull_catalog.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var user_args := OS.get_cmdline_user_args()
	var target := "user://mods"
	if user_args.size() > 0:
		target = String(user_args[0])
	# Ensure HullCatalog is subscribed before refresh so legacy fleet.json is validated too.
	var _baseline_models := Hulls.MODELS.size()
	var report := ContentRegistry.refresh({}, target)
	var pack_reports: Dictionary = report.get("pack_reports", {})
	print("=== Starrail Legacy Mod Validator ===")
	print("Target: %s" % target)
	print("Packs discovered: %d | Active: %d | Errors: %d | Warnings: %d" % [
		pack_reports.size(),
		report.get("active_mods", []).size(),
		report.get("errors", []).size(),
		report.get("warnings", []).size(),
	])
	for pid in pack_reports:
		var pr: Dictionary = pack_reports[pid]
		print("  [%s] %s v%s (%s)" % [String(pr.status).to_upper(), pr.id, pr.version, pr.get("folder", "")])
		for err in pr.get("errors", []):
			printerr("    ERROR %s @ %s: %s" % [err.get("file", ""), err.get("path", ""), err.get("message", "")])
		for warn in pr.get("warnings", []):
			print("    WARN: %s" % str(warn))
	quit(0 if report.get("ok", false) else 1)
