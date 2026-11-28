extends RefCounted

## Runtime external asset & locale override loader for Windows and Android.
## Loads PNG/WebP images directly via Image.load_from_file() without requiring Godot .import.
## Enforces strict path traversal protection and auto-clears caches on ContentRegistry.refresh().

const ContentRegistry = preload("res://scripts/core/content_registry.gd")

const ALLOWED_IMAGE_EXTS := ["png", "webp"]
const DEFAULT_LOCALE := "zh_CN"

static var _image_cache: Dictionary = _init_caches()
static var _texture_cache: Dictionary = {}
static var _locale_strings: Dictionary = {}
static var _locale_loaded: bool = false
static var _current_locale: String = DEFAULT_LOCALE

static func _init_caches() -> Dictionary:
	ContentRegistry.subscribe("asset_loader", refresh, 80)
	return {}

static func refresh() -> void:
	_image_cache.clear()
	_texture_cache.clear()
	_locale_strings.clear()
	_locale_loaded = false

static func is_safe_relative_path(rel_path: String) -> bool:
	var norm := rel_path.replace("\\", "/").strip_edges()
	if norm.is_empty() or norm.begins_with("/") or norm.contains(":"):
		return false
	for seg in norm.split("/"):
		if seg == ".." or seg == ".":
			return false
	return true

## Resolves "mod://<pack_id>/<rel_path>" or ("<rel_path>" with explicit pack_id) to an absolute path.
## Returns "" if pack is not active or path is unsafe.
static func resolve_path(uri: String, pack_id: String = "") -> String:
	var pid := pack_id
	var rel := uri
	if uri.begins_with("mod://"):
		var body := uri.substr(6)
		var slash := body.find("/")
		if slash <= 0:
			return ""
		pid = body.substr(0, slash)
		rel = body.substr(slash + 1)
	if pid.is_empty() or not is_safe_relative_path(rel):
		return ""
	for mod_info: Dictionary in ContentRegistry.active_mods():
		if String(mod_info.get("id", "")) == pid:
			var mod_dir := String(mod_info.get("dir", ""))
			if mod_dir.is_empty():
				return ""
			return mod_dir.path_join(rel)
	return ""

static func load_image(uri: String, pack_id: String = "") -> Image:
	var cache_key := "%s|%s" % [pack_id, uri]
	if _image_cache.has(cache_key):
		return _image_cache[cache_key]
	var full_path := resolve_path(uri, pack_id)
	if full_path.is_empty() or not FileAccess.file_exists(full_path):
		return null
	var ext := full_path.get_extension().to_lower()
	if ext not in ALLOWED_IMAGE_EXTS:
		push_warning("AssetLoader: 不支持的图片格式 %s" % full_path)
		return null
	var img := Image.new()
	if img.load(full_path) != OK or img.is_empty():
		push_warning("AssetLoader: 无法加载图片 %s" % full_path)
		return null
	_image_cache[cache_key] = img
	return img

static func load_texture(uri: String, pack_id: String = "") -> Texture2D:
	var cache_key := "%s|%s" % [pack_id, uri]
	if _texture_cache.has(cache_key):
		return _texture_cache[cache_key]
	var img := load_image(uri, pack_id)
	if img == null:
		return null
	var tex := ImageTexture.create_from_image(img)
	_texture_cache[cache_key] = tex
	return tex

static func _ensure_locale_loaded(locale: String = DEFAULT_LOCALE) -> void:
	if _locale_loaded and _current_locale == locale:
		return
	_locale_strings.clear()
	_current_locale = locale
	for mod_info: Dictionary in ContentRegistry.active_mods():
		var mod_dir := String(mod_info.get("dir", ""))
		if mod_dir.is_empty():
			continue
		var loc_path := mod_dir.path_join("locale").path_join(locale + ".json")
		if not FileAccess.file_exists(loc_path):
			continue
		var parsed := JSON.new()
		if parsed.parse(FileAccess.get_file_as_string(loc_path)) == OK and parsed.data is Dictionary:
			for k in parsed.data:
				if parsed.data[k] is String:
					_locale_strings[String(k)] = String(parsed.data[k])
	_locale_loaded = true

static func tr_text(key: String, fallback: String = "", locale: String = DEFAULT_LOCALE) -> String:
	_ensure_locale_loaded(locale)
	return String(_locale_strings.get(key, fallback if not fallback.is_empty() else key))
