# Blender 低模转 sprite 管线

目标不是给游戏加 3D，而是把"画像素"换成"摆模型、渲成像素"。
一个模型出多层图，运行时仍由 `scripts/battle/ship_visual.gd` 的 7 个图层合成，
所以建模阶段的自由度（改轮廓、加模块、换涂装）全部保留。

## 1. 尺寸标定（唯一必须严格的约定）

`data/fleet/size_classes.json` 已经给出每档的像素画布和"每像素多少世界单位"：

| 舰级 | canvas | world_units_per_pixel |
| --- | --- | --- |
| 护卫舰级 | 80×56 | 0.52 |
| 驱逐舰级 | 112×80 | 0.77 |
| 巡洋舰级 | 152×108 | 0.99 |
| 主力舰级 | 208×144 | 1.25 |

因此：

- 正交相机可见宽度 = `canvas.x * world_units_per_pixel`（Blender 的 `ortho_scale` 取的是较长边）
- 渲染分辨率设成 `canvas * 4`，后处理再缩回 `canvas`（先超采样再降采样，比 1:1 硬渲染干净）
- 舰首朝 **+X**，图面上方是 **+Y**，画布中心就是舰体原点；这与
  `fleet.json` 里的 `bounds`、`mounts[].offset`、`engine_slots` 坐标系完全一致
- 不要把舰体挪到画面中心以外的位置：`sprite_center` 已经是画布中心，偏移会破坏炮位对齐

## 2. 每次渲染产出的四张图

| 文件 | 用途 | 关键要求 |
| --- | --- | --- |
| `<id>_base.png` | 底图 | 透明背景，三阶色带，边缘不要半透明 |
| `<id>_paint.png` | 涂装掩码 | 白 = 可涂装，黑 = 装饰件；用于着色器上色 |
| `<id>_glow.png` | 自发光 | 舷窗、灯带、引擎口；加色混合叠在底图上 |
| `<id>.json` | 元数据 | 炮位/引擎在画布中的像素坐标，由 `fleet.json` 直接换算 |

有了 `_paint.png`，就不需要为 8 个阵营各画一遍底图——这是这条管线最大的收益。

## 3. 光照与配色

用"法线点乘固定光向 → 三阶色带"，而不是真实打灯：

- 结果跨舰、跨批量完全一致（不依赖场景灯光、不用调曝光）
- 视觉上就是像素画的三层明暗，不会出现渐变脏边
- 具体节点搭法见 `render_hull.py` 的 `toon_material()`

调色板的底色取 `fleet.json` 的 `paint`，亮/暗两阶由底色推出来即可，不要引入新色相。

## 4. 炮塔与武器

炮塔不放在船体贴图里，单独出 `turret_base` / `turret_barrel` 两张，枢轴对齐
`art/weapon_mounts.gd` 的 `PIVOT`。运行时按 `state.turret_angles` 旋转炮管，
就会立刻出现"炮塔跟着目标转"的观感——现有 `paint()` 已经在画旋转后的炮位，
只是画的是程序化图形。

武器按 `family × size`（约 6×3 套）出图即可，不需要 84 种武器各一张。

## 5. 装甲损伤

复用现有的 `scripts/battle/hull_damage.gdshader`（7×5 装甲网格）。
底图保持完好状态，损伤由着色器按网格压暗；需要更细的表现时再补 3 档战损图。

## 6. 运行

安装 Blender 4.2 以上（`winget install BlenderFoundation.Blender`），在仓库根目录：

```powershell
blender -b --factory-startup -P tools/blender/render_hull.py -- --hull beacon_ff --out art/hulls
python tools/blender/postprocess.py --hull beacon_ff --out art/hulls --supersample 4
```

先渲 3 艘样板：`beacon_ff`（信标级轻艇）、`raven_dd`（渡鸦级货船）、`warden_ca`（戍星级巡洋舰）。
这三艘正好是开局演示里出场最多的舰船。

## 7. 验收

- 底图裁剪后与 `bounds` 的包围盒比例一致（`tools/verify_fleet.gd` 会核对轮廓与比例）
- 炮位像素坐标与 `mount.offset / world_units_per_pixel + canvas / 2` 相差不超过 1px
- 8 个阵营涂装只换一个 shader 参数即可切换，底图不变
- 0.52 / 1.25 两档缩放下剪影仍可辨认（这是像素密度选择的关键检验）

## 8. 现状

`render_hull.py` 与 `postprocess.py` 是骨架：能从 `fleet.json` 直接建出与命中盒一致的
舰体、渲出三张图并写出像素坐标清单，但舰体细节（甲板、greeble、涂装分区）需要美术补。
两个脚本目前**未在真实 Blender 里跑过**（本机没装 Blender），首次运行大概率要微调 API 细节。
