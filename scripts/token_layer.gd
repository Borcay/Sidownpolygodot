extends Control
## Capa dinámica del tablero: dados y fichas. Se redibuja en cada frame de animación SIN volver a dibujar
## las 40 casillas (que viven en board_view y solo se redibujan cuando cambia el estado del juego).

var bv = null


func _draw() -> void:
    if bv == null or bv.game == null:
        return
    var d: Dictionary = bv._dims()
    _draw_dice(float(d["w"]))
    _draw_tokens()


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
    if bv.game.s["phase"] == "lobby":
        return
    var dv: Array = bv.game.s["dice"]
    if bv.rolling:
        dv = bv._flick
    elif bv.dice_override.size() == 2:
        dv = bv.dice_override
    var sz: float = w * 70.0 / 720.0
    var y: float = bv.origin().y + w * (84.0 + 40.0) / 720.0
    _draw_die(int(dv[0]), Vector2(bv.origin().x + w / 2.0 - sz * 1.2, y), sz)
    _draw_die(int(dv[1]), Vector2(bv.origin().x + w / 2.0 + sz * 0.2, y), sz)


func _draw_tokens() -> void:
    var sc: float = bv.board_size() / 720.0
    var tsize: float = 30.0 * sc
    var half: float = tsize / 2.0
    for p in bv.game.s["players"]:
        if p["bankrupt"]:
            continue
        var pid: int = p["id"]
        var pos: Vector2
        var angle: float = 0.0
        var cell: int = int(bv.shown.get(pid, p["pos"]))
        if bv.tok.has(pid):
            pos = bv.tok[pid]
            angle = float(bv.face.get(pid, 0.0))
        else:
            var k: int = 0
            var n: int = 0
            for o in bv.game.s["players"]:
                if o["bankrupt"] or bv.tok.has(o["id"]) or int(bv.shown.get(o["id"], o["pos"])) != cell:
                    continue
                if o["id"] == pid:
                    k = n
                n += 1
            var rows: int = int(ceil(float(n) / 3.0))
            var row: int = k / 3
            var in_row: int = mini(3, n - row * 3)
            var sp: float = 23.0 * sc
            pos = bv._center(cell) + Vector2((float(k % 3) - float(in_row - 1) / 2.0) * sp, (float(row) - float(rows - 1) / 2.0) * sp)
            if cell == 10:
                pos += bv._jail_offset(bool(bv.jail_shown.get(pid, p["in_jail"])))
            angle = (bv._center(cell + 1) - bv._center(cell)).angle()   # mira hacia la casilla siguiente
        if bv.game.s["phase"] == "play" and bv.game.cur()["id"] == pid:
            draw_arc(pos, half * 1.1, 0.0, TAU, 28, Color.WHITE, 2.0)
        if bv.tex_body != null:
            draw_texture_rect(bv.tex_body, Rect2(pos - Vector2(half, half), Vector2(tsize, tsize)), false, Color(p["color"]))
            if bv.tex_eyes != null:
                draw_set_transform(pos, angle, Vector2.ONE)
                draw_texture_rect(bv.tex_eyes, Rect2(Vector2(-half, -half), Vector2(tsize, tsize)), false)
                draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
        else:
            draw_circle(pos, half * 0.8, Color(p["color"]))
            draw_arc(pos, half * 0.8, 0.0, TAU, 24, Color.BLACK, 1.0)
