extends RefCounted

const HudIcons = preload("res://scripts/ui/hud_icons.gd")

const CYAN := Color("62bfd4")
const GOLD := Color("d8a85a")
const INK := Color("e6edf3")
const DIM := Color("7d8ea3")
const OK := Color("52b788")
const WARN := Color("d4a052")
const DANGER := Color("d1605e")

const CHROME_BG := Color(0.0314, 0.0431, 0.0627, 0.82)
const CHROME_SUB := Color(0.0392, 0.0549, 0.0784, 0.80)
const HAIRLINE := Color(0.7529, 0.8471, 0.9569, 0.09)
const CARD_BG := Color(0.0471, 0.0627, 0.0902, 0.84)
const CARD_BORDER := Color(0.7529, 0.8471, 0.9569, 0.10)
const SUBCARD_BG := Color(0.0353, 0.0471, 0.0667, 0.78)

## Persistent fold states and selections across panel refreshes.
static var folded: Dictionary = {}
static var choices: Dictionary = {}

static func tone_color(tone: String) -> Color:
	match tone:
		"gold": return GOLD
		"ok", "green": return OK
		"warn", "amber": return WARN
		"danger", "red": return DANGER
		"dim": return DIM
		_: return CYAN

## Seamless edge-to-edge bridge chrome strip (top bar, toolbar, bottom bar, drawer).
static func chrome_style(border_edges: String = "bottom", bg: Color = CHROME_BG, accent_top: Color = Color.TRANSPARENT) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = accent_top if accent_top.a > 0.0 else HAIRLINE
	box.border_width_left = 1 if "left" in border_edges else 0
	box.border_width_right = 1 if "right" in border_edges else 0
	box.border_width_top = 2 if accent_top.a > 0.0 else (1 if "top" in border_edges else 0)
	box.border_width_bottom = 1 if "bottom" in border_edges else 0
	box.content_margin_left = 12.0
	box.content_margin_top = 6.0
	box.content_margin_right = 12.0
	box.content_margin_bottom = 6.0
	return box

## Precision instrument tab styling (no boxy outline; 2px amber underline when active).
static func style_tab_button(btn: Button, active: bool) -> void:
	var norm := StyleBoxFlat.new()
	norm.bg_color = Color(0.082, 0.125, 0.180, 0.90) if active else Color(0.035, 0.055, 0.086, 0.0)
	norm.border_color = GOLD if active else HAIRLINE
	norm.border_width_bottom = 2 if active else 1
	norm.content_margin_left = 6.0
	norm.content_margin_top = 7.0
	norm.content_margin_right = 6.0
	norm.content_margin_bottom = 6.0
	var hov := norm.duplicate()
	hov.bg_color = Color(0.095, 0.145, 0.208, 0.95)
	hov.border_color = GOLD if active else CYAN
	btn.add_theme_stylebox_override("normal", norm)
	btn.add_theme_stylebox_override("hover", hov)
	btn.add_theme_stylebox_override("pressed", norm)
	btn.add_theme_stylebox_override("hover_pressed", hov)
	btn.add_theme_color_override("font_color", GOLD if active else Color("9db2c2"))
	btn.add_theme_color_override("font_hover_color", Color("f4d39d") if active else INK)
	btn.add_theme_color_override("font_pressed_color", GOLD)

static func floating_glass(radius: int = 8, pad_x: float = 10.0, pad_y: float = 6.0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.0314, 0.0431, 0.0627, 0.82)
	box.border_color = Color(0.7529, 0.8471, 0.9569, 0.14)
	box.set_border_width_all(1)
	box.content_margin_left = pad_x
	box.content_margin_top = pad_y
	box.content_margin_right = pad_x
	box.content_margin_bottom = pad_y
	box.set_corner_radius_all(radius)
	box.shadow_color = Color(0, 0, 0, 0.48)
	box.shadow_size = 16
	return box

static func _card_style(accent: Color = Color.TRANSPARENT, bg: Color = CARD_BG) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = Color(accent.r, accent.g, accent.b, 0.35) if accent.a > 0.0 else CARD_BORDER
	box.border_width_left = 2 if accent.a > 0.0 else 1
	box.border_width_top = 1
	box.border_width_right = 1
	box.border_width_bottom = 1
	box.content_margin_left = 14.0
	box.content_margin_top = 11.0
	box.content_margin_right = 14.0
	box.content_margin_bottom = 11.0
	box.set_corner_radius_all(6)
	return box

## Glassmorphic card container with optional left accent stripe.
static func card(parent: Node, accent: Color = Color.TRANSPARENT, sub: bool = false) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _card_style(accent, SUBCARD_BG if sub else CARD_BG))
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	return box

## Collapsible accordion section that remembers its open/closed state by key.
static func section(parent: Node, key: String, title_text: String, badge_text: String = "", default_open: bool = true) -> VBoxContainer:
	var is_open: bool = folded.get(key, default_open)
	var wrap := card(parent, CYAN if is_open else Color.TRANSPARENT)
	var panel: PanelContainer = wrap.get_parent()
	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.add_child(header)
	var toggle := Button.new()
	toggle.flat = true
	toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.text = ("%s  %s" % ["▾" if is_open else "▸", title_text])
	toggle.add_theme_color_override("font_color", GOLD if is_open else INK)
	toggle.add_theme_font_size_override("font_size", 15)
	header.add_child(toggle)
	var tag_lbl: Label = null
	if not badge_text.is_empty():
		tag_lbl = badge(header, badge_text, "info" if is_open else "dim")
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 6)
	content.visible = is_open
	wrap.add_child(content)
	toggle.pressed.connect(func():
		var next := not content.visible
		folded[key] = next
		content.visible = next
		toggle.text = ("%s  %s" % ["▾" if next else "▸", title_text])
		toggle.add_theme_color_override("font_color", GOLD if next else INK)
		if is_instance_valid(panel):
			panel.add_theme_stylebox_override("panel", _card_style(CYAN if next else Color.TRANSPARENT, CARD_BG))
		if is_instance_valid(tag_lbl):
			_style_badge(tag_lbl, "info" if next else "dim"))
	return content

static func _style_badge(lbl: Label, tone: String) -> void:
	var col := tone_color(tone)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(col.r, col.g, col.b, 0.12)
	box.border_color = Color(col.r, col.g, col.b, 0.38)
	box.set_border_width_all(1)
	box.content_margin_left = 6.0
	box.content_margin_top = 1.0
	box.content_margin_right = 6.0
	box.content_margin_bottom = 1.0
	box.set_corner_radius_all(2)
	lbl.add_theme_color_override("font_color", col)
	lbl.add_theme_stylebox_override("normal", box)

## Semantic pill badge.
static func badge(parent: Node, text: String, tone: String = "info") -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 12)
	_style_badge(lbl, tone)
	parent.add_child(lbl)
	return lbl

## Compact telemetry chip with label and value (updatable in-place via update_stat_chip).
static func stat_chip(parent: Node, label_text: String, value_text: String, tone: String = "info") -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	panel.add_child(row)
	var k := Label.new()
	k.name = "ChipLabel"
	k.text = label_text
	k.add_theme_font_size_override("font_size", 12)
	k.add_theme_color_override("font_color", DIM)
	row.add_child(k)
	var v := Label.new()
	v.name = "ChipValue"
	v.text = value_text
	v.add_theme_font_size_override("font_size", 13)
	row.add_child(v)
	parent.add_child(panel)
	update_stat_chip(panel, value_text, tone)
	return panel

static func update_stat_chip(panel: PanelContainer, value_text: String, tone: String = "info", label_text: String = "") -> void:
	if not is_instance_valid(panel):
		return
	var col := INK if tone == "ink" else tone_color(tone)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.055, 0.086, 0.129, 0.72)
	box.border_color = Color(col.r, col.g, col.b, 0.55) if tone != "ink" else HAIRLINE
	box.border_width_left = 2
	box.border_width_top = 0
	box.border_width_right = 0
	box.border_width_bottom = 0
	box.content_margin_left = 8.0
	box.content_margin_top = 3.0
	box.content_margin_right = 8.0
	box.content_margin_bottom = 3.0
	box.set_corner_radius_all(1)
	panel.add_theme_stylebox_override("panel", box)
	var v: Label = panel.find_child("ChipValue", true, false)
	if v != null:
		v.text = value_text
		v.add_theme_color_override("font_color", col)
	if not label_text.is_empty():
		var k: Label = panel.find_child("ChipLabel", true, false)
		if k != null:
			k.text = label_text

## Subtle alternating row background for tables and lists.
static func row_style(even: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.055, 0.086, 0.129, 0.58) if even else Color(0.031, 0.051, 0.082, 0.35)
	box.content_margin_left = 6.0
	box.content_margin_top = 3.0
	box.content_margin_right = 6.0
	box.content_margin_bottom = 3.0
	box.set_corner_radius_all(1)
	return box

## Aligned 2- or 3-column key-value grid for stats and telemetry.
static func kv_grid(parent: Node, pairs: Array, columns: int = 2) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 4)
	parent.add_child(grid)
	for entry in pairs:
		var cell := HBoxContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cell)
		var k := Label.new()
		k.text = str(entry[0])
		k.add_theme_font_size_override("font_size", 13)
		k.add_theme_color_override("font_color", DIM)
		k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.add_child(k)
		var v := Label.new()
		v.text = str(entry[1])
		v.add_theme_font_size_override("font_size", 13)
		v.add_theme_color_override("font_color", tone_color(str(entry[2])) if entry.size() > 2 else INK)
		cell.add_child(v)
	return grid

## Compact progress meter with inline label and value readout.
static func meter(parent: Node, label_text: String, value: float, max_value: float, tone: String = "info", suffix: String = "") -> ProgressBar:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 58
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", DIM)
	row.add_child(lbl)
	var bar := ProgressBar.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.min_value = 0.0
	bar.max_value = maxf(1.0, max_value)
	bar.value = clampf(value, 0.0, bar.max_value)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 4)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1.0, 1.0, 1.0, 0.08)
	track.set_corner_radius_all(2)
	bar.add_theme_stylebox_override("background", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = tone_color(tone)
	fill.set_corner_radius_all(2)
	bar.add_theme_stylebox_override("fill", fill)
	row.add_child(bar)
	var val := Label.new()
	val.text = suffix if not suffix.is_empty() else ("%d / %d" % [roundi(value), roundi(max_value)])
	val.add_theme_font_size_override("font_size", 12)
	val.add_theme_color_override("font_color", INK)
	row.add_child(val)
	return bar

static func _variant_style(variant: String, state: String = "normal") -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	var border := CYAN
	var bg := Color(0.086, 0.110, 0.149, 0.96)
	match variant:
		"primary":
			match state:
				"hover":
					border = Color("e8c07a")
					bg = Color(0.847, 0.659, 0.353, 0.30)
				"pressed":
					border = Color("f3d59b")
					bg = Color(0.847, 0.659, 0.353, 0.38)
				"disabled":
					border = Color(0.50, 0.42, 0.28, 0.30)
					bg = Color(0.14, 0.12, 0.08, 0.45)
				_:
					border = Color(0.847, 0.659, 0.353, 0.72)
					bg = Color(0.847, 0.659, 0.353, 0.18)
		"accent":
			match state:
				"hover":
					border = Color("86d5e6")
					bg = Color(0.384, 0.749, 0.831, 0.28)
				"pressed":
					border = Color("a7e2ef")
					bg = Color(0.384, 0.749, 0.831, 0.36)
				"disabled":
					border = Color(0.24, 0.38, 0.46, 0.30)
					bg = Color(0.08, 0.14, 0.19, 0.45)
				_:
					border = Color(0.384, 0.749, 0.831, 0.68)
					bg = Color(0.384, 0.749, 0.831, 0.16)
		"danger":
			match state:
				"hover":
					border = Color("fca5a5")
					bg = Color(0.40, 0.10, 0.11, 1.0)
				"pressed":
					border = Color("fecaca")
					bg = Color(0.48, 0.12, 0.13, 1.0)
				"disabled":
					border = Color(0.42, 0.18, 0.18, 0.45)
					bg = Color(0.12, 0.05, 0.06, 0.65)
				_:
					border = DANGER
					bg = Color(0.26, 0.08, 0.09, 0.96)
		"ghost":
			match state:
				"hover":
					border = Color(0.2196, 0.7412, 0.9725, 0.70)
					bg = Color(0.12, 0.14, 0.18, 0.90)
				"pressed":
					border = GOLD
					bg = Color(0.15, 0.17, 0.22, 0.98)
				"disabled":
					border = Color(1.0, 1.0, 1.0, 0.06)
					bg = Color(0.05, 0.06, 0.08, 0.45)
				_:
					border = Color(1.0, 1.0, 1.0, 0.12)
					bg = Color(0.06, 0.07, 0.10, 0.65)
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(1)
	box.content_margin_left = 12.0
	box.content_margin_top = 6.0
	box.content_margin_right = 12.0
	box.content_margin_bottom = 6.0
	box.set_corner_radius_all(3)
	return box

## Action button with semantic variant and automatic disabled_reason tooltip.
static func action_button(parent: Node, caption: String, action: Callable, variant: String = "default", enabled: bool = true, disabled_reason: String = "", expanded: bool = false) -> Button:
	var btn := Button.new()
	btn.text = caption
	btn.disabled = not enabled
	btn.focus_mode = Control.FOCUS_NONE
	if expanded:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if variant in ["primary", "accent", "danger", "ghost"]:
		btn.add_theme_stylebox_override("normal", _variant_style(variant, "normal"))
		btn.add_theme_stylebox_override("hover", _variant_style(variant, "hover"))
		btn.add_theme_stylebox_override("pressed", _variant_style(variant, "pressed"))
		btn.add_theme_stylebox_override("disabled", _variant_style(variant, "disabled"))
		if variant == "primary":
			btn.add_theme_color_override("font_color", Color("fff0d4"))
			btn.add_theme_color_override("font_hover_color", Color("ffffff"))
			btn.add_theme_color_override("font_pressed_color", Color("fff0d4"))
			btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.50, 0.40, 0.75))
		elif variant == "accent":
			btn.add_theme_color_override("font_color", Color("dcf6fc"))
			btn.add_theme_color_override("font_hover_color", Color("ffffff"))
			btn.add_theme_color_override("font_pressed_color", Color("dcf6fc"))
			btn.add_theme_color_override("font_disabled_color", Color(0.40, 0.52, 0.58, 0.75))
		elif variant == "danger":
			btn.add_theme_color_override("font_color", Color("fecaca"))
			btn.add_theme_color_override("font_hover_color", Color("ffffff"))
			btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.34, 0.34, 0.85))
	if not enabled and not disabled_reason.is_empty():
		btn.tooltip_text = "不可用：" + disabled_reason
	if action.is_valid():
		btn.pressed.connect(action, CONNECT_DEFERRED if OS.has_feature("android") else 0)
	parent.add_child(btn)
	return btn

static func apply_icon(btn: Button, icon_kind: String, tone: Color = INK, px: int = 16) -> Button:
	if btn != null and not icon_kind.is_empty():
		btn.icon = HudIcons.icon(icon_kind, tone, px)
		btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return btn

## Compact visual gauge chip: icon + label/value + slim 3px live progress bar.
static func gauge_chip(parent: Node, label_text: String, value_text: String, ratio: float = 1.0, tone: String = "info", icon_kind: String = "") -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var col_box := VBoxContainer.new()
	col_box.add_theme_constant_override("separation", 3)
	panel.add_child(col_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	col_box.add_child(row)
	if not icon_kind.is_empty():
		var ic := TextureRect.new()
		ic.name = "ChipIcon"
		ic.texture = HudIcons.icon(icon_kind, tone_color(tone), 14)
		ic.custom_minimum_size = Vector2(14, 14)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(ic)
	var k := Label.new()
	k.name = "ChipLabel"
	k.text = label_text
	k.add_theme_font_size_override("font_size", 11)
	k.add_theme_color_override("font_color", DIM)
	row.add_child(k)
	var v := Label.new()
	v.name = "ChipValue"
	v.text = value_text
	v.add_theme_font_size_override("font_size", 13)
	row.add_child(v)
	var bar := ProgressBar.new()
	bar.name = "ChipBar"
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = clampf(ratio, 0.0, 1.0)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(56, 3)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col_box.add_child(bar)
	parent.add_child(panel)
	panel.set_meta("icon_kind", icon_kind)
	update_gauge_chip(panel, value_text, ratio, tone)
	return panel

static func update_gauge_chip(panel: PanelContainer, value_text: String, ratio: float, tone: String = "info", label_text: String = "") -> void:
	if not is_instance_valid(panel):
		return
	var col := INK if tone == "ink" else tone_color(tone)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.075, 0.088, 0.116, 0.88)
	box.border_color = Color(1.0, 1.0, 1.0, 0.10)
	box.set_border_width_all(1)
	box.content_margin_left = 8.0
	box.content_margin_top = 4.0
	box.content_margin_right = 8.0
	box.content_margin_bottom = 4.0
	box.set_corner_radius_all(3)
	panel.add_theme_stylebox_override("panel", box)
	var v: Label = panel.find_child("ChipValue", true, false)
	if v != null:
		v.text = value_text
		v.add_theme_color_override("font_color", col)
	if not label_text.is_empty():
		var k: Label = panel.find_child("ChipLabel", true, false)
		if k != null:
			k.text = label_text
	var ic: TextureRect = panel.find_child("ChipIcon", true, false)
	if ic != null:
		var ik := str(panel.get_meta("icon_kind", ""))
		if not ik.is_empty():
			ic.texture = HudIcons.icon(ik, col, 14)
	var bar: ProgressBar = panel.find_child("ChipBar", true, false)
	if bar != null:
		bar.visible = ratio >= 0.0
		if ratio >= 0.0:
			bar.value = clampf(ratio, 0.0, 1.0)
			var fill := StyleBoxFlat.new()
			fill.bg_color = col
			fill.set_corner_radius_all(1)
			bar.add_theme_stylebox_override("fill", fill)

## High-contrast minimalist KPI tile with big value, dim label, and optional icon.
static func kpi_tile(parent: Node, label_text: String, value_text: String, tone: String = "ink", icon_kind: String = "") -> PanelContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := INK if tone == "ink" else tone_color(tone)
	var box := StyleBoxFlat.new()
	box.bg_color = SUBCARD_BG
	box.border_color = Color(1.0, 1.0, 1.0, 0.10)
	box.border_width_left = 2 if tone != "ink" else 1
	box.border_width_top = 1
	box.border_width_right = 1
	box.border_width_bottom = 1
	if tone != "ink":
		box.border_color = Color(col.r, col.g, col.b, 0.45)
	box.content_margin_left = 10.0
	box.content_margin_top = 8.0
	box.content_margin_right = 10.0
	box.content_margin_bottom = 8.0
	box.set_corner_radius_all(3)
	panel.add_theme_stylebox_override("panel", box)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	panel.add_child(vb)
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 5)
	vb.add_child(hdr)
	if not icon_kind.is_empty():
		var ic := TextureRect.new()
		ic.texture = HudIcons.icon(icon_kind, DIM if tone == "ink" else col, 14)
		ic.custom_minimum_size = Vector2(14, 14)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hdr.add_child(ic)
	var k := Label.new()
	k.text = label_text
	k.add_theme_font_size_override("font_size", 11)
	k.add_theme_color_override("font_color", DIM)
	hdr.add_child(k)
	var v := Label.new()
	v.text = value_text
	v.add_theme_font_size_override("font_size", 17)
	v.add_theme_color_override("font_color", col)
	v.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.clip_text = true
	vb.add_child(v)
	parent.add_child(panel)
	return panel

## Grid of high-contrast KPI tiles. Each entry: [label, value, tone?, icon_kind?]
static func kpi_row(parent: Node, items: Array, columns: int = 2) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	parent.add_child(grid)
	for item in items:
		var lbl := str(item[0])
		var val := str(item[1])
		var tone := str(item[2]) if item.size() > 2 else "ink"
		var ik := str(item[3]) if item.size() > 3 else ""
		kpi_tile(grid, lbl, val, tone, ik)
	return grid

## Sleek dark showcase frame for ship hull sprites, station art, or portraits.
static func thumb_frame(parent: Node, tex: Texture2D, size: Vector2 = Vector2(64, 48), accent: Color = Color.TRANSPARENT) -> PanelContainer:
	var frame := PanelContainer.new()
	frame.custom_minimum_size = size
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.027, 0.033, 0.047, 0.96)
	box.border_color = Color(accent.r, accent.g, accent.b, 0.55) if accent.a > 0.0 else Color(1.0, 1.0, 1.0, 0.12)
	box.set_border_width_all(1)
	box.content_margin_left = 4.0
	box.content_margin_top = 4.0
	box.content_margin_right = 4.0
	box.content_margin_bottom = 4.0
	box.set_corner_radius_all(3)
	frame.add_theme_stylebox_override("panel", box)
	var rect := TextureRect.new()
	rect.texture = tex
	rect.custom_minimum_size = size - Vector2(8, 8)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	frame.add_child(rect)
	parent.add_child(frame)
	return frame

## Persistent OptionButton that remembers selection index across refreshes.
static func remembered_choice(parent: Node, key: String, items: Array, default_idx: int = 0) -> OptionButton:
	var opt := OptionButton.new()
	for item in items:
		opt.add_item(str(item))
	var saved := int(choices.get(key, default_idx))
	if items.size() > 0:
		opt.select(clampi(saved, 0, items.size() - 1))
	opt.item_selected.connect(func(idx: int): choices[key] = idx)
	parent.add_child(opt)
	return opt
