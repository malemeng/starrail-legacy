extends SceneTree

const Game = preload("res://game.tscn")
const Art = preload("res://scripts/ui/station_art.gd")
const Geometry = preload("res://scripts/models/station_geometry.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")
const Hulls = preload("res://hull_catalog.gd")
const TINT := Color("69b9b8")

var checks := 0
var failures := 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)

func _initialize() -> void:
	run.call_deferred()

func station_model_silhouettes() -> void:
	for lv in range(Catalog.LEVEL_MIN, Catalog.LEVEL_MAX + 1):
		var masks: Array[BitMap] = []
		var expected_canvas := int(Catalog.tier_spec(lv).canvas)
		for model_id: String in Catalog.MODEL_IDS:
			var im := Art.station_image(model_id, lv, TINT)
			check(im.get_width() == expected_canvas and im.get_height() == expected_canvas,
				"%s Lv%d matches tier canvas %d" % [model_id, lv, expected_canvas])
			var mask := BitMap.new()
			mask.create_from_image_alpha(im)
			var area := mask.get_true_bit_count()
			var max_area := expected_canvas * expected_canvas
			check(area > max_area * 0.12 and area < max_area * 0.92,
				"%s Lv%d has a bounded silhouette (%d px)" % [model_id, lv, area])
			for previous in masks:
				var overlap := 0
				for y in im.get_height():
					for x in im.get_width():
						if mask.get_bit(x, y) and previous.get_bit(x, y):
							overlap += 1
				var union_area := area + previous.get_true_bit_count() - overlap
				check(float(overlap) / maxf(1.0, float(union_area)) < 0.92,
					"%s Lv%d is visually distinct from other models at Lv%d" % [model_id, lv, lv])
			masks.append(mask)

func run() -> void:
	station_model_silhouettes()
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	game.creator.seed.text = "station-berth-scale"
	game.start_game()
	game.set_physics_process(false)
	var world = game.world
	var lead: Dictionary = world.ride()
	var station: Dictionary = world.ports[lead.dock]
	station.station_model = "fortress"
	station.level = 4
	Catalog.sync_station_stats(station)
	var geom := Geometry.layout(station)
	check(geom.station_model == "fortress" and geom.level == 4 and geom.parts.size() >= 7,
		"fortress Lv4 layout exposes core and outer defense nodes")
	game.free()
	print("Station artwork %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
