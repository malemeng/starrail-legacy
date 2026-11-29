extends SceneTree

const Game = preload("res://game.tscn")
const LLMProviders = preload("res://scripts/services/llm_providers.gd")
const MobileAgent = preload("res://scripts/services/mobile_model_agent.gd")

var passed := 0
var failed := 0

func check(ok: bool, message: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL ", message)
	return ok

func run() -> void:
	var providers: Array = LLMProviders.all()
	check(providers.size() >= 10, "built-in provider catalog has common providers")
	var seen_ids := {}
	for p in providers:
		var pid := str(p.get("id", ""))
		check(not pid.is_empty() and not seen_ids.has(pid), "unique provider id: " + pid)
		seen_ids[pid] = true
		if pid != "custom":
			var cfg := {
				"api_base": str(p.get("api_base", "")),
				"model": LLMProviders.default_model(p),
			}
			check(MobileAgent.config_issue(cfg).is_empty(), "provider preset passes mobile config validation: " + pid)

	check(LLMProviders.detect_id("https://api.deepseek.com/v1") == "deepseek", "detect deepseek exact")
	check(LLMProviders.detect_id("https://api.deepseek.com/v1/") == "deepseek", "detect deepseek trailing slash")
	check(LLMProviders.detect_id("https://api.deepseek.com/v1/chat/completions") == "deepseek", "detect deepseek with chat/completions")
	check(LLMProviders.detect_id("https://api.minimaxi.com/v1") == "minimax_cn", "detect minimax cn")
	check(LLMProviders.detect_id("https://api.minimax.io/v1") == "minimax_io", "detect minimax io")
	check(LLMProviders.detect_id("https://token-plan-cn.xiaomimimo.com/v1") == "mimo_token_plan", "detect mimo token plan")
	check(LLMProviders.detect_id("http://localhost:11434/v1") == "ollama", "detect ollama")
	check(LLMProviders.detect_id("https://example.invalid/v1") == "custom", "unknown endpoint falls back to custom")
	check(LLMProviders.is_local_dummy_key("ollama") and not LLMProviders.is_local_dummy_key("sk-real"), "detect local dummy keys")

	var game = Game.instantiate()
	game.test_profile = true
	root.add_child(game)
	game.set_physics_process(false)
	game._open_smolagents_dialog()
	await process_frame
	var dialogs: Array[Node] = game.find_children("*", "AcceptDialog", true, false)
	if check(not dialogs.is_empty(), "takeover dialog opens"):
		var dialog: AcceptDialog = dialogs.back()
		var opts: Array[Node] = dialog.find_children("*", "OptionButton", true, false)
		var edits: Array[Node] = dialog.find_children("*", "LineEdit", true, false)
		if check(opts.size() >= 2 and edits.size() >= 3, "dialog has provider selector, model selector, and inputs"):
			var prov_opt: OptionButton = opts[0]
			var mod_opt: OptionButton = opts[1]
			var ep_in: LineEdit = edits[0]
			var mod_in: LineEdit = edits[1]
			var key_in: LineEdit = edits[2]
			var ds_idx := LLMProviders.index_of("deepseek")
			prov_opt.select(ds_idx)
			prov_opt.item_selected.emit(ds_idx)
			check(ep_in.text == "https://api.deepseek.com/v1", "selecting DeepSeek fills api_base")
			check(mod_in.text == "deepseek-chat", "selecting DeepSeek fills default model")
			check(key_in.text != "ollama", "switching from local dummy key clears dummy key")
			check(mod_opt.visible and mod_opt.item_count >= 3, "selecting DeepSeek populates preset models")
			mod_opt.select(2)
			mod_opt.item_selected.emit(2)
			check(mod_in.text == "deepseek-reasoner", "picking preset model updates model input")
		dialog.hide()
		dialog.queue_free()
	game.free()
	print("LLM providers %d/%d" % [passed, passed + failed])
	quit(1 if failed else 0)

func _initialize() -> void:
	run.call_deferred()
