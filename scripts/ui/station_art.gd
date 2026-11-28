extends RefCounted

const ContentRegistry = preload("res://scripts/core/content_registry.gd")
const P = preload("res://art/pixel_art.gd")
const I = preload("res://scripts/economy/industry.gd")
const Catalog = preload("res://scripts/models/station_catalog.gd")

const INK := Color("0c1117")
const SHADOW := Color("20252b")
const METAL := Color("596a73")
const LIGHT := Color("9caab0")
const RUST := Color("a55f44")
const HAZARD := Color("e2ad58")
const GLASS := Color("a9edee")
const PANEL := Color("365577")
const ICON_SIZE := 80
const CACHE_LIMIT := 64

const PALETTES := {
	"ring": {
		"hull": Color("9aa39d"),
		"plate": Color("c2c4b8"),
		"dark": Color("2a333c"),
		"accent": Color("4c948f"),
		"glow": Color("ffd980"),
		"shield": Color("6ee8ff"),
	},
	"truss": {
		"hull": Color("6c7378"),
		"plate": Color("8d8376"),
		"dark": Color("24292e"),
		"accent": Color("c46936"),
		"glow": Color("ffaa44"),
		"shield": Color("ff9044"),
	},
	"drydock": {
		"hull": Color("7d8b96"),
		"plate": Color("a5b0b6"),
		"dark": Color("232c35"),
		"accent": Color("d49a3a"),
		"glow": Color("8de8ff"),
		"shield": Color("63c5ff"),
	},
	"fortress": {
		"hull": Color("666e75"),
		"plate": Color("888d92"),
		"dark": Color("20252b"),
		"accent": Color("b8443d"),
		"glow": Color("ff7a42"),
		"shield": Color("ff9b54"),
	},
	"spindle": {
		"hull": Color("a6b8c7"),
		"plate": Color("d5e2eb"),
		"dark": Color("222d3d"),
		"accent": Color("4c78b8"),
		"glow": Color("5ef2ff"),
		"shield": Color("7df7ff"),
	},
}

static var modules: Dictionary = _init_caches()
static var module_images: Dictionary = {}
static var station_images: Dictionary = {}
static var layouts: Dictionary = {}

static func _init_caches() -> Dictionary:
	ContentRegistry.subscribe("station_art", refresh, 90)
	return {}

static func refresh() -> void:
	modules.clear()
	module_images.clear()
	station_images.clear()
	layouts.clear()

static func _rot_pt(p: Vector2, c: Vector2, ang: float) -> Vector2:
	return c + (p - c).rotated(ang)

static func _poly_center(pts: Array) -> Vector2:
	var sum := Vector2.ZERO
	for p in pts:
		sum += Vector2(p)
	return sum / maxf(1.0, float(pts.size()))

static func _inset_poly(pts: Array, dist: float) -> Array:
	var ctr := _poly_center(pts)
	var out: Array = []
	for p in pts:
		var d: Vector2 = Vector2(p) - ctr
		var l := maxf(1.0, d.length())
		var sc := maxf(0.05, (l - dist) / l)
		out.append(ctr + d * sc)
	return out

static func _chamfer_rect(cx: float, cy: float, w: float, h: float, ch: float = 4.0, ang: float = 0.0) -> Array:
	var hw := w * 0.5
	var hh := h * 0.5
	var c_len := minf(ch, minf(hw * 0.45, hh * 0.45))
	var pts := [
		Vector2(cx - hw + c_len, cy - hh), Vector2(cx + hw - c_len, cy - hh),
		Vector2(cx + hw, cy - hh + c_len), Vector2(cx + hw, cy + hh - c_len),
		Vector2(cx + hw - c_len, cy + hh), Vector2(cx - hw + c_len, cy + hh),
		Vector2(cx - hw, cy + hh - c_len), Vector2(cx - hw, cy - hh + c_len),
	]
	if absf(ang) > 0.0001:
		var ctr := Vector2(cx, cy)
		for i in range(pts.size()):
			pts[i] = _rot_pt(pts[i], ctr, ang)
	return pts

static func _arc_wedge(c: Vector2, r_in: float, r_out: float, a0: float, a1: float, steps: int = 6) -> Array:
	var pts: Array = []
	for i in range(steps + 1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2.from_angle(a) * r_out)
	for i in range(steps, -1, -1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2.from_angle(a) * r_in)
	return pts

static func _regular_poly(c: Vector2, r: float, sides: int, rot: float = 0.0) -> Array:
	var pts: Array = []
	for i in range(sides):
		pts.append(c + Vector2.from_angle(rot + float(i) * TAU / float(sides)) * r)
	return pts

static func _armor_poly(im: Image, pts: Array, base_col: Color, bevel: float = 2.0, seam: bool = true) -> void:
	if pts.size() < 3:
		return
	P.polygon(im, pts, INK)
	var p1 := _inset_poly(pts, 1.4)
	P.polygon(im, p1, base_col.darkened(0.32))
	var p2_raw := _inset_poly(pts, bevel)
	var p2: Array = []
	for p in p2_raw:
		p2.append(Vector2(p) - Vector2(0.7, 0.7))
	P.polygon(im, p2, base_col)
	var hi := base_col.lightened(0.36)
	var sh := base_col.darkened(0.46)
	var n := p2.size()
	for i in range(n):
		var a: Vector2 = p2[i]
		var b: Vector2 = p2[(i + 1) % n]
		var edge := b - a
		var normal := Vector2(edge.y, -edge.x)
		var l := maxf(1.0, normal.length())
		var dot := (normal.x * -0.707 + normal.y * -0.707) / l
		if dot > 0.25:
			P.line(im, a, b, hi, 1)
		elif dot < -0.25:
			P.line(im, a, b, sh, 1)
	if seam and bevel < 4.0:
		var p3 := _inset_poly(p2, 2.5)
		var seam_col := base_col.darkened(0.22)
		for i in range(p3.size()):
			P.line(im, p3[i], p3[(i + 1) % p3.size()], seam_col, 1)

static func _draw_truss(im: Image, a: Vector2, b: Vector2, width: float, col: Color, hi: Color) -> void:
	var w := maxi(2, roundi(width))
	P.line(im, a, b, Color("0a0e14"), w + 3)
	P.line(im, a, b, col, w)
	var delta := b - a
	var dist := delta.length()
	if dist < 6.0:
		return
	var u := delta / dist
	var perp := Vector2(-u.y, u.x) * (width * 0.42)
	P.line(im, a - perp, b - perp, hi, 1)
	P.line(im, a + perp, b + perp, col.darkened(0.38), 1)
	var steps := maxi(2, int(dist / 7.0))
	for i in range(steps):
		var t0 := float(i) / float(steps)
		var t1 := float(i + 1) / float(steps)
		P.line(im, a + delta * t0 - perp, a + delta * t1 + perp, Color("11171f"), 1)

static func _draw_struct_ring(im: Image, c: Vector2, r_in: float, r_out: float, dark: Color, hi: Color) -> void:
	var segs := 32
	for i in range(segs):
		var a0 := float(i) * TAU / float(segs)
		var a1 := float(i + 1) * TAU / float(segs) + 0.02
		P.polygon(im, _arc_wedge(c, r_in - 1.2, r_out + 1.2, a0, a1, 2), Color("0a0e14"))
	for i in range(segs):
		var a0 := float(i) * TAU / float(segs)
		var a1 := float(i + 1) * TAU / float(segs) + 0.02
		P.polygon(im, _arc_wedge(c, r_in, r_out, a0, a1, 2), dark)
	var rm := (r_in + r_out) * 0.5
	for i in range(segs):
		var a0 := float(i) * TAU / float(segs)
		var a1 := float(i + 1) * TAU / float(segs)
		P.line(im, c + Vector2.from_angle(a0) * rm, c + Vector2.from_angle(a1) * rm, hi, 1)

static func _draw_hangar_deck(im: Image, cx: float, cy: float, w: float, h: float, ang: float, glow_col: Color) -> void:
	P.polygon(im, _chamfer_rect(cx, cy, w, h, 2.0, ang), Color("0b1016"))
	P.polygon(im, _chamfer_rect(cx, cy, maxf(3.0, w - 3.0), maxf(3.0, h - 3.0), 1.0, ang), Color("17202b"))
	var ctr := Vector2(cx, cy)
	for off in [-0.28, 0.28]:
		var p0 := _rot_pt(Vector2(cx - w * 0.34, cy + h * off), ctr, ang)
		var p1 := _rot_pt(Vector2(cx + w * 0.34, cy + h * off), ctr, ang)
		P.line(im, p0, p1, glow_col, 1)

static func _draw_turret_well(im: Image, pos: Vector2, r: float, armor_col: Color, accent_col: Color, glow_col: Color, role: String = "turret") -> void:
	_armor_poly(im, _regular_poly(pos, r * 1.15, 8, PI / 8.0), armor_col.darkened(0.15), 1.8, false)
	P.ellipse(im, pos, Vector2.ONE * (r * 0.72), Color("11171f"))
	if role == "shield":
		P.ellipse(im, pos, Vector2.ONE * (r * 0.52), glow_col.darkened(0.28))
		P.ellipse(im, pos, Vector2.ONE * (r * 0.30), glow_col.lightened(0.35))
	elif role == "hangar":
		_draw_hangar_deck(im, pos.x, pos.y, r * 1.4, r * 1.05, 0.0, glow_col)
	else:
		P.ellipse(im, pos, Vector2.ONE * (r * 0.55), armor_col)
		P.ellipse(im, pos, Vector2.ONE * (r * 0.28), accent_col)

static func _add_micro_grain(im: Image, seed_val: int) -> void:
	var w := im.get_width()
	var h := im.get_height()
	for y in range(2, h - 2):
		for x in range(2, w - 2):
			var col := im.get_pixel(x, y)
			if col.a < 0.98 or (col.r + col.g + col.b) < 0.22:
				continue
			var hval := ((x * 73856093) ^ (y * 19349663) ^ (seed_val * 83492791)) & 255
			if hval < 20:
				im.set_pixel(x, y, col.darkened(0.06))
			elif hval > 236:
				im.set_pixel(x, y, col.lightened(0.05))

static func _draw_ring_station(im: Image, s: int, lv: int, pal: Dictionary) -> void:
	var c := Vector2(s * 0.5, s * 0.5)
	var hull: Color = pal.hull
	var plate_c: Color = pal.plate
	var dark: Color = pal.dark
	var accent: Color = pal.accent
	var glow: Color = pal.glow
	var shield: Color = pal.shield

	var spoke_n := 4 if lv <= 2 else (6 if lv <= 4 else 8)
	var outer_r := float(s) * (0.30 if lv == 1 else (0.36 if lv == 2 else (0.41 if lv == 3 else (0.44 if lv == 4 else 0.46))))
	var dy := c.y + outer_r * 0.88
	_draw_truss(im, c, Vector2(c.x, dy), maxf(4.0, s * 0.045), dark, hull)
	for i in range(spoke_n):
		var a := float(i) * TAU / float(spoke_n) + (PI * 0.25 if spoke_n == 4 else 0.0)
		_draw_truss(im, c, c + Vector2.from_angle(a) * (outer_r * 0.90), maxf(3.0, s * 0.036), dark, hull.darkened(0.15))

	if lv >= 3:
		var segs := 6 if lv == 3 else (8 if lv == 4 else 12)
		var r_in := outer_r * (0.76 if lv >= 4 else 0.74)
		_draw_struct_ring(im, c, r_in + 1.5, outer_r - 1.5, dark, hull.darkened(0.25))
		var gap := 0.050 if lv < 5 else 0.038
		for i in range(segs):
			var a0 := float(i) * TAU / float(segs) + gap
			var a1 := float(i + 1) * TAU / float(segs) - gap
			_armor_poly(im, _arc_wedge(c, r_in, outer_r, a0, a1, 5), plate_c if i % 2 == 0 else hull, 2.0)
			var rm := (r_in + outer_r) * 0.5
			if i % 2 == 0:
				P.polygon(im, _arc_wedge(c, rm - s * 0.015, rm + s * 0.015, a0 + 0.05, a1 - 0.05, 3), accent)
			for li in range(3):
				var la := lerpf(a0, a1, 0.25 + float(li) * 0.25)
				var lp := c + Vector2.from_angle(la) * rm
				P.rect(im, roundi(lp.x), roundi(lp.y), 2, 2, glow)

	if lv >= 2:
		var r_mid_out := float(s) * (0.33 if lv == 2 else (0.29 if lv == 3 else 0.28))
		var r_mid_in := r_mid_out * 0.68
		_draw_struct_ring(im, c, r_mid_in + 1.2, r_mid_out - 1.2, dark, hull.darkened(0.25))
		var segs := 4 if lv == 2 else 6
		for i in range(segs):
			var a0 := float(i) * TAU / float(segs) + 0.06
			var a1 := float(i + 1) * TAU / float(segs) - 0.06
			_armor_poly(im, _arc_wedge(c, r_mid_in, r_mid_out, a0, a1, 5), plate_c, 1.8)
			var am := (a0 + a1) * 0.5
			var lp := c + Vector2.from_angle(am) * ((r_mid_in + r_mid_out) * 0.5)
			P.rect(im, roundi(lp.x) - 1, roundi(lp.y) - 1, 2, 2, glow)

	if lv >= 2:
		var b_n := 2 if lv == 2 else (4 if lv == 3 else (6 if lv == 4 else 8))
		var b_r := outer_r * (0.86 if lv >= 3 else 0.84)
		for i in range(b_n):
			var a := -PI * 0.5 + float(i) * TAU / float(b_n)
			var bp := c + Vector2.from_angle(a) * b_r
			_draw_truss(im, c, bp, maxf(3.0, s * 0.03), dark, hull)
			var role := "shield" if i % 3 == 1 else ("hangar" if i % 4 == 3 else "turret")
			_armor_poly(im, _chamfer_rect(bp.x, bp.y, s * 0.13, s * 0.10, 3.0, a), hull, 1.8)
			_draw_turret_well(im, bp, maxf(3.5, s * 0.036), plate_c, accent, shield if role == "shield" else glow, role)

	var r_core := float(s) * (0.24 if lv == 1 else (0.19 if lv <= 3 else 0.17))
	_armor_poly(im, _regular_poly(c, r_core, 8, PI / 8.0), hull, 2.2)
	_armor_poly(im, _regular_poly(c, r_core * 0.68, 8, PI / 8.0), plate_c, 1.6)
	_armor_poly(im, _regular_poly(c, r_core * 0.36, 8, PI / 8.0), accent, 1.2, false)
	P.ellipse(im, c, Vector2(2.0, 2.0), glow)

	_armor_poly(im, _chamfer_rect(c.x, dy, s * 0.16, s * 0.09, 2.5), accent, 1.5, false)
	_draw_hangar_deck(im, c.x, dy, s * 0.10, s * 0.045, 0.0, glow)

static func _draw_truss_station(im: Image, s: int, lv: int, pal: Dictionary) -> void:
	var c := Vector2(s * 0.5, s * 0.5)
	var hull: Color = pal.hull
	var plate_c: Color = pal.plate
	var dark: Color = pal.dark
	var accent: Color = pal.accent
	var glow: Color = pal.glow
	var shield: Color = pal.shield

	var span_x := float(s) * (0.64 if lv == 1 else (0.76 if lv == 2 else (0.84 if lv == 3 else 0.90)))
	var span_y := float(s) * (0.58 if lv == 1 else (0.68 if lv == 2 else (0.78 if lv == 3 else 0.86)))
	var dy := c.y + span_y * 0.42
	_draw_truss(im, Vector2(c.x - span_x * 0.46, c.y), Vector2(c.x + span_x * 0.46, c.y), maxf(5.0, s * 0.07), dark, hull)
	_draw_truss(im, Vector2(c.x, c.y - span_y * 0.44), Vector2(c.x, dy), maxf(5.0, s * 0.065), dark, hull)
	if lv >= 3:
		var off := float(s) * 0.28
		_draw_truss(im, c - Vector2(off, off), c + Vector2(off, off), maxf(3.0, s * 0.04), dark, hull)
		_draw_truss(im, c + Vector2(-off, off), c + Vector2(off, -off), maxf(3.0, s * 0.04), dark, hull)
	if lv >= 4:
		var fx := span_x * 0.40
		var fy := float(s) * 0.26
		_draw_truss(im, Vector2(c.x - fx, c.y - fy), Vector2(c.x + fx, c.y - fy), maxf(3.0, s * 0.042), dark, hull)
		_draw_truss(im, Vector2(c.x - fx, c.y + fy), Vector2(c.x + fx, c.y + fy), maxf(3.0, s * 0.042), dark, hull)
		_draw_truss(im, Vector2(c.x - fx, c.y - fy), Vector2(c.x - fx, c.y + fy), maxf(3.0, s * 0.042), dark, hull)
		_draw_truss(im, Vector2(c.x + fx, c.y - fy), Vector2(c.x + fx, c.y + fy), maxf(3.0, s * 0.042), dark, hull)

	var silos := [Vector2(-0.24, -0.13), Vector2(0.24, -0.13)]
	if lv >= 2:
		silos.append_array([Vector2(-0.24, 0.15), Vector2(0.24, 0.15)])
	if lv >= 3:
		silos.append_array([Vector2(-0.34, 0.0), Vector2(0.34, 0.0)])
	if lv >= 4:
		silos.append_array([Vector2(0.0, -0.30), Vector2(-0.18, -0.28), Vector2(0.18, -0.28)])
	if lv >= 5:
		silos.append_array([Vector2(-0.32, -0.26), Vector2(0.32, -0.26), Vector2(-0.32, 0.26), Vector2(0.32, 0.26)])
	for pt_norm in silos:
		var pt := c + Vector2(pt_norm) * float(s)
		_draw_truss(im, Vector2(pt.x, c.y), pt, maxf(3.0, s * 0.036), dark, hull)
		_draw_truss(im, Vector2(c.x, pt.y), pt, maxf(3.0, s * 0.030), dark, hull)
	for idx in range(silos.size()):
		var pt := c + Vector2(silos[idx]) * float(s)
		var bw := float(s) * 0.15
		var bh := float(s) * 0.12
		_armor_poly(im, _chamfer_rect(pt.x, pt.y, bw, bh, 3.0), plate_c if idx % 2 == 0 else hull, 1.8)
		if idx % 3 == 0:
			_armor_poly(im, _chamfer_rect(pt.x, pt.y, bw * 0.55, bh * 0.55, 2.0), accent, 1.2, false)
		else:
			_draw_hangar_deck(im, pt.x, pt.y, bw * 0.62, bh * 0.46, 0.0, glow)

	if lv >= 2:
		var bastions := [Vector2(-0.38, -0.14), Vector2(0.38, -0.14)]
		if lv >= 3:
			bastions.append_array([Vector2(-0.38, 0.16), Vector2(0.38, 0.16)])
		if lv >= 4:
			bastions.append_array([Vector2(0.0, -0.38), Vector2(-0.24, 0.26)])
		if lv >= 5:
			bastions.append_array([Vector2(0.24, 0.26), Vector2(0.0, 0.32)])
		for idx in range(bastions.size()):
			var bp := c + Vector2(bastions[idx]) * float(s)
			_draw_truss(im, Vector2(bp.x, c.y), bp, maxf(3.0, s * 0.035), dark, hull)
			_draw_truss(im, Vector2(c.x, bp.y), bp, maxf(3.0, s * 0.030), dark, hull)
			var role := "shield" if idx % 3 == 1 else ("hangar" if idx % 4 == 3 else "turret")
			_draw_turret_well(im, bp, maxf(4.0, s * 0.044), hull, accent, shield if role == "shield" else glow, role)

	var cw := float(s) * 0.30
	var ch := float(s) * 0.26
	_armor_poly(im, _chamfer_rect(c.x, c.y, cw, ch, 6.0), hull, 2.4)
	_armor_poly(im, _chamfer_rect(c.x, c.y, cw * 0.72, ch * 0.68, 4.0), plate_c, 1.8)
	_armor_poly(im, _chamfer_rect(c.x, c.y - ch * 0.04, cw * 0.44, ch * 0.34, 2.0), accent, 1.2, false)
	for rx in range(-2, 3):
		var sx := roundi(c.x + float(rx) * maxf(3.0, s * 0.024))
		P.rect(im, sx - 1, roundi(c.y) - 3, 2, 5, glow)

	_armor_poly(im, _chamfer_rect(c.x, dy, s * 0.20, s * 0.10, 3.0), accent, 1.6)
	_draw_hangar_deck(im, c.x, dy, s * 0.13, s * 0.05, 0.0, glow)

static func _draw_drydock_station(im: Image, s: int, lv: int, pal: Dictionary) -> void:
	var c := Vector2(s * 0.5, s * 0.5)
	var hull: Color = pal.hull
	var plate_c: Color = pal.plate
	var dark: Color = pal.dark
	var accent: Color = pal.accent
	var glow: Color = pal.glow
	var shield: Color = pal.shield

	var spread := float(s) * (0.24 if lv == 1 else (0.28 if lv <= 3 else 0.31))
	var arm_h := float(s) * (0.58 if lv == 1 else (0.72 if lv == 2 else (0.80 if lv == 3 else 0.86)))
	var arm_w := float(s) * (0.14 if lv <= 2 else 0.13)
	var stern_y := c.y + float(s) * 0.18
	var dy := stern_y + float(s) * 0.11

	_draw_truss(im, Vector2(c.x, stern_y), Vector2(c.x, dy), maxf(5.0, s * 0.06), dark, hull)
	_draw_truss(im, Vector2(c.x - spread, c.y - arm_h * 0.22), Vector2(c.x + spread, c.y - arm_h * 0.22), maxf(3.0, s * 0.035), dark, hull)
	_draw_truss(im, Vector2(c.x - spread, c.y + arm_h * 0.02), Vector2(c.x + spread, c.y + arm_h * 0.02), maxf(3.0, s * 0.035), dark, hull)
	if lv >= 3:
		_armor_poly(im, _chamfer_rect(c.x, c.y - arm_h * 0.22, spread * 2.1, s * 0.09, 3.0), hull, 1.8)
		_draw_hangar_deck(im, c.x, c.y - arm_h * 0.22, spread * 1.1, s * 0.04, 0.0, glow)

	_armor_poly(im, _chamfer_rect(c.x, stern_y, spread * 2.25, s * 0.17, 5.0), hull, 2.2)
	_armor_poly(im, _chamfer_rect(c.x, stern_y, spread * 1.35, s * 0.12, 3.5), plate_c, 1.6)
	_armor_poly(im, _chamfer_rect(c.x, stern_y, s * 0.18, s * 0.10, 2.5), accent, 1.2, false)

	if lv >= 4:
		var w_spread := float(s) * 0.42
		var w_h := float(s) * (0.52 if lv == 4 else 0.68)
		for side in [-1, 1]:
			var wx := c.x + float(side) * w_spread
			_draw_truss(im, Vector2(c.x + float(side) * spread, c.y), Vector2(wx, c.y), maxf(4.0, s * 0.045), dark, hull)
			_draw_truss(im, Vector2(c.x + float(side) * spread, stern_y), Vector2(wx, stern_y - s * 0.06), maxf(3.0, s * 0.035), dark, hull)
			_armor_poly(im, _chamfer_rect(wx, c.y, s * 0.11, w_h, 4.0), hull, 1.8)
			_armor_poly(im, _chamfer_rect(wx, c.y, s * 0.06, w_h * 0.72, 2.0), plate_c, 1.2, false)
			for ry in [-0.20, 0.0, 0.20]:
				_armor_poly(im, _chamfer_rect(wx - float(side) * s * 0.04, c.y + ry * s, s * 0.05, s * 0.05, 1.5), accent, 1.0, false)

	for side in [-1, 1]:
		var ax := c.x + float(side) * spread
		_armor_poly(im, _chamfer_rect(ax, c.y - s * 0.02, arm_w, arm_h, 5.0), plate_c, 2.2)
		var clamps := 3 if lv <= 2 else (4 if lv <= 4 else 5)
		for ci_idx in range(clamps):
			var cy_c := (c.y - arm_h * 0.36) + float(ci_idx) * (arm_h * 0.68 / maxf(1.0, float(clamps - 1)))
			_armor_poly(im, _chamfer_rect(ax - float(side) * arm_w * 0.35, cy_c, arm_w * 0.65, s * 0.055, 1.5), accent, 1.0, false)
			var gx := roundi(ax - float(side) * arm_w * 0.55)
			P.rect(im, gx - 1, roundi(cy_c) - 1, 2, 2, glow)
		_armor_poly(im, _chamfer_rect(ax, c.y - arm_h * 0.44, arm_w * 1.15, s * 0.08, 3.0), hull, 1.5)

	if lv >= 2:
		var sp := spread / float(s)
		var nodes := [Vector2(-sp, -0.34), Vector2(sp, -0.34)]
		if lv >= 3:
			nodes.append_array([Vector2(-sp, 0.16), Vector2(sp, 0.16)])
		if lv >= 4:
			nodes.append_array([Vector2(-0.42, -0.18), Vector2(0.42, -0.18)])
		if lv >= 5:
			nodes.append_array([Vector2(-0.42, 0.18), Vector2(0.42, 0.18)])
		for idx in range(nodes.size()):
			var bp := c + Vector2(nodes[idx]) * float(s)
			var role := "shield" if idx % 3 == 1 else ("hangar" if idx % 4 == 3 else "turret")
			_draw_turret_well(im, bp, maxf(3.8, s * 0.040), plate_c, accent, shield if role == "shield" else glow, role)

	_armor_poly(im, _chamfer_rect(c.x, dy, s * 0.22, s * 0.08, 2.5), accent, 1.4, false)
	_draw_hangar_deck(im, c.x, dy, s * 0.14, s * 0.04, 0.0, glow)

static func _draw_fortress_station(im: Image, s: int, lv: int, pal: Dictionary) -> void:
	var c := Vector2(s * 0.5, s * 0.5)
	var hull: Color = pal.hull
	var plate_c: Color = pal.plate
	var dark: Color = pal.dark
	var accent: Color = pal.accent
	var glow: Color = pal.glow
	var shield: Color = pal.shield

	var dy := c.y + float(s) * (0.31 if lv == 1 else 0.40)
	_draw_truss(im, c, Vector2(c.x, dy), maxf(5.0, s * 0.06), dark, hull)
	if lv >= 2:
		var r_chassis := float(s) * (0.32 if lv == 2 else (0.35 if lv == 3 else (0.40 if lv == 4 else 0.43)))
		_draw_struct_ring(im, c, r_chassis * 0.56, r_chassis * 0.92, dark, hull.darkened(0.30))
		for i in range(8):
			var a := float(i) * TAU / 8.0
			_draw_truss(im, c, c + Vector2.from_angle(a) * r_chassis, maxf(4.0, s * 0.045), dark, hull)

	if lv >= 4:
		var r_outer := float(s) * (0.45 if lv == 4 else 0.48)
		var r_inner := r_outer * 0.64
		for i in range(8):
			var a := float(i) * TAU / 8.0
			_armor_poly(im, _arc_wedge(c, r_inner, r_outer, a - 0.30, a + 0.30, 2), hull if i % 2 == 0 else hull.darkened(0.12), 2.2)
			var r_mid := (r_inner + r_outer) * 0.52
			P.polygon(im, _arc_wedge(c, r_mid - 2.0, r_mid + 2.0, a - 0.18, a + 0.18, 2), accent)

	if lv >= 2:
		var r_wing := float(s) * (0.38 if lv == 2 else (0.42 if lv == 3 else 0.36))
		for i in range(4):
			var a := float(i) * PI * 0.5 - PI * 0.5
			_armor_poly(im, _arc_wedge(c, r_wing * 0.44, r_wing, a - 0.43, a + 0.43, 2), plate_c, 2.2)
			var gp := c + Vector2.from_angle(a) * (r_wing * 0.76)
			_draw_hangar_deck(im, gp.x, gp.y, s * 0.09, s * 0.045, a + PI * 0.5, glow)

	var node_r := float(s) * (0.26 if lv == 1 else (0.32 if lv == 2 else (0.35 if lv == 3 else (0.38 if lv == 4 else 0.40))))
	var node_n := 1 if lv == 1 else (4 if lv == 2 else (6 if lv == 3 else (8 if lv == 4 else 10)))
	for i in range(node_n):
		var a := -PI * 0.5 + float(i) * TAU / float(node_n)
		_draw_truss(im, c, c + Vector2.from_angle(a) * node_r, maxf(3.0, s * 0.032), dark, hull)

	var r_core := float(s) * (0.28 if lv == 1 else (0.24 if lv <= 3 else 0.22))
	_armor_poly(im, _regular_poly(c, r_core, 8, PI / 8.0), hull, 2.5)
	_armor_poly(im, _regular_poly(c, r_core * 0.74, 4, 0.0), accent, 2.0)
	_armor_poly(im, _regular_poly(c, r_core * 0.46, 8, PI / 8.0), plate_c, 1.6)
	P.ellipse(im, c, Vector2.ONE * (r_core * 0.24), dark)
	P.ellipse(im, c, Vector2.ONE * (r_core * 0.14), shield if lv >= 3 else glow)

	for i in range(node_n):
		var a := -PI * 0.5 + float(i) * TAU / float(node_n)
		var bp := c + Vector2.from_angle(a) * node_r
		var role := "shield" if i % 3 == 1 else ("hangar" if i % 4 == 3 else "turret")
		_draw_turret_well(im, bp, maxf(4.0, s * 0.042), plate_c, accent, shield if role == "shield" else glow, role)

	_armor_poly(im, _chamfer_rect(c.x, dy, s * 0.18, s * 0.08, 2.5), accent, 1.4, false)
	_draw_hangar_deck(im, c.x, dy, s * 0.11, s * 0.04, 0.0, glow)

static func _draw_spindle_station(im: Image, s: int, lv: int, pal: Dictionary) -> void:
	var c := Vector2(s * 0.5, s * 0.5)
	var hull: Color = pal.hull
	var plate_c: Color = pal.plate
	var dark: Color = pal.dark
	var accent: Color = pal.accent
	var glow: Color = pal.glow
	var shield: Color = pal.shield

	if lv >= 3:
		var r_wing := float(s) * (0.41 if lv == 3 else (0.44 if lv == 4 else 0.47))
		_draw_struct_ring(im, c, r_wing * 0.72, r_wing * 0.84, dark, accent.darkened(0.15))
		var wings := 2 if lv == 3 else (4 if lv == 4 else 6)
		for i in range(wings):
			var a := float(i) * TAU / float(wings)
			_draw_truss(im, c, c + Vector2.from_angle(a) * (r_wing * 0.88), maxf(3.0, s * 0.036), dark, accent)
			var arc_span := 0.52 if wings == 2 else (0.38 if wings == 4 else 0.32)
			_armor_poly(im, _arc_wedge(c, r_wing * 0.72, r_wing, a - arc_span, a + arc_span, 7), plate_c, 2.2)
			P.polygon(im, _arc_wedge(c, r_wing * 0.83, r_wing * 0.88, a - arc_span * 0.72, a + arc_span * 0.72, 5), glow)

	var fin_tiers := mini(lv, 3)
	for ft in range(fin_tiers):
		var fy := c.y + (-0.16 + float(ft) * 0.16) * float(s)
		var fw := float(s) * (0.32 + float(lv) * 0.025 - absf(float(ft) - 1.0) * 0.05)
		var fh := maxf(6.0, s * 0.068)
		_armor_poly(im, _chamfer_rect(c.x, fy, fw * 2.0, fh, 3.0), hull, 1.6)
		P.line(im, Vector2(c.x - fw * 0.82, fy), Vector2(c.x + fw * 0.82, fy), glow, maxi(1, s / 110))

	var pods: Array = []
	if lv >= 2:
		pods = [Vector2(-0.28, -0.16), Vector2(0.28, -0.16)]
		if lv >= 3:
			pods.append_array([Vector2(-0.36, 0.0), Vector2(0.36, 0.0)])
		if lv >= 4:
			pods.append_array([Vector2(-0.28, 0.16), Vector2(0.28, 0.16)])
		if lv >= 5:
			pods.append_array([Vector2(0.0, -0.38), Vector2(0.0, 0.36)])
		for p_norm in pods:
			var bp := c + Vector2(p_norm) * float(s)
			_draw_truss(im, Vector2(c.x, bp.y), bp, maxf(3.0, s * 0.03), dark, accent)

	var h_half := float(s) * (0.36 if lv == 1 else (0.41 if lv <= 3 else 0.45))
	var w_half := float(s) * (0.16 if lv <= 2 else 0.19)
	var lance := [
		Vector2(c.x, c.y - h_half),
		Vector2(c.x + w_half, c.y - h_half * 0.15),
		Vector2(c.x + w_half * 0.78, c.y + h_half * 0.38),
		Vector2(c.x, c.y + h_half),
		Vector2(c.x - w_half * 0.78, c.y + h_half * 0.38),
		Vector2(c.x - w_half, c.y - h_half * 0.15),
	]
	_armor_poly(im, lance, plate_c, 2.4)
	_armor_poly(im, _inset_poly(lance, maxf(4.0, s * 0.045)), accent, 1.5, false)

	var r_ring := float(s) * (0.12 if lv <= 2 else 0.15)
	P.ellipse(im, c, Vector2.ONE * r_ring, dark)
	P.ellipse(im, c, Vector2.ONE * (r_ring * 0.78), glow)
	P.ellipse(im, c, Vector2.ONE * (r_ring * 0.45), plate_c)

	for idx in range(pods.size()):
		var bp := c + Vector2(pods[idx]) * float(s)
		var role := "shield" if idx % 2 == 0 else ("hangar" if idx % 4 == 3 else "turret")
		_draw_turret_well(im, bp, maxf(3.6, s * 0.038), plate_c, accent, shield if role == "shield" else glow, role)

	var dy := c.y + h_half * 0.84
	_armor_poly(im, _chamfer_rect(c.x, dy, s * 0.16, s * 0.075, 2.5), accent, 1.3, false)
	_draw_hangar_deck(im, c.x, dy, s * 0.10, s * 0.038, 0.0, glow)

static func station_image(model_id: String, level: int, tint: Color, pending: bool = false, upgrading: bool = false) -> Image:
	var lv := clampi(level, Catalog.LEVEL_MIN, Catalog.LEVEL_MAX)
	var id := model_id if Catalog.valid_model(model_id) else Catalog.DEFAULT_MODEL
	var key := "%s:%d:%s:%d:%d" % [id, lv, tint.to_html(), int(pending), int(upgrading)]
	if station_images.has(key):
		return station_images[key]
	var s := int(Catalog.tier_spec(lv).canvas)
	var im := P.blank(s, s)
	var pal: Dictionary = PALETTES.get(id, PALETTES["truss"]).duplicate()
	pal.accent = Color(pal.accent).lerp(tint, 0.45)
	match id:
		"ring":
			_draw_ring_station(im, s, lv, pal)
		"truss":
			_draw_truss_station(im, s, lv, pal)
		"drydock":
			_draw_drydock_station(im, s, lv, pal)
		"fortress":
			_draw_fortress_station(im, s, lv, pal)
		"spindle":
			_draw_spindle_station(im, s, lv, pal)
		_:
			_draw_truss_station(im, s, lv, pal)
	_add_micro_grain(im, hash([id, lv]))
	if pending:
		im.adjust_bcs(0.82, 0.85, 0.40)
		for x in range(8, s - 12, 10):
			P.line(im, Vector2(x, s - 12), Vector2(x + 5, s - 6), HAZARD, 2)
	elif upgrading:
		for x in range(10, s - 14, 14):
			P.line(im, Vector2(x, 6), Vector2(x + 6, 12), HAZARD, 2)
	if station_images.size() >= CACHE_LIMIT:
		station_images.erase(station_images.keys().front())
	station_images[key] = im
	return im

static func station_texture(model_id: String, level: int, tint: Color, pending: bool = false, upgrading: bool = false) -> Texture2D:
	var key := [model_id, level, tint, pending, upgrading]
	if not layouts.has(key):
		if layouts.size() >= CACHE_LIMIT:
			layouts.erase(layouts.keys().front())
		layouts[key] = ImageTexture.create_from_image(station_image(model_id, level, tint, pending, upgrading))
	return layouts[key]

## Building-slot icons (retained for the 10 industrial building types)
static func plate(im: Image, box: Rect2i, paint: Color = METAL) -> void:
	if box.size.x <= 0 or box.size.y <= 0:
		return
	im.fill_rect(box, INK)
	if box.size.x > 2 and box.size.y > 2:
		im.fill_rect(box.grow(-1), paint.darkened(0.24))
	if box.size.x > 5 and box.size.y > 5:
		im.fill_rect(Rect2i(box.position + Vector2i(1, 1), box.size - Vector2i(4, 4)), paint)
		im.fill_rect(Rect2i(box.position + Vector2i(2, 1), Vector2i(box.size.x - 5, 1)), paint.lightened(0.38))

static func pipe(im: Image, a: Vector2i, b: Vector2i, width: int = 5) -> void:
	P.line(im, a, b, INK, width)
	if width > 2:
		P.line(im, a + Vector2i.ONE, b + Vector2i.ONE, METAL, width - 2)
	P.line(im, a + Vector2i.ONE, b + Vector2i.ONE, LIGHT)

static func tank(im: Image, at: Vector2, radius: int, tint: Color) -> void:
	if radius <= 1:
		return
	P.ellipse(im, at, Vector2.ONE * radius, INK)
	if radius > 2:
		P.ellipse(im, at - Vector2.ONE, Vector2.ONE * (radius - 2), tint.darkened(0.30))
	if radius > 4:
		P.ellipse(im, at - Vector2(2, 3), Vector2.ONE * (radius - 4), tint)
		P.ellipse(im, at - Vector2(radius * 0.28, radius * 0.35), Vector2(radius * 0.38, radius * 0.16), tint.lightened(0.45))

static func sprite(kind: int, tint: Color) -> Image:
	var im := P.blank(ICON_SIZE, ICON_SIZE)
	var stripe := tint.lightened(0.12)
	match kind:
		-1:
			plate(im, Rect2i(5, 30, 70, 18))
			plate(im, Rect2i(31, 4, 18, 72))
			P.polygon(im, [[17, 27], [27, 15], [52, 15], [64, 28], [64, 49], [52, 61], [28, 61], [17, 49]], INK)
			P.polygon(im, [[20, 28], [29, 18], [51, 18], [60, 28], [60, 48], [50, 57], [30, 57], [20, 47]], METAL)
			tank(im, Vector2(40, 36), 15, stripe.darkened(0.18))
			plate(im, Rect2i(28, 60, 24, 10), stripe)
			for x in [30, 36, 42, 48]:
				P.rect(im, x, 65, 2, 2, GLASS)
		I.Module.MINE:
			for x in [7, 36, 65]:
				pipe(im, Vector2i(37, 19), Vector2i(x, 52))
				pipe(im, Vector2i(x, 47), Vector2i(37, 35), 3)
				plate(im, Rect2i(x - 3, 47, 12, 15), RUST)
				P.polygon(im, [[x - 2, 62], [x + 8, 62], [x + 3, 74]], LIGHT)
			plate(im, Rect2i(26, 8, 28, 27))
			for x in range(30, 48, 5):
				P.rect(im, x, 13, 2, 12, HAZARD)
		I.Module.REFINERY:
			plate(im, Rect2i(6, 43, 67, 23))
			for column in [[10, 16], [27, 7], [46, 14], [60, 25]]:
				var x: int = column[0]
				var y: int = column[1]
				plate(im, Rect2i(x, y, 10, 49 - y), RUST)
				plate(im, Rect2i(x - 2, y, 14, 7), LIGHT)
				P.rect(im, x + 1, y + 13, 8, 3, HAZARD)
			for x in [14, 33, 52]:
				plate(im, Rect2i(x, 52, 13, 9), SHADOW)
		I.Module.YARD:
			plate(im, Rect2i(6, 49, 68, 21))
			for x in [6, 60]:
				plate(im, Rect2i(x, 8, 14, 55))
				for y in range(14, 46, 9):
					plate(im, Rect2i(x - 3, y, 20, 7), RUST)
					P.rect(im, x + 2, y + 1, 6, 2, HAZARD)
				plate(im, Rect2i(x - 2, 4, 18, 8), LIGHT)
			plate(im, Rect2i(29, 56, 22, 16), stripe)
		I.Module.DEFENSE:
			pipe(im, Vector2i(12, 12), Vector2i(64, 64), 6)
			pipe(im, Vector2i(12, 64), Vector2i(64, 12), 6)
			for p: Vector2i in [Vector2i(17, 17), Vector2i(63, 17), Vector2i(17, 63), Vector2i(63, 63)]:
				tank(im, p, 9, METAL)
				var ray := Vector2(40, 40).direction_to(p)
				P.line(im, p, p + Vector2i(ray * 16), LIGHT, 3)
			P.polygon(im, [[21, 30], [31, 20], [49, 20], [60, 31], [60, 49], [50, 60], [30, 60], [21, 49]], SHADOW)
			tank(im, Vector2(40, 40), 14, stripe)
		I.Module.HABITAT:
			P.ellipse(im, Vector2(40, 40), Vector2(36, 34), INK)
			P.ellipse(im, Vector2(40, 39), Vector2(33, 31), METAL)
			P.ellipse(im, Vector2(40, 39), Vector2(26, 24), stripe.darkened(0.24))
			P.ellipse(im, Vector2(40, 40), Vector2(22, 20), Color.TRANSPARENT)
			for spoke in 3:
				var v := Vector2.from_angle(spoke * TAU / 3.0 - PI / 2)
				pipe(im, Vector2i(39, 39), Vector2i(Vector2(39, 39) + v * 25), 4)
			for lamp in 20:
				var p := Vector2(40, 39) + Vector2.from_angle(lamp * TAU / 20) * Vector2(30, 28)
				P.rect(im, roundi(p.x), roundi(p.y), 2, 2, GLASS)
			tank(im, Vector2(40, 40), 8, LIGHT)
		I.Module.SOLAR:
			pipe(im, Vector2i(5, 38), Vector2i(72, 38), 5)
			for x in [3, 48]:
				plate(im, Rect2i(x, 11, 29, 58), PANEL)
				for col in range(x + 4, x + 26, 8):
					for row in range(15, 64, 9):
						im.fill_rect(Rect2i(col, row, 6, 7), Color("587f9f"))
						P.rect(im, col, row, 6, 1, Color("93b5bb"))
			plate(im, Rect2i(35, 28, 10, 25), stripe)
		I.Module.CHEMICAL:
			pipe(im, Vector2i(15, 24), Vector2i(36, 60), 6)
			pipe(im, Vector2i(38, 58), Vector2i(61, 24), 6)
			pipe(im, Vector2i(15, 24), Vector2i(61, 24), 6)
			tank(im, Vector2(21, 26), 17, Color("809594"))
			tank(im, Vector2(60, 26), 17, Color("809594"))
			tank(im, Vector2(41, 56), 19, stripe.darkened(0.16))
		I.Module.ELECTRONICS:
			plate(im, Rect2i(18, 23, 46, 41), SHADOW)
			for x in range(10, 72, 8):
				var top: int = 5 if x % 3 == 0 else 12
				plate(im, Rect2i(x, top, 5, 63 - top), LIGHT)
				P.rect(im, x + 1, top, 3, 4, GLASS)
			plate(im, Rect2i(19, 34, 44, 21), PANEL)
			for x in range(23, 58, 8):
				plate(im, Rect2i(x, 39, 6, 10), stripe)
		I.Module.COMPONENTS:
			plate(im, Rect2i(8, 25, 64, 34), METAL)
			for pos: Vector2i in [Vector2i(23, 31), Vector2i(54, 48)]:
				for tooth in 8:
					var pin := Vector2i(Vector2(pos) + Vector2.from_angle(tooth * TAU / 8.0) * 16.0)
					plate(im, Rect2i(pin - Vector2i(3, 3), Vector2i(7, 7)), LIGHT)
				tank(im, pos, 15, METAL)
				tank(im, pos, 7, RUST)
			plate(im, Rect2i(35, 28, 12, 25), stripe)
		I.Module.RECYCLER:
			plate(im, Rect2i(25, 32, 30, 42), METAL)
			P.polygon(im, [[6, 9], [20, 11], [32, 30], [24, 37], [11, 29]], SHADOW)
			P.polygon(im, [[74, 9], [60, 11], [48, 30], [56, 37], [69, 29]], SHADOW)
			for x in [13, 59]:
				plate(im, Rect2i(x, 19, 7, 13), RUST)
			plate(im, Rect2i(18, 32, 46, 17), RUST)
			for x in range(22, 58, 7):
				P.line(im, Vector2(x, 36), Vector2(x + 3, 43), HAZARD, 2)
			for y in range(53, 69, 5):
				P.rect(im, 29, y, 21, 2, LIGHT)
	return im

static func module_texture(kind: int, tint: Color) -> Texture2D:
	var key := "%d:%s" % [kind, tint.to_html()]
	if not modules.has(key):
		modules[key] = ImageTexture.create_from_image(module_image(kind, tint))
	return modules[key]

static func module_image(kind: int, tint: Color) -> Image:
	var key := "%d:%s" % [kind, tint.to_html()]
	if not module_images.has(key):
		module_images[key] = sprite(kind, tint)
	return module_images[key]

static func bake(geom: Dictionary, tint: Color) -> Texture2D:
	var model_id := String(geom.get("station_model", Catalog.DEFAULT_MODEL))
	var level := int(geom.get("level", 1))
	var use_tint: Color = geom.get("outpost_tint", tint)
	return station_texture(model_id, level, use_tint, bool(geom.get("pending", false)), bool(geom.get("upgrading", false)))

static func draw_layout(target: CanvasItem, geom: Dictionary, origin: Vector2, angle: float, scale_factor: float, tint: Color, modulation: Color = Color.WHITE) -> void:
	var tex := bake(geom, tint)
	target.draw_set_transform(origin, angle, Vector2.ONE * scale_factor)
	target.draw_texture_rect(tex, Rect2(-Vector2(geom.size) * 0.5, geom.size), false, modulation)
	target.draw_set_transform(Vector2.ZERO)
