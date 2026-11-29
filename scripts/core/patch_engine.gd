extends RefCounted

## Declarative patch & merge engine shared by ContentRegistry and external packs.
## Supports:
## - add (default): inserts new record with <pack_id>. namespace prefix
## - override: replaces an existing record completely
## - patch: non-destructive field-level modification (set / merge / append / remove / patch_item)

static func valid_id(value: Variant) -> bool:
	return value is String and not value.is_empty() and value.length() <= 100 and str(value).replace(".", "_").replace("-", "_").is_valid_ascii_identifier()

static func deep_merge(base: Dictionary, patch: Dictionary) -> Dictionary:
	var result := base.duplicate(true)
	for key in patch:
		var val: Variant = patch[key]
		if val is Dictionary and result.get(key) is Dictionary:
			result[key] = deep_merge(result[key], val)
		else:
			result[key] = _clone(val)
	return result

static func _clone(value: Variant) -> Variant:
	if value is Dictionary or value is Array:
		return value.duplicate(true)
	return value

static func set_path(target: Dictionary, dotted_path: String, value: Variant) -> Dictionary:
	var parts := dotted_path.split(".", false)
	if parts.is_empty():
		return {"ok": false, "error": "Empty path in set"}
	var cursor: Dictionary = target
	for i in range(parts.size() - 1):
		var segment := String(parts[i])
		if not cursor.has(segment):
			cursor[segment] = {}
		elif not cursor[segment] is Dictionary:
			return {"ok": false, "error": "Path segment '%s' in '%s' is not a Dictionary" % [segment, dotted_path]}
		cursor = cursor[segment]
	cursor[String(parts[-1])] = _clone(value)
	return {"ok": true}

static func apply_record_patch(target: Dictionary, patch_spec: Dictionary, path_prefix: String = "") -> Dictionary:
	var updated := target.duplicate(true)
	var errors: Array = []

	if patch_spec.has("merge"):
		if not patch_spec.merge is Dictionary:
			errors.append({"path": path_prefix + ".merge", "message": "Expected Dictionary for 'merge'"})
		else:
			updated = deep_merge(updated, patch_spec.merge)

	if patch_spec.has("set"):
		if not patch_spec.set is Dictionary:
			errors.append({"path": path_prefix + ".set", "message": "Expected Dictionary for 'set'"})
		else:
			for key in patch_spec.set:
				var res := set_path(updated, String(key), patch_spec.set[key])
				if not res.ok:
					errors.append({"path": path_prefix + ".set." + String(key), "message": res.error})

	if patch_spec.has("append"):
		if not patch_spec.append is Dictionary:
			errors.append({"path": path_prefix + ".append", "message": "Expected Dictionary for 'append'"})
		else:
			for field in patch_spec.append:
				var items: Variant = patch_spec.append[field]
				if not items is Array:
					errors.append({"path": path_prefix + ".append." + String(field), "message": "Expected Array"})
					continue
				if not updated.has(field):
					updated[field] = []
				if not updated[field] is Array:
					errors.append({"path": path_prefix + ".append." + String(field), "message": "Target field is not an Array"})
					continue
				for elem in items:
					updated[field].append(_clone(elem))

	if patch_spec.has("remove"):
		if not patch_spec.remove is Dictionary:
			errors.append({"path": path_prefix + ".remove", "message": "Expected Dictionary for 'remove'"})
		else:
			for field in patch_spec.remove:
				var targets: Variant = patch_spec.remove[field]
				if not targets is Array:
					errors.append({"path": path_prefix + ".remove." + String(field), "message": "Expected Array"})
					continue
				if not updated.has(field) or not updated[field] is Array:
					errors.append({"path": path_prefix + ".remove." + String(field), "message": "Target field is not an Array"})
					continue
				var filtered: Array = []
				for elem in updated[field]:
					var matched := false
					if elem is Dictionary and elem.has("id") and elem.id in targets:
						matched = true
					elif elem in targets:
						matched = true
					if not matched:
						filtered.append(elem)
				updated[field] = filtered

	if patch_spec.has("patch_item"):
		if not patch_spec.patch_item is Dictionary:
			errors.append({"path": path_prefix + ".patch_item", "message": "Expected Dictionary for 'patch_item'"})
		else:
			for field in patch_spec.patch_item:
				var item_patches: Variant = patch_spec.patch_item[field]
				if not item_patches is Array:
					errors.append({"path": path_prefix + ".patch_item." + String(field), "message": "Expected Array"})
					continue
				if not updated.has(field) or not updated[field] is Array:
					errors.append({"path": path_prefix + ".patch_item." + String(field), "message": "Target field is not an Array"})
					continue
				var arr: Array = updated[field]
				for idx in range(item_patches.size()):
					var ip: Variant = item_patches[idx]
					if not ip is Dictionary or not ip.has("id"):
						errors.append({"path": "%s.patch_item.%s[%d]" % [path_prefix, String(field), idx], "message": "Item patch must be a Dictionary with 'id'"})
						continue
					var found := false
					for i in range(arr.size()):
						if arr[i] is Dictionary and arr[i].get("id") == ip.id:
							var clean_ip: Dictionary = ip.duplicate(true)
							clean_ip.erase("id")
							arr[i] = deep_merge(arr[i], clean_ip)
							found = true
							break
					if not found:
						errors.append({"path": "%s.patch_item.%s[%d]" % [path_prefix, String(field), idx], "message": "Item id '%s' not found" % str(ip.id)})

	# Also allow direct top-level fields on a patch spec (excluding control keys) as convenience merge.
	var direct := {}
	for key in patch_spec:
		if key == "op" and patch_spec[key] is String:
			continue
		if key not in ["$schema", "id", "$op", "override", "merge", "set", "append", "remove", "patch_item"]:
			direct[key] = patch_spec[key]
	if not direct.is_empty():
		updated = deep_merge(updated, direct)

	return {"ok": errors.is_empty(), "data": updated, "errors": errors}

## Apply an array of record operations (add / override / patch) to an Array of Dictionaries keyed by `id_field`.
static func apply_array_ops(base_list: Array, ops: Array, pack_id: String, id_field: String = "id", require_namespace: bool = true) -> Dictionary:
	var list := base_list.duplicate(true)
	var index_by_id := {}
	for i in range(list.size()):
		if list[i] is Dictionary and list[i].has(id_field):
			index_by_id[str(list[i][id_field])] = i
	var errors: Array = []

	for idx in range(ops.size()):
		var entry: Variant = ops[idx]
		var path := "[%d]" % idx
		if not entry is Dictionary:
			errors.append({"path": path, "message": "Entry must be a Dictionary"})
			continue
		var item_id: Variant = entry.get(id_field)
		if not valid_id(item_id):
			errors.append({"path": path + "." + id_field, "message": "Invalid or missing identifier '%s'" % str(item_id)})
			continue
		var sid := String(item_id)
		var op := _resolve_op(entry)
		if op == "invalid":
			errors.append({"path": path + ".op", "message": "Unknown op '%s'" % str(entry.get("op"))})
			continue

		if op == "add":
			if index_by_id.has(sid):
				errors.append({"path": path, "message": "Duplicate id '%s' (use op='override' or op='patch')" % sid})
				continue
			if require_namespace and not sid.begins_with(pack_id + "."):
				errors.append({"path": path + "." + id_field, "message": "New id '%s' must start with '%s.'" % [sid, pack_id]})
				continue
			var clean: Dictionary = _strip_control_keys(entry)
			index_by_id[sid] = list.size()
			list.append(clean)
		elif op == "override":
			if not index_by_id.has(sid):
				errors.append({"path": path, "message": "Cannot override unknown id '%s'" % sid})
				continue
			var clean: Dictionary = _strip_control_keys(entry)
			list[index_by_id[sid]] = clean
		elif op == "patch":
			if not index_by_id.has(sid):
				errors.append({"path": path, "message": "Cannot patch unknown id '%s'" % sid})
				continue
			var res := apply_record_patch(list[index_by_id[sid]], entry, path)
			if not res.ok:
				errors.append_array(res.errors)
				continue
			list[index_by_id[sid]] = res.data

	return {"ok": errors.is_empty(), "data": list, "errors": errors}

## Apply a Dictionary of keyed records (e.g. weapons.json, ship_systems.json, outlaws.json)
## Each value may include optional "op": "add" | "override" | "patch".
static func apply_dict_ops(base_dict: Dictionary, ops_dict: Dictionary, pack_id: String, require_namespace: bool = true) -> Dictionary:
	var result := base_dict.duplicate(true)
	var errors: Array = []

	for raw_key in ops_dict:
		var sid := String(raw_key)
		if sid == "$schema":
			continue
		var entry: Variant = ops_dict[raw_key]
		var path := sid
		if not valid_id(sid):
			errors.append({"path": path, "message": "Invalid key identifier '%s'" % sid})
			continue
		if not entry is Dictionary:
			# Allow direct scalar/string replacement for simple key->string maps (like event_responses)
			if result.has(sid) or not require_namespace or sid.begins_with(pack_id + "."):
				result[sid] = _clone(entry)
			else:
				errors.append({"path": path, "message": "New key '%s' must start with '%s.'" % [sid, pack_id]})
			continue
		var op := _resolve_op(entry)
		if op == "invalid":
			errors.append({"path": path + ".op", "message": "Unknown op '%s'" % str(entry.get("op"))})
			continue

		if op == "add":
			if result.has(sid):
				errors.append({"path": path, "message": "Duplicate key '%s' (use op='override' or op='patch')" % sid})
				continue
			if require_namespace and not sid.begins_with(pack_id + "."):
				errors.append({"path": path, "message": "New key '%s' must start with '%s.'" % [sid, pack_id]})
				continue
			var clean: Dictionary = _strip_control_keys(entry)
			result[sid] = clean
		elif op == "override":
			if not result.has(sid):
				errors.append({"path": path, "message": "Cannot override unknown key '%s'" % sid})
				continue
			var clean: Dictionary = _strip_control_keys(entry)
			result[sid] = clean
		elif op == "patch":
			if not result.has(sid) or not result[sid] is Dictionary:
				errors.append({"path": path, "message": "Cannot patch unknown or non-Dictionary key '%s'" % sid})
				continue
			var res := apply_record_patch(result[sid], entry, path)
			if not res.ok:
				errors.append_array(res.errors)
				continue
			result[sid] = res.data

	return {"ok": errors.is_empty(), "data": result, "errors": errors}

## Apply a document-level patch to a singleton config Dictionary (e.g. arms_market, hyperspace, orbits).
static func apply_document_patch(base_doc: Dictionary, patch_doc: Dictionary, path_prefix: String = "") -> Dictionary:
	return apply_record_patch(base_doc, patch_doc, path_prefix)

static func _strip_control_keys(entry: Dictionary) -> Dictionary:
	var clean: Dictionary = entry.duplicate(true)
	clean.erase("$schema")
	clean.erase("$op")
	clean.erase("override")
	if clean.get("op") is String:
		clean.erase("op")
	return clean

static func _resolve_op(entry: Dictionary) -> String:
	if entry.has("$op"):
		var explicit := str(entry["$op"])
		return explicit if explicit in ["add", "override", "patch"] else "invalid"
	if entry.has("op") and entry.op is String:
		var op := String(entry.op)
		return op if op in ["add", "override", "patch"] else "invalid"
	if entry.get("override", false) == true:
		return "override"
	return "add"
