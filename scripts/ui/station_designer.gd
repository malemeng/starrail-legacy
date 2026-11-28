extends AcceptDialog

const Economy = preload("res://economy.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")
const Art = preload("res://scripts/ui/station_art.gd")
const UIKit = preload("res://scripts/ui/ui_kit.gd")

var game
var design_mode := "manage"
var site: Dictionary = {}
var selected_model := "truss"
var selected_level := 1
var selected_building := 0

var preview := TextureRect.new()
var info_label := Label.new()
var status_label := Label.new()
var content_box := VBoxContainer.new()

static func open(session, dialog_mode: String, station: Dictionary = {}, initial_building: int = 0) -> void:
	var dialog := new()
	dialog.game = session
	dialog.design_mode = "foundation" if dialog_mode == "foundation" else "manage"
	dialog.site = station
	dialog.selected_building = clampi(initial_building, 0, session.world.MODULES.size() - 1)
	if dialog.design_mode == "foundation":
		dialog.selected_model = Catalog.default_model_for_module(dialog.selected_building)
		dialog.selected_level = 1
		dialog.title = "新建空间站 · 型号与等级选型"
	else:
		dialog.selected_model = Catalog.model_of(station)
		dialog.selected_level = Catalog.level_of(station)
		dialog.title = "%s · 空间站总览与槽位管理" % station.name
	dialog.ok_button_text = "关闭"
	dialog.get_ok_button().custom_minimum_size = Vector2(100, 42)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(640, 460)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dialog.add_child(scroll)
	dialog.content_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dialog.content_box.add_theme_constant_override("separation", 10)
	scroll.add_child(dialog.content_box)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.close_requested.connect(dialog.queue_free)
	session.add_child(dialog)
	dialog._rebuild()
	dialog.popup_centered_clamped(Vector2i(720, 560), 0.95)

func _bill_text(bill: Dictionary, station: Dictionary = {}) -> String:
	var parts: Array = []
	for ware: int in bill:
		if station.is_empty():
			parts.append("%s ×%d" % [game.world.WARES[ware], int(bill[ware])])
		else:
			parts.append("%s %d/%d" % [game.world.WARES[ware], int(station.build_storage[ware]), int(bill[ware])])
	return " · ".join(parts)

func _rebuild() -> void:
	for child in content_box.get_children():
		child.queue_free()
	if design_mode == "foundation":
		_build_foundation_ui()
	else:
		_build_manage_ui()

func _build_foundation_ui() -> void:
	var world = game.world
	var vessel: Dictionary = world.ride()
	var tint: Color = world.flag_color(world.active().flag)

	# Top preview + specs row
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	content_box.add_child(top)

	preview = TextureRect.new()
	preview.custom_minimum_size = Vector2(176, 176)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	preview.texture = Art.station_texture(selected_model, selected_level, tint)
	top.add_child(preview)

	var spec_col := VBoxContainer.new()
	spec_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spec_col.add_theme_constant_override("separation", 6)
	top.add_child(spec_col)

	var m_spec := Catalog.model_spec(selected_model)
	var t_spec := Catalog.tier_spec(selected_level)
	var nodes := Catalog.defense_node_specs(selected_model, selected_level)
	var terms := Catalog.build_terms(selected_level)
	var pop_preview := roundi(float(t_spec.pop_cap) * float(m_spec.pop_mult))

	game.title(spec_col, "Lv%d %s · %s" % [selected_level, String(t_spec.name), String(m_spec.name)], 19, Color("e6f0ec"))
	game.title(spec_col, String(m_spec.summary), 14, Color("a9c0c8"), true)
	game.title(spec_col, "建筑槽位：%d 槽　|　基础人口上限：%d 人　|　防御节点：核心 + %d" % [int(t_spec.slots), pop_preview, maxi(0, nodes.size() - 1)], 14, Color("d4e2dd"), true)
	game.title(spec_col, "开工费：¢%d　|　工期：%d 日" % [int(terms.credits), int(terms.days)], 14, Color("ffd68a"))
	game.title(spec_col, "所需建材：" + _bill_text(terms.bill), 13, Color("b8cad0"), true)

	# Selectors card
	var card := UIKit.card(content_box, UIKit.CYAN)

	var model_row := HBoxContainer.new()
	card.add_child(model_row)
	game.title(model_row, "空间站型号", 15, game.INK).custom_minimum_size.x = 110
	var model_opt := OptionButton.new()
	model_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_opt.custom_minimum_size.y = 40
	var m_idx := 0
	for i in range(Catalog.MODEL_IDS.size()):
		var mid: String = Catalog.MODEL_IDS[i]
		var ms := Catalog.model_spec(mid)
		model_opt.add_item("%s — %s" % [String(ms.name), String(ms.summary)])
		if mid == selected_model:
			m_idx = i
	model_opt.select(m_idx)
	model_opt.item_selected.connect(func(i: int):
		selected_model = Catalog.MODEL_IDS[i]
		_rebuild())
	model_row.add_child(model_opt)

	var lv_row := HBoxContainer.new()
	card.add_child(lv_row)
	game.title(lv_row, "建造等级", 15, game.INK).custom_minimum_size.x = 110
	var lv_opt := OptionButton.new()
	lv_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv_opt.custom_minimum_size.y = 40
	for lv in range(Catalog.LEVEL_MIN, Catalog.LEVEL_MAX + 1):
		var ts := Catalog.tier_spec(lv)
		lv_opt.add_item("Lv%d %s（%d 槽 / 基础 %d 人 / ¢%d）" % [lv, String(ts.name), int(ts.slots), int(ts.pop_cap), int(ts.build_credits)])
	lv_opt.select(selected_level - 1)
	lv_opt.item_selected.connect(func(i: int):
		selected_level = i + 1
		_rebuild())
	lv_row.add_child(lv_opt)

	var bld_row := HBoxContainer.new()
	card.add_child(bld_row)
	game.title(bld_row, "首个建筑", 15, game.INK).custom_minimum_size.x = 110
	var bld_opt := OptionButton.new()
	bld_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bld_opt.custom_minimum_size.y = 40
	for mod_name in world.MODULES:
		bld_opt.add_item(String(mod_name))
	bld_opt.select(selected_building)
	bld_opt.item_selected.connect(func(i: int):
		selected_building = i
		_rebuild())
	bld_row.add_child(bld_opt)

	var pos: Vector2 = vessel.get("pos", Vector2.ZERO)
	var issue := Economy.construction_issue(world, selected_building, pos, selected_model, selected_level)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.text = "工地条件已就绪，可立即下达轨道建造指令。" if issue.is_empty() else "暂无法动工：" + issue
	status_label.add_theme_color_override("font_color", Color("8ce3b6") if issue.is_empty() else Color("f29a78"))
	content_box.add_child(status_label)

	var confirm := Button.new()
	confirm.custom_minimum_size.y = 44
	confirm.text = "确认建造 Lv%d %s（¢%d）" % [selected_level, String(m_spec.name), int(terms.credits)]
	confirm.disabled = not issue.is_empty()
	confirm.pressed.connect(func():
		var pid := Economy.deploy(world, selected_building, vessel.pos, selected_model, selected_level)
		game.hud.result(pid != 0, "已铺设 Lv%d %s工地。" % [selected_level, String(m_spec.name)])
		if pid != 0:
			queue_free())
	content_box.add_child(confirm)

func _build_manage_ui() -> void:
	var world = game.world
	var station: Dictionary = world.ports.get(site.get("id", 0), site)
	var lv := Catalog.level_of(station)
	var model_id := Catalog.model_of(station)
	var m_spec := Catalog.model_spec(model_id)
	var t_spec := Catalog.tier_spec(lv)
	var nodes := Catalog.defense_node_specs(model_id, lv)
	var can_manage: bool = world.Dividends.can_manage(world, station)
	var tint: Color = world.flag_color(station.flag)

	# Header: visual preview + station summary
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	content_box.add_child(top)

	preview = TextureRect.new()
	preview.custom_minimum_size = Vector2(168, 168)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	preview.texture = Art.station_texture(model_id, lv, tint, int(station.get("build", 0)) > 0, int(station.get("upgrade_days", 0)) > 0)
	top.add_child(preview)

	var stats_col := VBoxContainer.new()
	stats_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats_col.add_theme_constant_override("separation", 5)
	top.add_child(stats_col)

	game.title(stats_col, "%s　[%s]" % [station.name, Catalog.tier_title(station)], 19, Color("e6f0ec"))
	game.title(stats_col, String(m_spec.summary), 13, Color("a9c0c8"), true)
	var slots_cap := Catalog.slot_cap(station)
	game.title(stats_col, "人口：%d / %d　|　建筑槽位：%d / %d　|　防御节点：核心 + %d" % [
		int(station.get("pop", 0)), int(station.get("pop_cap", 0)),
		station.modules.size(), slots_cap, maxi(0, nodes.size() - 1)], 14, Color("d8e6e1"), true)
	var caps: Array = station.get("storage_cap", Catalog.storage_caps(station))
	game.title(stats_col, "仓储容量：固态 %d · 液态 %d · 集装箱 %d" % [int(caps[0]), int(caps[1]), int(caps[2])], 13, Color("b4c6cc"))

	# Upgrade Section
	var up_card := UIKit.card(content_box, UIKit.GOLD)
	game.title(up_card, "空间站等级扩建（Lv%d / Lv%d）" % [lv, Catalog.LEVEL_MAX], 15, Color("ffd68a"))
	if int(station.get("build", 0)) > 0:
		var req := Economy.build_requirements(station)
		game.title(up_card, "主体施工中 · 剩余 %d 日 · 建材：%s" % [int(station.build), _bill_text(req, station)], 13, Color("d8e6e1"), true)
		if can_manage:
			UIKit.action_button(up_card, "补充建材至工地", func():
				game.hud.result(Economy.donate(world, station.id) > 0, "建材已转入施工仓。", "当前无可用建材。"), "primary")
	elif int(station.get("upgrade_days", 0)) > 0:
		var req := Economy.build_requirements(station)
		game.title(up_card, "升级施工中（Lv%d → Lv%d）· 剩余 %d 日 · 需工程船驻守现场\n建材：%s" % [
			lv, int(station.get("upgrade_target", lv + 1)), int(station.upgrade_days), _bill_text(req, station)], 13, Color("d8e6e1"), true)
		if can_manage:
			UIKit.action_button(up_card, "从货舱/库存补充升级建材", func():
				game.hud.result(Economy.donate(world, station.id) > 0, "升级建材已补充。", "当前无可用建材。")
				_rebuild(), "primary")
	elif lv >= Catalog.LEVEL_MAX:
		game.title(up_card, "本站已达到最高等级（Lv5 巨型星堡）。", 13, Color("8ce3b6"))
	else:
		var terms := Catalog.upgrade_terms(lv)
		var next_t := Catalog.tier_spec(int(terms.target))
		var next_nodes := Catalog.defense_node_specs(model_id, int(terms.target))
		var next_pop := roundi(float(next_t.pop_cap) * float(m_spec.pop_mult)) + Catalog.habitat_bonus(station)
		game.title(up_card, "下一级 Lv%d %s：%d 建筑槽 · 基础人口约 %d · 外围防御节点 %d 个" % [
			int(terms.target), String(next_t.name), int(next_t.slots), next_pop, maxi(0, next_nodes.size() - 1)], 13, Color("d8e6e1"), true)
		game.title(up_card, "升级费用：¢%d · 工期 %d 日 · 建材：%s" % [int(terms.credits), int(terms.days), _bill_text(terms.bill)], 13, Color("b8cad0"), true)
		if can_manage:
			var issue := Economy.upgrade_issue(world, station.id)
			var up_btn := UIKit.action_button(up_card, "启动升级至 Lv%d %s（¢%d）" % [int(terms.target), String(next_t.name), int(terms.credits)], func():
				var ok := Economy.upgrade_station(world, station.id)
				game.hud.result(ok, "空间站升级工程已启动。")
				_rebuild(), "primary", issue.is_empty(), issue)
			if not issue.is_empty():
				game.title(up_card, "提示：" + issue, 12, Color("f29a78"), true)

	# Building Slots Section
	var slot_card := UIKit.card(content_box, UIKit.CYAN)
	game.title(slot_card, "建筑槽位管理（已用 %d / %d 槽）" % [station.modules.size(), slots_cap], 15, Color("9be4ee"))

	for i in range(station.modules.size()):
		var kind: int = int(station.modules[i])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		slot_card.add_child(row)
		var icon := TextureRect.new()
		icon.custom_minimum_size = Vector2(32, 32)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.texture = Art.module_texture(kind, tint)
		row.add_child(icon)
		var lbl := Label.new()
		lbl.text = "槽位 %d · %s" % [i + 1, world.MODULES[kind]]
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		if can_manage and int(station.get("build", 0)) == 0 and int(station.get("expansion", 0)) == 0 and int(station.get("upgrade_days", 0)) == 0:
			var idx := i
			UIKit.action_button(row, "拆除", func():
				if Economy.demolish_building(world, station.id, idx):
					game.hud.result(true, "已拆除槽位建筑。")
					_rebuild(), "ghost")

	if int(station.get("expansion", 0)) > 0:
		var ext_kind := int(station.get("extension", 0))
		var req := Economy.build_requirements(station)
		game.title(slot_card, "槽位施工中：%s · 剩余 %d 日 · 建材：%s" % [world.MODULES[ext_kind], int(station.expansion), _bill_text(req, station)], 13, Color("ffd68a"), true)
		if can_manage:
			UIKit.action_button(slot_card, "补充建筑材料", func():
				game.hud.result(Economy.donate(world, station.id) > 0, "建材已补充。", "当前无可用建材。")
				_rebuild(), "primary")
	elif can_manage and int(station.get("build", 0)) == 0 and int(station.get("upgrade_days", 0)) == 0 and station.modules.size() < slots_cap:
		var b_terms := Catalog.building_terms()
		game.title(slot_card, "在空槽位建造新建筑（¢%d · %d 日 · 建材：%s）" % [int(b_terms.credits), int(b_terms.days), _bill_text(b_terms.bill)], 13, Color("b8cad0"), true)
		var add_row := HBoxContainer.new()
		add_row.add_theme_constant_override("separation", 8)
		slot_card.add_child(add_row)
		var pick := OptionButton.new()
		pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pick.custom_minimum_size.y = 40
		for mod_name in world.MODULES:
			pick.add_item(String(mod_name))
		pick.select(selected_building)
		pick.item_selected.connect(func(i: int): selected_building = i)
		add_row.add_child(pick)
		var can_pay: bool = world.active().wallet >= int(b_terms.credits)
		UIKit.action_button(add_row, "建造建筑", func():
			var ok := Economy.expand(world, station.id, selected_building)
			game.hud.result(ok, "已开始建造「%s」。" % world.MODULES[selected_building], "资金或条件不足。")
			_rebuild(), "primary", can_pay, "信用点不足")
	elif station.modules.size() >= slots_cap:
		game.title(slot_card, "当前等级建筑槽位已满，升级空间站可解锁更多槽位。", 13, Color("a9c0c8"))
