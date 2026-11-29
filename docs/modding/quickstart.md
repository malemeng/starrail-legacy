# 快速入门：制作你的第一个 Mod

《星轨遗产 (Starrail Legacy)》采用**数据驱动 + 原子化事务加载**的 Mod 架构。你可以无需编译引擎，直接通过 JSON 文件扩展舰船、武器、经济系统、事件与战役规则。

> 建议直接参考仓库中的现代多域示例包：[examples/mods/frontier_guild](../../examples/mods/frontier_guild/README.md)。

## 1. 目录结构

一个标准的现代 Mod 包位于 `user://mods/<pack_id>/`（Windows 默认路径为 `%APPDATA%\Godot\app_userdata\星轨遗产\mods\<pack_id>\`），结构如下：

```text
<pack_id>/
├── mod.json                     # 必需：Mod 清单（元数据、版本、依赖与加载顺序）
├── README.md                    # 可选：说明文档
└── data/                        # 可选：按域划分的数据补丁与新增内容
    ├── fleet/
    │   ├── weapons.json
    │   ├── ship_systems.json
    │   ├── mount_families.json
    │   └── hulls.json
    ├── economy/
    │   ├── industry.json
    │   ├── station_layouts.json
    │   ├── station_mounts.json
    │   └── arms_market.json
    ├── events/
    │   ├── responses.json
    │   └── my_events.json       # data/events/*.json（responses.json 除外）均作为事件数组加载
    ├── campaign/
    │   ├── crisis_rules.json
    │   ├── sector.json
    │   ├── planet_ports.json
    │   ├── outlaws.json
    │   ├── securities_laws.json
    │   ├── orbits.json
    │   ├── hyperspace.json
    │   └── glossary.json
    └── society/
        └── traits.json
```

> **提示**：你也可以使用 `python tools/mod_cli.py init <pack_id>` 一键生成上述脚手架。

## 2. `mod.json` 清单规范

完整 Schema 见 [schemas/mod.schema.json](../../schemas/mod.schema.json)。最小示例：

```json
{
  "$schema": "../../../schemas/mod.schema.json",
  "id": "my_mod",
  "name": "我的扩展包",
  "version": "1.0.0",
  "author": "YourName",
  "description": "简要描述 Mod 内容",
  "game_version": ">=0.1.11",
  "dependencies": [],
  "optional_dependencies": [],
  "load_after": [],
  "load_before": []
}
```

关键字段约束：
- `id`：唯一 ASCII 标识符，正则 `^[A-Za-z_][A-Za-z0-9_.-]*$`，长度 1–100。
- `version`：语义化版本号（如 `1.0.0` 或 `1.2`）。
- `dependencies` / `optional_dependencies`：支持字符串 `"other_mod"` 或对象 `{"id": "other_mod", "min_version": "1.2.0"}`。
- `load_after` / `load_before`：声明拓扑排序偏序，控制多 Mod 同域覆盖顺序。

## 3. 命名空间与原子回滚规则

1. **强制命名空间**：在 `dict` 与 `array` 模式下，所有**新增条目**的 `id`（或字典键名）**必须**以 `<pack_id>.` 开头（例如 `frontier_guild.arc_repeater`）。修改原版或其他 Mod 条目时，使用 `op: "patch"` 或 `op: "override"`。
2. **原子事务加载**：`PackLoader` 会先在暂存区合并单个 Mod 的所有文件并运行 `SchemaValidator` 跨表校验；任意文件语法错误或跨表校验失败时，**整包回滚跳过**，不会污染原版或其他正常 Mod。
3. **IDE 自动补全**：所有数据文件支持顶层 `"$schema"` 字段指向 `schemas/domains/*.schema.json`，`PatchEngine` 在加载时会自动忽略 `"$schema"`。

## 4. 下一步

- 学习如何安全修改原版数据：[PatchEngine 增量补丁指南](./patch_engine.md)
- 查阅全部 18 个数据域结构：[数据域参考手册](./domains.md)
- 使用校验与打包工具：[CLI 工具链与调试](./toolchain.md)
