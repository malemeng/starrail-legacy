extends RefCounted

## Single source of truth for Agent Bridge action metadata, JSON Schemas,
## context-aware filtering, MCP tools/list generation, and structured error hints.

const ERROR_HINTS := {
	"unknown_action": {
		"hint": "调用 describe_actions 查看当前场景下可用的全部动作与参数说明。",
		"suggested_actions": ["describe_actions", "observe"],
	},
	"invalid_request": {
		"hint": "请检查请求 JSON 是否包含合法的 id、action 和 args 对象。",
		"suggested_actions": ["describe_actions"],
	},
	"invalid_arguments": {
		"hint": "参数类型或必填项缺失，可先调用 describe_actions 查询该动作的参数 Schema。",
		"suggested_actions": ["describe_actions"],
	},
	"not_docked": {
		"hint": "该动作需要在港口停靠时执行。请先导航至目标港口并调用 dock。",
		"suggested_actions": ["waypoint", "step", "dock", "navigate_to_station"],
	},
	"docked": {
		"hint": "当前正停靠在港内，请先调用 depart 离港后再执行太空飞行或作战动作。",
		"suggested_actions": ["depart"],
	},
	"cannot_jump": {
		"hint": "跃迁需要位于恒星引力点或目的星系信标附近。请先设定航点并推进到达。",
		"suggested_actions": ["waypoint", "step", "jump"],
	},
	"cheats_disabled": {
		"hint": "玩家未开启「允许 Agent 作弊」，请通过正常经营/任务完成目标。",
		"suggested_actions": ["observe", "freight_offer"],
	},
	"cheats_disabled_by_player": {
		"hint": "玩家未开启「允许 Agent 作弊」，请通过正常经营/任务完成目标。",
		"suggested_actions": ["observe", "freight_offer"],
	},
	"watch_required": {
		"hint": "截图仅在带可视窗口的观战模式下可用。",
		"suggested_actions": ["observe"],
	},
	"no_flagship": {
		"hint": "当前角色未驾驶旗舰（处于驻站或乘船状态），可先调用 pilot_ship 登舰或使用港务/客运指令。",
		"suggested_actions": ["pilot_ship", "board_liner", "observe"],
	},
	"insufficient_credits": {
		"hint": "余额不足，可先变现货物、交付货运委托或通过 station_finance 从空间站划拨资金。",
		"suggested_actions": ["observe", "market_quote", "trade", "station_finance"],
	},
	"station_not_found": {
		"hint": "未找到指定港口 ID，请先通过 observe(scope=['stations','ports']) 查询有效港口 ID。",
		"suggested_actions": ["observe"],
	},
	"not_station_manager": {
		"hint": "当前角色无权管理该空间站，请确认是否为该站业主、受雇站长或所属公司董事长。",
		"suggested_actions": ["observe", "apply_manager"],
	},
	"max_station_level": {
		"hint": "该空间站已达到最高等级，无法继续升级。",
		"suggested_actions": ["station_catalog", "observe"],
	},
	"already_upgrading": {
		"hint": "该空间站正在扩建或升级施工中，请推进时间等待完工。",
		"suggested_actions": ["wait", "step", "observe"],
	},
	"invalid_actor": {
		"hint": "当前竞技场绑定角色 ID 无效或不存在。",
		"suggested_actions": ["observe"],
	},
	"actor_dead": {
		"hint": "当前竞技场绑定角色已阵亡或去世，无法继续执行指令。",
		"suggested_actions": ["observe"],
	},
	"arena_action_forbidden": {
		"hint": "竞技场绑定角色仅可执行所属角色范围内的经营与航行指令。",
		"suggested_actions": ["describe_actions", "observe"],
	},
}

var _entries: Dictionary = {} # action_name -> spec Dictionary
var _order: Array[String] = []

func _init() -> void:
	_register_builtin_schemas()

func register(spec: Dictionary) -> void:
	var action_name := String(spec.get("name", ""))
	if action_name.is_empty():
		return
	var entry := {
		"name": action_name,
		"domain": String(spec.get("domain", "general")),
		"description": String(spec.get("description", "")),
		"params": spec.get("params", {}),
		"required": spec.get("required", []),
		"context": String(spec.get("context", "any")), # any | docked | space | captain | cheat
		"arena_allowed": bool(spec.get("arena_allowed", true)),
		"handler": spec.get("handler", Callable()),
	}
	if not _entries.has(action_name):
		_order.append(action_name)
	_entries[action_name] = entry

func has_action(action_name: String) -> bool:
	return _entries.has(action_name)

func get_entry(action_name: String) -> Dictionary:
	return _entries.get(action_name, {})

func get_handler(action_name: String) -> Callable:
	var entry: Dictionary = _entries.get(action_name, {})
	var cb: Variant = entry.get("handler", Callable())
	return cb if cb is Callable else Callable()

func _context_allows(entry: Dictionary, bridge) -> bool:
	var ctx: String = entry.context
	if ctx == "cheat":
		return bridge != null and bool(bridge.allow_cheats)
	if bridge == null or bridge.game == null or not bridge.game.playing:
		return entry.name in ["observe", "new_game", "describe_actions", "list_mods", "quit", "list_saves", "load_game"]
	var is_arena: bool = int(bridge.bound_actor_id) != 0
	if is_arena and not bool(entry.arena_allowed):
		return false
	var world = bridge.game.world
	var actor_id: int = int(bridge.bound_actor_id) if is_arena and world.people.has(bridge.bound_actor_id) else int(world.player)
	var actor: Dictionary = world.people.get(actor_id, {})
	var docked: bool = int(actor.get("loc", 0)) != 0
	var has_ship: bool = int(actor.get("ship", 0)) != 0
	match ctx:
		"docked":
			return docked
		"space":
			return (not docked) and has_ship
		"captain":
			return has_ship
		_:
			return true

func available_names(bridge, include_all: bool = false) -> Array:
	var out: Array = []
	for action_name in _order:
		var entry: Dictionary = _entries[action_name]
		if include_all or _context_allows(entry, bridge):
			out.append(action_name)
	return out

func describe_actions(bridge, domain_filter: String = "", action_filter: String = "", include_all: bool = false) -> Array:
	var out: Array = []
	for action_name in _order:
		if not action_filter.is_empty() and action_name != action_filter:
			continue
		var entry: Dictionary = _entries[action_name]
		if not domain_filter.is_empty() and entry.domain != domain_filter:
			continue
		var available := _context_allows(entry, bridge)
		if not include_all and not available:
			continue
		out.append({
			"name": entry.name,
			"domain": entry.domain,
			"description": entry.description,
			"context": entry.context,
			"available": available,
			"required": entry.required.duplicate(),
			"inputSchema": {
				"type": "object",
				"properties": entry.params,
				"required": entry.required,
			},
		})
	return out

func mcp_tools(bridge) -> Array:
	var tools: Array = []
	for spec: Dictionary in describe_actions(bridge, "", "", false):
		tools.append({
			"name": spec.name,
			"description": "[%s] %s" % [spec.domain, spec.description],
			"inputSchema": spec.inputSchema,
		})
	return tools

func openai_action_enum(bridge) -> Array:
	var names := available_names(bridge, false)
	var filtered: Array = []
	for n in names:
		if n not in ["observe", "trade_opportunities", "new_game", "quit"]:
			filtered.append(n)
	return filtered

static func enrich_error(code: String, detail: String = "", extra: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": code, "detail": detail}
	var guide: Dictionary = ERROR_HINTS.get(code, {})
	if guide.has("hint"):
		out["hint"] = guide.hint
	if guide.has("suggested_actions"):
		out["suggested_actions"] = guide.suggested_actions.duplicate()
	for k in extra:
		out[k] = extra[k]
	return out

func _register_builtin_schemas() -> void:
	# Meta & Observation
	register({"name": "observe", "domain": "meta", "description": "观察游戏状态。协议3支持 scope 数组按需获取（summary/market/fleet/stations/catalog/politics/equity/mods/full）。",
		"params": {"scope": {"type": "array", "items": {"type": "string"}}}})
	register({"name": "describe_actions", "domain": "meta", "description": "查询当前场景可用动作及参数 JSON Schema。",
		"params": {"domain": {"type": "string"}, "action": {"type": "string"}, "all": {"type": "boolean"}}})
	register({"name": "list_mods", "domain": "meta", "description": "查询当前 ContentRegistry 已加载的扩展包列表、版本与目录代次。"})
	register({"name": "batch", "domain": "meta", "description": "按顺序批量执行最多 16 条动作（默认遇错即停），减少通信往返。",
		"params": {"steps": {"type": "array"}, "stop_on_error": {"type": "boolean"}}, "required": ["steps"]})
	register({"name": "set_intent", "domain": "meta", "description": "记录当前操作意图与目标（展示于观战面板）。",
		"params": {"text": {"type": "string"}, "target": {"type": "string"}}, "required": ["text"]})
	register({"name": "new_game", "domain": "meta", "description": "开始一局新航程。", "arena_allowed": false,
		"params": {"seed": {"type": "string"}, "name": {"type": "string"}, "noble": {"type": "boolean"}, "systems": {"type": "integer"}, "factions": {"type": "integer"}, "role": {"type": "string"}}})
	register({"name": "quit", "domain": "meta", "description": "结束当前代理会话并退出。", "arena_allowed": false})

	# Time & Navigation
	register({"name": "step", "domain": "navigation", "description": "按 60Hz 推进 1-1800 帧，可设 speed(1-5) 与停止条件 stop(arrival/contact/event)。",
		"params": {"ticks": {"type": "integer"}, "speed": {"type": "integer"}, "stop": {"type": "string"}, "target": {"type": "integer"}, "fire": {"type": "boolean"}}})
	register({"name": "wait", "domain": "navigation", "description": "在非交战状态下安全跳过 1-180 天。",
		"params": {"days": {"type": "integer"}}, "required": ["days"]})
	register({"name": "navigate_to_station", "domain": "navigation", "description": "规划并自动航行至指定港口 ID（可选 auto_dock）。",
		"params": {"port_id": {"type": "integer"}, "auto_dock": {"type": "boolean"}}, "required": ["port_id"]})
	register({"name": "depart", "domain": "navigation", "description": "离港进入星系太空。", "context": "docked", "arena_allowed": false})
	register({"name": "dock", "domain": "navigation", "description": "在泊位附近停靠港口。", "context": "space", "arena_allowed": false})
	register({"name": "waypoint", "domain": "navigation", "description": "设定航点（gravity/mine/port/system/point/planet/survey/construction_orbit）。", "context": "space", "arena_allowed": false,
		"params": {"kind": {"type": "string"}, "target": {"type": "integer"}, "pos": {"type": "array"}}, "required": ["kind"]})
	register({"name": "jump", "domain": "navigation", "description": "在恒星引力点或目的星系信标旁进出超空间。", "context": "space", "arena_allowed": false})
	register({"name": "mine_or_salvage", "domain": "navigation", "description": "在矿带采矿、勘测行星或打捞残骸。", "context": "space", "arena_allowed": false})
	register({"name": "sensor_ping", "domain": "navigation", "description": "主动脉冲扫描扩大探测范围。", "context": "space", "arena_allowed": false})

	# Trade & Freight
	register({"name": "trade_opportunities", "domain": "trade", "description": "扫描已发现航线的高利润贸易机会。"})
	register({"name": "market_quote", "domain": "trade", "description": "查询当前港口整批买卖报价与税额（amount 正买负卖）。", "context": "docked",
		"params": {"ware": {"type": "integer"}, "amount": {"type": "integer"}, "black": {"type": "boolean"}}, "required": ["ware", "amount"]})
	register({"name": "trade", "domain": "trade", "description": "在当前港口买卖商品（ware 为 wares 下标，amount 正买负卖）。", "context": "docked",
		"params": {"ware": {"type": "integer"}, "amount": {"type": "integer"}, "black": {"type": "boolean"}}, "required": ["ware", "amount"]})
	register({"name": "freight_offer", "domain": "trade", "description": "查询当前港口可承接的货运委托报价。", "context": "docked"})
	register({"name": "accept_freight", "domain": "trade", "description": "签单承接 freight_offer 返回的货运委托。", "context": "docked",
		"params": {"offer": {"type": "object"}}, "required": ["offer"]})
	register({"name": "deliver_freight", "domain": "trade", "description": "在目的港交付已承接的货运委托。", "context": "docked"})
	register({"name": "accept_first_job", "domain": "trade", "description": "接取晨曦港首航委托。", "context": "docked"})
	register({"name": "deliver_first_job", "domain": "trade", "description": "在炉心转运站交付首航矿石。", "context": "docked"})
	register({"name": "claim_return_bonus", "domain": "trade", "description": "回晨曦港领取首航返程津贴。", "context": "docked"})
	register({"name": "financial_report", "domain": "trade", "description": "查看近 1-90 日舰队与空间站收支明细。",
		"params": {"days": {"type": "integer"}}})

	# Fleet & Ships
	register({"name": "ship_quote", "domain": "fleet", "description": "查询当前港口指定船型（hull_id）的实际造价与用料清单。", "context": "docked",
		"params": {"hull_id": {"type": "string"}}, "required": ["hull_id"]})
	register({"name": "buy_ship", "domain": "fleet", "description": "在船坞购买舰船（支持 hull_id 或 model 下标与 expected_price 锁定）。", "context": "docked",
		"params": {"hull_id": {"type": "string"}, "model": {"type": "integer"}, "expected_price": {"type": "integer"}}})
	register({"name": "buyout_charter", "domain": "fleet", "description": "买断航务局配发舰船的产权。", "context": "docked",
		"params": {"ship": {"type": "integer"}, "expected_price": {"type": "integer"}}, "required": ["ship"]})
	register({"name": "buy_station_ship", "domain": "fleet", "description": "为管辖空间站一键购舰并分派岗位（站属贸易/站属采矿/巡逻）。", "context": "docked",
		"params": {"hull_id": {"type": "string"}, "model": {"type": "integer"}, "duty": {"type": "string"}, "port": {"type": "integer"}}})
	register({"name": "assign_ship", "domain": "fleet", "description": "指派自有舰船执行自动贸易、采矿或巡逻任务。",
		"params": {"ship": {"type": "integer"}, "role": {"type": "string"}, "source": {"type": "integer"}, "dest": {"type": "integer"}}, "required": ["ship"]})
	register({"name": "set_default_behavior", "domain": "fleet", "description": "设置舰船默认自主行为。",
		"params": {"ship": {"type": "integer"}, "behavior": {"type": "string"}}, "required": ["ship"]})
	register({"name": "supply_fleet", "domain": "fleet", "description": "在港内为舰队补给燃料与维修。", "context": "docked"})
	register({"name": "repair", "domain": "fleet", "description": "维修船体（靠港维修或太空抢修）。", "context": "captain", "arena_allowed": false})
	register({"name": "field_repair", "domain": "fleet", "description": "在太空中脱离交火后执行野外抢修。", "context": "space", "arena_allowed": false})
	register({"name": "refuel", "domain": "fleet", "description": "在港内补充燃料。", "context": "docked", "arena_allowed": false})
	register({"name": "pilot_ship", "domain": "fleet", "description": "登舰驾驶名下或管辖的指定舰船。", "context": "docked",
		"params": {"ship": {"type": "integer"}}, "required": ["ship"]})
	register({"name": "disembark", "domain": "fleet", "description": "在港口离舰驻站（可乘客观光或当站长）。", "context": "docked"})
	register({"name": "hire_captain", "domain": "fleet", "description": "花 ¢85 为缺船长的自有或站属舰船招募船长。", "context": "docked",
		"params": {"ship": {"type": "integer"}}, "required": ["ship"]})
	register({"name": "debug_ship", "domain": "fleet", "description": "读取舰船产权、余额、燃料、航段与近期收支诊断。",
		"params": {"ship": {"type": "integer"}}, "required": ["ship"]})
	register({"name": "board_liner", "domain": "fleet", "description": "离舰后购票搭乘靠港客船前往目的港。", "context": "docked",
		"params": {"ship": {"type": "integer"}, "dest": {"type": "integer"}, "fare": {"type": "integer"}}, "required": ["ship", "dest", "fare"]})
	register({"name": "disembark_liner", "domain": "fleet", "description": "在客船停靠期间提前下船。"})
	register({"name": "assign_passenger_liner", "domain": "fleet", "description": "将自有或公司舰船指派为客运班轮。",
		"params": {"ship": {"type": "integer"}, "route": {"type": "array"}}, "required": ["ship"]})
	register({"name": "assign_contractor", "domain": "fleet", "description": "将工程舰派驻母港对外承接建站合同。",
		"params": {"ship": {"type": "integer"}, "home_port": {"type": "integer"}}, "required": ["ship"]})

	# Stations & Construction (including new tiered station catalog actions)
	register({"name": "station_catalog", "domain": "station", "description": "查询所有空间站构型（含 Mod 新增构型）、1-5 级槽位/人口/造价/升级条件与产业模块目录。"})
	register({"name": "upgrade_station", "domain": "station", "description": "为自有或管辖的轨道空间站发起等级升级（可传 preview=true 试算费用与工期）。",
		"params": {"port": {"type": "integer"}, "preview": {"type": "boolean"}}, "required": ["port"]})
	register({"name": "deploy_station", "domain": "station", "description": "在施工轨道部署新空间站（支持传 module、可选 model 构型与 level 初始等级）。", "context": "space", "arena_allowed": false,
		"params": {"module": {"type": "integer"}, "model": {"type": "string"}, "level": {"type": "integer"}}, "required": ["module"]})
	register({"name": "donate_materials", "domain": "station", "description": "靠泊工地后从旗舰货舱卸入建站所需材料。", "context": "docked", "arena_allowed": false})
	register({"name": "hire_builder", "domain": "station", "description": "雇佣停靠港的工程巡洋舰承建空间站。", "context": "docked", "arena_allowed": false,
		"params": {"expected_fee": {"type": "integer"}}})
	register({"name": "cancel_builder", "domain": "station", "description": "取消当前建站工程合同。", "arena_allowed": false})
	register({"name": "found_planet_port", "domain": "station", "description": "在已勘测行星着陆点建立地表/浮空港口。", "context": "space", "arena_allowed": false,
		"params": {"module": {"type": "integer"}}, "required": ["module"]})
	register({"name": "station_armament", "domain": "station", "description": "查看空间站各防御节点的护盾、挂点与可装武器。", "context": "docked",
		"params": {"port": {"type": "integer"}, "module": {"type": "integer"}, "slot": {"type": "integer"}}})
	register({"name": "refit_station_module", "domain": "station", "description": "为管辖空间站的指定防御节点挂点换装武器。", "context": "docked",
		"params": {"port": {"type": "integer"}, "module": {"type": "integer"}, "slot": {"type": "integer"}, "weapon": {"type": "string"}}, "required": ["port", "module", "slot", "weapon"]})
	register({"name": "station_finance", "domain": "station", "description": "查看管辖空间站资金余额、预留与未分配收益。",
		"params": {"port": {"type": "integer"}}, "required": ["port"]})
	register({"name": "transfer_station_funds", "domain": "station", "description": "向管辖空间站注资（正数）或提款（负数）。",
		"params": {"port": {"type": "integer"}, "amount": {"type": "integer"}}, "required": ["port", "amount"]})

	# Combat
	register({"name": "attack_target", "domain": "combat", "description": "锁定并攻击传感器范围内的敌舰或空间站防务节点。", "context": "space", "arena_allowed": false,
		"params": {"target": {"type": "integer"}}, "required": ["target"]})
	register({"name": "assault_station", "domain": "combat", "description": "在距目标站 1,800 内发起攻站，或在击退守军后距泊位 150 内接收投降。", "context": "space", "arena_allowed": false,
		"params": {"port": {"type": "integer"}}, "required": ["port"]})
	register({"name": "autopilot", "domain": "combat", "description": "开关旗舰实时战斗 AI 托管。", "context": "space", "arena_allowed": false,
		"params": {"enabled": {"type": "boolean"}}})
	register({"name": "order", "domain": "combat", "description": "向护航编队下达战术指令（0自由/1护卫/2集火/3撤退）。", "context": "space", "arena_allowed": false,
		"params": {"order": {"type": "integer"}, "target": {"type": "integer"}}, "required": ["order"]})
	register({"name": "group", "domain": "combat", "description": "切换旗舰武器编组或自动开火状态。", "context": "space", "arena_allowed": false,
		"params": {"group": {"type": "integer"}, "toggle_auto": {"type": "boolean"}}})
	register({"name": "system", "domain": "combat", "description": "启动旗舰舰载主动系统。", "context": "space", "arena_allowed": false,
		"params": {"aim": {"type": "array"}, "target": {"type": "integer"}, "move": {"type": "array"}}})
	register({"name": "vent", "domain": "combat", "description": "主动排散辐能。", "context": "space", "arena_allowed": false})

	# Corporate, Equity & Politics
	register({"name": "incorporate_station", "domain": "equity", "description": "以自有空间站出资设立公司。",
		"params": {"port": {"type": "integer"}, "name": {"type": "string"}}, "required": ["port", "name"]})
	register({"name": "incorporate_ship", "domain": "equity", "description": "以自有舰船出资设立公司。",
		"params": {"ship": {"type": "integer"}, "name": {"type": "string"}}, "required": ["ship", "name"]})
	register({"name": "contribute_ship", "domain": "equity", "description": "将自有舰船转入自己担任董事长的公司。",
		"params": {"ship": {"type": "integer"}, "firm": {"type": "integer"}}, "required": ["ship", "firm"]})
	register({"name": "appoint_executive", "domain": "equity", "description": "任命公司高管（cfo/coo/admiral/counsel）。",
		"params": {"firm": {"type": "integer"}, "role": {"type": "string"}, "person": {"type": "integer"}}, "required": ["firm", "role", "person"]})
	register({"name": "dismiss_executive", "domain": "equity", "description": "解职公司高管。",
		"params": {"firm": {"type": "integer"}, "role": {"type": "string"}}, "required": ["firm", "role"]})
	register({"name": "configure_autopilot", "domain": "equity", "description": "设置公司“甩手掌柜”全权托管与经营红线。",
		"params": {"firm": {"type": "integer"}, "enabled": {"type": "boolean"}, "risk": {"type": "string"}, "min_cash": {"type": "integer"}, "auto_dividend": {"type": "boolean"}}, "required": ["firm", "enabled"]})
	register({"name": "batch_fleet_mode", "domain": "equity", "description": "批量指派公司舰队模式（auto_trade/auto_mine/patrol/manual）。",
		"params": {"firm": {"type": "integer"}, "mode": {"type": "string"}}, "required": ["firm", "mode"]})
	register({"name": "set_station_policy", "domain": "equity", "description": "设置公司直辖空间站运营策略（balanced/trade_hub/fortress）。",
		"params": {"firm": {"type": "integer"}, "port": {"type": "integer"}, "policy": {"type": "string"}}, "required": ["firm", "port", "policy"]})
	register({"name": "company_buyback", "domain": "equity", "description": "使用公司资金回购在外流通股。",
		"params": {"firm": {"type": "integer"}, "shares": {"type": "integer"}}, "required": ["firm", "shares"]})
	register({"name": "issue_company_bond", "domain": "equity", "description": "发行公司债券融资。",
		"params": {"firm": {"type": "integer"}, "principal": {"type": "integer"}, "term_days": {"type": "integer"}}, "required": ["firm", "principal"]})
	register({"name": "tender_offer", "domain": "equity", "description": "向目标公司发起要约收购。",
		"params": {"acquirer": {"type": "integer"}, "target": {"type": "integer"}, "offer_price": {"type": "integer"}}, "required": ["acquirer", "target", "offer_price"]})
	register({"name": "start_corporate_scheme", "domain": "politics", "description": "发起商战密谋（short_rumor/trade_espionage/turn_exec）。",
		"params": {"target_firm": {"type": "integer"}, "kind": {"type": "string"}, "sponsor_firm": {"type": "integer"}}, "required": ["target_firm", "kind"]})
	register({"name": "fund_scheme", "domain": "politics", "description": "为当前进行中的密谋追加一档经费以加快推进进度。",
		"params": {}, "required": []})
	register({"name": "resolve_scheme", "domain": "politics", "description": "当密谋进度达到第 3 阶段时结算并兑现密谋成果。",
		"params": {}, "required": []})
	register({"name": "declare_firm_war", "domain": "politics", "description": "公司对竞争公司直接发起商业战争。",
		"params": {"firm": {"type": "integer"}, "target_firm": {"type": "integer"}}, "required": ["firm", "target_firm"]})
	register({"name": "settle_firm_war", "domain": "politics", "description": "结算公司间商业战争并处理赔款与空间站割让。",
		"params": {"firm": {"type": "integer"}, "target_firm": {"type": "integer"}, "winner": {"type": "string"}, "cede_station": {"type": "integer"}}, "required": ["firm", "target_firm"]})
	register({"name": "start_pretext", "domain": "politics", "description": "针对竞争势力发起公司私掠战争借口（tariff_dispute/asset_seizure/privateer_incident）。",
		"params": {"firm_id": {"type": "integer"}, "target_flag": {"type": "integer"}, "kind": {"type": "string"}}, "required": ["firm_id", "target_flag"]})
	register({"name": "declare_company_war", "domain": "politics", "description": "凭已就绪的战争借口向目标势力发起公司私掠宣战。",
		"params": {"firm_id": {"type": "integer"}, "target_flag": {"type": "integer"}}, "required": ["firm_id", "target_flag"]})
	register({"name": "sign_company_peace", "domain": "politics", "description": "与交战势力签署公司私掠停战协议。",
		"params": {"firm_id": {"type": "integer"}, "target_flag": {"type": "integer"}}, "required": ["firm_id", "target_flag"]})
	register({"name": "event_choice", "domain": "politics", "description": "处理待办叙事事件选项。",
		"params": {"event_id": {"type": "string"}, "option_index": {"type": "integer"}}, "required": ["event_id", "option_index"]})

	# Cheat (only exposed when allow_cheats == true)
	register({"name": "cheat", "domain": "cheat", "description": "玩家允许作弊时执行的调试/作弊指令（如 credits）。", "context": "cheat",
		"params": {"kind": {"type": "string"}, "amount": {"type": "integer"}}, "required": ["kind"]})
