# CLI 工具链与调试工作流

工程提供两层互补的 Mod 开发工具：
1. **Python 工作流 CLI**（[tools/mod_cli.py](../../tools/mod_cli.py)）：负责脚手架生成、`jsonschema` 静态检查、`.zip` 打包与本地安装。
2. **Godot Headless 语义校验器**（[tools/validate_mod.gd](../../tools/validate_mod.gd)）：负责在真实 `ContentRegistry` + `PackLoader` + `SchemaValidator` 管线中运行跨表语义校验。

## 1. 创建新 Mod 脚手架 (`init`)

```powershell
python tools/mod_cli.py init my_pack --name "我的星域扩展" --author "YourName"
```

默认会在当前目录（或 `--out <dir>` 指定目录）生成包含 `mod.json`、`README.md` 与 `data/` 目录的标准模板，并自动配置好 `"$schema"` 相对路径。

## 2. 校验 Mod (`validate`)

```powershell
# 校验单个 Mod（先跑 JSON Schema，再自动调用 Godot Headless 语义校验）
python tools/mod_cli.py validate examples/mods/frontier_guild

# 仅运行 JSON 语法与 Schema 检查（无需 Godot 可执行文件）
python tools/mod_cli.py validate examples/mods/frontier_guild --schema-only

# 指定 Godot 可执行文件路径（也可设置环境变量 GODOT_BIN）
python tools/mod_cli.py validate examples/mods/frontier_guild --godot J:\dev\godot\tools\Godot_v4.6.3-stable_win64_console.exe
```

也可以直接调用 Godot Headless 脚本（适合 CI）：

```powershell
godot --headless --path . --script res://tools/validate_mod.gd -- res://examples/mods --pack frontier_guild --json
```

`validate_mod.gd` 支持的参数：
- `<mods_root_dir>`：待扫描的 Mods 根目录（默认 `user://mods`）。
- `--pack <id>`：只输出指定包的状态与报错（仍会按依赖解析加载顺序）。
- `--json`：输出机器可读的 JSON 报告。

## 3. 打包与本地安装 (`pack` / `install`)

```powershell
# 打包为可分发 .zip（兼容游戏内 ModManager 的“导入 ZIP”功能）
python tools/mod_cli.py pack examples/mods/frontier_guild --out dist/frontier_guild-1.0.0.zip

# 一键安装到 Windows 本机 user://mods 目录
python tools/mod_cli.py install examples/mods/frontier_guild
```

## 4. 常见问题排查

- **整包被跳过并提示 `New key '...' must start with '<pack_id>.'`**：新增记录忘记加 `<pack_id>.` 前缀，或修改原版记录时忘记写 `"op": "patch"`。
- **武器修改了 `"op"` 却被当成操作类型**：武器属性里的装配点数 `"op"` 必须是整数；若同时需要补丁操作，请使用 `"$op": "patch"`。
- **`economy/industry.json` 报 `Unknown storage group`**：新增 `wares` 的 `storage` 字段必须匹配已有仓储组（如 `solid`、`liquid`、`gas` 等）或同包新增的 `storage` ID。
