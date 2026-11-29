extends RefCounted

const Relations = preload("res://scripts/campaign/shareholder_relations.gd")
const CapitalView = preload("res://scripts/ui/capital_panel.gd")
const CompanyHub = preload("res://scripts/ui/company_hub_panel.gd")

var mode := ""
var target_id := 0
var inspecting_capital := false
var hub_tab := 0
var report_days := 30
var capital_message := ""
var board_message := ""

func open(game, kind: String, id: int = 0) -> void:
	game.tab = "资产"
	game.hud.report_open = false
	game.hud.diagnostics_open = false
	mode = kind
	target_id = id
	inspecting_capital = false
	hub_tab = 0
	capital_message = ""
	board_message = ""
	game.refresh()

func paint(game, body: Node) -> void:
	var world = game.world
	game.hud.heading(body,"股权与分红")
	var nav = game.hbox(body)
	game.button(nav,"公司股",func(): open(game,"company"),mode != "company")
	game.button(nav,"单站股",func(): open(game,"station"),mode != "station")
	game.button(nav,"返回资产",func(): mode = ""; game.refresh())
	var company := mode == "company"
	var choices := []
	var catalog: Dictionary = world.firms if company else world.ports
	for id: int in catalog:
		if not company:
			var site: Dictionary = catalog[id]
			if not world.StationEquity.listed(world,site):
				continue
		choices.append(id)
	if choices.is_empty():
		game.hud.hint(body,"当前没有可查看的公司。" if company else "尚未发现有可登记股份的空间站或行星港。")
		return
	if target_id not in choices:
		target_id = choices.front()
	var select = game.choice(body,choices.map(func(cid): return str(catalog[cid].get("name", "#%d" % cid))),choices.find(target_id))
	select.clip_text = true
	select.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	select.item_selected.connect(func(index): target_id = choices[index]; capital_message = ""; board_message = ""; game.refresh())
	var id := target_id
	if inspecting_capital and not company:
		game.button(body,"返回股东名册",func(): open(game,mode,id))
		CapitalView.paint(game,body,self,mode,id)
		return
	if company:
		CompanyHub.paint(game,body,self,id)
	else:
		var at_market: bool = world.Equity.at_market(world)
		game.button(body,"进入股票市场",func(): game.open_share_market(mode,id),at_market)
		game.button(body,"联系股东洽谈",func(): game.open_equity_trade(mode,id),at_market)
		if not at_market:
			game.hud.hint(body,"停靠营业港后可进入股票市场、联络股东。")
		game.button(body,"股本、发行与法律",func(): inspecting_capital = true; capital_message = ""; game.refresh())
		var site: Dictionary = world.ports[id]
		var table: Dictionary = world.StationEquity.cap_table(world,site)
		game.title(body,"你的单站股份　%d 股 · 占表决权 %.2f%%" % [table.people.get(world.player,0),100.0*table.people.get(world.player,0)/maxi(1,table.total-table.get("treasury_units",0))],17,game.GOLD)
		var st_sys: int = int(site.get("system", -1))
		var st_sys_name: String = str(world.systems[st_sys].name) if st_sys in range(world.systems.size()) else "未知星系"
		game.hud.hint(body,"%s　参考估值 ¢%d/股　本站运营资金 ¢%d" % [st_sys_name,world.StationEquity.unit_price(site),site.treasury])
		for holder: int in table.people:
			game.hud.hint(body,"%s　直接持有 %d 股" % [world.name_of(holder),table.people[holder]])
			game.button(body,"人物档案",func(): game.hud.dossier.open(game,holder))
		var company_id: int = int(table.get("company", 0))
		if int(table.get("company_units", 0)) > 0 and world.firms.has(company_id):
			var issuer: Dictionary = world.firms[company_id]
			var stake: int = world.active().shares.get(company_id,0)
			game.button(body,"%s　持有本站 %d 股" % [issuer.name,table.company_units],func(): open(game,"company",company_id))
			var outstanding := int(issuer.issued) - int(issuer.treasury_shares)
			var site_outstanding := int(table.total) - int(table.get("treasury_units",0))
			if stake > 0 and outstanding > 0 and site_outstanding > 0:
				var indirect := float(stake)/outstanding * float(table.company_units)/site_outstanding
				game.hud.hint(body,"你另持公司 %d 股，对应本站 %.2f%% 的间接权益。公司派息时到账。" % [stake,100*indirect])
		elif int(site.get("firm", 0)) > 0 and world.firms.has(int(site.firm)):
			var op_firm_id: int = int(site.firm)
			game.button(body,"%s　直辖运营本站" % world.firms[op_firm_id].name,func(): open(game,"company",op_firm_id))
