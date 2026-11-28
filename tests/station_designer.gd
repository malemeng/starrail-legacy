extends SceneTree

const Game = preload("res://game.tscn")
const Designer = preload("res://scripts/ui/station_designer.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")

var checks := 0
var failed := 0

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL ", label)
	return ok

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	game.creator.seed.text = "station-berth-scale"
	game.start_game()
	game.set_physics_process(false)
	var world = game.world
	var station: Dictionary = world.ports[world.ride().dock]
	Designer.open(game, "manage", station)
	var dlg = game.find_children("*", "AcceptDialog", true, false).back()
	check(dlg is Designer and dlg.visible, "station management dialog opens cleanly")
	dlg.queue_free()
	await process_frame
	Designer.open(game, "foundation", {}, 0)
	dlg = game.find_children("*", "AcceptDialog", true, false).back()
	check(dlg is Designer and dlg.visible and dlg.design_mode == "foundation", "new station model & level dialog opens cleanly")
	dlg.queue_free()
	await process_frame
	game.free()
	print("Station designer %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 else 1)
