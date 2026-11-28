extends RefCounted

## Modular Agent Bridge handler for meta actions: describe_actions, list_mods, batch.

const ContentRegistry = preload("res://scripts/core/content_registry.gd")

const MAX_BATCH_STEPS := 16

static func register_into(registry, bridge) -> void:
	var self_script = load("res://scripts/agent/handlers/meta_actions.gd")

	var desc_entry: Dictionary = registry.get_entry("describe_actions").duplicate(true)
	desc_entry["handler"] = Callable(self_script, "handle_describe_actions").bind(bridge)
	registry.register(desc_entry)

	var mods_entry: Dictionary = registry.get_entry("list_mods").duplicate(true)
	mods_entry["handler"] = Callable(self_script, "handle_list_mods").bind(bridge)
	registry.register(mods_entry)

	var batch_entry: Dictionary = registry.get_entry("batch").duplicate(true)
	batch_entry["handler"] = Callable(self_script, "handle_batch").bind(bridge)
	registry.register(batch_entry)

static func handle_describe_actions(args: Dictionary, bridge) -> Dictionary:
	var domain := String(args.get("domain", "")).strip_edges()
	var action_filter := String(args.get("action", "")).strip_edges()
	var include_all := bool(args.get("all", false))
	var actions: Array = bridge.registry.describe_actions(bridge, domain, action_filter, include_all)
	return bridge.success({
		"protocol": bridge.PROTOCOL_V3,
		"supported_protocols": [1, 2, 3],
		"count": actions.size(),
		"actions": actions,
	})

static func handle_list_mods(_args: Dictionary, bridge) -> Dictionary:
	var report := ContentRegistry.last_report()
	return bridge.success({
		"generation": ContentRegistry.generation(),
		"active_mods": ContentRegistry.active_mods(),
		"pack_reports": report.get("pack_reports", {}),
		"ok": report.get("ok", true),
	})

static func handle_batch(args: Dictionary, bridge) -> Dictionary:
	var steps: Variant = args.get("steps")
	if not steps is Array or steps.is_empty() or steps.size() > MAX_BATCH_STEPS:
		return bridge.failure("invalid_arguments", "batch.steps 必须为 1–%d 项的数组。" % MAX_BATCH_STEPS)
	var stop_on_error := bool(args.get("stop_on_error", true))
	var results: Array = []
	var failed_index := -1
	for i in range(steps.size()):
		var item: Variant = steps[i]
		if not item is Dictionary or not item.get("action") is String:
			results.append(bridge.failure("invalid_request", "第 %d 步缺少合法的 action 字符串。" % i))
			failed_index = i
			if stop_on_error:
				break
			continue
		var act := String(item.action)
		if act == "batch":
			results.append(bridge.failure("invalid_request", "禁止嵌套调用 batch。"))
			failed_index = i
			if stop_on_error:
				break
			continue
		var sub_args: Variant = item.get("args", {})
		if not sub_args is Dictionary:
			results.append(bridge.failure("invalid_arguments", "第 %d 步的 args 必须为对象。" % i))
			failed_index = i
			if stop_on_error:
				break
			continue
		var step_res: Dictionary = bridge.execute_direct(act, sub_args, {"state_mode": "none", "emit_signals": false})
		results.append({
			"index": i,
			"action": act,
			"ok": bool(step_res.get("ok", false)),
			"result": step_res.get("result", {}),
			"error": step_res.get("error", ""),
			"detail": step_res.get("detail", ""),
		})
		if not bool(step_res.get("ok", false)):
			failed_index = i
			if stop_on_error:
				break
	return bridge.success({
		"completed": results.size(),
		"total": steps.size(),
		"failed_index": failed_index,
		"all_ok": failed_index < 0,
		"steps": results,
	})
