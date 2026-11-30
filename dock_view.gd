extends RefCounted

const HullScale = preload("res://scripts/ui/hull_scale.gd")
const Blueprint = preload("res://scripts/ui/refit_blueprint.gd")
const RefitBench = preload("res://scripts/ui/refit_bench.tscn")
const Battle = preload("res://combat.gd")
const Art = preload("res://presentation.gd")
const Portrait = preload("res://portrait.gd")
const Story = preload("res://frontier.gd")
const Politics = preload("res://politics.gd")
const Economy = preload("res://economy.gd")
const Hulls = preload("res://hull_catalog.gd")
const UIKit = preload("res://scripts/ui/ui_kit.gd")
const StationDesigner = preload("res://scripts/ui/station_designer.gd")
const StationPicker = preload("res://scripts/ui/station_picker.gd")
const StationArt = preload("res://scripts/ui/station_art.gd")
const HudIcons = preload("res://scripts/ui/hud_icons.gd")
const CargoIcons = preload("res://scripts/ui/cargo_icons.gd")

var game
var mode := "welcome"
var contact_id := 0
var model_id := 0
var yard_class_filter := -1
var yard_condition_filter := "all"
var slot_index := 0
var refit_ship_id := 0
var last_bought_ship_id := 0
var yard_tab := 0
var black_weapons := false
var topic := ""
var station_id := 0
var stage: Control
var rendered := ""
var rendered_model := -1
var backdrop := -1
var blueprint: Blueprint

func reset() -> void:
	mode = "welcome"
	contact_id = 0
	slot_index = 0
	refit_ship_id = 0
	last_bought_ship_id = 0
	yard_tab = 0
	black_weapons = false
	topic = ""
	station_id = 0
	rendered = ""
	rendered_model = -1
	backdrop = -1

func refit_candidates(world, port_id: int) -> Array:
	var list: Array = []
	var lead_id: int = world.ride().get("id", 0)
	if lead_id > 0:
		var lead: Dictionary = world.ships.get(lead_id, {})
		if not lead.is_empty() and lead.dock == port_id and world.can_operate(lead):
			list.append(lead)
	for owned in world.ships.values():
		if owned.id != lead_id and owned.dock == port_id and world.can_operate(owned):
			list.append(owned)
	return list

func resolved_refit_ship(world, port_id: int) -> Dictionary:
	var candidates := refit_candidates(world, port_id)
	if candidates.is_empty():
		refit_ship_id = 0
		return {}
	for candidate in candidates:
		if candidate.id == refit_ship_id:
			return candidate
	refit_ship_id = candidates[0].id
	return candidates[0]

func open_section(key: String) -> void:
	mode = key
	topic = ""
	game.tab = "港口"
	if not game.test_profile:
		var need_side := key != "welcome"
		if game.side_collapsed == need_side:
			game.toggle_side_panel()
	game.refresh()

func section(key: String, caption: String, row: Control) -> void:
	var entry: Button = game.button(row, caption, open_section.bind(key), true, true)
	entry.toggle_mode = true
	entry.button_pressed = mode == key
	if game.mobile_play:
		entry.custom_minimum_size.y = 60

func sync() -> bool:
	var world = game.world
	var port_id: int = world.active().get("loc", 0)
	var visible_now: bool = port_id != 0 and not world.succession and game.watch_ship_id == 0
	stage.visible = visible_now and not game.system_chart
	game.canvas.visible = not stage.visible
	if not visible_now:
		if port_id == 0 or world.succession:
			reset()
		return false
	if station_id != port_id:
		reset()
		station_id = port_id
	return true

func paint(station: Dictionary) -> void:
	var scroll: ScrollContainer = stage.get_node("Margins/Content/Scroll")
	if rendered != mode or (mode == "yard" and rendered_model != model_id):
		scroll.scroll_vertical = 0
	rendered = mode
	rendered_model = model_id
	var world = game.world
	var variant := 0 if station.id == Story.origin(world) else (1 if station.module in [0, 1] else 2)
	var background: Control = stage.get_node("Background")
	if variant != backdrop:
		game.clear(background)
		Art.fill(Art.Pixels.backdrop_texture(variant, true), background)
		Art.fade(background, Color("08101c", 0.40), Color("08101c", 0.0))
		Art.fade(background, Color("08101c", 0.0), Color("08101c", 0.97), true)
		backdrop = variant
	var flow: VBoxContainer = scroll.get_node("Body")
	game.clear(flow)
	var air := Control.new()
	air.size_flags_vertical = Control.SIZE_EXPAND_FILL
	air.custom_minimum_size.y = 20 if mode in ["yard", "refit"] else (90 if game.mobile_play else 242)
	flow.add_child(air)
	var plaque: HBoxContainer = game.hbox(flow)
	var accent := ColorRect.new()
	accent.color = game.GOLD
	accent.custom_minimum_size = Vector2(4, 55)
	plaque.add_child(accent)
	var sign = game.vbox(plaque)
	game.title(sign, "已停靠   /   %s   /   %s" % [world.systems[station.system].name, world.flag_name(station.flag)], 13, game.GOLD)
	game.title(sign, station.name, 39, Color("eef1e9"))
	if mode == "talk" and world.people.has(contact_id) and world.people[contact_id].alive and world.people[contact_id].loc == station.id:
		conversation(flow, station)
	elif mode == "yard":
		show_hull(flow, station)
	elif mode == "refit":
		show_refit(flow, station)
	else:
		var description: String = Art.PORT_TEXT[station.module] if station.module < Art.PORT_TEXT.size() else "%s模块正在运行。" % world.MODULES[station.module]
		if station.has("planet_index"):
			var planet: Dictionary = world.systems[station.system].planets[station.planet_index]
			description = "%s · %s　%s" % [world.Celestial.PLANETS[planet.type][0],"高层大气浮港" if planet.type >= 20 else "地表泊位",
				"可在此勘测并建立行星港。" if station.get("landing_only",false) else "本站设施：" + "、".join(station.modules.map(func(i): return world.MODULES[i]))]
			if station.build == 0 and not station.get("landing_only",false):
				var harvest := PackedStringArray()
				for ware: int in station.get("surface_yields",{}):
					var units: int = world.PlanetPorts.harvest_units(station,ware)
					harvest.append("%s %d" % [world.WARES[ware],units])
				if not harvest.is_empty():
					description += "\n地表每六日可入库　" + "　".join(harvest)
		elif station.id == Story.origin(world):
			description = "透过闸门能看见蓝弧巨行星。航务官守着泊位账本，机库工人正在校准停靠的船。"
		var overview_card := UIKit.card(flow, Color.TRANSPARENT, false)
		var split: HBoxContainer = game.hbox(overview_card)
		split.add_theme_constant_override("separation", 18)
		# Left: Station visual & identity
		var st_col: HBoxContainer = game.hbox(split)
		st_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		st_col.add_theme_constant_override("separation", 12)
		var st_tex := StationArt.station_texture(
			str(station.get("station_model", "ring")),
			int(station.get("level", 1)),
			world.flag_color(station.get("flag", -1)),
			station.build > 0,
			false
		)
		UIKit.thumb_frame(st_col, st_tex, Vector2(78, 78))
		var hero_info: VBoxContainer = game.vbox(st_col)
		hero_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hero_info.add_theme_constant_override("separation", 6)
		game.title(hero_info, description, 13, UIKit.INK, true)
		var hero_badges := HFlowContainer.new()
		hero_badges.add_theme_constant_override("h_separation", 6)
		hero_badges.add_theme_constant_override("v_separation", 4)
		hero_info.add_child(hero_badges)
		var catalog = Economy.StationCatalog
		UIKit.badge(hero_badges, catalog.tier_title(station), "gold")
		UIKit.badge(hero_badges, "槽位 %d/%d" % [station.modules.size(), catalog.slot_cap(station)], "dim")
		UIKit.badge(hero_badges, "人口 %d" % int(station.get("population", 0)), "dim")
		if mode == "welcome" and not station.has("planet_index"):
			UIKit.action_button(hero_info, "空间站管理", func(): StationDesigner.open(game, "manage", station), "ghost")
		# Right: Docked Flagship compact precision telemetry
		var lead_ship: Dictionary = world.ride()
		if mode == "welcome" and not lead_ship.is_empty() and lead_ship.dock == station.id:
			var sep := VSeparator.new()
			split.add_child(sep)
			var ship_row: HBoxContainer = game.hbox(split)
			ship_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ship_row.add_theme_constant_override("separation", 12)
			UIKit.thumb_frame(ship_row, Art.ship(lead_ship.kind), Vector2(88, 60))
			var ship_col: VBoxContainer = game.vbox(ship_row)
			ship_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ship_col.add_theme_constant_override("separation", 5)
			game.title(ship_col, "停泊旗舰 · #%d %s" % [lead_ship.id, world.HULLS[lead_ship.kind]], 14, UIKit.INK)
			var max_hp := int(world.HULL_HP[lead_ship.kind])
			var hp_ratio := float(lead_ship.hp) / maxf(1.0, float(max_hp))
			var max_fuel := maxf(float(lead_ship.fuel), float(Hulls.MODELS[lead_ship.kind].get("fuel_tank", 100)))
			var max_cargo := int(world.HULL_CARGO[lead_ship.kind])
			var used_cargo := maxi(0, max_cargo - world.cargo_free(lead_ship))
			UIKit.meter(ship_col, "船体", float(lead_ship.hp), float(max_hp), "danger" if hp_ratio < 0.4 else ("warn" if hp_ratio < 0.85 else "ok"), "%d/%d" % [ceili(lead_ship.hp), max_hp])
			UIKit.meter(ship_col, "燃料", float(lead_ship.fuel), max_fuel, "danger" if lead_ship.fuel < 10 else ("warn" if lead_ship.fuel < 25 else "info"), "%d/%d" % [floori(lead_ship.fuel), roundi(max_fuel)])
			UIKit.meter(ship_col, "货舱", float(used_cargo), float(maxi(1, max_cargo)), "gold" if used_cargo >= max_cargo else "info", "%d/%d" % [used_cargo, max_cargo])
	var places: HBoxContainer = stage.get_node("Margins/Content/Places")
	game.clear(places)
	places.visible = false
	if station.get("landing_only",false) or station.build > 0:
		return
	section("market", "货栈", places)
	section("yard", "船坞", places)
	var refit_caption := "整备"
	var docked_lead: Dictionary = world.ride()
	if not docked_lead.is_empty() and docked_lead.dock == station.id:
		var has_fault := false
		for pv in docked_lead.get("plugins", {}).values():
			if bool(pv):
				has_fault = true
				break
		if has_fault or float(docked_lead.hp) < float(world.HULL_HP[docked_lead.kind]) * 0.85:
			refit_caption = "整备 · 待修"
	section("refit", refit_caption, places)
	var contact_count := 0
	for p in world.people.values():
		if p.alive and p.id != world.player and p.loc == station.id:
			contact_count += 1
	var people_caption := "联络处 (%d)" % contact_count if contact_count > 0 else "联络处"
	section("people", people_caption, places)

func show_refit(flow: Control, station: Dictionary) -> void:
	var world = game.world
	var candidates := refit_candidates(world, station.id)
	var vessel: Dictionary = resolved_refit_ship(world, station.id)
	if vessel.is_empty():
		game.title(flow, "本站当前没有停靠的自有舰船。请先停靠本站或在本站船坞购买舰船。", 16, game.DIM, true)
		return
	var lead_id: int = world.ride().get("id", 0)
	var ship_bar: HBoxContainer = game.hbox(flow)
	game.title(ship_bar, "整备舰船", 15, game.GOLD)
	var ship_labels := candidates.map(func(s):
		var tag: String = "旗舰" if s.id == lead_id else ("船长:" + world.name_of(s.captain) if s.captain != 0 else "未配船长")
		return "#%d %s · %s" % [s.id, world.HULLS[s.kind], tag])
	var selected_idx := 0
	for i in range(candidates.size()):
		if candidates[i].id == vessel.id:
			selected_idx = i
			break
	var ship_pick: OptionButton = game.choice(ship_bar, ship_labels, selected_idx)
	ship_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ship_pick.item_selected.connect(func(idx: int):
		refit_ship_id = candidates[idx].id
		slot_index = 0
		game.refresh())
	var spec: Dictionary = Hulls.COMBAT[vessel.kind]
	var used_op := Hulls.fitting_cost(vessel.kind, vessel.fit)
	var crew_lim := Hulls.crew_limits(vessel.kind)
	if slot_index >= spec.slots.size():
		slot_index = 0
	var bench := RefitBench.instantiate()
	if game.mobile_play:
		bench.vertical = true
	flow.add_child(bench)
	var diagram: Blueprint = bench.get_node("Plan/Blueprint")
	diagram.touch_selection = game.mobile_play
	blueprint = diagram
	diagram.configure(vessel.kind,slot_index,vessel.fit.weapons)
	diagram.selected.connect(func(index: int): slot_index = index; game.refresh())
	var families := {}
	for mount in Hulls.MODELS[vessel.kind].mounts:
		families[mount.family] = true
	for family in families:
		game.title(bench.get_node("Plan/Legend"),"● "+Blueprint.family_name(family),12,Blueprint.family_color(family))
	var summary: VBoxContainer = bench.get_node("Summary")
	var stat_card := UIKit.card(summary, UIKit.CYAN, true)
	var budget = game.title(stat_card, "%s" % world.HULLS[vessel.kind], 19, Color("eef1e9"))
	game.entity_menus.bind(budget,"ship",vessel.id)
	game.glossary.bind(budget, "op")
	var op_tone := "danger" if used_op > spec.op else ("gold" if used_op >= spec.op * 0.9 else "info")
	var op_bar := UIKit.meter(stat_card, "装配点", float(used_op), float(spec.op), op_tone, "OP %d / %d" % [used_op, spec.op])
	game.glossary.bind(op_bar, "op")
	var flux_grid := UIKit.kv_grid(stat_card, [
		["幅能上限", "%.0f" % Hulls.capacity(vessel), "info"],
		["幅能散热", "%.1f/s" % Hulls.dissipation(vessel), "info"],
		["舰体装甲", "%.0f" % spec.armor, "gold"],
		["战术系统", Battle.system_label(vessel), "gold"],
	], 2)
	game.glossary.bind(flux_grid, "flux")
	var system := Battle.Abilities.profile(vessel)
	if system.has("description"):
		game.title(stat_card, system.description, 13, game.DIM, true)
	if not vessel.fit.wings.is_empty():
		game.title(stat_card,"机库联队　"+" · ".join(vessel.fit.wings.map(func(id): return Hulls.wing_spec(id).name)),13,game.INK,true)
	var tune_card := UIKit.card(summary, Color.TRANSPARENT, true)
	var tune_row = game.hbox(tune_card)
	game.title(tune_row, "电容 %d/%d" % [vessel.fit.caps,Hulls.MODELS[vessel.kind].tuning_limit], 13, game.INK)
	game.button(tune_row, "-", func(): game.hud.result(Economy.refit_tuning(world, station.id, -1, 0, vessel.id), "已卸除 1 点电容（退 ¢4）。"), vessel.fit.caps > 0)
	game.button(tune_row, "+", func(): game.hud.result(Economy.refit_tuning(world, station.id, 1, 0, vessel.id), "已加装 1 点电容（¢8）。"), used_op < spec.op and vessel.fit.caps < Hulls.MODELS[vessel.kind].tuning_limit and world.active().wallet >= 8)
	game.title(tune_row, "  散热 %d/%d" % [vessel.fit.vents,Hulls.MODELS[vessel.kind].tuning_limit], 13, game.INK)
	game.button(tune_row, "-", func(): game.hud.result(Economy.refit_tuning(world, station.id, 0, -1, vessel.id), "已卸除 1 点散热（退 ¢4）。"), vessel.fit.vents > 0)
	game.button(tune_row, "+", func(): game.hud.result(Economy.refit_tuning(world, station.id, 0, 1, vessel.id), "已加装 1 点散热（¢8）。"), used_op < spec.op and vessel.fit.vents < Hulls.MODELS[vessel.kind].tuning_limit and world.active().wallet >= 8)
	var crew_row = game.hbox(tune_card)
	var crew_info: Label = game.title(crew_row, "船员 %d / 最低 %d · 满编 %d（效率 %d%%）" % [vessel.crew, crew_lim.x, crew_lim.y, roundi(Hulls.crew_efficiency(vessel) * 100.0)], 13, game.INK)
	crew_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if vessel.id == lead_id:
		game.button(crew_row, "招 +5", func():
			var hired := Economy.crew(world, 5)
			game.hud.result(hired > 0, "已招募 %d 名船员。" % hired, "资金、当地人口或铺位不足。"))
		game.button(crew_row, "遣 -5", func():
			var left := Economy.crew(world, -5)
			game.hud.result(left < 0, "已遣散 %d 名船员。" % absi(left), "当前无可遣散船员。"))
	show_plugins(summary, station, vessel)
	var slots := []
	for i in range(spec.slots.size()):
		var slot := Hulls.slot_spec(vessel.kind, i)
		var gun: Dictionary = Hulls.WEAPONS.get(vessel.fit.weapons[i], {})
		slots.append("[%d] %s　%s" % [i+1, Blueprint.mount_label(slot), gun.get("name", "空槽位")])
	var plans := Hulls.presets(vessel.kind)
	if not plans.is_empty():
		var menu = game.hbox(flow)
		var loadouts = game.choice(menu,plans.map(func(entry): return entry.id))
		game.button(menu,"按本站价格换装",func(): game.hud.result(Economy.refit_preset(world,station.id,plans[loadouts.selected].reference_path,vessel.id),"整套预设已装舰。","本站缺货、资金不足或无整备权限。"))
	if not slots.is_empty():
		var weapons = game.hbox(flow)
		var pick = game.choice(weapons, slots, slot_index)
		pick.item_selected.connect(func(i: int): slot_index = i; game.refresh())
		var group: int = vessel.fit.groups[slot_index]
		game.button(weapons, "武器组 %d" % group, func():
			Economy.refit_group(world, station.id, slot_index, group % 3 + 1, vessel.id)
			game.refresh())

func show_plugins(flow: Control, station: Dictionary, vessel: Dictionary) -> void:
	var plugins: Dictionary = vessel.get("plugins", {})
	var sec := UIKit.section(flow, "refit_plugins", "舰船插件", "%d / %d" % [plugins.size(), Hulls.PLUGIN_SLOTS], not game.mobile_play)
	for key: String in Hulls.PLUGINS:
		var plugin: Dictionary = Hulls.PLUGINS[key]
		var damaged: bool = plugins.get(key, false)
		var installed: bool = plugins.has(key)
		var action := "repair" if damaged else ("remove" if installed else "install")
		var price := Economy.plugin_price(vessel, action)
		var caption := "卸下" if action == "remove" else (("修复" if damaged else "安装") + " ¢%d" % price)
		var prow: HBoxContainer = game.hbox(sec)
		var pdesc: Label = game.title(prow, "%s · %s" % [plugin.name, ("受损：" + plugin.fault) if damaged else plugin.effect], 13, game.GOLD if damaged else (UIKit.CYAN if installed else game.INK), true)
		pdesc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var can_act: bool = game.world.active().wallet >= price and (action != "install" or plugins.size() < Hulls.PLUGIN_SLOTS)
		var variant := "danger" if damaged else ("ghost" if action == "remove" else "default")
		UIKit.action_button(prow, caption, func():
			game.hud.result(Economy.plug_in(game.world, station.id, vessel.id, key, action), "插件整备完成。", "资金、插件位或整备权限不足。"), variant, can_act)

func ship_market_card(parent: Control, kind: int, headline: String, detail: String, accent: Color) -> VBoxContainer:
	var card := UIKit.card(parent, accent)
	card.get_parent().custom_minimum_size.x = 186
	Art.contained(card, Art.ship(kind), Vector2(148, 72))
	var head_row: HBoxContainer = game.hbox(card)
	var name_lbl: Label = game.title(head_row, headline, 14, UIKit.GOLD if accent == UIKit.GOLD else UIKit.INK)
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.clip_text = true
	UIKit.badge(head_row, Hulls.CLASS_NAMES[Hulls.MODELS[kind].size], "dim")
	game.title(card, detail, 12, UIKit.GOLD, true)
	return card

func show_hull(flow: Control, station: Dictionary) -> void:
	var world = game.world
	var acquired: Dictionary = world.ships.get(last_bought_ship_id, {})
	if not acquired.is_empty() and acquired.dock == station.id and world.can_dispatch_service(acquired):
		var acq_card := UIKit.card(flow, UIKit.OK, true)
		var actions := HFlowContainer.new()
		acq_card.add_child(actions)
		game.title(actions, "已登记 #%d %s" % [acquired.id, world.HULLS[acquired.kind]], 14, game.GOLD)
		UIKit.action_button(actions, "给这艘船派活", game.hud.command_ship.bind(acquired.id), "primary")
		game.button(actions, "整备 #%d %s" % [acquired.id, world.HULLS[acquired.kind]], func():
			refit_ship_id = acquired.id
			slot_index = 0
			open_section("refit"))
	var tabs := HFlowContainer.new()
	tabs.add_theme_constant_override("h_separation", 4)
	flow.add_child(tabs)
	var buy_tab: Button = game.button(tabs, "购置舰船", func():
		yard_tab = 0
		yard_condition_filter = "all"
		rendered = ""
		game.refresh())
	buy_tab.toggle_mode = true
	buy_tab.button_pressed = (yard_tab != 2 and yard_condition_filter == "all")
	var new_filter: Button = game.button(tabs, "仅新船", func():
		yard_tab = 0
		yard_condition_filter = "new"
		rendered = ""
		game.refresh())
	new_filter.toggle_mode = true
	new_filter.button_pressed = (yard_tab != 2 and yard_condition_filter == "new")
	var used_filter: Button = game.button(tabs, "二手船", func():
		yard_tab = 0
		yard_condition_filter = "used"
		rendered = ""
		game.refresh())
	used_filter.toggle_mode = true
	used_filter.button_pressed = (yard_tab != 2 and yard_condition_filter == "used")
	var sell_tab: Button = game.button(tabs, "出售舰船", func():
		yard_tab = 2
		rendered = ""
		game.refresh())
	sell_tab.toggle_mode = true
	sell_tab.button_pressed = (yard_tab == 2)
	if yard_tab != 2:
		var in_stock: Array[int] = []
		for kind in station.hulls.size():
			if station.hulls[kind] > 0 and Hulls.model_limit(station, kind):
				in_stock.append(kind)
		var used_items: Array[Dictionary] = []
		for item: Dictionary in Economy.used_ship_stock(world, station):
			var ukind := Economy.used_ship_kind(item)
			if ukind in range(Hulls.MODELS.size()) and Hulls.model_limit(station, ukind):
				used_items.append(item)
		if yard_condition_filter != "used":
			show_new_hull(flow, station)
		var shelf_hdr: HBoxContainer = game.hbox(flow)
		var total_count := (in_stock.size() if yard_condition_filter != "used" else 0) + (used_items.size() if yard_condition_filter != "new" else 0)
		game.title(shelf_hdr, "本站现货与二手船 (D) 陈列（共 %d 项）" % total_count, 15, UIKit.GOLD)
		var filter_bar: HBoxContainer = game.hbox(shelf_hdr)
		filter_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		filter_bar.alignment = BoxContainer.ALIGNMENT_END
		var all_btn: Button = game.button(filter_bar, "全部", func():
			yard_class_filter = -1
			game.refresh())
		all_btn.toggle_mode = true
		all_btn.button_pressed = yard_class_filter == -1
		for cls_i in range(Hulls.CLASS_NAMES.size()):
			var has_cls := false
			if yard_condition_filter != "used":
				for k in in_stock:
					if Hulls.MODELS[k].size == cls_i:
						has_cls = true
						break
			if not has_cls and yard_condition_filter != "new":
				for item in used_items:
					if Hulls.MODELS[Economy.used_ship_kind(item)].size == cls_i:
						has_cls = true
						break
			if not has_cls:
				continue
			var cbtn: Button = game.button(filter_bar, Hulls.CLASS_NAMES[cls_i], func():
				yard_class_filter = cls_i
				game.refresh())
			cbtn.toggle_mode = true
			cbtn.button_pressed = yard_class_filter == cls_i
		var listings := HFlowContainer.new()
		listings.add_theme_constant_override("h_separation", 8)
		listings.add_theme_constant_override("v_separation", 8)
		flow.add_child(listings)
		if yard_condition_filter != "used":
			for kind in in_stock:
				if yard_class_filter >= 0 and Hulls.MODELS[kind].size != yard_class_filter:
					continue
				var price: int = Economy.ship_quote(station, kind).price
				var is_sel := kind == model_id
				var card := ship_market_card(listings, kind, world.HULLS[kind], "¢%d  ·  新造现货 %d 艘" % [price, station.hulls[kind]], UIKit.GOLD if is_sel else UIKit.CYAN)
				game.title(card, "船体 %d · 货仓 %d · %s" % [int(Hulls.MODELS[kind].hp), int(Hulls.MODELS[kind].cargo), Hulls.MODELS[kind].role], 12, game.DIM)
				var pick_btn: Button = UIKit.action_button(card, "当前已选" if is_sel else "选定查看", func(): model_id = kind; game.refresh(), "primary" if is_sel else "default", not is_sel, "", true)
				pick_btn.name = "NewHull%d" % kind
		if yard_condition_filter != "new":
			for item in used_items:
				var kind := Economy.used_ship_kind(item)
				if yard_class_filter >= 0 and Hulls.MODELS[kind].size != yard_class_filter:
					continue
				var years := maxf(0.0, (world.day - item.built_day) / 360.0)
				var card := ship_market_card(listings, kind, "%s (D)" % world.HULLS[kind], "¢%d  ·  船龄 %.1f 年" % [item.price, years], UIKit.WARN)
				var new_price: int = Economy.ship_quote(station, kind).price
				var cond_pct := roundi(Economy.used_hull_condition(item) * 100.0)
				var repair := Economy.used_plugin_repair_cost(kind, item) + Economy.used_hull_repair_cost(kind, item)
				game.title(card, "完好 %d%% · 货仓 %d · 整修约 ¢%d" % [cond_pct, int(Hulls.MODELS[kind].cargo), repair], 12, game.DIM, true)
				var plugins := Economy.used_ship_plugins(item)
				for key: String in plugins:
					var plugin: Dictionary = Hulls.PLUGINS[key]
					game.title(card, "%s · %s" % [plugin.name, "受损 " + plugin.fault if plugins[key] else plugin.effect], 12, game.GOLD if plugins[key] else game.INK, true)
				var review: Button = UIKit.action_button(card, "购买二手船", confirm_used_purchase.bind(station, item, kind, new_price), "primary", true, "", true)
				review.name = "UsedListing%d" % item.id
		if listings.get_child_count() == 0:
			game.title(flow, "本站船坞当前暂无符合条件的在售舰船。", 14, game.DIM)
	else:
		var listings := HFlowContainer.new()
		listings.add_theme_constant_override("h_separation", 8)
		listings.add_theme_constant_override("v_separation", 8)
		flow.add_child(listings)
		for vessel: Dictionary in world.ships.values():
			if vessel.owner != world.player or vessel.dock != station.id:
				continue
			var price := Economy.used_ship_sale_quote(world, vessel.id, station.id)
			var detail := "回收价 ¢%d" % price if price > 0 else "当前不可出售"
			var card := ship_market_card(listings, vessel.kind, "#%d %s" % [vessel.id, world.HULLS[vessel.kind]], detail, UIKit.GOLD)
			UIKit.action_button(card, "出售…", func(): confirm_ship_sale(station.id, vessel.id, price), "danger", price > 0, "", true)
		game.title(flow, "可出售本站停靠的个人空载舰船。出售前需卸货、解除编队和船长指派。", 13, game.DIM, true)

func procurement_budget(kind: int, price: int, condition: int) -> String:
	var remaining: int = game.world.active().wallet - price
	var cash := "购后余额 ¢%d" % remaining if remaining >= 0 else "购船还差 ¢%d" % -remaining
	return "空舱 %d · 船体 %d%%\n%s\n同港雇佣 ¢55 · 外派 ¢85" % [Hulls.MODELS[kind].cargo, condition, cash]

func confirm_used_purchase(station: Dictionary, item: Dictionary, kind: int, new_price: int) -> void:
	var world = game.world
	var price: int = item.price
	var plugin_cost := Economy.used_plugin_repair_cost(kind, item)
	var hull_cost := Economy.used_hull_repair_cost(kind, item)
	var dialog := ConfirmationDialog.new()
	dialog.title = "购买二手舰船 (D)"
	dialog.dialog_text = "%s (D)\n成交价 ¢%d　同型新造 ¢%d\n船体整修约 ¢%d　插件修复 ¢%d\n购舰及整修合计约 ¢%d" % [world.HULLS[kind], price, new_price, hull_cost, plugin_cost, price + hull_cost + plugin_cost]
	var parts_needed := ceili(hull_cost / 6.0)
	if Economy.Industry.available(station, Economy.Industry.Ware.HULL_PARTS) < parts_needed:
		dialog.dialog_text += "\n本站维修件库存不足，船体需要分次修复。"
	dialog.ok_button_text = "确认购买"
	game.add_child(dialog)
	dialog.get_ok_button().disabled = world.active().wallet < price
	dialog.confirmed.connect(func():
		dialog.hide()
		var bought := Economy.buy_used_ship(world, world.player, station.id, item.id, price)
		if bought != 0:
			last_bought_ship_id = bought
			refit_ship_id = bought
			rendered = ""
		game.hud.result(bought != 0, "二手船 #%d 已登记。" % bought, "库存、资金或泊位条件已变化。")
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func confirm_ship_sale(port_id: int, ship_id: int, price: int) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "确认出售舰船"
	dialog.dialog_text = "将舰船 #%d 出售给本站船坞，入账 ¢%d。" % [ship_id, price]
	game.add_child(dialog)
	dialog.confirmed.connect(func():
		dialog.hide()
		var paid := Economy.sell_used_ship_to_yard(game.world, ship_id, port_id, price)
		game.hud.result(paid > 0, "已出售舰船，入账 ¢%d。" % paid, "出售条件已变化。")
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func show_new_hull(flow: Control, station: Dictionary) -> void:
	var world = game.world
	var model: Dictionary = Hulls.MODELS[model_id]
	var combat: Dictionary = Hulls.COMBAT[model_id]
	var invoice := Economy.ship_quote(station, model_id)
	var chart := HullScale.new()
	chart.configure(model_id)
	chart.touch_selection = game.mobile_play
	chart.class_selected.connect(func(kind: int):
		model_id = kind
		game.refresh())
	flow.add_child(chart)

	var row: BoxContainer = game.vbox(flow) if game.mobile_play else game.hbox(flow)
	row.add_theme_constant_override("separation", 10)

	# Left: Tactical Blueprint & Mount Legend
	var preview_card := UIKit.card(row, UIKit.CYAN)
	var preview_panel := preview_card.get_parent() as PanelContainer
	preview_panel.size_flags_horizontal = Control.SIZE_FILL
	preview_panel.custom_minimum_size.x = 264
	game.title(preview_card, "战术蓝图与出厂武备", 13, UIKit.CYAN)
	var diagram := Blueprint.new()
	if game.mobile_play:
		diagram.mouse_filter = Control.MOUSE_FILTER_IGNORE
	diagram.custom_minimum_size = Vector2(240, 184)
	diagram.configure(model_id, -1, Hulls.stock_fit(model_id).weapons)
	preview_card.add_child(diagram)
	var legend: HBoxContainer = game.hbox(preview_card)
	var families := {}
	for mount in model.mounts:
		families[mount.family] = true
	if families.is_empty():
		game.title(legend, "无武器挂点", 12, game.DIM)
	else:
		for family in families:
			game.title(legend, "● " + Blueprint.family_name(family), 12, Blueprint.family_color(family))
	var mount_summary := "武器位 %d  ·  机库 %d  ·  部署点 %d" % [model.mounts.size(), model.fighter_bays, model.dp]
	game.title(preview_card, mount_summary, 12, game.DIM)

	# Right: Ship Dossier & Procurement
	var spec := UIKit.card(row, UIKit.GOLD)
	if game.mobile_play:
		row.move_child(spec.get_parent(), 0)
		preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hdr: HBoxContainer = game.hbox(spec)
	var title_lbl: Label = game.title(hdr, model.name, 20, Color("eef1e9"))
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIKit.badge(hdr, Hulls.CLASS_NAMES[model.size], "gold")
	UIKit.badge(hdr, model.role, "info")
	UIKit.badge(hdr, "¢%s" % invoice.price, "ok")

	game.title(spec, Art.hull_description(model_id), 14, game.INK, true)

	var bars: VBoxContainer = game.vbox(spec)
	bars.add_theme_constant_override("separation", 3)
	UIKit.meter(bars, "船体", float(model.hp), 1600.0, "ok", "%d" % int(model.hp))
	UIKit.meter(bars, "装甲", float(combat.armor), 320.0, "gold", "%.0f" % float(combat.armor))
	UIKit.meter(bars, "幅能", float(combat.capacity), 1200.0, "info", "%.0f · 散热 %.0f/s" % [float(combat.capacity), float(combat.dissipation)])
	UIKit.meter(bars, "装配", float(combat.op), 160.0, "info", "%d OP · 货仓 %d" % [int(combat.op), int(model.cargo)])

	var sys_name: String = Hulls.SYSTEM_NAMES.get(combat.system, combat.system)
	var crew_lim := Hulls.crew_limits(model_id)
	UIKit.kv_grid(spec, [
		["战术系统", sys_name, "gold"],
		["船员编制", "%d / %d" % [crew_lim.x, crew_lim.y]],
		["原型编号", Hulls.hull_id(model_id), "dim"],
		["在本港库存", "%s 艘" % station.hulls[model_id] if Hulls.model_limit(station, model_id) else "泊位不足", "ok" if station.hulls[model_id] > 0 and Hulls.model_limit(station, model_id) else "warn"],
	], 2)

	var quote_box := UIKit.card(spec, Color.TRANSPARENT, true)
	var breakdown := PackedStringArray()
	for item in invoice.materials:
		breakdown.append("%s×%d ¢%d" % [world.WARES[item.ware], item.units, item.cost])
	var production := {"universal":"通用工业链", "direct":"短链制造", "recycling":"回收制造"}
	game.title(quote_box, "%s · 补料 ¢%d　%s" % [production[invoice.method], invoice.material_cost, "、".join(breakdown)], 13, game.INK, true)
	game.title(quote_box, "船厂人工 %d 工时 × ¢%.2f = ¢%d　设施费 ¢%d　港税 ¢%d" % [invoice.labor_hours, invoice.hourly_wage, invoice.labor_cost, invoice.yard_fee, invoice.tax], 12, game.DIM, true)
	var premium_pct := int(invoice.get("material_premium_pct", 0))
	var shortages: Array = invoice.get("shortage_wares", [])
	if not shortages.is_empty():
		var top: Dictionary = shortages[0]
		var short_parts := PackedStringArray()
		for i in range(mini(2, shortages.size())):
			var sw: Dictionary = shortages[i]
			short_parts.append("%s缺口%d(+%d%%)" % [world.WARES[int(sw.ware)], int(sw.deficit), int(sw.premium_pct)])
		game.title(quote_box, "缺料溢价 +%d%%（%s）· 向本站供料可压低造价" % [maxi(premium_pct, int(top.premium_pct)), "、".join(short_parts)], 12, game.GOLD, true)
	elif premium_pct > 0:
		game.title(quote_box, "本地材料较基准溢价 +%d%% · 向本站供料可压低造价" % premium_pct, 12, game.GOLD, true)
	elif premium_pct < 0:
		game.title(quote_box, "本地材料充裕，较基准折价 %d%%" % premium_pct, 12, Color("8ee0a8"), true)

	var work: Dictionary = station.get("yard_work", {})
	if not work.is_empty():
		game.title(spec, "在建　%s　%d / %d 工时" % [world.HULLS[work.kind], work.hours, work.required], 14, game.GOLD)
	for vessel in world.ships.values():
		if vessel.get("charter", {}).get("operator", 0) == world.player and vessel.charter.port == station.id:
			var quote := Economy.charter_quote(world, vessel.id)
			if quote.financed:
				var arrears_note := "（含欠费滚入 ¢%d）" % int(quote.arrears) if int(quote.arrears) > 0 else ""
				var fin_detail: String = "结清后即可委派船长并由后人继承。" if quote.ok else quote.reason
				game.title(spec, "航务局工船 #%d · %s　已锁价 ¢%d · 已付 ¢%d · 尾款 ¢%d · 下次 3%% 融资费：第 %d 天 ¢%d%s。%s" % [
					vessel.id, world.HULLS[vessel.kind], quote.locked_price, quote.paid, quote.remaining, quote.next_fee_day, quote.monthly_fee, arrears_note, fin_detail], 13, game.DIM, true)
				var pay_row: HBoxContainer = game.hbox(spec)
				var step := mini(500, int(quote.remaining))
				var can_step: bool = step > 0 and step < int(quote.remaining) and world.active().wallet >= step and vessel.dock == station.id and world.active().loc == station.id and Economy.allowed(world, vessel, station)
				if step > 0 and step < int(quote.remaining):
					game.button(pay_row, "补缴尾款　¢%d" % step, func():
						game.hud.result(Economy.pay_charter_installment(world, vessel.id, step) > 0, "已补缴配舰尾款 ¢%d。" % step, "余额不足或条件已变化。"), can_step)
				game.button(pay_row, "全部结清　¢%d" % quote.price, func():
					game.hud.result(Economy.buyout_charter(world, vessel.id, quote.price), "工船已登记到你名下。", "结清条件或报价已变化，请核对新报价。"), quote.ok)
			else:
				var detail: String = "买断或付 30% 定金锁价分期（每 30 日 3% 融资费），结清后可委派船长并由后人继承。" if quote.ok or quote.can_deposit else quote.reason
				game.title(spec, "航务局工船 #%d · %s　新造 ¢%d，折旧减 ¢%d。%s" % [vessel.id, world.HULLS[vessel.kind], quote.replacement_price, quote.depreciation, detail], 13, game.DIM, true)
				var buy_row: HBoxContainer = game.hbox(spec)
				game.button(buy_row, "付 30%% 定金锁价　¢%d" % quote.deposit, func():
					game.hud.result(Economy.pay_charter_deposit(world, vessel.id, quote.deposit), "已付定金锁定配舰买断价，剩余尾款可随时分笔还清。", "定金条件或报价已变化，请核对新报价。"), quote.can_deposit)
				game.button(buy_row, "一次性买断　¢%d" % quote.price, func():
					game.hud.result(Economy.buyout_charter(world, vessel.id, quote.price), "工船已登记到你名下。", "买断条件或报价已变化，请核对新报价。"), quote.ok)
	if game.world.oversees(station.owner) and 2 in station.modules and Hulls.model_limit(station, model_id):
		game.button(spec, "委托船厂建造", func(): game.hud.result(Economy.order_hull(game.world, station.id, model_id), "建造订单已登记。"))
	if station.hulls[model_id] > 0 and Hulls.model_limit(station, model_id):
		game.button(spec, "购买并登记到本站", func():
			var bought := Economy.buy_ship(world, station.id, model_id, invoice.price)
			if bought != 0:
				last_bought_ship_id = bought
				refit_ship_id = bought
				rendered = ""
			game.hud.result(bought != 0, "新船 #%d 已停靠在本站，可直接整备或到「资产」编队。" % bought, "库存、资金或报价已变化，请核对本站报价。"), world.active().wallet >= invoice.price)
		if world.oversees(station.owner) or world.oversees(station.get("manager", 0)):
			var assign_row: HBoxContainer = game.hbox(spec)
			for duty in [["贸易", "站属贸易"], ["采矿", "站属采矿"], ["巡逻", "巡逻"]]:
				var d_label: String = duty[0]
				var d_kind: String = duty[1]
				game.button(assign_row, "购舰直派:" + d_label, func():
					var bought := Economy.buy_and_assign_to_station(world, station.id, model_id, d_kind, invoice.price)
					if bought != 0:
						last_bought_ship_id = bought
						refit_ship_id = bought
					game.hud.result(bought != 0, "已购入 #%d 并配船长直派执行「%s」（含 ¢55 雇佣费）。" % [bought, d_kind], "资金（需舰价+¢55）、库存或权限不足。"), world.active().wallet >= invoice.price + 55)
	elif not Hulls.model_limit(station, model_id):
		UIKit.action_button(spec, "购买并登记到本站（泊位不足）", Callable(), "default", false, "本站泊位级别不足，无法停靠该舰级")
	else:
		UIKit.action_button(spec, "购买并登记到本站（本港无现货）", Callable(), "default", false, "请在下方陈列或右侧栏选择有现货的船型")

func conversation(flow: Control, station: Dictionary) -> void:
	var world = game.world
	var contact: Dictionary = world.people[contact_id]
	var character_row = game.hbox(flow)
	Art.contained(character_row, Art.face(Portrait.for_actor(world,contact)), Vector2(106, 117))
	var chat = game.vbox(character_row)
	chat.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var role := ("晨曦航务官" if station.id == Story.origin(world) else "炉心领班") if contact.id == station.manager and station.id in [Story.origin(world), Story.foundry(world)] else ("驻站负责人" if contact.id == station.manager else "驻站人员")
	game.title(chat, contact.name + "   /   " + role, 20, game.GOLD)
	var speech := topic
	if speech.is_empty():
		if contact.id == station.manager and station.id == Story.origin(world):
			speech = "「泊位费已经记账。你要是愿意跑一趟，炉心少一炉原矿。我按送到的货付钱，不问你是买来的还是挖来的。」"
		elif contact.id == station.manager and station.id == Story.foundry(world):
			speech = "「听，炉子的风机声都变了。希望你的货舱里不是另一张欠条。」"
		else:
			speech = "「你找我有事？我今天就在这个泊位。」"
	game.title(chat, speech, 16, Color("e0e7e3"), true)

func sidebar(body: Node, station: Dictionary) -> void:
	var world = game.world
	var actor: Dictionary = world.active()
	var vessel: Dictionary = world.ride()
	game.hud.heading(body, {"welcome":"站务简报", "market":"货栈  /  即时报价", "yard":"船坞图鉴", "refit":"武器市场  /  槽位整备", "people":"驻站人员", "talk":"交谈"}.get(mode, "站务简报"))
	if station.get("landing_only",false):
		var planet: Dictionary = world.systems[station.system].planets[station.planet_index]
		game.button(body,"勘测着陆区",func(): game.hud.result(world.Celestial.survey(world,vessel),"已完成行星勘测。"),not planet.surveyed)
		var primary = game.choice(body,world.MODULES)
		var foundation: Dictionary = Economy.Industry.CONSTRUCTION.foundation
		game.button(body,"建立行星港　¢%d" % foundation.credits,func(): game.hud.result(world.PlanetPorts.found(world,primary.selected),"已设立行星港工地。"),planet.surveyed and actor.wallet >= foundation.credits)
		game.button(body,"起飞",game.flight.dock)
		return
	if station.build > 0 or station.expansion > 0 or int(station.get("upgrade_days", 0)) > 0:
		var requirements := Economy.build_requirements(station)
		var need: Array = []
		for ware in requirements:
			need.append("%s %d/%d" % [world.WARES[ware],station.build_storage[ware],requirements[ware]])
		var phase := "主体施工" if station.build > 0 else ("等级升级" if int(station.get("upgrade_days", 0)) > 0 else "槽位建筑")
		game.hud.hint(body, "%s施工仓　" % phase + " · ".join(need))
		game.button(body, "卸下施工材料", func(): game.hud.result(Economy.donate(world, station.id) > 0, "建材已卸到工地。"))
		if station.build > 0:
			game.button(body,"离开工地",game.flight.dock)
			return
	if mode == "welcome":
		var q: Dictionary = Economy.supply_fleet_quote(world, station.id)
		var qcard := UIKit.card(body, UIKit.CYAN)
		var qtitle := "一键全队补给整备（%d 艘 · 约 ¢%d）" % [int(q.ships), int(q.cost)] if bool(q.needs_service) else "一键全队补给整备（全队满状态）"
		UIKit.action_button(qcard, qtitle, func():
			var n := Economy.supply_fleet(world, station.id)
			game.hud.result(n > 0, "已为 %d 艘停泊舰船完成维修与加注燃料。" % n, "全队已满血满油，或资金/站点库存不足。"),
			"primary", bool(q.needs_service), "所有停泊舰船均已满船体与满燃料", true)
		var nav_row: HBoxContainer = game.hbox(qcard)
		UIKit.action_button(nav_row, "货栈", open_section.bind("market"), "ghost", true, "", true)
		UIKit.action_button(nav_row, "船坞", open_section.bind("yard"), "ghost", true, "", true)
		UIKit.action_button(nav_row, "改装", open_section.bind("refit"), "ghost", true, "", true)
		if station.build == 0 and not station.get("landing_only",false):
			UIKit.action_button(nav_row,"站防武备",func(): preload("res://scripts/ui/station_armory.gd").open(game,station),"ghost")
		UIKit.action_button(nav_row, game.key_caption("离港","E"), game.flight.dock, "default", not vessel.is_empty(), "未登舰", true)
		if vessel.is_empty():
			var liners: Array = Economy.docked_liners(world, station.id)
			var lcard := UIKit.card(body, UIKit.GOLD)
			if liners.is_empty():
				game.hud.hint(lcard, "公共客运：当前无靠港客船，请推进时间等待班船进港。")
			else:
				for liner: Dictionary in liners:
					var route: Array = liner.job.get("route", [])
					var pax_n: int = liner.get("passengers", []).size()
					var cap: int = Economy.passenger_capacity(liner)
					game.hud.hint(lcard, "公共客船 #%d（载客 %d/%d）" % [liner.id, pax_n, cap])
					var dest_ids: Array[int] = []
					var fares: Array[int] = []
					var dest_labels: Array = []
					for pid in route:
						var id := int(pid)
						if id != station.id and world.ports.has(id):
							dest_ids.append(id)
							var fare := Economy.passenger_fare(world, actor, liner, id)
							fares.append(fare)
							dest_labels.append("%s (¢%d)" % [world.ports[id].name, fare])
					if not dest_ids.is_empty():
						var lrow: HBoxContainer = game.hbox(lcard)
						var fare_map := {}
						for fi in range(dest_ids.size()):
							fare_map[dest_ids[fi]] = fares[fi]
						var get_dest: Callable
						if dest_ids.size() <= 6:
							var opt := UIKit.remembered_choice(lrow, "liner_%d" % liner.id, dest_labels)
							opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
							get_dest = func() -> int: return dest_ids[clampi(opt.selected, 0, dest_ids.size() - 1)]
						else:
							var saved_pid := int(UIKit.choices.get("liner_pid_%d" % liner.id, dest_ids[0]))
							var pick := StationPicker.create(game, lrow, dest_ids, saved_pid, "目的：", func(pid: int):
								return "¢%d" % int(fare_map.get(pid, 0)), func(pid: int):
								UIKit.choices["liner_pid_%d" % liner.id] = pid)
							get_dest = pick.get_selected_id
						UIKit.action_button(lrow, "购票乘船", func():
							var d_id: int = get_dest.call()
							var res := Economy.board_passenger(world, world.player, liner.id, d_id, int(fare_map.get(d_id, 0)))
							if res.get("ok", false) and game.speed == 0 and game.agent_bridge == null:
								game.set_speed(2)
							game.hud.result(bool(res.get("ok", false)), "已购票登船，班船将按排班前往 %s。" % world.ports[d_id].name, String(res.get("reason", ""))), "primary", pax_n < cap, "本班客船已满员")
	match mode:
		"market":
			game.hud.market(body, station)
		"refit":
			refit_sidebar(body, station)
		"yard":
			if Economy.Industry.Module.YARD in station.modules:
				var contractor: Dictionary = world.ConstructionContract.active_ship(world)
				if contractor.is_empty():
					var offer: Dictionary = world.ConstructionContract.offer(world,station.id)
					var hire = game.button(body,"雇工程舰建站　¢%d" % offer.fee,func():
						game.hud.result(world.ConstructionContract.hire(world,station.id) != 0,"工程船长已签约，离港后随旗舰前往工地。"),offer.ok)
					hire.tooltip_text = "一次建站服务，工地另付建材和开工费。" if offer.ok else offer.reason
				elif contractor.construction_contract.status == "working":
					var site: Dictionary = world.ports[contractor.construction_contract.site]
					var rem_days := int(site.build) if int(site.build) > 0 else int(site.get("upgrade_days", 0))
					game.hud.hint(body,"工程舰 #%d 正在「%s」施工，剩余 %d 日。完工后返厂。" % [contractor.id,site.name,rem_days])
				else:
					game.hud.hint(body,"已雇用工程舰 #%d · 随旗舰前往工地" % contractor.id)
					game.button(body,"解除建站委托",func(): game.hud.result(world.ConstructionContract.cancel(world),"委托已解除，工程舰返厂。"))
			var maint_row: HBoxContainer = game.hbox(body)
			if not vessel.is_empty():
				game.button(maint_row, "机务保养", func(): game.hud.result(Economy.supply(world, true), "维修完成。"), true, true)
			game.button(maint_row, "全队补给修理", func():
				var count := Economy.supply_fleet(world, station.id)
				game.hud.result(count > 0, "已为 %d 艘同港自有船补给修理。" % count, "同港自有船均已满状态，或资金/库存不足。"), true, true)
			UIKit.action_button(body, "出售本站停靠舰船…", func():
				yard_tab = 2
				rendered = ""
				game.refresh(), "ghost", true, "", true)
			game.hud.hint(body, "泊位上限：%s · 仅显示本站现货与二手船 (D)" % Hulls.CLASS_NAMES[Hulls.station_limit(station)])
			var stocked_count := 0
			for index in range(Hulls.MODELS.size()):
				if station.hulls[index] <= 0 or not Hulls.model_limit(station, index):
					continue
				stocked_count += 1
				var model: Dictionary = Hulls.MODELS[index]
				var price: int = Economy.ship_quote(station, index).price
				var is_sel := index == model_id and yard_tab != 2
				var scard := UIKit.card(body, UIKit.GOLD if is_sel else Color.TRANSPARENT, true)
				var srow: HBoxContainer = game.hbox(scard)
				Art.contained(srow, Art.ship(index), Vector2(64, 40))
				var scol: VBoxContainer = game.vbox(srow)
				scol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				scol.add_theme_constant_override("separation", 2)
				var t1: HBoxContainer = game.hbox(scol)
				var nm: Label = game.title(t1, model.name, 14, UIKit.GOLD if is_sel else UIKit.INK)
				nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				UIKit.badge(t1, Hulls.CLASS_NAMES[model.size], "dim")
				game.title(scol, "¢%d · 新造现货 %d · 货仓 %d" % [price, station.hulls[index], int(model.cargo)], 12, UIKit.GOLD if is_sel else game.DIM)
				UIKit.action_button(srow, "已选" if is_sel else "查看", func():
					yard_tab = 0
					yard_condition_filter = "all"
					model_id = index
					game.refresh(), "primary" if is_sel else "default", not is_sel)
			for item: Dictionary in Economy.used_ship_stock(world, station):
				var ukind := Economy.used_ship_kind(item)
				if ukind not in range(Hulls.MODELS.size()) or not Hulls.model_limit(station, ukind):
					continue
				stocked_count += 1
				var model: Dictionary = Hulls.MODELS[ukind]
				var new_price: int = Economy.ship_quote(station, ukind).price
				var cond_pct := roundi(Economy.used_hull_condition(item) * 100.0)
				var scard := UIKit.card(body, UIKit.WARN, true)
				var srow: HBoxContainer = game.hbox(scard)
				Art.contained(srow, Art.ship(ukind), Vector2(64, 40))
				var scol: VBoxContainer = game.vbox(srow)
				scol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				scol.add_theme_constant_override("separation", 2)
				var t1: HBoxContainer = game.hbox(scol)
				var nm: Label = game.title(t1, "%s (D)" % model.name, 14, UIKit.WARN)
				nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				UIKit.badge(t1, "二手", "warn")
				game.title(scol, "¢%d · 完好 %d%% · 货仓 %d" % [item.price, cond_pct, int(model.cargo)], 12, game.DIM)
				UIKit.action_button(srow, "购置", confirm_used_purchase.bind(station, item, ukind, new_price), "primary")
			if stocked_count == 0:
				game.hud.hint(body, "本站船坞当前暂无在售舰船。")
		"people":
			for resident in world.people.values():
				if resident.id == actor.id or not resident.alive or resident.loc != actor.loc or Politics.age(world, resident) < 18:
					continue
				var role := "负责人" if resident.id == station.manager else ("贵族" if resident.noble else "船员 / 旅客")
				var prow: HBoxContainer = game.hbox(body)
				var talk_btn: Button = game.button(prow, "%s  ·  %s" % [resident.name, role], func(): talk(resident.id))
				talk_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				game.hud.bind_character_menu(talk_btn, resident.id)
				var dbtn: Button = game.button(prow, "档案", func(): game.hud.dossier.open(game, resident.id))
				game.hud.bind_character_menu(dbtn, resident.id)
		"talk":
			var contact: Dictionary = world.people.get(contact_id, {})
			if not contact.get("alive", false) or contact.loc != actor.loc:
				game.hud.hint(body, "这个人已经不在站内。")
				return
			dialogue_options(body, station, contact)
		_:
			var manager: Dictionary = world.people.get(station.manager, {})
			if manager.get("alive", false) and manager.loc == station.id and manager.id != actor.id:
				var row = game.hbox(body)
				Art.contained(row, Art.face(Portrait.for_actor(world,manager)), Vector2(56, 63))
				var info = game.vbox(row)
				game.title(info, manager.name, 18)
				game.button(info, "和负责人谈谈", func(): talk(manager.id))
			if int(station.manager) == actor.id:
				game.hud.hint(body, "你是本站站长（每 6 日领取俸禄，可统筹本站运营与开发）。")
			elif int(station.flag) >= 0:
				var is_ruler := false
				for fid in world.factions:
					if world.factions[fid].alive and int(world.factions[fid].leader) == actor.id:
						is_ruler = true
						break
				if int(actor.flag) != int(station.flag) and not is_ruler and not world.hostile(int(actor.flag), int(station.flag)):
					var join_btn: Button = game.button(body, "加入 %s 阵营" % world.flag_name(int(station.flag)), func():
						game.hud.result(Politics.join_faction(world, actor.id, int(station.flag)), "已加入 %s。" % world.flag_name(int(station.flag)), "当前无法加入该阵营。"))
					join_btn.tooltip_text = "收益：信任 +15、领袖好感 +10、每 6 日领阵营俸禄、可受雇任站长。\n风险：敌对势力信任 -20，脱离原阵营信任 -15，战时将被敌方拦截。"
				elif int(actor.flag) == int(station.flag):
					var reject: String = Politics.manager_rejection(world, actor.id, station.id)
					var mgr_btn: Button = game.button(body, "受雇成为本站站长（不驾船）", func():
						var msg: String = Politics.manager_rejection(world, actor.id, station.id)
						game.hud.result(Politics.employ_as_manager(world, actor.id, station.id), "已出任 %s 站长。" % station.name, msg if not msg.is_empty() else "无法受雇出任本站站长。"), reject.is_empty())
					if not reject.is_empty():
						mgr_btn.tooltip_text = reject
						game.hud.hint(body, "暂不可受雇站长：%s" % reject)
			if vessel.is_empty():
				game.hud.hint(body, "你目前不驾驶飞船（可在「资产」查看名下舰队或登舰）。")
			else:
				game.button(body, "解除系泊  /  返回太空", game.flight.dock)

func talk(person_id: int) -> void:
	contact_id = person_id
	mode = "talk"
	topic = ""
	game.refresh()

func dialogue_options(body: Node, station: Dictionary, contact: Dictionary) -> void:
	var world = game.world
	var actor: Dictionary = world.active()
	game.button(body,"人物档案",func(): game.hud.dossier.open(game,contact.id))
	game.button(body,"和此人交易",func(): game.open_trade_table("person",contact.id))
	game.hud.hint(body, "%s · %s · 对你的评价 %s" % ["贵族" if contact.noble else "平民", world.TRAITS[contact.trait], Politics.opinion(world, contact.id, actor.id)])
	if contact.id == station.manager and station.id == Story.origin(world) and world.people.get(world.ports[Story.foundry(world)].manager, {}).get("alive", false):
		game.button(body, "「第一趟去哪儿？」", func():
			topic = "「先在航务面板追踪恒星旁的引力点，飞进标记圈再按 M 跃入超空间。铁尘矿带在第 02 号信标，靠近再按 M。给炉心送 8 单位矿石就成。」"
			game.refresh())
		if not actor.get("first_berth", false):
			var empty: bool = not world.contracts.has(actor.id)
			game.button(body, "「我跑这一趟。」 · 接下熄火之前", func():
				if Story.accept(world):
					topic = "「我把目的地写进航务记录了。老规矩：货到付款。路上别追着掠夺者跑。」"
					game.refresh(), empty)
		elif not actor.get("first_berth_return", false):
			game.button(body, "「货到了，回来报个平安。」", func():
				if Story.return_to_port(world):
					topic = "「罗启山发过电报。返程津贴给你记上了。下次有货想找人担保，可以报我的名字。」"
					game.refresh())
	if contact.id == station.manager and station.id == Story.foundry(world):
		var can_deliver := not Story.active(world).is_empty()
		game.button(body, "「送来 8 单位矿石。」", func():
			topic = "「熔炉不用停了。¢210，全数转给你。下回还有这种矿，直接来找我。」" if Story.deliver(world) else "「至少要八个单位。先把货凑齐，我们才能点火。」"
			game.refresh(), can_deliver)
	var gift = game.button(body, "「送你一点心意。」 · ¢%d" % int(world.Society.rules.personal_gift.cost), func():
		if Politics.influence(world, contact.id):
			topic = "「心意我收下了。下次靠港，记得来打声招呼。」"
		game.refresh(), Politics.can_gift(world,contact.id))
	if Politics.gift_wait(world,contact.id) > 0:
		gift.tooltip_text = "%d 日后可再次赠礼。" % Politics.gift_wait(world,contact.id)
	if actor.noble and contact.noble and actor.spouse == 0 and contact.spouse == 0:
		game.button(body, "「说说我们两家的事。」 · 提议联姻", func():
			topic = "「我们可以商议盟约了。」" if Politics.marry(world, actor.id, contact.id) else "「现在还不是时候。」"
			game.refresh())
	game.button(body, "「回头见。」", func(): mode = "people"; game.refresh())

func wing_workshop(body: Node, station: Dictionary, vessel: Dictionary) -> void:
	var installed: Array = vessel.fit.wings
	if installed.is_empty():
		return
	var fixed: Array = Hulls.MODELS[vessel.kind].builtin_wings
	game.title(body,"舰载联队",18,game.INK)
	var bays := []
	for i in installed.size():
		bays.append("%d 号机库 · %s%s" % [i+1,Hulls.wing_spec(installed[i]).name,"（内置）" if i < fixed.size() else ""])
	var bay = game.choice(body,bays,mini(fixed.size(),installed.size()-1))
	if fixed.size() == installed.size():
		game.hud.hint(body,"本舰使用专用机库，固定搭载出厂联队。")
		return
	var ids := Hulls.wing_ids()
	var choice = game.choice(body,ids.map(func(id): return Hulls.wing_spec(id).name))
	var details = game.title(body,"",14,game.DIM,true)
	var install: Button = game.button(body,"制造并装入机库",func():
		game.hud.result(Economy.refit_wing(game.world,station.id,bay.selected,ids[choice.selected],vessel.id),"联队已装舰。","机库、库存、资金或整备权限不满足。"))
	var preview := func():
		var spec := Hulls.wing_spec(ids[choice.selected])
		var offer := Economy.wing_exchange([installed[bay.selected]],[spec.id])
		var parts := PackedStringArray()
		var stocked := true
		for ware in offer.materials:
			var available := Economy.Industry.available(station,ware)
			parts.append("%s %d/%d" % [game.world.WARES[ware],available,offer.materials[ware]])
			stocked = stocked and available >= int(offer.materials[ware])
		var origin := " · 转接规格" if not spec.native_trade else ""
		details.text = "%s · %d 架 · 补充 %.1f 秒%s\n%s" % [spec.specialty,spec.count,spec.refit,origin,"　".join(parts)]
		install.text = "已装舰" if installed[bay.selected] == spec.id else "制造并换装（结算 ¢%d）" % offer.net
		install.disabled = installed[bay.selected] == spec.id or bay.selected < fixed.size() or not stocked or offer.net > game.world.active().wallet
	var select_bay := func(index: int):
		choice.select(ids.find(installed[index]))
		preview.call()
	bay.item_selected.connect(select_bay)
	choice.item_selected.connect(func(_idx): preview.call())
	select_bay.call(bay.selected)

func refit_sidebar(body: Node, station: Dictionary) -> void:
	var world = game.world
	var vessel: Dictionary = resolved_refit_ship(world, station.id)
	if vessel.is_empty():
		game.hud.hint(body, "本站当前没有可整备的自有舰船。")
		return
	var spec: Dictionary = Hulls.COMBAT[vessel.kind]
	if slot_index >= spec.slots.size():
		slot_index = 0
	if spec.slots.is_empty():
		game.hud.hint(body, "这型舰船没有武器挂点。")
		wing_workshop(body,station,vessel)
		return
	if world.is_regular(station):
		var channel = game.hbox(body)
		var pub_btn: Button = game.button(channel, "公开武器库", func(): black_weapons = false; game.refresh(), true, true)
		pub_btn.toggle_mode = true
		pub_btn.button_pressed = not black_weapons
		var blk_btn: Button = game.button(channel, "黑市军火", func(): black_weapons = true; game.refresh(), true, true)
		blk_btn.toggle_mode = true
		blk_btn.button_pressed = black_weapons
	else:
		black_weapons = false
	var market := preload("res://scripts/ui/refit_market.gd").new()
	body.add_child(market)
	market.configure(game,station,black_weapons,slot_index,vessel.id)
	if is_instance_valid(blueprint) and blueprint.is_inside_tree():
		blueprint.inspected.connect(market.show_mount)
	wing_workshop(body,station,vessel)
