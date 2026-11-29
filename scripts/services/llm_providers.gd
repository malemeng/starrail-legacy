extends RefCounted

## Built-in OpenAI-compatible LLM provider presets for Agent takeover and Arena.

const PROVIDERS := [
	{
		"id": "deepseek",
		"name": "DeepSeek",
		"api_base": "https://api.deepseek.com/v1",
		"models": ["deepseek-chat", "deepseek-reasoner"],
		"key_placeholder": "sk-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "openai",
		"name": "OpenAI",
		"api_base": "https://api.openai.com/v1",
		"models": ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1"],
		"key_placeholder": "sk-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "qwen",
		"name": "阿里云百炼 / 通义千问",
		"api_base": "https://dashscope.aliyuncs.com/compatible-mode/v1",
		"models": ["qwen-plus", "qwen-max", "qwen-turbo", "qwen3-max"],
		"key_placeholder": "sk-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "zhipu",
		"name": "智谱 BigModel (GLM)",
		"api_base": "https://open.bigmodel.cn/api/paas/v4",
		"models": ["glm-4-plus", "glm-4-air", "glm-4-flash"],
		"key_placeholder": "智谱 API Key",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "moonshot",
		"name": "月之暗面 Kimi (Moonshot)",
		"api_base": "https://api.moonshot.cn/v1",
		"models": ["kimi-k2-0905-preview", "moonshot-v1-32k", "moonshot-v1-8k"],
		"key_placeholder": "sk-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "volcengine",
		"name": "火山方舟 / 豆包",
		"api_base": "https://ark.cn-beijing.volces.com/api/v3",
		"models": ["doubao-seed-1-6-250615", "doubao-1-5-pro-32k-250115"],
		"key_placeholder": "火山方舟 API Key（模型可填接入点 ID）",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "minimax_cn",
		"name": "MiniMax (国内 / Token Plan)",
		"api_base": "https://api.minimaxi.com/v1",
		"models": ["MiniMax-M3.1-Flash", "MiniMax-M3", "MiniMax-M2.7"],
		"key_placeholder": "MiniMax API Key / Token Plan Key",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "minimax_io",
		"name": "MiniMax (国际)",
		"api_base": "https://api.minimax.io/v1",
		"models": ["MiniMax-M3.1-Flash", "MiniMax-M3", "MiniMax-M2.7"],
		"key_placeholder": "MiniMax API Key / Token Plan Key",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "mimo_token_plan",
		"name": "小米 MiMo Token Plan",
		"api_base": "https://token-plan-cn.xiaomimimo.com/v1",
		"models": ["mimo-v2.6-pro", "mimo-v2.6-flash", "mimo-v2.6-pro-ultraspeed", "mimo-v2.5-pro"],
		"key_placeholder": "tp-... / ttp-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "siliconflow",
		"name": "硅基流动 SiliconFlow",
		"api_base": "https://api.siliconflow.cn/v1",
		"models": ["deepseek-ai/DeepSeek-V3", "Qwen/Qwen2.5-72B-Instruct", "Qwen/Qwen2.5-7B-Instruct"],
		"key_placeholder": "sk-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "gemini",
		"name": "Google Gemini (OpenAI 兼容)",
		"api_base": "https://generativelanguage.googleapis.com/v1beta/openai",
		"models": ["gemini-2.5-flash", "gemini-2.5-pro"],
		"key_placeholder": "AIza...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "openrouter",
		"name": "OpenRouter",
		"api_base": "https://openrouter.ai/api/v1",
		"models": ["openai/gpt-4o-mini", "anthropic/claude-sonnet-4", "deepseek/deepseek-chat-v3-0324"],
		"key_placeholder": "sk-or-...",
		"default_api_key": "",
		"local": false,
	},
	{
		"id": "ollama",
		"name": "Ollama (本地)",
		"api_base": "http://localhost:11434/v1",
		"models": ["qwen2.5:7b", "qwen2.5:14b", "llama3.1:8b", "deepseek-r1:8b"],
		"key_placeholder": "本地服务可留空或填 ollama",
		"default_api_key": "ollama",
		"local": true,
	},
	{
		"id": "lmstudio",
		"name": "LM Studio (本地)",
		"api_base": "http://localhost:1234/v1",
		"models": ["local-model"],
		"key_placeholder": "本地服务可留空",
		"default_api_key": "lm-studio",
		"local": true,
	},
	{
		"id": "custom",
		"name": "自定义服务商",
		"api_base": "",
		"models": [],
		"key_placeholder": "按服务要求填写",
		"default_api_key": "",
		"local": false,
	},
]

const _LOCAL_DUMMY_KEYS := ["ollama", "lm-studio"]

static func all() -> Array:
	return PROVIDERS

static func by_id(provider_id: String) -> Dictionary:
	for p in PROVIDERS:
		if str(p.get("id", "")) == provider_id:
			return p
	return PROVIDERS.back()

static func index_of(provider_id: String) -> int:
	for i in range(PROVIDERS.size()):
		if str(PROVIDERS[i].get("id", "")) == provider_id:
			return i
	return PROVIDERS.size() - 1

static func normalize_base(url: String) -> String:
	var s := url.strip_edges().to_lower()
	while s.ends_with("/"):
		s = s.left(s.length() - 1)
	if s.ends_with("/chat/completions"):
		s = s.left(s.length() - "/chat/completions".length())
	while s.ends_with("/"):
		s = s.left(s.length() - 1)
	return s

static func detect_id(api_base: String) -> String:
	var norm := normalize_base(api_base)
	if norm.is_empty():
		return "custom"
	for p in PROVIDERS:
		var p_base := normalize_base(str(p.get("api_base", "")))
		if not p_base.is_empty() and p_base == norm:
			return str(p.get("id", "custom"))
	return "custom"

static func default_model(provider: Dictionary) -> String:
	var models: Array = provider.get("models", [])
	return str(models[0]) if not models.is_empty() else ""

static func is_local_dummy_key(key: String) -> bool:
	return key.strip_edges().to_lower() in _LOCAL_DUMMY_KEYS
