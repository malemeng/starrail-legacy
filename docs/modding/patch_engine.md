# PatchEngine 增量补丁指南

为了避免多个 Mod 修改同一原版对象时互相覆盖，强烈建议优先使用 [PatchEngine](../../scripts/core/patch_engine.gd) 提供的**增量补丁原语**，而不是整条 `override`。

## 1. 六种域加载模式

[PackLoader.DOMAIN_FILES](../../scripts/core/pack_loader.gd) 为每个数据文件定义了固定的加载模式：

| 模式 | 适用文件 | 顶层 JSON 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `dict` | `weapons.json`, `ship_systems.json`, `mount_families.json`, `responses.json`, `planet_ports.json`, `outlaws.json`, `glossary.json` | `Object` | 按 key 操作记录，支持 `add` / `override` / `patch` |
| `doc` | `station_mounts.json`, `arms_market.json`, `crisis_rules.json`, `sector.json`, `securities_laws.json`, `orbits.json`, `hyperspace.json` | `Object` | 单例配置文档，直接应用文档级补丁原语 |
| `hulls_array` | `fleet/hulls.json` | `Array` 或 `{"models": [...]}` | 按 `id` 操作舰船数组 |
| `industry` | `economy/industry.json` | `Object` | `storage` / `wares` / `modules` 按 `id` 数组操作，其余字段按 `doc` 补丁 |
| `station_layouts` | `economy/station_layouts.json` | `Object` | `models` 按 `id` 数组操作，`levels` 按 `level` 数组操作，其余按 `doc` 补丁 |
| `sector_traits` | `society/traits.json` | `Array` | 按 `id` 操作 `campaign.sector.traits` 数组 |
| *事件目录* | `data/events/*.json`（`responses.json` 除外） | `Array` | 按 `id` 操作 `events.authored` 数组 |

## 2. 记录操作类型（`op` / `$op`）

在 `dict` 和 `array`（`hulls_array` / `events` / `traits` 等）模式中，每条记录可通过 `"op"`（或 `"$op"`）指定操作：

- **省略 `op`（默认 `add`）**：新增记录。要求 `id` 未被占用，且必须以 `<pack_id>.` 开头。
- **`"op": "override"`**：整条替换已有 ID 的记录（谨慎使用，会抹掉上游 Mod 的修改）。
- **`"op": "patch"`**：对已有 ID 的记录执行局部补丁，保留未提及的字段。

> **注意**：在 `weapons.json` 等记录本身可能包含业务字段 `"op"`（整数，代表装配点数 Ordnance Points）的域中，请放心：若 `"op"` 为整数，引擎会识别为业务字段；若需在包含整数 `op` 的同时指定操作类型，请使用 `"$op": "patch"`。

## 3. 五大补丁原语

无论是 `"op": "patch"` 的单条记录，还是 `doc` 模式的单例配置文件，都支持以下原语（按顺序执行）：

1. **`merge`**：深度递归合并字典（嵌套字典合并，非字典值覆盖）。
2. **`set`**：支持**点分路径（dot-path）**精确赋值，不影响同级其他字段：
   ```json
   {
     "set": {
       "commodity_market.target_stock": 70,
       "mining.recovery_days": 22
     }
   }
   ```
3. **`append`**：向目标数组末尾追加元素：
   ```json
   {
     "append": {
       "standard": ["frontier_guild.arc_repeater"]
     }
   }
   ```
4. **`remove`**：从目标数组中移除匹配元素（若数组元素是带 `id` 的字典，则按 `id` 匹配；否则按值匹配）：
   ```json
   {
     "remove": {
       "tags": ["obsolete_tag"]
     }
   }
   ```
5. **`patch_item`**：按 `id` 局部合并数组中的指定元素（无需重写整个数组元素）：
   ```json
   {
     "patch_item": {
       "mounts": [
         {"id": "bay_01", "arc": 45.0}
       ]
     }
   }
   ```
6. **便捷直接合并**：补丁对象顶层除控制键（`$schema`, `id`, `op`, `$op`, `override`, `merge`, `set`, `append`, `remove`, `patch_item`）外的其余字段，会自动作为 `merge` 处理。
