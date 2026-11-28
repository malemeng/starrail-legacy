extends RefCounted

const Industry = preload("res://scripts/economy/industry.gd")
const StationData = preload("res://scripts/models/station_data.gd")

const TIMEOUT_TRUST_PENALTY := -3

static func _hold_id(order: Dictionary) -> int:
	return int(order.get("hold_id",0))

static func _deadline_days(order: Dictionary) -> int:
	return int(order.get("days",10)) * 2 + 45

static func _reserve(world, order: Dictionary) -> void:
	var target_id := int(order.get("target",0))
	var receiver: Dictionary = world.ports.get(target_id,{})
	if receiver.is_empty():
		return
	var hold_id: int = world.uid()
	var ware := int(order.get("ware",Industry.Ware.ORE))
	var units := int(order.get("quantity",8))
	var fee := int(order.get("fee",0))
	var deadline: int = world.day + _deadline_days(order)
	var quote := Industry.lot_invoice(receiver,ware,units,false,world.active().origin)
	var hold_amount: int = mini(int(world.Treasury.available(receiver)),int(quote.base) + fee)
	order.hold_id = hold_id
	order.hold_amount = hold_amount
	order.deadline = deadline
	if hold_amount > 0:
		receiver.cash_holds[hold_id] = hold_amount
	Industry.station_data(receiver).reserve(StationData.Booking.INBOUND,hold_id,ware,units,deadline)

static func _release(world, order: Dictionary) -> void:
	var hold_id := _hold_id(order)
	if hold_id <= 0:
		return
	var receiver: Dictionary = world.ports.get(order.get("target",0),{})
	if receiver.is_empty():
		return
	receiver.cash_holds.erase(hold_id)
	Industry.station_data(receiver).release(StationData.Booking.INBOUND,hold_id)

static func _store_remaining(world, remaining: Array) -> void:
	if remaining.is_empty():
		world.contracts.erase(world.player)
		return
	var next_main: Dictionary = remaining[0].duplicate()
	next_main.erase("stacked")
	if remaining.size() > 1:
		next_main.stacked = []
		for i in range(1,remaining.size()):
			var extra: Dictionary = remaining[i].duplicate()
			extra.erase("stacked")
			next_main.stacked.append(extra)
	world.contracts[world.player] = next_main

static func cancel(world) -> bool:
	if not world.contracts.has(world.player):
		return false
	for order: Dictionary in active_list(world):
		_release(world,order)
	world.contracts.erase(world.player)
	return true

static func daily(world) -> void:
	var list := active_list(world)
	if list.is_empty():
		return
	var remaining := []
	var changed := false
	for order: Dictionary in list:
		var target: Dictionary = world.ports.get(int(order.get("target",0)),{})
		var deadline := int(order.get("deadline",-1))
		if target.is_empty():
			_release(world,order)
			changed = true
			continue
		if deadline >= 0 and world.day > deadline:
			_release(world,order)
			world.change_faction_trust(int(target.flag),world.player,TIMEOUT_TRUST_PENALTY,"货运委托超时违约")
			world.event("【委托超时】发往 %s 的 %s 货运委托已逾期取消，专款与仓位已释放（势力信任 %d）。" % [
				target.name,world.WARES[int(order.get("ware",0))],TIMEOUT_TRUST_PENALTY])
			changed = true
			continue
		remaining.append(order)
	if changed:
		_store_remaining(world,remaining)

static func at_market(world, ship: Dictionary, port: Dictionary) -> bool:
	return not ship.is_empty() and ship.dock == port.id and ship.system == port.system and not ship.layer and world.active().loc == port.id and port.build == 0 and not port.get("blockaded",false) and world.Economy.allowed(world,ship,port)

static func active_list(world) -> Array:
	var contract: Dictionary = world.contracts.get(world.player,{})
	if contract.get("type",-1) != 0:
		return []
	var list := [contract]
	for extra in contract.get("stacked",[]):
		if extra is Dictionary and int(extra.get("type",-1)) == 0:
			list.append(extra)
	return list

static func max_stacked() -> int:
	return maxi(1,int(Industry.RULES.freight_notices.get("max_stacked",2)))

static func can_stack(world) -> bool:
	var contract: Dictionary = world.contracts.get(world.player,{})
	if contract.is_empty():
		return true
	if int(contract.get("type",-1)) != 0:
		return false
	return active_list(world).size() < max_stacked()

static func target_lot_size(world, ship: Dictionary, free_cap: int = -1) -> int:
	var rules: Dictionary = Industry.RULES.freight_notices
	var min_lot := int(rules.get("lot_size",8))
	var max_lot := int(rules.get("max_lot_size",min_lot))
	var frac := float(rules.get("cargo_fraction",0.55))
	var cargo_cap := int(world.HULL_CARGO[ship.kind]) if not ship.is_empty() else min_lot
	var desired := clampi(roundi(float(cargo_cap) * frac),min_lot,max_lot)
	if free_cap >= 0:
		desired = clampi(mini(desired,free_cap),min_lot,max_lot)
	return mini(desired,maxi(min_lot,cargo_cap))

static func _same_order(a: Dictionary, b: Dictionary) -> bool:
	for key: String in ["type","source","target","ware","quantity","fee","estimate","jumps","days"]:
		if int(a.get(key,-1)) != int(b.get(key,-2)):
			return false
	return true

## Returns ranked public procurement notices suitable for the player's ship.
## When the player already holds a freight notice, only same-direction stackable offers are returned.
static func offers(world, source: Dictionary) -> Array:
	var ship: Dictionary = world.ride()
	if not at_market(world,ship,source):
		return []
	var existing := active_list(world)
	if not world.contracts.get(world.player,{}).is_empty() and existing.is_empty():
		return []
	if existing.size() >= max_stacked():
		return []
	var rules: Dictionary = Industry.RULES.freight_notices
	var reserved_cargo := {}
	var reserved_free := 0
	for order: Dictionary in existing:
		var ow := int(order.get("ware",0))
		var oq := int(order.get("quantity",0))
		reserved_cargo[ow] = int(reserved_cargo.get(ow,0)) + oq
		reserved_free += maxi(0,oq - int(ship.cargo[ow]))
	var avail_free := maxi(0,world.cargo_free(ship) - reserved_free)
	var units := target_lot_size(world,ship,avail_free if not existing.is_empty() else -1)
	var supplies := {}
	for ware: int in source.exports:
		var usable_onboard := maxi(0,int(ship.cargo[ware]) - int(reserved_cargo.get(ware,0)))
		var missing := maxi(0,units - usable_onboard)
		if Industry.available(source,ware) < missing or avail_free < missing:
			continue
		var quote := Industry.lot_quote(source,ware,units,true,world.active().origin)
		var cash_needed := quote.y if missing == units else Industry.lot_quote(source,ware,missing,true,world.active().origin).y
		if cash_needed <= world.Economy.player_funds(world,ship):
			supplies[ware] = {"cost":quote.y,"cash_needed":cash_needed}
	if supplies.is_empty():
		return []
	var carrier := ship.duplicate()
	carrier.job = {"kind":"贸易"}
	var excluded: Array = world.Economy.MerchantSecurity.exclusions(world,carrier)
	var area: Dictionary = world.Economy.reachable_systems(world,source.system,int(rules.search_jumps),excluded)
	var required_system := -1
	var required_target := 0
	if not existing.is_empty():
		required_target = int(existing[0].get("target",0))
		var primary_port: Dictionary = world.ports.get(required_target,{})
		if primary_port.is_empty():
			return []
		required_system = int(primary_port.system)
	var candidates := []
	for receiver: Dictionary in world.ports.values():
		if receiver.id == source.id or receiver.build > 0 or receiver.get("blockaded",false) or receiver.system in excluded or not area.has(receiver.system):
			continue
		if required_system >= 0 and int(receiver.system) != required_system:
			continue
		if world.Economy.forbidden(ship,receiver) or not world.Economy.allowed(world,ship,receiver):
			continue
		var trip: Dictionary = world.Economy.trip_plan(world,carrier,source.system,source.pos,false,receiver,0,false,area)
		if trip.is_empty() or trip.fuel > 100.0:
			continue
		for ware: int in supplies:
			var dup := false
			for order: Dictionary in existing:
				if int(order.get("target",0)) == receiver.id and int(order.get("ware",-1)) == ware:
					dup = true
					break
			if dup:
				continue
			if ware not in receiver.imports or Industry.space(receiver,ware) < units:
				continue
			var target := Industry.stock_target(ware)
			var incoming := 0
			for booking: Dictionary in receiver.inbound.values():
				if booking.ware == ware:
					incoming += int(booking.qty)
			var deficit := target - int(receiver.stock[ware]) - incoming
			if deficit < units:
				continue
			var quote := Industry.lot_invoice(receiver,ware,units,false)
			var jumps := maxi(1,int(trip.route.size()))
			var fee := ceili(float(trip.fuel)) + roundi(units * float(Industry.BASE[ware]) * float(rules.handling_fraction)) + roundi(units * jumps * float(rules.get("haulage_per_unit_jump",3.0)))
			var carried_fuel := maxi(0,int(ship.cargo[Industry.Ware.FUEL]) - (units if ware == Industry.Ware.FUEL else 0))
			var refuel := maxi(0,ceili(float(trip.fuel)-float(ship.fuel))-carried_fuel)
			var fuel_supply := Industry.available(source,Industry.Ware.FUEL)
			if ware == Industry.Ware.FUEL:
				fuel_supply -= maxi(0,units-maxi(0,int(ship.cargo[ware])-int(reserved_cargo.get(ware,0))))
			if refuel > fuel_supply or refuel + supplies[ware].cash_needed > world.Economy.player_funds(world,ship):
				continue
			if quote.total <= supplies[ware].cost or Industry.Treasury.available(receiver) < quote.base + fee:
				continue
			var need := deficit / target
			candidates.append({
				"need":need,
				"same_port":1 if receiver.id == required_target else 0,
				"notice":{"type":0,"source":source.id,"target":receiver.id,"ware":ware,"quantity":units,
					"fee":fee,"estimate":quote.total,"jumps":trip.route.size(),"days":trip.days}
			})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.same_port) != int(b.same_port):
			return int(a.same_port) > int(b.same_port)
		if not is_equal_approx(float(a.need),float(b.need)):
			return float(a.need) > float(b.need)
		return int(a.notice.days) < int(b.notice.days))
	var result := []
	for item: Dictionary in candidates:
		result.append(item.notice)
	return result

## A public procurement notice quotes goods at the receiving market and a fixed haulage fee.
static func offer(world, source: Dictionary) -> Dictionary:
	var list := offers(world,source)
	return list[0] if not list.is_empty() else {}

static func accept(world, notice: Dictionary) -> bool:
	if notice.is_empty() or not can_stack(world):
		return false
	var source: Dictionary = world.ports.get(notice.source,{})
	if source.is_empty():
		return false
	var available := offers(world,source)
	var matched := false
	for item: Dictionary in available:
		if _same_order(item,notice):
			matched = true
			break
	if not matched:
		return false
	var signed := notice.duplicate()
	_reserve(world,signed)
	if not world.contracts.has(world.player):
		world.contracts[world.player] = signed
		return true
	var main: Dictionary = world.contracts[world.player]
	if not main.has("stacked"):
		main.stacked = []
	main.stacked.append(signed)
	return true

static func _check_single(world, receiver: Dictionary, contract: Dictionary) -> Dictionary:
	var target: Dictionary = world.ports.get(contract.get("target",0),{})
	if target.is_empty():
		return {"ok":false,"reason":"收货港已不存在，可在货栈取消委托。"}
	var ship: Dictionary = world.ride()
	if ship.is_empty():
		return {"ok":false,"reason":"请先登上一艘能运货的旗舰。"}
	if receiver.get("id",0) != target.id or ship.dock != target.id or ship.system != target.system or ship.layer or world.active().loc != target.id:
		return {"ok":false,"reason":"请停靠%s，在货栈交货。" % target.name}
	if target.get("blockaded",false) or target.get("coalition_blockade",false):
		return {"ok":false,"reason":"收货港正遭封锁，解除封锁后可交货。"}
	if target.build != 0 or not world.Economy.allowed(world,ship,target):
		return {"ok":false,"reason":"收货港当前不允许本舰进入公开市场。"}
	if world.Economy.forbidden(ship,target):
		return {"ok":false,"reason":"本舰的贸易限制阻止交货，请先调整经营规则。"}
	var ware := int(contract.get("ware",Industry.Ware.ORE))
	var units := int(contract.get("quantity",8))
	var fee := int(contract.get("fee",0))
	if int(ship.cargo[ware]) < units:
		return {"ok":false,"reason":"还缺 %d 单位%s，补齐后可交货。" % [units-int(ship.cargo[ware]), world.WARES[ware]]}
	var hold_id := _hold_id(contract)
	var space := Industry.space(target,ware,hold_id)
	if space < units:
		return {"ok":false,"reason":"收货港仓容还差 %d 单位，腾出仓位后可交货。" % (units-space)}
	if target.get("landing_only",false) or ware not in range(world.WARES.size()) or ware == Industry.Ware.LUXURY:
		return {"ok":false,"reason":"收货港不能在公开市场收购这批货。"}
	var full_invoice: Dictionary = Industry.lot_invoice(target,ware,units,false,world.active().origin)
	if int(full_invoice.units) != units:
		return {"ok":false,"reason":"收货港不能在公开市场收购这批货。"}
	var full_cost := int(full_invoice.base)
	var avail_cash := int(world.Treasury.available(target,hold_id))
	if avail_cash >= full_cost + fee:
		return {"ok":true,"reason":"","invoice":full_invoice,"fee":fee}
	var hold_amount := int(contract.get("hold_amount",0))
	if hold_id > 0 and hold_amount > 0 and avail_cash >= hold_amount:
		var fee_paid := mini(fee,avail_cash)
		var capped_base := maxi(0,avail_cash - fee_paid)
		var capped_tax := roundi(float(capped_base) * Industry.tariff_rate(target,false))
		var capped_invoice := {"units":units,"base":capped_base,"tax":capped_tax,"total":capped_base - capped_tax,"capped":true}
		return {"ok":true,"reason":"","invoice":capped_invoice,"fee":fee_paid}
	var shortfall := full_cost + fee - avail_cash
	return {"ok":false,"reason":"收货港资金还差 ¢%d，到账后可交货。" % shortfall}

static func delivery_check(world, receiver: Dictionary) -> Dictionary:
	var list := active_list(world)
	if list.is_empty():
		return {"ok":false,"reason":"当前没有待交付的运输委托。"}
	if list.size() == 1:
		return _check_single(world,receiver,list[0])
	var here := []
	for i in list.size():
		if int(list[i].get("target",0)) == receiver.get("id",0):
			here.append(i)
	if here.is_empty():
		return _check_single(world,receiver,list[0])
	var ready := []
	var first_invoice := {}
	var last_error := ""
	for idx: int in here:
		var res := _check_single(world,receiver,list[idx])
		if res.ok:
			ready.append(idx)
			if first_invoice.is_empty():
				first_invoice = res.invoice
		else:
			last_error = res.reason
	if ready.is_empty():
		return {"ok":false,"reason":last_error}
	return {"ok":true,"reason":"","invoice":first_invoice,"ready":ready}

static func deliver(world, receiver: Dictionary) -> int:
	var list := active_list(world)
	if list.is_empty():
		return 0
	var ship: Dictionary = world.ride()
	var character: Dictionary = world.active()
	var total_paid := 0
	var remaining := []
	for order: Dictionary in list:
		var checked := _check_single(world,receiver,order)
		if not checked.ok:
			remaining.append(order)
			continue
		var ware := int(order.get("ware",Industry.Ware.ORE))
		var units := int(order.get("quantity",8))
		var hold_id := _hold_id(order)
		var invoice: Dictionary = checked.invoice
		var fee_paid := int(checked.get("fee",int(order.get("fee",0))))
		var moved := Industry.station_data(receiver).deposit(ware,units,hold_id)
		if moved != units:
			remaining.append(order)
			continue
		ship.cargo[ware] -= units
		world.Economy.player_pay(world,ship,int(invoice.total),"货物销售")
		world.Treasury.market(world,receiver,-int(invoice.base),hold_id)
		world.Economy.remit_goods_tax(world,receiver.tariff_flag,int(invoice.tax))
		world.chart(receiver.id)
		world.Economy.Diagnostics.transfer(world,ship,"销售 " + world.WARES[ware],receiver.name,int(invoice.total),units,int(invoice.tax),receiver.tariff_flag,world.player if world.Economy.personal_operator(ship) else 0)
		world.combat_event("trade",receiver.pos,receiver.system)
		world.trade_event(false,character.id)
		if fee_paid > 0:
			world.Treasury.post(world,receiver,-fee_paid,"货运委托",true,hold_id)
			world.Economy.player_pay(world,ship,fee_paid,"货运委托")
		_release(world,order)
		world.market_updated.emit(receiver.id,ware,false)
		world.change_faction_trust(receiver.flag,world.player,4,"完成 %s 的货运委托" % receiver.name)
		total_paid += int(invoice.total) + fee_paid
	if total_paid <= 0:
		return 0
	_store_remaining(world,remaining)
	return total_paid
