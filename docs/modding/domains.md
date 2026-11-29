# 全量 18 个数据域参考手册

所有域的 JSON Schema 位于 `schemas/domains/`，完整可运行示例见 [examples/mods/frontier_guild](../../examples/mods/frontier_guild/mod.json)。

## 舰队与战斗 (`fleet/*`)

| 文件路径 (`<pack>/data/...`) | 加载模式 | Schema | 说明 |
| :--- | :--- | :--- | :--- |
| `fleet/weapons.json` | `dict` | [fleet_weapons.schema.json](../../schemas/domains/fleet_weapons.schema.json) | 武器定义：`name`, `family` (`ballistic`/`energy`/`missile`/`builtin`), `type` (`0..3`), `mount` (`1..3`), `op`, `damage`, `flux`, `cool`, `speed`, `range`, `turn_rate` |
| `fleet/ship_systems.json` | `dict` | [fleet_ship_systems.schema.json](../../schemas/domains/fleet_ship_systems.schema.json) | 舰船战术系统：`label`/`name`, `effect`, `duration`, `cool`, `flux`, `speed`, `turn`, `accel` |
| `fleet/mount_families.json` | `dict` | [fleet_mount_families.schema.json](../../schemas/domains/fleet_mount_families.schema.json) | 挂点家族：`label`, `color` (`#RRGGBB`), `accepts` (武器家族数组) |
| `fleet/hulls.json` | `hulls_array` | [fleet_hulls.schema.json](../../schemas/domains/fleet_hulls.schema.json) | 舰船船体数组（支持顶层 `Array` 或 `{"models": [...]}`） |

## 经济与空间站 (`economy/*`)

| 文件路径 (`<pack>/data/...`) | 加载模式 | Schema | 说明 |
| :--- | :--- | :--- | :--- |
| `economy/industry.json` | `industry` | [economy_industry.schema.json](../../schemas/domains/economy_industry.schema.json) | 仓储组 `storage`、商品 `wares`、工业模块 `modules` 与市场参数；新增商品的 `storage` 必须引用已存在的仓储组 ID，配方 `recipes` 的 `in`/`out` 必须引用有效商品 ID |
| `economy/station_layouts.json` | `station_layouts` | [economy_station_layouts.schema.json](../../schemas/domains/economy_station_layouts.schema.json) | 空间站构型 `models`（按 `id`）与等级 `levels`（按 `level` `1..20`） |
| `economy/station_mounts.json` | `doc` | [economy_station_mounts.schema.json](../../schemas/domains/economy_station_mounts.schema.json) | 空间站各模块炮位坐标配置 |
| `economy/arms_market.json` | `doc` | [economy_arms_market.schema.json](../../schemas/domains/economy_arms_market.schema.json) | 军火市场轮换池（`standard`, `heavy`, `refresh_days`, `rotation_count`, `pricing`） |

## 事件与社会特质 (`events/*`, `society/*`)

| 文件路径 (`<pack>/data/...`) | 加载模式 | Schema | 说明 |
| :--- | :--- | :--- | :--- |
| `events/responses.json` | `dict` | [events_responses.schema.json](../../schemas/domains/events_responses.schema.json) | 通用事件响应模板与压力修正 |
| `events/*.json`（其余文件） | `array` | [events_authored.schema.json](../../schemas/domains/events_authored.schema.json) | 剧情/随机事件数组。支持 `on_action`（如 `on_dock_regular_port`, `on_hyperspace_jump` 等 8 种生命周期钩子）与 `options` |
| `society/traits.json` | `sector_traits` | [society_traits.schema.json](../../schemas/domains/society_traits.schema.json) | 人物特质：`id`, `stats`（6 元数组）, `vector`（8 元数组） |

## 战役与星域规则 (`campaign/*`)

| 文件路径 (`<pack>/data/...`) | 加载模式 | Schema | 说明 |
| :--- | :--- | :--- | :--- |
| `campaign/crisis_rules.json` | `doc` | [campaign_crisis_rules.schema.json](../../schemas/domains/campaign_crisis_rules.schema.json) | 危机触发阈值、恢复天数与遭遇配置 |
| `campaign/sector.json` | `doc` | [campaign_sector.schema.json](../../schemas/domains/campaign_sector.schema.json) | 星域宏观参数、外交动作与派系基础规则 |
| `campaign/planet_ports.json` | `dict` | [campaign_planet_ports.schema.json](../../schemas/domains/campaign_planet_ports.schema.json) | 行星港模板（`title`, `module`, `population`, `stock`） |
| `campaign/outlaws.json` | `dict` | [campaign_outlaws.schema.json](../../schemas/domains/campaign_outlaws.schema.json) | 法外势力配置（`name`, `fleet`, `patrol_radius` 等） |
| `campaign/securities_laws.json` | `doc` | [campaign_securities_laws.schema.json](../../schemas/domains/campaign_securities_laws.schema.json) | 证券/商事法规与许可周期 |
| `campaign/orbits.json` | `doc` | [campaign_orbits.schema.json](../../schemas/domains/campaign_orbits.schema.json) | 轨道力学常数（`stellar_mu`, `surface_spin_speed` 等） |
| `campaign/hyperspace.json` | `doc` | [campaign_hyperspace.schema.json](../../schemas/domains/campaign_hyperspace.schema.json) | 超空间巡航速度、时间流逝与燃料消耗 |
| `campaign/glossary.json` | `dict` | [campaign_glossary.schema.json](../../schemas/domains/campaign_glossary.schema.json) | 百科词条（`title`, `body`, `links`） |
