extends RefCounted

const CYAN := Color("5eb8cf")
const GOLD := Color("d9a45b")
const INK := Color("dfe7ec")
const DIM := Color("758b9e")
const OK := Color("4ec28c")
const WARN := Color("d99d3b")
const DANGER := Color("d95b59")

const CHROME_BG := Color(0.0353, 0.0549, 0.0863, 0.96)
const CHROME_SUB := Color(0.0275, 0.0431, 0.0706, 0.94)
const HAIRLINE := Color(0.3294, 0.4510, 0.5569, 0.24)
const CARD_BG := Color(0.0510, 0.0824, 0.1255, 0.90)
const CARD_BORDER := Color(0.2784, 0.3961, 0.4941, 0.28)
const SUBCARD_BG := Color(0.0353, 0.0588, 0.0941, 0.88)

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

static func _card_style(accent: Color = Color.TRANSPARENT, bg: Color = CARD_BG) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = accent if accent.a > 0.0 else CARD_BORDER
	box.border_width_left = 2 if accent.a > 0.0 else 1
	box.border_width_top = 1
	box.border_width_right = 1
	box.border_width_bottom = 1
	box.content_margin_left = 10.0
	box.content_margin_top = 8.0
	box.content_margin_right = 10.0
	box.content_margin_bottom = 8.0
	box.set_corner_radius_all(2)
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
	bar.custom_minimum_size = Vector2(0, 12)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fill := StyleBoxFlat.new()
	fill.bg_color = tone_color(tone)
	fill.corner_radius_top_left = 4
	fill.corner_radius_top_right = 4
	fill.corner_radius_bottom_right = 4
	fill.corner_radius_bottom_left = 4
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
	var bg := Color(0.086, 0.184, 0.267, 0.96)
	match variant:
		"primary":
			match state:
				"hover":
					border = Color("ffd38f")
					bg = Color(0.255, 0.204, 0.106, 1.0)
				"pressed":
					border = Color("ffe4b5")
					bg = Color(0.310, 0.245, 0.125, 1.0)
				"disabled":
					border = Color(0.38, 0.31, 0.19, 0.55)
					bg = Color(0.10, 0.085, 0.055, 0.65)
				_:
					border = GOLD
					bg = Color(0.188, 0.153, 0.082, 0.95)
		"danger":
			match state:
				"hover":
					border = Color("ff8c89")
					bg = Color(0.302, 0.098, 0.110, 1.0)
				"pressed":
					border = Color("ffb3b0")
					bg = Color(0.360, 0.115, 0.128, 1.0)
				"disabled":
					border = Color(0.42, 0.18, 0.18, 0.55)
					bg = Color(0.11, 0.05, 0.06, 0.65)
				_:
					border = DANGER
					bg = Color(0.216, 0.075, 0.082, 0.95)
		"ghost":
			match state:
				"hover":
					border = CYAN
					bg = Color(0.086, 0.169, 0.251, 0.85)
				"pressed":
					border = GOLD
					bg = Color(0.118, 0.220, 0.318, 0.95)
				"disabled":
					border = Color(0.13, 0.20, 0.26, 0.45)
					bg = Color(0.03, 0.06, 0.10, 0.40)
				_:
					border = Color(0.165, 0.282, 0.380, 0.6)
					bg = Color(0.039, 0.074, 0.125, 0.55)
	box.bg_color = bg
	box.border_color = border
	box.border_width_left = 2 if variant == "primary" else 1
	box.border_width_top = 1
	box.border_width_right = 1
	box.border_width_bottom = 2 if state == "pressed" else 1
	box.content_margin_left = 10.0
	box.content_margin_top = 5.0
	box.content_margin_right = 10.0
	box.content_margin_bottom = 5.0
	box.set_corner_radius_all(2)
	return box

## Action button with semantic variant and automatic disabled_reason tooltip.
static func action_button(parent: Node, caption: String, action: Callable, variant: String = "default", enabled: bool = true, disabled_reason: String = "", expanded: bool = false) -> Button:
	var btn := Button.new()
	btn.text = caption
	btn.disabled = not enabled
	btn.focus_mode = Control.FOCUS_NONE
	if expanded:
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if variant in ["primary", "danger", "ghost"]:
		btn.add_theme_stylebox_override("normal", _variant_style(variant, "normal"))
		btn.add_theme_stylebox_override("hover", _variant_style(variant, "hover"))
		btn.add_theme_stylebox_override("pressed", _variant_style(variant, "pressed"))
		btn.add_theme_stylebox_override("disabled", _variant_style(variant, "disabled"))
		if variant == "primary":
			btn.add_theme_color_override("font_color", GOLD)
			btn.add_theme_color_override("font_hover_color", Color("ffe6ba"))
			btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.46, 0.32, 0.85))
		elif variant == "danger":
			btn.add_theme_color_override("font_color", Color("ffb3b0"))
			btn.add_theme_color_override("font_hover_color", Color("ffd8d6"))
			btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.34, 0.34, 0.85))
	if not enabled and not disabled_reason.is_empty():
		btn.tooltip_text = "不可用：" + disabled_reason
	if action.is_valid():
		btn.pressed.connect(action, CONNECT_DEFERRED if OS.has_feature("android") else 0)
	parent.add_child(btn)
	return btn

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
