extends RefCounted

const UIKit = preload("res://scripts/ui/ui_kit.gd")

## Creates a compact searchable station-selector button that replaces unwieldy OptionButtons
## when choosing among many stations. Returns a Dictionary handle:
##   { "button": Button, "get_selected_id": Callable, "set_selected_id": Callable }
static func create(
	game,
	parent: Node,
	port_ids: Array,
	selected_id: int = 0,
	prefix: String = "",
	extra_label: Callable = Callable(),
	on_changed: Callable = Callable()
) -> Dictionary:
	var state := {"id": selected_id if selected_id in port_ids else (int(port_ids[0]) if not port_ids.is_empty() else 0)}
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.clip_text = true
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size.y = 30
	var update_caption := func() -> void:
		var pid: int = state.id
		var st: Dictionary = game.world.ports.get(pid, {})
		if st.is_empty():
			btn.text = prefix + "（选择站点 ⌕）"
		else:
			var sys_name: String = game.world.systems[st.system].name
			var tail := ""
			if extra_label.is_valid():
				var extra := str(extra_label.call(pid))
				if not extra.is_empty():
					tail = " · " + extra
			btn.text = "%s%s（%s%s）  ⌕" % [prefix, st.name, sys_name, tail]
	update_caption.call()
	btn.pressed.connect(func():
		open(game, port_ids, state.id, prefix.strip_edges().trim_suffix("：").trim_suffix(":"), extra_label, func(chosen_id: int):
			state.id = chosen_id
			update_caption.call()
			if on_changed.is_valid():
				on_changed.call(chosen_id)), CONNECT_DEFERRED if game.mobile_play else 0)
	parent.add_child(btn)
	return {
		"button": btn,
		"get_selected_id": func() -> int: return int(state.id),
		"set_selected_id": func(pid: int) -> void:
			state.id = pid
			update_caption.call(),
	}

static func open(
	game,
	port_ids: Array,
	current_id: int,
	title_label: String,
	extra_label: Callable,
	on_picked: Callable
) -> void:
	var world = game.world
	var cur_sys: int = game.current_system()
	var vessel: Dictionary = world.ride()
	var dialog := AcceptDialog.new()
	dialog.title = ("选择站点 · " + title_label) if not title_label.is_empty() else "选择星区站点"
	dialog.ok_button_text = "取消"
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(560, 440) if not game.mobile_play else Vector2(520, 340)
	box.add_theme_constant_override("separation", 8)
	dialog.add_child(box)

	var search := LineEdit.new()
	search.placeholder_text = "输入站名、星系、势力或设施筛选..."
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(search)

	var filter_state := {"mode": "all"}
	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 4)
	box.add_child(filter_row)
	var filter_btns := {}
	var list_box: VBoxContainer = game.scroller(box)

	var repaint := func() -> void:
		game.clear(list_box)
		var q := search.text.strip_edges().to_lower()
		var items: Array[Dictionary] = []
		for raw_pid in port_ids:
			var pid := int(raw_pid)
			var st: Dictionary = world.ports.get(pid, {})
			if st.is_empty():
				continue
			if filter_state.mode == "local" and int(st.system) != cur_sys:
				continue
			if filter_state.mode == "own" and not world.oversees(st.owner) and not world.Dividends.can_manage(world, st):
				continue
			var sys_name: String = world.systems[st.system].name
			var flag_name: String = world.flag_name(st.flag)
			var mod_name: String = world.MODULES[st.module] if st.module in range(world.MODULES.size()) else ""
			var haystack := ("%s %s %s %s" % [st.name, sys_name, flag_name, mod_name]).to_lower()
			if not q.is_empty() and q not in haystack:
				continue
			var dist: float = 0.0 if int(st.system) == cur_sys else float(world.distance(cur_sys, int(st.system)))
			items.append({"id": pid, "st": st, "sys": sys_name, "flag": flag_name, "mod": mod_name, "dist": dist})
		items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a.id == current_id and b.id != current_id:
				return true
			if b.id == current_id and a.id != current_id:
				return false
			if not is_equal_approx(a.dist, b.dist):
				return a.dist < b.dist
			if int(a.st.system) == cur_sys and not vessel.is_empty():
				return Vector2(vessel.pos).distance_to(a.st.pos) < Vector2(vessel.pos).distance_to(b.st.pos)
			return str(a.st.name) < str(b.st.name))
		if items.is_empty():
			game.title(list_box, "没有符合条件的站点。", 13, UIKit.DIM)
			return
		var shown := mini(60, items.size())
		if items.size() > shown:
			game.title(list_box, "匹配 %d 个站点（显示最近 %d 个，输入关键字可精确筛选）" % [items.size(), shown], 12, UIKit.DIM)
		for idx in range(shown):
			var item: Dictionary = items[idx]
			var pid: int = item.id
			var st: Dictionary = item.st
			var is_cur := pid == current_id
			var row_wrap := PanelContainer.new()
			row_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row_wrap.add_theme_stylebox_override("panel", UIKit._card_style(UIKit.GOLD if is_cur else Color.TRANSPARENT, UIKit.CARD_BG if is_cur else (Color(0.055, 0.088, 0.135, 0.72) if idx % 2 == 0 else Color(0.038, 0.064, 0.102, 0.55))))
			list_box.add_child(row_wrap)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 8)
			row_wrap.add_child(row)
			var col := VBoxContainer.new()
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			col.add_theme_constant_override("separation", 2)
			row.add_child(col)
			var top_r := HBoxContainer.new()
			top_r.add_theme_constant_override("separation", 6)
			col.add_child(top_r)
			var name_lbl: Label = game.title(top_r, st.name, 14, UIKit.GOLD if is_cur else UIKit.INK)
			name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIKit.badge(top_r, item.flag, "ok" if st.owner == world.player else "dim")
			var dist_txt := "本星系" if int(st.system) == cur_sys else "跨星系 %.0f" % item.dist
			var sub_txt := "%s · %s · %s" % [item.sys, item.mod, dist_txt]
			if extra_label.is_valid():
				var extra := str(extra_label.call(pid))
				if not extra.is_empty():
					sub_txt += " · " + extra
			game.title(col, sub_txt, 12, UIKit.DIM)
			UIKit.action_button(row, "已选" if is_cur else "选择", func():
				dialog.queue_free()
				on_picked.call(pid), "primary" if is_cur else "default")

	for pair in [["全部 (%d)" % port_ids.size(), "all"], ["本星系", "local"], ["己方/可管", "own"]]:
		var fbtn: Button = game.button(filter_row, pair[0], func():
			filter_state.mode = pair[1]
			for k in filter_btns:
				filter_btns[k].button_pressed = (k == pair[1])
			repaint.call(), true, true)
		fbtn.toggle_mode = true
		fbtn.button_pressed = (pair[1] == "all")
		filter_btns[pair[1]] = fbtn

	search.text_changed.connect(func(_t: String): repaint.call())
	repaint.call()
	dialog.confirmed.connect(dialog.queue_free)
	dialog.close_requested.connect(dialog.queue_free)
	game.add_child(dialog)
	dialog.popup_centered()
	if not game.mobile_play:
		search.grab_focus()
