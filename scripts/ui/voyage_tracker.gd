extends HFlowContainer

const Story = preload("res://frontier.gd")
const FreightNotice = preload("res://scripts/economy/freight_notice.gd")
const Hulls = preload("res://hull_catalog.gd")

var game
var toggle: Button
var summary: Label
var buttons := {}
var guide_target_port := 0

func setup(owner_game) -> void:
	game = owner_game
	name = "VoyageTracker"
	add_theme_constant_override("h_separation", 6)
	toggle = game.button(self, "收起指引", toggle_details)
	toggle.name = "VoyageToggle"
	summary = game.title(self, "", 14, game.GOLD)
	summary.name = "VoyageSummary"
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.custom_minimum_size.x = 270 if game.mobile_play else 300
	for key: String in ["Contact", "Mine", "Buy", "Destination", "Market", "Return", "Deliver", "Yard", "Assets"]:
		var button: Button = game.button(self, "", activate.bind(key))
		button.name = "Voyage" + key
		button.hide()
		buttons[key] = button
	if game.mobile_play:
		for control in get_children():
			if control is Button:
				control.custom_minimum_size.y = 44

func toggle_details() -> void:
	var actor: Dictionary = game.world.active()
	actor.voyage_collapsed = not bool(actor.get("voyage_collapsed", false))
	update()

func update() -> void:
	var world = game.world
	var info := current()
	visible = not info.is_empty() and not game.tactics.visible
	if not visible:
		return
	var collapsed := bool(world.active().get("voyage_collapsed", false))
	toggle.text = "展开指引" if collapsed else "收起指引"
	summary.visible = not collapsed
	summary.text = info.text
	for key: String in buttons:
		var button: Button = buttons[key]
		button.visible = not collapsed and info.actions.has(key)
		if button.visible:
			button.text = info.actions[key]
			button.disabled = key in info.get("blocked", [])

func _post_voyage_guide(world, ship: Dictionary, actor: Dictionary) -> Dictionary:
	var private_ships := []
	var charter_ship := {}
	var has_active_captain := false
	for s: Dictionary in world.ships.values():
		if int(s.get("hp", 0)) <= 0:
			continue
		if int(s.get("owner", 0)) == world.player or world.can_dispatch_service(s):
			private_ships.append(s)
			if int(s.get("captain", 0)) != 0 and int(s.get("captain", 0)) != world.player:
				var job_kind := str(s.get("job", {}).get("kind", ""))
				if job_kind in ["贸易", "采矿", "站属贸易", "站属采矿"]:
					has_active_captain = true
		elif int(s.get("charter", {}).get("operator", 0)) == world.player and charter_ship.is_empty():
			charter_ship = s
	if not private_ships.is_empty() and has_active_captain:
		return {}
	var dock := int(ship.dock)
	if not private_ships.is_empty():
		return {
			"text": "主线 3/3 · 已拥有私产船，去「资产」雇佣船长并指派自动贸易开启盈利",
			"actions": {"Assets": "去资产雇船长"}
		}
	var quote := {}
	var yard_port := 0
	if not charter_ship.is_empty():
		quote = world.Economy.charter_quote(world, int(charter_ship.id))
		yard_port = int(quote.get("port", 0))
	if yard_port == 0:
		yard_port = Story.origin(world)
	guide_target_port = yard_port
	var target_name: String = world.ports[yard_port].name if world.ports.has(yard_port) else "登记港"
	var deposit := int(quote.get("deposit", 1500))
	if quote.get("financed", false):
		var actions := {}
		if dock == yard_port:
			actions.Yard = "去船坞还尾款"
		elif dock != 0:
			actions.Market = "看本站货运委托"
			actions.Destination = "去%s还尾款" % target_name
		else:
			actions.Destination = "导航至%s" % target_name
		return {
			"text": "主线 2/3 · 配舰分期中（剩余尾款 ¢%d），继续跑商还清或直接买船" % int(quote.remaining),
			"actions": actions
		}
	if int(actor.wallet) >= deposit and deposit > 0:
		var actions := {}
		if dock == yard_port:
			actions.Yard = "去船坞锁价买船"
		else:
			actions.Destination = "导航至%s" % target_name
		return {
			"text": "主线 2/3 · 资金已够 30%% 定金（¢%d），前往%s锁价分期或买船" % [deposit, target_name],
			"actions": actions
		}
	var gap := maxi(0, deposit - int(actor.wallet))
	var actions := {}
	if dock != 0:
		actions.Market = "看本站货运委托"
	else:
		actions.Destination = "导航至%s" % target_name
	return {
		"text": "主线 1/3 · 跑商/接货运攒首笔定金（还差 ¢%d，目标 ¢%d）" % [gap, deposit],
		"actions": actions
	}

func _focus_order(world, ship: Dictionary, job: Dictionary, story: bool) -> Dictionary:
	var active_orders := FreightNotice.active_list(world) if not story else ([job] if not job.is_empty() else [])
	if active_orders.is_empty():
		return {}
	var focus: Dictionary = active_orders[0]
	for order: Dictionary in active_orders:
		var ow := int(order.get("ware", 0))
		if ow in range(ship.cargo.size()) and int(ship.cargo[ow]) < int(order.get("quantity", Story.DELIVERY)):
			focus = order
			break
	var dock := int(ship.dock)
	if not story and dock != 0:
		for order: Dictionary in active_orders:
			var ow := int(order.get("ware", 0))
			if int(order.get("target", 0)) == dock and ow in range(ship.cargo.size()) and int(ship.cargo[ow]) >= int(order.get("quantity", 0)):
				focus = order
				break
	return focus

func current() -> Dictionary:
	var world = game.world
	if world.succession or world.player == 0 or game.watch_ship_id != 0 or world.systems.size() < 2:
		return {}
	var ship: Dictionary = world.ride()
	if ship.is_empty():
		return {}
	var actor: Dictionary = world.active()
	var job: Dictionary = world.contracts.get(world.player, {})
	var home := Story.origin(world)
	var dock := int(ship.dock)
	if job.is_empty():
		if actor.get("first_berth_return", false):
			return _post_voyage_guide(world, ship, actor)
		if actor.get("first_berth", false):
			var actions := {}
			if dock != 0:
				actions.Market = "看本站货运委托"
			if dock == home:
				actions.Contact = "领取返航津贴"
			else:
				actions.Return = "回晨曦领津贴"
			return {"text":"首航已交付 · 可回晨曦领取 ¢%d 津贴" % Story.BONUS, "actions":actions}
		if dock == home and contact_here(home) and world.people.get(world.ports[Story.foundry(world)].manager, {}).get("alive", false):
			return {"text":"首航 · 炉心求购 %d 单位矿石，报酬 ¢%d" % [Story.DELIVERY, Story.PAYOUT], "actions":{"Contact":"找%s接首航" % world.name_of(world.ports[home].manager)}}
		return {}
	var story := int(job.get("type", -1)) == Story.COMMISSION
	if not story and int(job.get("type", -1)) != 0:
		return {}
	var active_orders := FreightNotice.active_list(world) if not story else [job]
	var focus := _focus_order(world, ship, job, story)
	if focus.is_empty():
		return {}
	var target: Dictionary = world.ports.get(focus.get("target", 0), {})
	var ware := int(focus.get("ware", 0))
	if target.is_empty() or ware not in range(ship.cargo.size()):
		return {}
	var quantity := int(focus.get("quantity", Story.DELIVERY))
	var have := int(ship.cargo[ware])
	var cargo := "%s %d/%d" % [world.WARES[ware], have, quantity]
	var deadline_tag := ""
	if not story and int(focus.get("deadline", -1)) >= 0:
		deadline_tag = " · 剩 %d 天" % maxi(0, int(focus.get("deadline", 0)) - world.day)
	var name_text := "熄火之前" if story else ("货运委托(%d单)" % active_orders.size() if active_orders.size() > 1 else "货运委托")
	var actions := {}
	var info := {"text":"", "actions":actions, "blocked":[]}
	if have < quantity:
		info.text = "%s · 备货 · %s%s" % [name_text, cargo, deadline_tag]
		if story:
			var region: Dictionary = world.systems[int(world.ports[Story.mine(world)].system)]
			var nearby := at_field(ship, region)
			actions.Mine = "采集矿石" if nearby else "导航到铁尘矿带"
			if region.ore <= 0 or Hulls.MODELS[ship.kind].mine <= 0:
				info.blocked.append("Mine")
				info.text += " · 矿带已采空" if region.ore <= 0 else " · 本船无采矿能力"
		var source := Story.mine(world) if story else int(focus.get("source", dock))
		var station: Dictionary = world.ports.get(source, {})
		if not station.is_empty():
			actions.Buy = "购买缺少的 %d 单位" % (quantity - have) if dock == source else "到%s采购" % station.name
		if world.cargo_free(ship) < quantity - have:
			info.text += " · 需腾出 %d 仓位" % (quantity - have - world.cargo_free(ship))
	elif dock != target.id:
		info.text = "%s · 送货 · %s → %s%s" % [name_text, cargo, target.name, deadline_tag]
		actions.Destination = "导航到%s" % target.name
	else:
		info.text = "%s · 交货 · %s" % [name_text, cargo]
		if story:
			actions.Contact = "找%s交货" % world.name_of(target.manager) if contact_here(target.id) else "交给港务处"
		else:
			var check := FreightNotice.delivery_check(world, target)
			actions.Deliver = "交付货物"
			if not check.ok:
				info.text += " · " + str(check.reason)
				info.blocked.append("Deliver")
	return info

func contact_here(port_id: int) -> bool:
	var world = game.world
	var manager: Dictionary = world.people.get(world.ports[port_id].manager, {})
	return manager.get("alive", false) and manager.id != world.player and manager.loc == port_id

func at_field(ship: Dictionary, region: Dictionary) -> bool:
	return not ship.layer and ship.dock == 0 and ship.system == game.world.ports[Story.mine(game.world)].system and Vector2(ship.pos).distance_to(region.field) < 95.0

func show_dock_panel() -> void:
	game.system_chart = false
	game.tab = "港口"
	if game.side_collapsed:
		game.toggle_side_panel()

func activate(key: String) -> void:
	var info := current()
	if info.is_empty() or not info.actions.has(key) or key in info.get("blocked", []):
		update()
		return
	var world = game.world
	var job: Dictionary = world.contracts.get(world.player, {})
	var ship: Dictionary = world.ride()
	match key:
		"Contact":
			show_dock_panel()
			if contact_here(ship.dock):
				game.dock_view.talk(world.ports[ship.dock].manager)
			elif ship.dock == Story.origin(world):
				game.hud.result(Story.return_to_port(world), "已领取返航津贴。")
			else:
				game.hud.result(Story.deliver(world), "炉心已签收矿石。")
		"Mine":
			var system_id := int(world.ports[Story.mine(world)].system)
			if at_field(ship, world.systems[system_id]):
				game.flight.mine_field()
			else:
				game.navigate_to_field(system_id)
		"Buy":
			var focus := _focus_order(world, ship, job, int(job.get("type", -1)) == Story.COMMISSION)
			if focus.is_empty():
				return
			var source := Story.mine(world) if int(focus.get("type", -1)) == Story.COMMISSION else int(focus.get("source", ship.dock))
			if ship.dock == source:
				var ware := int(focus.get("ware", 0))
				if ware not in range(ship.cargo.size()):
					return
				var missing := int(focus.get("quantity", Story.DELIVERY)) - int(ship.cargo[ware])
				game.open_trade_table("station", source, false, ware, missing)
			else:
				game.navigate_to_station(source, true)
		"Destination":
			if not job.is_empty():
				var focus := _focus_order(world, ship, job, int(job.get("type", -1)) == Story.COMMISSION)
				var dest_id := int(focus.get("target", job.get("target", 0)))
				if dest_id > 0 and world.ports.has(dest_id):
					game.navigate_to_station(dest_id, true)
			elif guide_target_port > 0 and world.ports.has(guide_target_port):
				game.navigate_to_station(guide_target_port, true)
		"Market":
			show_dock_panel()
			game.dock_view.open_section("market")
			game.hud.reveal_side_control.call_deferred("FreightNotices")
		"Yard":
			show_dock_panel()
			game.dock_view.open_section("yard")
		"Assets":
			game.system_chart = false
			game.tab = "资产"
			if game.side_collapsed:
				game.toggle_side_panel()
			game.refresh()
		"Return":
			game.navigate_to_station(Story.origin(world), true)
		"Deliver":
			var target_id := int(ship.dock) if ship.dock != 0 else int(job.get("target", 0))
			if world.ports.has(target_id):
				game.hud.delivery(world, world.ports[target_id])
