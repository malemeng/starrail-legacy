extends SceneTree

const Game = preload("res://game.tscn")

var passed := 0
var failed := 0

func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL ", label)

func run() -> void:
	var game = Game.instantiate()
	game.mobile_play = true
	game.test_profile = true
	root.add_child(game)
	game.set_physics_process(false)
	game.world.new_game({"seed": "mobile-bg-idle", "systems": 12, "factions": 3})
	game.run_bridge()
	await process_frame

	# 1. Docked at speed 3, background for 60s -> advances days and restores speed 3
	game.set_speed(3)
	var day0: int = game.world.day
	game._begin_mobile_background(1000.0)
	check(game.speed == 0, "pauses game speed when entering background")
	check(game.mobile_paused_speed == 3, "remembers pre-background speed")
	var res: Dictionary = game._resume_mobile_background(1060.0)
	check(int(res.days) > 0 and game.world.day == day0 + int(res.days), "fast-forwards world days on resume")
	check(game.speed == 3 or game.world.attention, "restores previous speed unless an event paused")

	# 2. When mobile_bg_idle is disabled, no days advance but speed still restores
	game.mobile_bg_idle = false
	game.set_speed(2)
	var day1: int = game.world.day
	game._begin_mobile_background(2000.0)
	var res2: Dictionary = game._resume_mobile_background(2120.0)
	check(int(res2.days) == 0 and game.world.day == day1, "does not fast-forward when mobile_bg_idle is off")
	check(game.speed == 2, "still restores speed when returning")

	# 3. When paused (speed 0) before backgrounding, stays paused and advances 0 days
	game.mobile_bg_idle = true
	game.set_speed(0)
	var day2: int = game.world.day
	game._begin_mobile_background(3000.0)
	var res3: Dictionary = game._resume_mobile_background(3300.0)
	check(int(res3.days) == 0 and game.world.day == day2 and game.speed == 0, "paused game stays paused in background")

	game.queue_free()
	await process_frame
	print("Mobile background idle %d/%d" % [passed, passed + failed])
	quit(1 if failed else 0)

func _initialize() -> void:
	run.call_deferred()
