extends SceneTree

const Game = preload("res://game.tscn")
const Agent = preload("res://agent_bridge.gd")
const Hulls = preload("res://hull_catalog.gd")
const Economy = preload("res://economy.gd")
const Market = preload("res://scripts/ui/refit_market.gd")
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ",label)

func _initialize() -> void:
	run.call_deferred()

func find_button(parent: Node, caption: String) -> Button:
	for button: Button in parent.find_children("*", "Button", true, false):
		if button.text == caption and button.is_visible_in_tree():
			return button
	return null

func check_command_handoff(game, id: int) -> void:
	game.hud.asset_filter = "away"
	game.hud.report_open = true
	game.hud.diagnostics_open = true
	game.hud.equity.mode = "company"
	if not game.side_collapsed:
		game.toggle_side_panel()
	var dispatch := find_button(game.dock_view.stage, "给这艘船派活")
	check(dispatch != null, "the purchase receipt offers to dispatch this ship")
	if dispatch == null:
		return
	dispatch.pressed.emit()
	check(game.tab == "资产" and not game.side_collapsed and game.hud.selected_ship_id == id and game.body.find_child("CommandShip%d" % id,true,false) != null, "purchase opens the exact ship despite a stale asset filter and subpage")

func test_ship_market(game, port: Dictionary, kind: int) -> void:
	var world = game.world
	world.active().wallet = 100000
	port.treasury = 100000
	port.hulls[kind] = 1
	game.dock_view.model_id = kind
	game.dock_view.open_section("yard")
	var stage: Control = game.dock_view.stage
	var purchase := find_button(stage, "购买并登记到本站")
	check(purchase != null and not purchase.disabled, "new ship can be bought from graphical yard")
	if purchase == null:
		return
	purchase.pressed.emit()
	var id: int = game.dock_view.last_bought_ship_id
	check(id != 0 and world.ships.has(id), "new ship is delivered to the dock")
	if not world.ships.has(id):
		return
	var ship: Dictionary = world.ships[id]
	check_command_handoff(game, id)
	game.dock_view.open_section("yard")
	var base := Hulls.capacity(ship)
	check(Economy.plug_in(world, port.id, id, "buffer", "install") and Hulls.capacity(ship) > base, "fitting a plugin changes the actual ship stats")
	var intact_quote := Economy.used_ship_sale_quote(world, id, port.id)
	ship.hp *= 0.55
	var damaged_hp: float = ship.hp
	check(Economy.used_ship_sale_quote(world, id, port.id) < intact_quote, "hull damage reduces the trade-in quote")
	var sale_tab := find_button(stage, "出售舰船")
	sale_tab.pressed.emit()
	var sale: Button
	for button: Button in stage.find_children("*", "Button", true, false):
		if button.text == "出售…" and button.is_visible_in_tree() and not button.disabled:
			sale = button
			break
	check(sale != null and Economy.used_ship_sale_quote(world, world.ride().id, port.id) == 0, "sale offers uncrewed ship and protects the flagship")
	if sale == null:
		return
	sale.pressed.emit()
	var dialog: ConfirmationDialog = game.find_children("*", "ConfirmationDialog", true, false).back()
	dialog.confirmed.emit()
	check(not world.ships.has(id), "confirmed sale removes the ship from player assets")
	var listing: Dictionary = port.used_hulls.back()
	var old_wallet: int = world.active().wallet
	check(Economy.buy_used_ship(world, world.player, port.id, listing.id, listing.price + 1) == 0 and world.active().wallet == old_wallet,
		"stale used ship purchase has no side effects")
	var used_tab := find_button(stage, "二手船")
	used_tab.pressed.emit()
	check(find_button(stage, "购买二手船") != null and port.used_hulls.size() >= 2, "used tab lists player sale plus dealer stock")
	var review: Button = stage.find_child("UsedListing%d" % listing.id, true, false)
	review.pressed.emit()
	var review_dialog: ConfirmationDialog = game.find_children("*", "ConfirmationDialog", true, false).back()
	var repair_cost := Economy.used_plugin_repair_cost(kind, listing) + Economy.used_hull_repair_cost(kind, listing)
	check(world.active().wallet == old_wallet and review_dialog.dialog_text.contains("¢%d" % (listing.price + repair_cost)), "purchase review shows the actual total without settling")
	review_dialog.confirmed.emit()
	var bought: int = game.dock_view.last_bought_ship_id
	check(bought != 0 and world.ships[bought].plugins.values().has(true), "used ship preserves a damaged plugin")
	if bought == 0:
		return
	var used_ship: Dictionary = world.ships[bought]
	check_command_handoff(game, bought)
	var books: Dictionary = Economy.Diagnostics.snapshot(world,bought).books
	check(books.lines.get("购舰",{}).get("expense") == listing.price,"used purchase appears on this ship's account at the confirmed price")
	check(is_equal_approx(used_ship.hp, damaged_hp) and world.active().wallet == old_wallet - listing.price, "purchase preserves hull damage and charges exactly the confirmed price")
	var fault: String = used_ship.plugins.find_key(true)
	check(Economy.plug_in(world, port.id, bought, fault, "repair") and not used_ship.plugins[fault], "shipyard repairs a damaged plugin")
	var saved := preload("res://world.gd").new()
	check(saved.load_state(world.snapshot()) and saved.ships[bought].plugins == used_ship.plugins, "repaired plugins survive save and load")
	var funds: int = world.active().wallet
	world.active().wallet = 54
	game.hud.command_ship(bought)
	var gap_visible: bool = game.body.find_children("*","Label",true,false).any(func(label): return label.text.contains("招募新船长还差 ¢1"))
	check(gap_visible and not Economy.hire_remote_captain(world,bought,"自动贸易") and used_ship.captain == 0 and world.active().wallet == 54, "ship short of hiring cash remains available and shows the gap")
	world.active().wallet = funds
	game.hud.command_ship(bought)
	var remote := find_button(game.body, "外派副官并贸易 (¢85)")
	check(remote != null and not remote.disabled, "restoring funds enables remote dispatch")
	if remote != null:
		remote.pressed.emit()
		check(used_ship.captain > 0 and used_ship.job.get("automatic",false) and used_ship.job.kind == "贸易" and world.active().wallet == funds-85 and not Economy.hire_remote_captain(world,bought,"自动贸易"), "remote hire charges once and dispatches a trader")

func run() -> void:
	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	var api := Agent.new()
	api.game = game
	check(api.dispatch("new_game",{"seed":"bench-preview","systems":12,"factions":3}).ok,"new game")
	game.tab = "港口"
	game.dock_view.mode = "refit"
	game.refresh()
	await process_frame
	var world = game.world
	var vessel: Dictionary = world.ride()
	var port: Dictionary = world.ports[vessel.dock]
	var old: String = vessel.fit.weapons[0]
	var outpost := {"id":port.id,"module":Economy.Industry.Module.MINE,"modules":[Economy.Industry.Module.MINE],"build":0}
	check("lance" not in Economy.station_weapons(world,outpost),"ordinary mine uses light catalog")
	check("pulse_08" in Economy.station_weapons(world,outpost) and "lance_04" not in Economy.station_weapons(world,outpost),"ordinary mine stocks a light laser")
	outpost.modules.append(Economy.Industry.Module.YARD)
	check("lance" in Economy.station_weapons(world,outpost),"adding a shipyard unlocks heavy public weapons")
	check("lance_04" in Economy.station_weapons(world,outpost),"shipyard stocks a heavy laser")
	var request := {"slot":0,"weapon":""}
	var wallet: int = world.active().wallet
	var quote: Dictionary = api.dispatch("refit_quote",request).result
	check(quote.ok and quote.before.dps > 0 and quote.after.dps == 0 and quote.net < 0,"trade-in quote with weapon performance")
	check(world.active().wallet == wallet and vessel.fit.weapons[0] == old,"preview has no side effects")
	var store: Market = game.body.find_child("WeaponChoices",true,false).get_parent()
	var blueprint = game.dock_view.blueprint
	var motion := InputEventMouseMotion.new()
	motion.position = blueprint.mount_point(2)
	blueprint._gui_input(motion)
	check(blueprint.hovered == 2 and store.slot == 2 and game.dock_view.slot_index == 0,"hover previews real mount without changing selection")
	blueprint.mouse_exited.emit()
	check(store.slot == 0 and blueprint.hovered == -1,"leaving the blueprint restores the selected slot")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = blueprint.mount_point(2)
	blueprint._gui_input(click)
	check(game.dock_view.slot_index == 2 and game.dock_view.blueprint.active == 2,"click selects the visible mount and its fire group")
	await process_frame
	blueprint = game.dock_view.blueprint
	click.position = blueprint.mount_point(0)
	blueprint._gui_input(click)
	store = game.body.find_child("WeaponChoices",true,false).get_parent()
	check(store.comparison.get_child_count() == 30 and store.comparison.get_child(3).text == "伤害类型" and store.comparison.get_child(6).text == "对盾倍率" and store.comparison.get_child(9).text == "对甲倍率","compare damage roles alongside existing weapon metrics")
	store.choices.select(store.ids.find(""))
	store.choices.item_selected.emit(store.choices.selected)
	store.install.pressed.emit()
	check(vessel.fit.weapons[0] == "" and world.active().wallet == wallet-quote.net,"UI trades in gun at quoted price")
	check(Hulls.fitting_cost(vessel.kind,vessel.fit) == quote.used_op,"quote OP matches installed loadout")
	request.weapon = old
	var stock: Array = port.stock
	var ware := Economy.Industry.Ware.ORDNANCE
	var available: int = stock[ware]
	var buy: Dictionary = api.dispatch("refit_quote",request).result
	check(buy.ok and buy.free_op == Hulls.COMBAT[vessel.kind].op-buy.used_op,"reverse quote")
	stock[ware] = 0
	store = game.body.find_child("WeaponChoices",true,false).get_parent()
	store.choices.select(store.ids.find(old))
	store.choices.item_selected.emit(store.choices.selected)
	world.market_updated.emit(port.id,ware,false)
	check(store.install.disabled,"open refit screen reflects depleted stock")
	stock[ware] = available
	world.market_updated.emit(port.id,ware,false)
	check(not store.install.disabled and store.ids[store.choices.selected] == old,"restock enables the current offer in place")
	stock[ware] = 0
	wallet = world.active().wallet
	check(not api.dispatch("refit_quote",request).result.ok and not api.dispatch("refit_slot",request).ok,"stale quote rechecks public stock before payment")
	check(vessel.fit.weapons[0] == "" and world.active().wallet == wallet and stock[ware] == 0,"rejected purchase is atomic")
	request.black = true
	var black_quote: Dictionary = api.dispatch("refit_quote",request).result
	var suspicion := int(world.active().get("suspicion",0))
	check(black_quote.ok and black_quote.net == Economy.weapon_price(old,true,true) and black_quote.net != buy.net,"black market uses its own material basis and price")
	var sold := api.dispatch("refit_slot",request)
	check(sold.ok and sold.result.free_op == black_quote.free_op and wallet-world.active().wallet == black_quote.net,"black market settles matching quote")
	check(stock[ware] == 0 and world.active().suspicion == suspicion+4,"black market bypasses public ordnance with suspicion cost")
	stock[ware] = available
	check(not Economy.refit_quote(world,port.id,0,"invalid").ok,"unknown weapon rejected")
	check(not Economy.refit_quote(world,port.id,0,"lance").ok,"incompatible size rejected")
	check(not Economy.refit_quote(world,port.id,10000,old).ok,"missing mount rejected")
	var missile := Hulls.weapon_metrics("missile")
	check(is_equal_approx(missile.sustained_dps,Hulls.WEAPONS.missile.damage*Hulls.WEAPONS.missile.ammo_per_sec) and missile.sustained_dps < missile.dps,"magazines limit long-run DPS")
	if "--capture" in OS.get_cmdline_user_args():
		game.refresh()
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OS.get_temp_dir().path_join("starrail-refit-bench.png"))
	test_ship_market(game, port, vessel.kind)
	print("REFIT BENCH ",checks-failures,"/",checks)
	game.queue_free()
	await process_frame
	quit(1 if failures else 0)
