extends Control
## Dibuja el tablero, los dados y las fichas. No tiene reglas: solo lee el estado de GameState.

signal cell_clicked(i: int)
signal step_started

var game = null
var board: Dictionary = {}
var shown: Dictionary = {}       # id del jugador -> casilla donde se dibuja su ficha
var tok: Dictionary = {}         # id del jugador -> Vector2 mientras se desliza
var rolling: bool = false
var dice_override: Array = []
var _flick: Array = [1, 1]
var _flick_t: float = 0.0
var pot_shown: int = 0           # bote de vacaciones que se dibuja (se actualiza al terminar las animaciones)
var _last_pot: int = 0
var _pot_flash: float = 0.0
var face: Dictionary = {}        # id del jugador -> ángulo hacia donde mira mientras se desliza
var tex_body: Texture2D = null
var tex_eyes: Texture2D = null
var flags: Dictionary = {}        # grupo -> bandera (Texture2D o null)
var flags_blur: Dictionary = {}   # grupo -> versión difuminada para el fondo de la casilla
var icons: Dictionary = {}        # clave -> ícono (Texture2D o null)
var jail_shown: Dictionary = {}   # id del jugador -> si se dibuja "en prisión" (se sincroniza con shown)
var font_custom: Font = null      # fuente opcional: assets/fonts/board_font.ttf|otf
var _cell_style: StyleBoxFlat
var _overlay_style: StyleBoxFlat
var _border_cache: Dictionary = {}
const FS_NAME: int = 12
const FS_PRICE: int = 12


func _ready() -> void:
	if ResourceLoader.exists("res://assets/img/token_body.png"):
		tex_body = load("res://assets/img/token_body.png") as Texture2D
	if ResourceLoader.exists("res://assets/img/token_eyes.png"):
		tex_eyes = load("res://assets/img/token_eyes.png") as Texture2D
	for ext in ["ttf", "otf", "woff2"]:
		var fpath: String = "res://assets/fonts/board_font.%s" % ext
		if ResourceLoader.exists(fpath):
			font_custom = load(fpath) as Font
			break
	_cell_style = StyleBoxFlat.new()
	_cell_style.bg_color = Color("#211d36")
	_cell_style.set_corner_radius_all(6)
	_overlay_style = StyleBoxFlat.new()
	_overlay_style.bg_color = Color(0, 0, 0, 0.65)
	_overlay_style.set_corner_radius_all(6)


func setup(g, b: Dictionary) -> void:
	game = g
	board = b
	sync_positions()


func sync_positions() -> void:
	shown.clear()
	jail_shown.clear()
	tok.clear()
	if game != null:
		for p in game.s["players"]:
			shown[p["id"]] = p["pos"]
			jail_shown[p["id"]] = p["in_jail"]
	queue_redraw()


func _process(delta: float) -> void:
	if pot_shown != _last_pot:
		_last_pot = pot_shown
		_pot_flash = 1.0
	if _pot_flash > 0.0:
		_pot_flash = maxf(0.0, _pot_flash - delta * 1.6)
		queue_redraw()
	if rolling:
		_flick_t += delta
		if _flick_t > 0.07:
			_flick_t = 0.0
			_flick = [randi_range(1, 6), randi_range(1, 6)]
		queue_redraw()


# ---------- geometría (idéntica al tablero web) ----------
func _dims() -> Dictionary:
	var w: float = minf(size.x, size.y)
	var cn: float = w * 84.0 / 720.0
	return {"w": w, "cn": cn, "cw": (w - 2.0 * cn) / 9.0}


func board_size() -> float:
	return minf(size.x, size.y)


# Esquina superior izquierda del tablero: lo centra dentro del espacio disponible.
func origin() -> Vector2:
	var w: float = board_size()
	return Vector2((size.x - w) / 2.0, (size.y - w) / 2.0)


func cell_rect(i: int) -> Rect2:
	var r: Rect2 = _local_rect(i)
	r.position += origin()
	return r


func _local_rect(i: int) -> Rect2:
	var d: Dictionary = _dims()
	var w: float = d["w"]
	var cn: float = d["cn"]
	var cw: float = d["cw"]
	if i == 0:
		return Rect2(0, 0, cn, cn)
	if i < 10:
		return Rect2(cn + (i - 1) * cw, 0, cw, cn)
	if i == 10:
		return Rect2(w - cn, 0, cn, cn)
	if i < 20:
		return Rect2(w - cn, cn + (i - 11) * cw, cn, cw)
	if i == 20:
		return Rect2(w - cn, w - cn, cn, cn)
	if i < 30:
		return Rect2(w - cn - (i - 20) * cw, w - cn, cw, cn)
	if i == 30:
		return Rect2(0, w - cn, cn, cn)
	return Rect2(0, w - cn - (i - 30) * cw, cn, cw)


func _strip_rect(i: int) -> Rect2:
	var r: Rect2 = cell_rect(i)
	var t: float = minf(r.size.x, r.size.y) * 0.2
	if i < 10:
		return Rect2(r.position.x, r.end.y - t, r.size.x, t)
	if i < 20:
		return Rect2(r.position.x, r.position.y, t, r.size.y)
	if i < 30:
		return Rect2(r.position.x, r.position.y, r.size.x, t)
	return Rect2(r.end.x - t, r.position.y, t, r.size.y)


func _center(i: int) -> Vector2:
	return cell_rect(posmod(i, 40)).get_center()


# ---------- dibujo ----------
func _draw() -> void:
	if game == null:
		return
	var d: Dictionary = _dims()
	var w: float = d["w"]
	draw_rect(Rect2(origin(), Vector2(w, w)), Color("#14121f"))
	var font: Font = font_custom if font_custom != null else ThemeDB.fallback_font
	for i in 40:
		_draw_cell(i, font)
	_draw_dice(w)
	_draw_tokens()


# ---------- banderas e íconos (PNG opcionales en assets/img/flags y assets/img/icons) ----------
func _flag(group: String) -> Texture2D:
	if not flags.has(group):
		var path: String = "res://assets/img/flags/%s.png" % group
		var tex: Texture2D = null
		if ResourceLoader.exists(path):
			tex = load(path) as Texture2D
		flags[group] = tex
		flags_blur[group] = _make_blur(tex) if tex != null else null
	return flags[group]


# Fondo difuminado: la bandera se reduce a 8x8 píxeles y se estira (el filtro lineal la suaviza).
func _make_blur(tex: Texture2D) -> Texture2D:
	var im: Image = tex.get_image()
	if im == null:
		return null
	im.convert(Image.FORMAT_RGBA8)
	im.resize(8, 8, Image.INTERPOLATE_LANCZOS)
	var sum: Color = Color(0, 0, 0, 0)
	var n: float = 0.0
	for y in 8:
		for x in 8:
			var c: Color = im.get_pixel(x, y)
			if c.a > 0.5:
				sum += Color(c.r, c.g, c.b, 1.0)
				n += 1.0
	var avg: Color = Color(0.2, 0.2, 0.3, 1.0)
	if n > 0.0:
		avg = Color(sum.r / n, sum.g / n, sum.b / n, 1.0)
	for y in 8:
		for x in 8:
			var c2: Color = im.get_pixel(x, y)
			if c2.a > 0.5:
				im.set_pixel(x, y, Color(c2.r, c2.g, c2.b, 1.0))
			else:
				im.set_pixel(x, y, avg)
	return ImageTexture.create_from_image(im)


# Clave del ícono de cada casilla (también se puede forzar con un campo "icon" en board.json).
func _icon_key(sq: Dictionary) -> String:
	if sq.has("icon"):
		return str(sq["icon"])
	var t: String = str(sq["type"])
	var nm: String = str(sq["name"]).to_lower()
	if t == "property":
		return ""
	if t == "utility":
		return "power" if nm.contains("power") else "water"
	if t == "tax":
		return "tax_earnings" if nm.contains("earn") else "tax_premium"
	return t


func _icon(key: String) -> Texture2D:
	if key == "":
		return null
	if not icons.has(key):
		var path: String = "res://assets/img/icons/%s.png" % key
		var tex: Texture2D = null
		if ResourceLoader.exists(path):
			tex = load(path) as Texture2D
		icons[key] = tex
	return icons[key]


# Punto del borde interior de la casilla (el que da al centro del tablero), donde va la bandera.
func _edge_center(i: int, r: Rect2) -> Vector2:
	if i < 10:
		return Vector2(r.get_center().x, r.end.y)
	if i < 20:
		return Vector2(r.position.x, r.get_center().y)
	if i < 30:
		return Vector2(r.get_center().x, r.position.y)
	return Vector2(r.end.x, r.get_center().y)


# Ángulo del texto y la bandera: arriba y abajo van rectos; en los lados giran para que el "piso" mire hacia afuera.
func _cell_angle(i: int) -> float:
	if i > 10 and i < 20:
		return -PI / 2.0
	if i > 30 and i < 40:
		return PI / 2.0
	return 0.0


func _rounded_points(rc: Rect2, rad: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	var centers: Array = [
		Vector2(rc.end.x - rad, rc.position.y + rad),
		Vector2(rc.end.x - rad, rc.end.y - rad),
		Vector2(rc.position.x + rad, rc.end.y - rad),
		Vector2(rc.position.x + rad, rc.position.y + rad),
	]
	for q in 4:
		var cc: Vector2 = centers[q]
		for k in 5:
			var a: float = -PI / 2.0 + (PI / 2.0) * float(q) + (PI / 2.0) * float(k) / 4.0
			pts.append(cc + Vector2(cos(a), sin(a)) * rad)
	return pts


# Fondo difuminado de la bandera, con esquinas redondeadas y girado igual que la casilla.
func _draw_blur(i: int, r: Rect2, blur: Texture2D) -> void:
	var vertical: bool = (i > 10 and i < 20) or (i > 30 and i < 40)
	var lw: float = r.size.y if vertical else r.size.x
	var lh: float = r.size.x if vertical else r.size.y
	var rc: Rect2 = Rect2(-lw / 2.0 + 1.0, -lh / 2.0 + 1.0, lw - 2.0, lh - 2.0)
	var pts: PackedVector2Array = _rounded_points(rc, 6.0)
	var uvs: PackedVector2Array = PackedVector2Array()
	for p in pts:
		uvs.append((p - rc.position) / rc.size)
	draw_set_transform(r.get_center(), _cell_angle(i), Vector2.ONE)
	draw_colored_polygon(pts, Color(1, 1, 1, 0.4), uvs, blur)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_circle_tex(tex: Texture2D, c: Vector2, rad: float, rot: float) -> void:
	var pts: PackedVector2Array = PackedVector2Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	for k in 32:
		var a: float = TAU * float(k) / 32.0
		pts.append(Vector2(cos(a), sin(a)) * rad)
		uvs.append(Vector2(0.5 + cos(a) * 0.5, 0.5 + sin(a) * 0.5))
	draw_set_transform(c, rot, Vector2.ONE)
	draw_colored_polygon(pts, Color.WHITE, uvs, tex)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_flag_circle(i: int, r: Rect2, flag: Texture2D, group: String, sc: float) -> void:
	var rad: float = 13.0 * sc
	var c: Vector2 = _edge_center(i, r)
	if flag != null:
		_draw_circle_tex(flag, c, rad, _cell_angle(i))
	else:
		draw_circle(c, rad, Color(board["groups"][group]))
	draw_arc(c, rad, 0.0, TAU, 32, Color(0, 0, 0, 0.6), 1.5)


# Casas (cuadritos verdes) y hotel (rectángulo rojo): una fila pegada a la bandera, hacia dentro de la casilla.
func _draw_houses(i: int, r: Rect2, h: int, sc: float) -> void:
	if h <= 0:
		return
	var inward: Vector2 = Vector2.RIGHT
	var axis: Vector2 = Vector2.DOWN
	if i < 10:
		inward = Vector2.UP
		axis = Vector2.RIGHT
	elif i < 20:
		inward = Vector2.RIGHT
		axis = Vector2.DOWN
	elif i < 30:
		inward = Vector2.DOWN
		axis = Vector2.RIGHT
	else:
		inward = Vector2.LEFT
		axis = Vector2.DOWN
	var base: Vector2 = _edge_center(i, r) + inward * 22.0 * sc
	var n: int = 1 if h == 5 else h
	var col: Color = Color("#cc0000") if h == 5 else Color("#33cc33")
	var sz: Vector2 = Vector2(7.0, 7.0) * sc
	if h == 5:
		sz = Vector2(16.0, 7.0) * sc if axis.x != 0.0 else Vector2(7.0, 16.0) * sc
	for k in n:
		var c: Vector2 = base + axis * (float(k) - float(n - 1) / 2.0) * 9.0 * sc
		draw_rect(Rect2(c - sz / 2.0, sz), col)
		draw_rect(Rect2(c - sz / 2.0, sz), Color(0, 0, 0, 0.5), false, 1.0)


func _draw_corner(sq: Dictionary, r: Rect2, font: Font, ic: Texture2D, sc: float) -> void:
	var nm: String = str(sq["name"])
	if ic != null:
		var s2: float = r.size.x * 0.5
		draw_texture_rect(ic, Rect2(r.get_center() - Vector2(s2 / 2.0, s2 / 2.0 + 4.0 * sc), Vector2(s2, s2)), false)
		draw_string(font, Vector2(r.position.x, r.end.y - 8.0), nm, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, FS_NAME + 1, Color.WHITE)
	else:
		draw_multiline_string(font, Vector2(r.position.x + 2.0, r.get_center().y), nm, HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 4.0, FS_NAME + 2, 3, Color.WHITE)
	if str(sq["type"]) == "vacation" and game.s["rules"]["vacation_cash"] and game.s["phase"] != "lobby":
		var fsz: int = 16 + int(7.0 * _pot_flash)
		var col: Color = Color.WHITE.lerp(Color("#ffd54a"), 0.6 + 0.4 * _pot_flash)
		draw_string(font, Vector2(r.position.x, r.position.y + 20.0), "$%d" % pot_shown, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fsz, col)


# Casillas de los lados. Arriba: precio arriba, nombre al medio, bandera abajo. Abajo y en las columnas
# laterales: bandera hacia el centro, nombre al medio y precio en el borde exterior (el "piso" del texto
# queda hacia afuera en los lados).
func _draw_side_cell(i: int, sq: Dictionary, r: Rect2, font: Font, ic: Texture2D, sc: float) -> void:
	var vertical: bool = (i > 10 and i < 20) or (i > 30 and i < 40)
	var ang: float = _cell_angle(i)
	var lw: float = r.size.x
	var lh: float = r.size.y
	if vertical:
		lw = r.size.y
		lh = r.size.x
	var outer_up: bool = i < 10
	var price: String = ""
	if sq.has("price"):
		price = "$%d" % int(sq["price"])
	elif sq.has("percent"):
		price = "%d%%" % int(sq["percent"])
	elif sq.has("amount"):
		price = "$%d" % int(sq["amount"])
	var name_y: float = -lh / 2.0 + 32.0
	var price_y: float = -lh / 2.0 + 16.0
	var icon_y: float = lh / 2.0 - 16.0 * sc
	if not outer_up:
		name_y = -lh / 2.0 + 38.0
		price_y = lh / 2.0 - 6.0
		icon_y = -lh / 2.0 + 16.0 * sc
	draw_set_transform(r.get_center(), ang, Vector2.ONE)
	draw_multiline_string(font, Vector2(-lw / 2.0 + 2.0, name_y), str(sq["name"]), HORIZONTAL_ALIGNMENT_CENTER, lw - 4.0, FS_NAME, 3, Color.WHITE)
	if price != "":
		draw_string(font, Vector2(-lw / 2.0, price_y), price, HORIZONTAL_ALIGNMENT_CENTER, lw, FS_PRICE, Color("#bbbbbb"))
	if ic != null:
		var s2: float = 48.0 * sc
		draw_texture_rect(ic, Rect2(-s2 / 2.0, icon_y - s2 / 2.0, s2, s2), false)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _border_style(hex: String) -> StyleBoxFlat:
	if not _border_cache.has(hex):
		var sb: StyleBoxFlat = StyleBoxFlat.new()
		sb.draw_center = false
		sb.set_border_width_all(3)
		sb.border_color = Color(hex)
		sb.set_corner_radius_all(6)
		_border_cache[hex] = sb
	return _border_cache[hex]


func _draw_cell(i: int, font: Font) -> void:
	var sq: Dictionary = game.squares[i]
	var r: Rect2 = cell_rect(i)
	var sc: float = board_size() / 720.0
	var t: String = sq["type"]
	draw_style_box(_cell_style, r.grow(-1.0))
	var pr: Dictionary = {}
	if game.s["props"].has(i):
		pr = game.s["props"][i]
	var flag: Texture2D = null
	if t == "property":
		var grp: String = str(sq["group"])
		flag = _flag(grp)
		var blur: Texture2D = flags_blur.get(grp)
		if blur != null:
			_draw_blur(i, r, blur)
	var ic: Texture2D = _icon(_icon_key(sq))
	if i == 0 or i == 10 or i == 20 or i == 30:
		_draw_corner(sq, r, font, ic, sc)
	else:
		_draw_side_cell(i, sq, r, font, ic, sc)
	if t == "property":
		_draw_houses(i, r, int(pr["houses"]), sc)
	if not pr.is_empty() and pr["owner"] >= 0:
		draw_style_box(_border_style(str(game.s["players"][pr["owner"]]["color"])), r.grow(-2.0))
		if pr["mortgaged"]:
			draw_style_box(_overlay_style, r.grow(-1.0))
			draw_string(font, Vector2(r.position.x, r.get_center().y), "HIPOTECA", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 11, Color.WHITE)
	if t == "property":
		_draw_flag_circle(i, r, flag, str(sq["group"]), sc)


func _draw_die(v: int, pos: Vector2, sz: float) -> void:
	draw_rect(Rect2(pos, Vector2(sz, sz)), Color.WHITE)
	var layouts: Dictionary = {
		1: [[1, 1]], 2: [[0, 0], [2, 2]], 3: [[0, 0], [1, 1], [2, 2]],
		4: [[0, 0], [2, 0], [0, 2], [2, 2]], 5: [[0, 0], [2, 0], [1, 1], [0, 2], [2, 2]],
		6: [[0, 0], [2, 0], [0, 1], [2, 1], [0, 2], [2, 2]],
	}
	for pip in layouts[v]:
		draw_circle(pos + Vector2(sz * (0.2 + 0.3 * pip[0]), sz * (0.2 + 0.3 * pip[1])), sz * 0.07, Color("#222222"))


func _draw_dice(w: float) -> void:
	if game.s["phase"] == "lobby":
		return
	var dv: Array = game.s["dice"]
	if rolling:
		dv = _flick
	elif dice_override.size() == 2:
		dv = dice_override
	var sz: float = w * 70.0 / 720.0
	var y: float = origin().y + w * (84.0 + 40.0) / 720.0
	_draw_die(int(dv[0]), Vector2(origin().x + w / 2.0 - sz * 1.2, y), sz)
	_draw_die(int(dv[1]), Vector2(origin().x + w / 2.0 + sz * 0.2, y), sz)


func _draw_tokens() -> void:
	var sc: float = board_size() / 720.0
	var tsize: float = 30.0 * sc
	var half: float = tsize / 2.0
	for p in game.s["players"]:
		if p["bankrupt"]:
			continue
		var pid: int = p["id"]
		var pos: Vector2
		var angle: float = 0.0
		var cell: int = int(shown.get(pid, p["pos"]))
		if tok.has(pid):
			pos = tok[pid]
			angle = float(face.get(pid, 0.0))
		else:
			var k: int = 0
			var n: int = 0
			for o in game.s["players"]:
				if o["bankrupt"] or tok.has(o["id"]) or int(shown.get(o["id"], o["pos"])) != cell:
					continue
				if o["id"] == pid:
					k = n
				n += 1
			var rows: int = int(ceil(float(n) / 3.0))
			var row: int = k / 3
			var in_row: int = mini(3, n - row * 3)
			var sp: float = 23.0 * sc
			pos = _center(cell) + Vector2((float(k % 3) - float(in_row - 1) / 2.0) * sp, (float(row) - float(rows - 1) / 2.0) * sp)
			if cell == 10:
				pos += _jail_offset(bool(jail_shown.get(pid, p["in_jail"])))
			angle = (_center(cell + 1) - _center(cell)).angle()   # mira hacia la casilla siguiente
		if game.s["phase"] == "play" and game.cur()["id"] == pid:
			draw_arc(pos, half * 1.1, 0.0, TAU, 28, Color.WHITE, 2.0)
		if tex_body != null:
			draw_texture_rect(tex_body, Rect2(pos - Vector2(half, half), Vector2(tsize, tsize)), false, Color(p["color"]))
			if tex_eyes != null:
				draw_set_transform(pos, angle, Vector2.ONE)
				draw_texture_rect(tex_eyes, Rect2(Vector2(-half, -half), Vector2(tsize, tsize)), false)
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			draw_circle(pos, half * 0.8, Color(p["color"]))
			draw_arc(pos, half * 0.8, 0.0, TAU, 24, Color.BLACK, 1.0)


# ---------- animación de movimiento: cada deslizamiento dura 0.25 s ----------
# En la casilla de prisión, los presos se dibujan un poco abajo y los que solo pasan o ya salieron, un poco arriba.
func _jail_offset(in_jail: bool) -> Vector2:
	var sc: float = board_size() / 720.0
	if in_jail:
		return Vector2(0.0, 8.0 * sc)
	return Vector2(0.0, -12.0 * sc)


func _pos_at(m: Dictionary, u: float) -> Vector2:
	var e: float = smoothstep(0.0, 1.0, u)
	if bool(m.get("lift", false)):
		return _center(10) + _jail_offset(true).lerp(_jail_offset(false), e)
	var steps: int = int(m["steps"])
	var p: Vector2
	if steps != 0:
		var f: float = float(m["from"]) + float(steps) * e
		var i0: int = floori(f)
		p = _center(i0).lerp(_center(i0 + 1), f - float(i0))
	else:
		p = _center(int(m["from"])).lerp(_center(int(m["to"])), e)
	if int(m["to"]) == 10:
		p += _jail_offset(bool(m.get("jail", false))) * e
	if int(m["from"]) == 10:
		p += _jail_offset(bool(jail_shown.get(int(m["pid"]), false))) * (1.0 - e)
	return p


func _set_token(u: float, m: Dictionary) -> void:
	tok[int(m["pid"])] = _pos_at(m, u)
	var ahead: Vector2 = _pos_at(m, minf(u + 0.06, 1.0)) - tok[int(m["pid"])]
	if ahead.length() > 0.3:
		face[int(m["pid"])] = ahead.angle()
	queue_redraw()


func animate_moves(moves: Array) -> void:
	for k in moves.size():
		var m: Dictionary = moves[k]
		step_started.emit()
		var tw: Tween = create_tween()
		tw.tween_method(_set_token.bind(m), 0.0, 1.0, 0.25)
		await tw.finished
		if k < moves.size() - 1:
			await get_tree().create_timer(0.25).timeout
	sync_positions()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		for i in 40:
			if cell_rect(i).has_point(event.position):
				cell_clicked.emit(i)
				return
