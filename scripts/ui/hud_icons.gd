extends RefCounted

## Crisp procedural minimalist sci-fi HUD icons (cached ImageTexture).

static var _cache: Dictionary = {}

static func icon(kind: String, tone: Color = Color("e2e8f0"), px: int = 16) -> ImageTexture:
	var key := "%s_%d_%s" % [kind, px, tone.to_html(false)]
	if _cache.has(key):
		return _cache[key]
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var dim := Color(tone.r, tone.g, tone.b, 0.35)
	_draw_glyph(img, kind, tone, dim, px)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex

static func _px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)

static func _line(img: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	var dx := absi(x1 - x0)
	var dy := -absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	var x := x0
	var y := y0
	while true:
		_px(img, x, y, c)
		if x == x1 and y == y1:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x += sx
		if e2 <= dx:
			err += dx
			y += sy

static func _rect(img: Image, x0: int, y0: int, x1: int, y1: int, c: Color, fill := false) -> void:
	if fill:
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				_px(img, x, y, c)
	else:
		_line(img, x0, y0, x1, y0, c)
		_line(img, x0, y1, x1, y1, c)
		_line(img, x0, y0, x0, y1, c)
		_line(img, x1, y0, x1, y1, c)

static func _ring(img: Image, cx: int, cy: int, r: int, c: Color) -> void:
	for deg in range(0, 360, 6):
		var rad := deg_to_rad(float(deg))
		_px(img, cx + roundi(cos(rad) * r), cy + roundi(sin(rad) * r), c)

static func _draw_glyph(img: Image, kind: String, c: Color, dim: Color, s: int) -> void:
	var m := s / 2
	var e := s - 2
	match kind:
		"port", "station":
			_ring(img, m, m, m - 2, c)
			_rect(img, m - 2, m - 2, m + 2, m + 2, dim, true)
			_line(img, 1, m, m - 3, m, c)
			_line(img, m + 3, m, e, m, c)
			_line(img, m, 1, m, m - 3, c)
			_line(img, m, m + 3, m, e, c)
		"person", "contacts":
			_ring(img, m, 4, 2, c)
			_rect(img, m - 1, 3, m + 1, 5, dim, true)
			_line(img, 3, e - 1, 5, m + 2, c)
			_line(img, 5, m + 2, s - 6, m + 2, c)
			_line(img, s - 6, m + 2, s - 4, e - 1, c)
			_line(img, 3, e - 1, s - 4, e - 1, dim)
		"assets", "fleet", "yard":
			# Sleek arrowhead starship silhouette
			_line(img, m, 2, e - 1, e - 2, c)
			_line(img, m, 2, 2, e - 2, c)
			_line(img, 2, e - 2, m, e - 5, c)
			_line(img, e - 1, e - 2, m, e - 5, c)
			_line(img, m, 5, m, e - 5, dim)
		"territory", "chart", "map":
			_ring(img, m, m, m - 2, dim)
			_ring(img, m, m, m / 2, c)
			_rect(img, m - 1, m - 1, m + 1, m + 1, c, true)
			_px(img, e - 2, 3, c)
			_px(img, 3, e - 2, c)
		"chronicle", "log":
			_rect(img, 3, 2, e - 2, e - 1, c, false)
			_line(img, 5, 5, e - 4, 5, c)
			_line(img, 5, 8, e - 4, 8, dim)
			_line(img, 5, 11, e - 6, 11, dim)
		"affairs", "alert":
			_line(img, m, 2, e - 1, e - 1, c)
			_line(img, m, 2, 2, e - 1, c)
			_line(img, 2, e - 1, e - 1, e - 1, c)
			_line(img, m, 6, m, e - 5, c)
			_px(img, m, e - 3, c)
		"market":
			_line(img, 2, 6, e - 1, 6, c)
			_line(img, e - 4, 3, e - 1, 6, c)
			_line(img, e - 4, 9, e - 1, 6, c)
			_line(img, 2, 11, e - 1, 11, dim)
			_line(img, 5, 8, 2, 11, c)
			_line(img, 5, 14, 2, 11, c)
		"refit", "maint":
			_line(img, 3, e - 2, e - 3, 3, c)
			_line(img, 4, e - 2, e - 2, 4, c)
			_rect(img, e - 5, 2, e - 2, 5, dim, true)
			_rect(img, 2, e - 5, 5, e - 2, c, false)
		"nav":
			_line(img, 3, e - 2, e - 2, 3, c)
			_line(img, e - 2, 3, m + 1, e - 2, c)
			_line(img, 3, e - 2, m, m + 1, c)
			_line(img, m, m + 1, m + 1, e - 2, c)
		"jump":
			_line(img, 3, 4, 8, m, c)
			_line(img, 3, e - 3, 8, m, c)
			_line(img, 8, 4, e - 2, m, c)
			_line(img, 8, e - 3, e - 2, m, c)
		"mine":
			_line(img, 3, 4, e - 3, 4, c)
			_line(img, m, 4, m, e - 2, c)
			_line(img, 3, 4, 5, 7, dim)
			_line(img, e - 3, 4, e - 5, 7, dim)
		"combat", "tactics":
			_ring(img, m, m, m - 3, c)
			_line(img, m, 1, m, 4, c)
			_line(img, m, e - 3, m, e, c)
			_line(img, 1, m, 4, m, c)
			_line(img, e - 3, m, e, m, c)
			_px(img, m, m, c)
		"dock":
			_line(img, 3, 3, 3, e - 2, c)
			_line(img, 3, 3, 7, 3, c)
			_line(img, 3, e - 2, 7, e - 2, c)
			_line(img, e - 2, m, 7, m, c)
			_line(img, 10, m - 3, 7, m, c)
			_line(img, 10, m + 3, 7, m, c)
		"undock":
			_line(img, 3, 3, 3, e - 2, dim)
			_line(img, 6, m, e - 2, m, c)
			_line(img, e - 5, m - 3, e - 2, m, c)
			_line(img, e - 5, m + 3, e - 2, m, c)
		"credits":
			_ring(img, m, m, m - 2, c)
			_line(img, m, 2, m, e - 1, c)
		"hull":
			_line(img, m, 2, e - 2, 5, c)
			_line(img, m, 2, 3, 5, c)
			_line(img, 3, 5, 4, m + 3, c)
			_line(img, e - 2, 5, e - 3, m + 3, c)
			_line(img, 4, m + 3, m, e - 1, c)
			_line(img, e - 3, m + 3, m, e - 1, c)
			_line(img, m, 4, m, e - 3, dim)
		"fuel":
			_line(img, m, 2, e - 3, m + 2, c)
			_line(img, m, 2, 4, m + 2, c)
			_line(img, 4, m + 2, m, e - 1, c)
			_line(img, e - 3, m + 2, m, e - 1, c)
			_rect(img, m - 1, m, m + 1, m + 2, dim, true)
		"ai":
			_rect(img, 4, 4, e - 3, e - 3, c, false)
			_rect(img, 6, 6, e - 5, e - 5, dim, true)
			_line(img, 6, 2, 6, 4, c)
			_line(img, e - 5, 2, e - 5, 4, c)
			_line(img, 6, e - 3, 6, e - 1, c)
			_line(img, e - 5, e - 3, e - 5, e - 1, c)
			_line(img, 2, 6, 4, 6, c)
			_line(img, 2, e - 5, 4, e - 5, c)
			_line(img, e - 3, 6, e - 1, 6, c)
			_line(img, e - 3, e - 5, e - 1, e - 5, c)
		"system":
			_ring(img, m, m, m - 4, c)
			_line(img, m, 1, m, 3, c)
			_line(img, m, e - 2, m, e, c)
			_line(img, 1, m, 3, m, c)
			_line(img, e - 2, m, e, m, c)
		"ok":
			_line(img, 3, m, m - 1, e - 3, c)
			_line(img, m - 1, e - 3, e - 2, 4, c)
		"company":
			_rect(img, 3, 5, m, e - 1, c, false)
			_rect(img, m, 2, e - 2, e - 1, c, false)
			_px(img, m + 2, 5, dim)
			_px(img, m + 2, 8, dim)
			_px(img, 5, 8, dim)
		_:
			_rect(img, 3, 3, e - 2, e - 2, c, false)
