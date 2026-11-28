extends SceneTree

const Game = preload("res://game.tscn")
const Economy = preload("res://economy.gd")
const Hulls = preload("res://hull_catalog.gd")
const Story = preload("res://frontier.gd")
const SEEDS := ["anchor", "freight-distances-1122", "bench-preview"]

var game
var world
var mobile := false
var scenario := ""
var failed := false
var checks := 0
var report: Dictionary

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failed = true
		printerr("FAIL ",scenario," ",label," | day=",world.day if world != null else -1,
			" | ",game.notice_text if is_instance_valid(game) else "")
	return ok

func find_button(parent: Node, key: String) -> Button:
	for b: Button in parent.find_children("*","Button",true,false):
		if b.is_visible_in_tree() and (b.name == key or b.text.begins_with(key)):
			return b
	return null

func press(button: Button, label: String) -> bool:
	if not check(is_instance_valid(button) and not button.disabled, "available button " + label):
		return false
	var ancestors: Array[ScrollContainer] = []
	var control := button.get_parent()
	while control != null:
		if control is ScrollContainer:
			ancestors.append(control)
			control.ensure_control_visible(button)
		control = control.get_parent()
	await process_frame
	await process_frame
	var window := button.get_window()
	var rect := button.get_global_rect().intersection(window.get_visible_rect())
	for scroll in ancestors:
		rect = rect.intersection(scroll.get_global_rect())
	if not check(rect.has_area(),"visible hit area " + label):
		return false
	var witness := {"pressed":false}
	button.pressed.connect(func(): witness.pressed = true, CONNECT_ONE_SHOT)
	var point := rect.get_center()
	# Embedded dialogs receive pointer routing from their parent viewport.
	var input_window := window
	if window != root and window.is_embedded():
		point = Vector2(window.position) + window.get_final_transform() * point
		input_window = root
	var motion := InputEventMouseMotion.new()
	motion.position = point
	input_window.push_input(motion,true)
	for down in [true,false]:
		if mobile:
			var touch := InputEventScreenTouch.new()
			touch.index = 0
			touch.position = point
			touch.pressed = down
			touch.window_id = input_window.get_window_id()
			Input.parse_input_event(touch)
			Input.flush_buffered_events()
			await process_frame
		else:
			var event := InputEventMouseButton.new()
			event.position = point
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = down
			input_window.push_input(event,true)
	await process_frame
	await process_frame
	return check(witness.pressed,"pointer reached " + label)

func click(key: String, parent: Node = null) -> bool:
	return await press(find_button(game if parent == null else parent,key),key)

func save_reload(stage: String) -> bool:
	var path := ("user://" if OS.has_feature("android") else OS.get_temp_dir().path_join("")) + "/growth-%d-%s.save" % [OS.get_process_id(),stage]
	var cash: int = world.active().wallet
	var day: int = world.day
	var saved: bool = game.save_game(path,true) and game.load_game(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	game.set_physics_process(false)
	await process_frame
	return check(saved and world.day == day and world.active().wallet == cash,"resume " + stage)

func sail(done: Callable) -> bool:
	game.set_speed(3)
	for tick in 4000:
		if world.ride().is_empty() or world.succession:
			return check(false,"the captain lost the flagship in transit")
		if done.call():
			game.set_speed(0)
			game.update_header()
			return true
		var flagship: Dictionary = world.ride()
		if flagship.locked:
			game.set_speed(1)
			var foe: Dictionary = world.ships.get(game.flight.target(flagship,520.0),{})
			if not foe.is_empty():
				var away := Vector2(foe.pos).direction_to(flagship.pos)
				game.flight.step(1.0/15.0,away,true,true,foe.pos,true,true)
				continue
		elif not game.waypoint_live and game.nav_target_port > 0:
			if not game.navigate_to_station(game.nav_target_port,true):
				return false
		if world.attention:
			game.set_speed(1 if flagship.locked else 3)
		game.flight.step(1.0/15.0)
	var ship: Dictionary = world.ride()
	return check(false,"navigation did not arrive: %s live=%s speed=%d dock=%d sys=%d galaxy=%s pos=%s aim=%s locked=%s near=%d target=%d motion=%s" % [game.waypoint_label,game.waypoint_live,game.speed,ship.dock,ship.system,game.galaxy,ship.pos,game.waypoint,ship.locked,game.flight.nearby_port(ship),game.nav_target_port,ship.battle.motion])

func dock_at(port: int) -> bool:
	return game.navigate_to_station(port,true) and sail(func(): return world.ride().dock == port)

func market() -> bool:
	return await click("货栈",game.dock_view.stage) and check(game.tab == "港口" and game.dock_view.mode == "market","warehouse is open")

func sell_cargo(ware: int) -> bool:
	var ship: Dictionary = world.ride()
	var qty: int = ship.cargo[ware]
	if qty == 0:
		return true
	var station: Dictionary = world.ports[ship.dock]
	if Economy.trade_quote(world,station,ware,-qty).x == 0:
		return true
	if not await market():
		return false
	var row: Node = game.hud.market_rows[ware].get_parent()
	if not await click("交易",row):
		return false
	var table = game.trade_table
	var side: OptionButton = table.find_child("TradeSide",true,false)
	side.select(1)
	side.item_selected.emit(1)
	if not await click("最大",table) or not await click("确认卖出",table) or not await click("关闭",table):
		return false
	return check(world.ride().cargo[ware] < qty,"sold cargo at the market")

func note_trip(kind: String, start: int, cash: int) -> void:
	var entry := {"type":kind,"from_day":start,"day":int(world.day),"net":int(world.active().wallet)-cash,"wallet":int(world.active().wallet)}
	report.trips.append(entry)
	print(scenario," ",JSON.stringify(entry))

func first_voyage() -> bool:
	var initial: int = world.active().wallet
	if not await click("VoyageContact") or not await click("「我跑这一趟。"):
		return false
	if not check(not Story.active(world).is_empty(),"optional first commission accepted"):
		return false
	var mine_system: int = world.ports[Story.mine(world)].system
	if scenario == "freight-distances-1122":
		if not await click("VoyageBuy") or not sail(func(): return world.ride().dock == Story.mine(world)):
			return false
		if not await click("VoyageBuy") or not await click("确认买入",game.trade_table) or not await click("关闭",game.trade_table):
			return false
	else:
		if not await click("VoyageMine") or not sail(func(): return game.voyage_tracker.at_field(world.ride(),world.systems[mine_system])):
			return false
		if not await click("VoyageMine") or not check(world.ride().cargo[0] >= Story.DELIVERY,"mined the first shipment"):
			return false
		while world.cargo_free(world.ride()) > 0 and world.systems[mine_system].ore > 0:
			var before: int = world.ride().cargo[0]
			game.flight.mine_field()
			if world.ride().cargo[0] == before:
				break
	if not await click("VoyageDestination"):
		return false
	if scenario == SEEDS[0]:
		game.flight.step(0.1)
		var cargo_before: int = world.ride().cargo[0]
		if not await save_reload("in-transit") or not check(world.ride().cargo[0] == cargo_before and not Story.active(world).is_empty(),"in-flight cargo and first contract survive reload") or not await click("VoyageDestination"):
			return false
	if not sail(func(): return world.ride().dock == Story.foundry(world)):
		return false
	var before_payment: int = world.active().wallet
	if not await click("VoyageContact") or not await click("「送来 8 单位矿石。"):
		return false
	if not check(world.active().get("first_berth",false) and world.active().wallet == before_payment+Story.PAYOUT,"recipient paid the first commission"):
		return false
	if not await sell_cargo(0):
		return false
	note_trip("首航及余矿",0,initial)
	return true

func ensure_fuel(need: float) -> bool:
	var ship: Dictionary = world.ride()
	if ship.fuel >= need:
		return true
	if ship.dock != 0:
		if not await market() or not await click("补充燃料",game.body):
			return false
		if ship.fuel >= need:
			return true
	var best_port := 0
	var best_dist := INF
	for port: Dictionary in world.ports.values():
		if port.id == ship.dock or port.build > 0 or port.get("landing_only",false) or not Economy.allowed(world,ship,port):
			continue
		if Economy.Industry.available(port,Economy.Industry.Ware.FUEL) <= 0:
			continue
		if game.navigation_fuel(ship,port.system) > ship.fuel:
			continue
		var dist: float = world.distance(ship.system,port.system)
		if dist < best_dist:
			best_dist = dist
			best_port = port.id
	if best_port == 0:
		return ship.fuel >= need
	if not dock_at(best_port):
		return false
	return await market() and await click("补充燃料",game.body)

func min_buyer_fuel(ship: Dictionary, from_system: int) -> float:
	var best := INF
	var origin: Vector2 = world.systems[from_system].pos
	var model: Dictionary = Hulls.MODELS[ship.kind]
	for port: Dictionary in world.ports.values():
		if port.build > 0 or not Economy.allowed(world,ship,port):
			continue
		if Economy.trade_quote(world,port,0,-1).x <= 0:
			continue
		var fuel := 0.0 if port.system == from_system else Economy.Hyperspace.fuel_for_distance(model,origin.distance_to(world.systems[port.system].pos))
		if fuel < best:
			best = fuel
	return 0.0 if best == INF else best

func paid_freight() -> bool:
	var start: int = world.day
	var cash: int = world.active().wallet
	if not await market():
		return false
	var sign := find_button(game.body,"接运输委托")
	if sign == null:
		return false
	if not await press(sign,"接运输委托"):
		return false
	var contract: Dictionary = world.contracts.get(world.player,{})
	if not check(contract.get("type",-1) == 0,"signed freight order"):
		return false
	if world.ride().cargo[contract.ware] < contract.quantity:
		if not await click("VoyageBuy") or not await click("确认买入",game.trade_table) or not await click("关闭",game.trade_table):
			return false
	var target_port: Dictionary = world.ports.get(contract.target,{})
	if not target_port.is_empty():
		var need_fuel: float = game.navigation_fuel(world.ride(),target_port.system) + 1.0
		if not await ensure_fuel(need_fuel):
			return false
	if not await click("VoyageDestination") or not sail(func(): return world.ride().dock == contract.target):
		return false
	var delivery := find_button(game,"VoyageDeliver")
	if delivery != null and not delivery.disabled:
		if not await press(delivery,"交付货物"):
			return false
		note_trip("货运",start,cash)
		return check(not world.contracts.has(world.player),"freight settled")
	if not await market() or not await click("取消当前委托",game.body):
		return false
	if not await sell_cargo(contract.ware):
		return false
	note_trip("到港市场拒收",start,cash)
	return false

func gather_and_sell() -> bool:
	var start: int = world.day
	var cash: int = world.active().wallet
	var ship: Dictionary = world.ride()
	var system_id: int = ship.system
	if world.systems[system_id].ore == 0:
		var nearest := INF
		for index in world.systems.size():
			var candidate: Dictionary = world.systems[index]
			if candidate.seen and candidate.ore > 0 and not candidate.get("pirate",false) and world.distance(ship.system,index) < nearest:
				system_id = index
				nearest = world.distance(ship.system,index)
	if world.systems[system_id].ore == 0:
		for index in world.systems.size():
			var candidate: Dictionary = world.systems[index]
			if candidate.ore > 0 and not candidate.get("pirate",false):
				system_id = index
				break
	var region: Dictionary = world.systems[system_id]
	var mine_step := maxi(1,int(Hulls.MODELS[ship.kind].mine))
	var per_pull_fuel := maxf(2.0,float(mine_step) * 0.25)
	var pulls := maxi(1,ceili(float(mini(world.cargo_free(ship),int(region.ore))) / float(mine_step)))
	var mining_fuel := float(pulls) * per_pull_fuel
	var return_reserve := min_buyer_fuel(ship,system_id) + 1.0
	if not await ensure_fuel(minf(95.0,game.navigation_fuel(ship,system_id) + mining_fuel + return_reserve)):
		return false
	if not game.navigate_to_field(system_id):
		return false
	if not sail(func(): return ship.system == system_id and ship.dock == 0 and not ship.layer and Vector2(ship.pos).distance_to(region.field) < 85.0):
		return false
	while world.cargo_free(ship) > 0 and region.ore > 0:
		var next_moved := mini(mine_step,mini(world.cargo_free(ship),int(region.ore)))
		var next_cost := maxf(2.0,float(next_moved) * 0.25)
		if float(ship.fuel) - next_cost < return_reserve and int(ship.cargo[0]) > 0:
			break
		var old_qty: int = ship.cargo[0]
		game.flight.mine_field()
		if ship.cargo[0] == old_qty:
			break
	var best := 0
	var best_rate := 0.0
	for port: Dictionary in world.ports.values():
		if port.build > 0 or not Economy.allowed(world,ship,port):
			continue
		if game.navigation_fuel(ship,port.system) > ship.fuel:
			continue
		var quote := Economy.trade_quote(world,port,0,-int(ship.cargo[0]))
		if quote.x <= 0:
			continue
		var local_trip := Economy.trip_plan(world,ship,ship.system,ship.pos,false,port)
		if local_trip.is_empty():
			continue
		var rate := float(quote.y) / (8.0 + int(local_trip.days))
		if rate > best_rate:
			best = port.id
			best_rate = rate
	if not check(best > 0,"found a buyer for mined ore") or not dock_at(best) or not await sell_cargo(0):
		return false
	note_trip("采矿销售",start,cash)
	return true

func port_best_offer(station: Dictionary) -> Dictionary:
	var best := {}
	for kind in station.hulls.size():
		if station.hulls[kind] <= 0 or not Hulls.model_limit(station,kind) or Hulls.MODELS[kind].cargo < 8:
			continue
		var price := int(Economy.ship_quote(station,kind).price)
		if best.is_empty() or price < best.price:
			best = {"kind":kind,"price":price}
	for item: Dictionary in station.get("used_hulls",[]):
		var kind := Economy.used_ship_kind(item)
		if Hulls.MODELS[kind].cargo >= 8 and (best.is_empty() or item.price < best.price):
			best = item
	return best

func yard_offer() -> Dictionary:
	if not await click("船坞",game.dock_view.stage) or not await click("二手船",game.dock_view.stage):
		return {}
	return port_best_offer(world.ports[world.ride().dock])

func find_affordable_yard(wallet: int) -> int:
	var ship: Dictionary = world.ride()
	var best_port := 0
	var best_dist := INF
	for port: Dictionary in world.ports.values():
		if port.id == ship.dock or port.build > 0 or not Economy.allowed(world,ship,port):
			continue
		var offer := port_best_offer(port)
		if offer.is_empty():
			continue
		var fuel_need: float = game.navigation_fuel(ship,port.system)
		var refuel_cost := maxi(0,ceili(fuel_need - float(ship.fuel)))
		if wallet < int(offer.price) + 85 + 240 + refuel_cost:
			continue
		var dist: float = world.distance(ship.system,port.system)
		if dist < best_dist:
			best_dist = dist
			best_port = port.id
	return best_port

func buy_and_hire(item: Dictionary) -> int:
	var cash: int = world.active().wallet
	if item.has("id"):
		if not await click("UsedListing%d" % int(item.id),game.dock_view.stage):
			return 0
		var dialogs: Array = game.find_children("*","ConfirmationDialog",true,false)
		if not check(not dialogs.is_empty(),"used purchase confirmation"):
			return 0
		var dialog: ConfirmationDialog = dialogs.back()
		if not await press(dialog.get_ok_button(),"确认购买"):
			return 0
	else:
		if not await click("新船",game.dock_view.stage):
			return 0
		if game.dock_view.model_id != item.kind and not await click("NewHull%d" % int(item.kind),game.dock_view.stage):
			return 0
		if not await click("购买并登记到本站",game.dock_view.stage):
			return 0
	var ship_id: int = game.dock_view.last_bought_ship_id
	if not check(ship_id > 0 and world.active().wallet == cash-item.price and world.ships[ship_id].owner == world.player,"purchased private ship"):
		return 0
	report.purchase = {"day":world.day,"price":item.price,"ship":ship_id,"hull":world.ships[ship_id].kind,"wallet":world.active().wallet}
	if not await click("给这艘船派活"):
		return 0
	if scenario == SEEDS[0]:
		if not await save_reload("uncrewed") or not check(world.ships[ship_id].captain == 0 and world.ships[ship_id].owner == world.player,"new ship awaiting a captain survives reload"):
			return 0
		if not await click("资产"):
			return 0
		if game.hud.selected_ship_id != ship_id and not await click("CommandShip%d" % ship_id):
			return 0
	var hire := find_button(game.body,"雇佣并自动贸易")
	if hire == null:
		hire = find_button(game.body,"外派副官并贸易")
	if not await press(hire,"派任贸易船长") or not check(world.ships[ship_id].captain > 0 and world.ships[ship_id].job.get("automatic",false),"autonomous trader assigned"):
		return 0
	return ship_id

func await_first_trade(id: int) -> bool:
	var in_transit_tested := false
	var start: int = world.day
	game.set_speed(5)
	for _step in 700:
		if world.day >= start+560 or world.succession:
			break
		var ship: Dictionary = world.ships.get(id,{})
		if ship.is_empty():
			return check(false,"private ship was lost before payment")
		var book: Dictionary = ship.get("first_profitable_trade",{})
		if not book.is_empty():
			report.profit = book
			game.set_speed(0)
			if not await click("资产"):
				return false
			var has_receipt := false
			for label: Label in game.body.find_children("*","Label",true,false):
				if label.is_visible_in_tree() and ("#%d " % id) in label.text and ("本单毛利 ¢%d" % book.profit) in label.text:
					has_receipt = true
					break
			if not check(has_receipt,"private ship receipt shown with matching profit in the assets panel"):
				return false
			return check(book.owner == world.player and book.ship == id and book.quantity == book.sold and book.profit == book.sales+book.subsidy-book.purchase-book.fuel_cost and book.profit > 0 and (scenario != SEEDS[0] or in_transit_tested),"verified first commercial profit")
		var active: Dictionary = ship.job.get("trade_book",{})
		if scenario == SEEDS[0] and not in_transit_tested and active.get("quantity",0) > 0 and not ship.travel.is_empty():
			var manifest := active.duplicate(true)
			if not await save_reload("carrier-transit") or not check(world.ships[id].job.get("trade_book",{}) == manifest,"preserved operating ship invoice and route"):
				return false
			in_transit_tested = true
			game.set_speed(5)
		if world.attention:
			game.set_speed(5)
		game.flight.step(1.0/45.0)
	return check(false,"private trader did not profit; status " + str(world.ships[id].job))

func growth() -> bool:
	game = Game.instantiate()
	game.test_profile = true
	game.mobile_play = mobile
	root.add_child(game)
	game.show_title()
	game.set_physics_process(false)
	world = game.world
	if not await click("新航程"):
		return false
	if not check(is_instance_valid(game.creator.get("seed",null)),"creator opens from title"):
		return false
	game.creator.seed.text = scenario
	game.creator.systems.value = 12
	game.creator.factions.value = 3
	if not await click("启航") or not check(game.playing and world.core_count == 12 and world.ride().has("charter"),"ordinary charter start"):
		return false
	if not await first_voyage():
		return false
	var finished_freight := await paid_freight()
	if failed:
		return false
	report.freight = finished_freight
	var deposit := int(Economy.charter_quote(world,world.ride().id).deposit)
	for leg in 40:
		var item := await yard_offer()
		if failed:
			return false
		if item.is_empty() or world.active().wallet < item.price+85+240:
			var yard_port := find_affordable_yard(world.active().wallet)
			if yard_port > 0:
				var need_fuel: float = game.navigation_fuel(world.ride(),world.ports[yard_port].system) + 1.0
				if await ensure_fuel(need_fuel) and dock_at(yard_port):
					item = await yard_offer()
					if failed:
						return false
		if not item.is_empty() and world.active().wallet >= item.price+85+240:
			report.affordable_day = world.day
			var hired := await buy_and_hire(item)
			return hired > 0 and await await_first_trade(hired)
		if not report.has("deposit_day") and world.active().wallet >= deposit:
			report.deposit_day = int(world.day)
		if world.ride().dock != 0 and await paid_freight():
			continue
		if failed:
			return false
		if not await gather_and_sell():
			return false
	return check(false,"no affordable fleet ship after income trips")

func run() -> void:
	var seeds := SEEDS.duplicate()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--growth-seed="):
			seeds = [arg.trim_prefix("--growth-seed=")]
		if arg == "--mobile":
			mobile = true
	mobile = mobile or OS.has_feature("android")
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1280,800) if mobile else Vector2i(1440,900)
	for value in seeds:
		scenario = value
		report = {"seed":scenario,"mobile":mobile,"trips":[]}
		var ok := await growth()
		print("CAPTAIN_GROWTH ",JSON.stringify(report))
		game.free()
		world = null
		if not ok or failed:
			quit(1)
			return
	print("Captain progression passed ",seeds.size()," seed(s), ",checks," checks")
	quit()
