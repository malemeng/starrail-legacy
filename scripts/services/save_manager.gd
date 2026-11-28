extends RefCounted

static func write(world, path: String, succession_checkpoint: bool) -> bool:
	var snapshot: Dictionary = world.snapshot()
	if succession_checkpoint:
		for vessel in snapshot.ships.values():
			vessel.locked = false
			vessel.hp = maxf(vessel.hp, 1.0)
			vessel.battle.shield = false
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_var(snapshot)
	file.flush()
	var error := file.get_error()
	file.close()
	return error == OK and DirAccess.rename_absolute(temporary, path) == OK

static func inspect_mods(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"compatible": true, "missing": [], "version_changed": [], "added": []}
	var data: Variant = file.get_var(false)
	file.close()
	if not data is Dictionary:
		return {"compatible": true, "missing": [], "version_changed": [], "added": []}
	return preload("res://scripts/models/world_state.gd").inspect_mods(data)

static func read(world, path: String, allow_fallback: bool = false) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var data: Variant = file.get_var(false)
	file.close()
	return data is Dictionary and world.load_state(data, allow_fallback)
