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


func _ready() -> void:
	if ResourceLoader.exists("res://assets/img/token_body.png"):
		tex_body = load("res://assets/img/token_body.png") as Texture2D
	if ResourceLoader.exists("res://assets/img/token_eyes.png"):
		tex_eyes = load("res://assets/img/token_eyes.png") as Texture2D


func setup(g, b: Dictionary) -> void:
	game = g
	board = b
	sync_positions()


func sync_positions() -> void:
	shown.clear()
	tok.clear()
	if game != null:
		for p in game.s["players"]:
			shown[p["id"]] = p["pos"]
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
	var font: Font = ThemeDB.fallback_font
	for i in 40:
		_draw_cell(i, font)
	_draw_dice(w)
	_draw_tokens()


func _draw_cell(i: int, font: Font) -> void:
	var sq: Dictionary = game.squares[i]
	var r: Rect2 = cell_rect(i)
	draw_rect(r.grow(-1.0), Color("#211d36"))
	var t: String = sq["type"]
	var ty: float = r.position.y + 15.0
	var pr: Dictionary = {}
	if game.s["props"].has(i):
		pr = game.s["props"][i]
	if t == "property":
		var sr: Rect2 = _strip_rect(i)
		draw_rect(sr, Color(board["groups"][sq["group"]]))
		if i > 20 and i < 30:
			ty += sr.size.y
		var h: int = int(pr["houses"])
		if h > 0:
			var hc: Color = Color("#cc0000") if h == 5 else Color("#33cc33")
			var n: int = 1 if h == 5 else h
			var bw: float = 16.0 if h == 5 else 7.0
			var total: float = n * bw + (n - 1) * 2.0
			if sr.size.y > sr.size.x:
				var y0: float = sr.get_center().y - total / 2.0
				for k in n:
					draw_rect(Rect2(sr.get_center().x - 3.0, y0 + k * (bw + 2.0), 6.0, bw), hc)
			else:
				var x0: float = sr.get_center().x - total / 2.0
				for k in n:
					draw_rect(Rect2(x0 + k * (bw + 2.0), sr.get_center().y - 3.0, bw, 6.0), hc)
	var vertical: bool = (i > 10 and i < 20) or (i > 30 and i < 40)
	if not vertical:
		draw_multiline_string(font, Vector2(r.position.x + 2.0, ty), str(sq["name"]), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 4.0, 10, 3, Color.WHITE)
	var price: String = ""
	if sq.has("price"):
		price = "$%d" % int(sq["price"])
	elif sq.has("percent"):
		price = "%d%%" % int(sq["percent"])
	elif sq.has("amount"):
		price = "$%d" % int(sq["amount"])
	if vertical:
		# Columnas laterales: precio (borde exterior), nombre y franja de color (borde interior), todo girado como en richup.io
		var lw: float = r.size.y
		var lh: float = r.size.x
		draw_set_transform(r.get_center(), PI / 2.0 if i < 20 else -PI / 2.0, Vector2.ONE)
		draw_multiline_string(font, Vector2(-lw / 2.0 + 2.0, -lh / 2.0 + 30.0), str(sq["name"]), HORIZONTAL_ALIGNMENT_CENTER, lw - 4.0, 10, 3, Color.WHITE)
		if price != "":
			draw_string(font, Vector2(-lw / 2.0, -lh / 2.0 + 15.0), price, HORIZONTAL_ALIGNMENT_CENTER, lw, 10, Color("#aaaaaa"))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if t == "vacation" and game.s["rules"]["vacation_cash"] and game.s["phase"] != "lobby":
		var fsz: int = 15 + int(7.0 * _pot_flash)
		var col: Color = Color.WHITE.lerp(Color("#ffd54a"), 0.6 + 0.4 * _pot_flash)
		draw_string(font, Vector2(r.position.x, r.get_center().y + 16.0), "$%d" % pot_shown, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fsz, col)
	if price != "" and not vertical:
		draw_string(font, Vector2(r.position.x, r.end.y - 5.0), price, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 10, Color("#aaaaaa"))
	if not pr.is_empty() and pr["owner"] >= 0:
		draw_rect(r.grow(-2.0), Color(game.s["players"][pr["owner"]]["color"]), false, 3.0)
		if pr["mortgaged"]:
			draw_rect(r.grow(-1.0), Color(0, 0, 0, 0.65))
			draw_string(font, Vector2(r.position.x, r.get_center().y), "HIPOTECA", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 10, Color.WHITE)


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
func _pos_at(m: Dictionary, u: float) -> Vector2:
	var e: float = smoothstep(0.0, 1.0, u)
	var steps: int = int(m["steps"])
	if steps != 0:
		var f: float = float(m["from"]) + float(steps) * e
		var i0: int = floori(f)
		return _center(i0).lerp(_center(i0 + 1), f - float(i0))
	return _center(int(m["from"])).lerp(_center(int(m["to"])), e)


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
