extends SceneTree

const Scene = preload("res://game.tscn")
const Story = preload("res://frontier.gd")

var checks := 0
var failures := 0

func check(ok: bool, description: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", description)
	return ok

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var game = Scene.instantiate()
	game.test_profile = true
	root.add_child(game)
	game.set_physics_process(false)
	var world = game.world
	world.new_game({"seed":"voyage-tracker", "systems":12, "factions":3})
	game.mobile_play = true
	game.run_bridge()
	var bar = game.voyage_tracker
	var ship: Dictionary = world.ride()
	check(bar.visible and bar.buttons.Contact.visible, "new pilot has a visible contact action")
	bar.toggle.pressed.emit()
	await process_frame
	check(not bar.summary.visible and world.active().get("voyage_collapsed", false), "touch press collapses the hint")
	var snapshot: Dictionary = world.snapshot()
	check(world.load_state(snapshot), "collapsed display state saves")
	game.run_bridge()
	game.set_physics_process(false)
	bar = game.voyage_tracker
	ship = world.ride()
	check(not bar.summary.visible and bar.toggle.visible, "loaded game keeps hint folded")
	bar.toggle.pressed.emit()
	await process_frame
	bar.buttons.Contact.pressed.emit()
	await process_frame
	check(game.dock_view.mode == "talk" and game.dock_view.contact_id == world.ports[Story.origin(world)].manager, "touch action reaches actual issuing contact")
	for btn: Button in game.body.find_children("*", "Button", true, false):
		if "接下熄火之前" in btn.text:
			btn.pressed.emit()
			break
	await process_frame
	check(not Story.active(world).is_empty() and bar.buttons.Buy.visible and bar.buttons.Mine.visible, "acceptance shows both procurement choices")
	var fuel: float = ship.fuel
	ship.fuel = 0.0
	bar.buttons.Mine.pressed.emit()
	await process_frame
	check(ship.dock == Story.origin(world) and not game.waypoint_live and "单程燃料不足" in game.notice_text, "failed one-way fuel check leaves ship docked")
	ship.fuel = fuel
	bar.buttons.Mine.pressed.emit()
	await process_frame
	check(game.waypoint_live and ship.dock == 0, "mine button launches a physical multi-leg route")
	var sys_id: int = world.ports[Story.mine(world)].system
	# Replicate the normal physics path in fixed timesteps, including gravity and beacon arrival.
	for i in 1500:
		if not game.waypoint_live or ship.locked:
			break
		if world.attention or game.speed == 0:
			game.set_speed(1)
		game.flight.step(1.0 / 15.0)
	check(not game.galaxy and ship.system == sys_id and ship.pos.distance_to(world.systems[sys_id].field) < 95.0, "normal flight arrives within harvesting range")
	if ship.system == sys_id and ship.pos.distance_to(world.systems[sys_id].field) < 95.0:
		while ship.cargo[0] < Story.DELIVERY and not bar.buttons.Mine.disabled and not ship.locked:
			var before := int(ship.cargo[0])
			bar.buttons.Mine.pressed.emit()
			await process_frame
			if ship.cargo[0] <= before:
				break
		check(ship.cargo[0] >= Story.DELIVERY and bar.buttons.Destination.visible, "touch harvesting advances to delivery")
	game.free()
	print("Voyage tracker ", checks - failures, "/", checks)
	quit(1 if failures else 0)
