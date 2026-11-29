# 边疆商盟示例包 (`frontier_guild`)

这是《星轨遗产》**现代 Mod 格式（`mod.json` + `data/`）** 的完整参考示例包，用于演示：

1. **新增命名空间内容**：所有新增条目 ID 均以 `<pack_id>.`（即 `frontier_guild.`）开头，避免与原版或其他 Mod 冲突。
2. **增量修改原版数据**：通过 `PatchEngine` 的 `op: "patch"`、`set`、`append`、`merge` 等原语安全修改原版数值，而不整条覆盖原版记录。
3. **IDE Schema 提示**：每个 JSON 文件顶部均声明了 `"$schema"`，在 VS Code 中打开即可获得字段补全与实时校验。

## 本地验证

```powershell
# 1. 使用 Python CLI 做 Schema 与语义联合校验
python tools/mod_cli.py validate examples/mods/frontier_guild

# 2. 或直接用 Godot Headless 校验整个示例目录
godot --headless --path . --script res://tools/validate_mod.gd -- res://examples/mods
```
