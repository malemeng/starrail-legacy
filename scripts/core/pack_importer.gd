extends RefCounted

## Cross-platform (Windows & Android) .zip expansion pack importer.
## Validates archive safety (anti zip-slip) and manifest presence before extracting into mods_root/<pack_id>/.

const PatchEngine = preload("res://scripts/core/patch_engine.gd")
const PackLoader = preload("res://scripts/core/pack_loader.gd")

const MAX_FILES := 1024
const MAX_TOTAL_BYTES := 64 * 1024 * 1024 # 64 MB

static func _safe_entry_path(raw: String) -> String:
	var norm := raw.replace("\\", "/").strip_edges()
	if norm.is_empty() or norm.begins_with("/") or norm.contains(":"):
		return ""
	for seg in norm.split("/"):
		if seg == ".." or seg == ".":
			return ""
	return norm

static func _find_manifest_root(files: PackedStringArray) -> Dictionary:
	# Check root-level mod.json / fleet.json first
	for f in files:
		var norm := _safe_entry_path(String(f))
		if norm == "mod.json" or norm == "fleet.json":
			return {"prefix": "", "manifest": norm}
	# Check single wrapper folder: <folder>/mod.json or <folder>/fleet.json
	var top_folders := {}
	var found_manifest := ""
	var found_prefix := ""
	for f in files:
		var norm := _safe_entry_path(String(f))
		if norm.is_empty():
			continue
		var slash := norm.find("/")
		if slash <= 0:
			return {"prefix": "", "manifest": ""}
		var top := norm.substr(0, slash)
		top_folders[top] = true
		var rest := norm.substr(slash + 1)
		if rest == "mod.json" or (rest == "fleet.json" and found_manifest.is_empty()):
			found_manifest = norm
			found_prefix = top + "/"
	if top_folders.size() == 1 and not found_manifest.is_empty():
		return {"prefix": found_prefix, "manifest": found_manifest}
	return {"prefix": "", "manifest": ""}

static func _remove_dir_recursive(abs_path: String) -> void:
	var d := DirAccess.open(abs_path)
	if d == null:
		return
	for file in d.get_files():
		d.remove(file)
	for sub in d.get_directories():
		_remove_dir_recursive(abs_path.path_join(sub))
	DirAccess.remove_absolute(abs_path)

static func import_zip(zip_path: String, mods_root: String = PackLoader.DEFAULT_ROOT) -> Dictionary:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return {"ok": false, "pack_id": "", "error": "无法打开压缩包：%s" % zip_path}

	var files := reader.get_files()
	if files.is_empty() or files.size() > MAX_FILES:
		reader.close()
		return {"ok": false, "pack_id": "", "error": "压缩包为空或文件数超过上限（%d）" % MAX_FILES}

	for f in files:
		if _safe_entry_path(String(f)).is_empty():
			reader.close()
			return {"ok": false, "pack_id": "", "error": "压缩包包含不安全路径：%s" % String(f)}

	var located := _find_manifest_root(files)
	if located.manifest.is_empty():
		reader.close()
		return {"ok": false, "pack_id": "", "error": "压缩包根目录缺少 mod.json 或 fleet.json"}

	var manifest_bytes := reader.read_file(located.manifest)
	var parsed := JSON.new()
	if parsed.parse(manifest_bytes.get_string_from_utf8()) != OK or not parsed.data is Dictionary:
		reader.close()
		return {"ok": false, "pack_id": "", "error": "清单文件 %s JSON 格式无效" % located.manifest}

	var pack_id: Variant = parsed.data.get("id")
	if not PatchEngine.valid_id(pack_id):
		reader.close()
		return {"ok": false, "pack_id": "", "error": "清单缺少合法的 ASCII 标识符 id"}
	var pid := String(pack_id)

	var total_bytes := 0
	var prefix: String = located.prefix
	var entries_to_write: Array = []
	for f in files:
		var norm := _safe_entry_path(String(f))
		if norm.ends_with("/"):
			continue
		if not prefix.is_empty():
			if not norm.begins_with(prefix):
				continue
			norm = norm.substr(prefix.length())
		if norm.is_empty():
			continue
		var data := reader.read_file(String(f))
		total_bytes += data.size()
		if total_bytes > MAX_TOTAL_BYTES:
			reader.close()
			return {"ok": false, "pack_id": pid, "error": "压缩包解压体积超过 64MB 上限"}
		entries_to_write.append({"rel": norm, "data": data})
	reader.close()

	var abs_root := ProjectSettings.globalize_path(mods_root)
	var dest_dir := abs_root.path_join(pid)
	var staging_dir := abs_root.path_join(".staging_" + pid + "_" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(staging_dir)

	for item: Dictionary in entries_to_write:
		var out_path := staging_dir.path_join(item.rel)
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var out_file := FileAccess.open(out_path, FileAccess.WRITE)
		if out_file == null:
			_remove_dir_recursive(staging_dir)
			return {"ok": false, "pack_id": pid, "error": "写入文件失败：%s" % item.rel}
		out_file.store_buffer(item.data)
		out_file.close()

	if DirAccess.dir_exists_absolute(dest_dir):
		_remove_dir_recursive(dest_dir)
	if DirAccess.rename_absolute(staging_dir, dest_dir) != OK:
		_remove_dir_recursive(staging_dir)
		return {"ok": false, "pack_id": pid, "error": "无法移动到扩展包目录：%s" % dest_dir}

	return {"ok": true, "pack_id": pid, "error": ""}
