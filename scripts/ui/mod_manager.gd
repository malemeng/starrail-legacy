extends AcceptDialog

signal mods_reloaded(report: Dictionary)

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const PackLoader = preload("res://scripts/core/pack_loader.gd")
const PackImporter = preload("res://scripts/core/pack_importer.gd")

var mods_root: String = PackLoader.DEFAULT_ROOT
var pack_entries: Array = [] # [{id, name, version, author, description, folder, format, enabled, status, errors, warnings, dependencies}]
var selected_id: String = ""

var list_box := VBoxContainer.new()
var detail_label := RichTextLabel.new()
var status_label := Label.new()
var file_dialog := FileDialog.new()

func _init() -> void:
	title = "扩展包管理"
	ok_button_text = "关闭"
	min_size = Vector2i(760, 480)
	_build_ui()

func _build_ui() -> void:
	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 10)
	add_child(root_vbox)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	root_vbox.add_child(toolbar)

	var import_btn := Button.new()
	import_btn.text = "导入 .zip 扩展包"
	import_btn.pressed.connect(_open_zip_picker)
	toolbar.add_child(import_btn)

	var refresh_btn := Button.new()
	refresh_btn.text = "重新扫描"
	refresh_btn.pressed.connect(reload_list)
	toolbar.add_child(refresh_btn)

	var apply_btn := Button.new()
	apply_btn.text = "应用并热重载"
	apply_btn.pressed.connect(apply_and_reload)
	toolbar.add_child(apply_btn)

	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.add_theme_color_override("font_color", Color("ecc797"))
	toolbar.add_child(status_label)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 380
	root_vbox.add_child(split)

	var left_scroll := ScrollContainer.new()
	left_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(left_scroll)

	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 6)
	left_scroll.add_child(list_box)

	detail_label.bbcode_enabled = true
	detail_label.fit_content = false
	detail_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(detail_label)

	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.use_native_dialog = true
	file_dialog.filters = PackedStringArray(["*.zip ; 扩展包压缩文件"])
	file_dialog.file_selected.connect(_on_zip_selected)
	add_child(file_dialog)

func open_manager(target_root: String = PackLoader.DEFAULT_ROOT) -> void:
	mods_root = target_root
	reload_list()
	popup_centered()

func reload_list() -> void:
	var discovered := PackLoader.discover(mods_root)
	var load_order := PackLoader.read_load_order(mods_root)
	var reports := ContentRegistry.pack_reports()
	var disabled_set := {}
	for d in load_order.get("disabled", []):
		disabled_set[String(d)] = true
	var rank := {}
	var order_arr: Array = load_order.get("order", [])
	for i in range(order_arr.size()):
		rank[String(order_arr[i])] = i

	pack_entries.clear()
	for p: Dictionary in discovered:
		var pid := String(p.id)
		var pr: Dictionary = reports.get(pid, {})
		pack_entries.append({
			"id": pid,
			"name": String(p.get("name", pid)),
			"version": String(p.get("version", "0.0.0")),
			"author": String(p.get("author", "")),
			"description": String(p.get("description", "")),
			"folder": String(p.get("folder", "")),
			"format": String(p.get("format", "modern")),
			"dependencies": p.get("dependencies", []),
			"enabled": not disabled_set.has(pid),
			"status": String(pr.get("status", "pending" if p.valid else "error")),
			"errors": pr.get("errors", p.get("errors", [])),
			"warnings": pr.get("warnings", []),
		})

	pack_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra: int = int(rank.get(a.id, 1000000))
		var rb: int = int(rank.get(b.id, 1000000))
		if ra != rb:
			return ra < rb
		return String(a.folder) < String(b.folder)
	)

	if selected_id.is_empty() and not pack_entries.is_empty():
		selected_id = String(pack_entries[0].id)
	_render_list()
	_render_detail()
	status_label.text = "共发现 %d 个扩展包 · 第 %d 代目录" % [pack_entries.size(), ContentRegistry.generation()]

func _render_list() -> void:
	for child in list_box.get_children():
		child.queue_free()
	if pack_entries.is_empty():
		var empty := Label.new()
		empty.text = "未在 mods 目录中发现扩展包。\n可点击「导入 .zip 扩展包」安装。"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list_box.add_child(empty)
		return

	for i in range(pack_entries.size()):
		var entry: Dictionary = pack_entries[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		list_box.add_child(row)

		var toggle := CheckBox.new()
		toggle.button_pressed = bool(entry.enabled)
		toggle.toggled.connect(_on_toggle_pack.bind(i))
		row.add_child(toggle)

		var badge := "✓" if entry.status == "loaded" else ("✕" if entry.status == "error" else "○")
		var select_btn := Button.new()
		select_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		select_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		select_btn.text = "%s %s  v%s" % [badge, entry.name, entry.version]
		select_btn.pressed.connect(_on_select_pack.bind(String(entry.id)))
		row.add_child(select_btn)

		var up_btn := Button.new()
		up_btn.text = "↑"
		up_btn.disabled = i == 0
		up_btn.pressed.connect(_move_pack.bind(i, -1))
		row.add_child(up_btn)

		var down_btn := Button.new()
		down_btn.text = "↓"
		down_btn.disabled = i == pack_entries.size() - 1
		down_btn.pressed.connect(_move_pack.bind(i, 1))
		row.add_child(down_btn)

func _on_toggle_pack(pressed: bool, index: int) -> void:
	if index >= 0 and index < pack_entries.size():
		pack_entries[index].enabled = pressed

func _on_select_pack(pid: String) -> void:
	selected_id = pid
	_render_detail()

func _move_pack(index: int, delta: int) -> void:
	var target := index + delta
	if target < 0 or target >= pack_entries.size():
		return
	var tmp: Dictionary = pack_entries[index]
	pack_entries[index] = pack_entries[target]
	pack_entries[target] = tmp
	_render_list()

func _render_detail() -> void:
	var entry := {}
	for e: Dictionary in pack_entries:
		if String(e.id) == selected_id:
			entry = e
			break
	if entry.is_empty():
		detail_label.text = "选择一个扩展包以查看详情与校验诊断。"
		return
	var lines: Array[String] = []
	lines.append("[b]%s[/b]  (`%s` · v%s)" % [entry.name, entry.id, entry.version])
	if not String(entry.author).is_empty():
		lines.append("作者：%s" % entry.author)
	lines.append("格式：%s  |  状态：%s" % [entry.format, entry.status])
	if not String(entry.description).is_empty():
		lines.append("\n%s" % entry.description)
	if not entry.dependencies.is_empty():
		var dep_names: Array[String] = []
		for d: Dictionary in entry.dependencies:
			dep_names.append("%s%s" % [d.id, (" >= " + d.min_version) if not String(d.get("min_version", "")).is_empty() else ""])
		lines.append("\n[b]依赖：[/b]%s" % ", ".join(dep_names))
	if not entry.errors.is_empty():
		lines.append("\n[color=#ff8a80][b]校验错误（%d）：[/b][/color]" % entry.errors.size())
		for err in entry.errors:
			lines.append("• %s @ %s：%s" % [err.get("file", ""), err.get("path", ""), err.get("message", "")])
	if not entry.warnings.is_empty():
		lines.append("\n[color=#ffd54f][b]警告（%d）：[/b][/color]" % entry.warnings.size())
		for w in entry.warnings:
			lines.append("• %s" % str(w))
	detail_label.text = "\n".join(lines)

func _open_zip_picker() -> void:
	file_dialog.popup_centered_ratio(0.7)

func _on_zip_selected(zip_path: String) -> void:
	var res := PackImporter.import_zip(zip_path, mods_root)
	if res.ok:
		selected_id = res.pack_id
		apply_and_reload()
		status_label.text = "已导入并加载扩展包：%s" % res.pack_id
	else:
		status_label.text = "导入失败：%s" % res.error

func apply_and_reload() -> Dictionary:
	var order: Array = []
	var disabled: Array = []
	for entry: Dictionary in pack_entries:
		order.append(String(entry.id))
		if not bool(entry.enabled):
			disabled.append(String(entry.id))
	PackLoader.write_load_order(mods_root, {"order": order, "disabled": disabled})
	var report := ContentRegistry.refresh({}, mods_root)
	reload_list()
	mods_reloaded.emit(report)
	return report
