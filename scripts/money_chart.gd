extends Control
## Gráfica del dinero de cada jugador (eje Y) contra los turnos (eje X).
## Un "turno" aquí es un ciclo completo: cuando todos los jugadores ya jugaron una vez.

var history: Array = []   # [{"r": ronda, "c": [dinero del jugador 0, del 1, ...]}, ...]
var players: Array = []


func set_data(h: Array, p: Array) -> void:
    history = h
    players = p
    queue_redraw()


func _nice(v: int) -> float:
    var vf: float = maxf(float(v), 1.0)
    var mag: float = pow(10.0, floor(log(vf) / log(10.0)))
    var n: float = vf / mag
    var m: float = 10.0
    if n <= 1.0:
        m = 1.0
    elif n <= 2.0:
        m = 2.0
    elif n <= 5.0:
        m = 5.0
    return m * mag


func _draw() -> void:
    var font: Font = ThemeDB.fallback_font
    var fs: int = 11
    var gray: Color = Color(1, 1, 1, 0.6)
    draw_rect(Rect2(Vector2.ZERO, size), Color("#1a1730"))
    if history.size() < 2:
        draw_string(font, Vector2(10, size.y / 2.0), "Sin datos suficientes para la gráfica", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, gray)
        return
    var left: float = 56.0
    var right: float = 12.0
    var top: float = 30.0
    var bottom: float = 28.0
    var plot: Rect2 = Rect2(left, top, size.x - left - right, size.y - top - bottom)
    var max_v: int = 1
    for e in history:
        for v in e["c"]:
            max_v = maxi(max_v, int(v))
    var top_v: float = _nice(max_v)
    for k in 5:
        var y: float = plot.end.y - plot.size.y * float(k) / 4.0
        draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), Color(1, 1, 1, 0.12))
        draw_string(font, Vector2(2, y + 4), "$%d" % int(top_v * float(k) / 4.0), HORIZONTAL_ALIGNMENT_RIGHT, left - 6.0, fs, gray)
    var r0: int = int(history[0]["r"])
    var r1: int = int(history[history.size() - 1]["r"])
    var span: float = maxf(1.0, float(r1 - r0))
    var ticks: int = mini(6, r1 - r0 + 1)
    for k in ticks:
        var r: int = r0
        if ticks > 1:
            r = r0 + int(round(span * float(k) / float(ticks - 1)))
        var x: float = plot.position.x + plot.size.x * float(r - r0) / span
        draw_string(font, Vector2(x - 12.0, plot.end.y + 15.0), str(r), HORIZONTAL_ALIGNMENT_CENTER, 24.0, fs, gray)
    draw_string(font, Vector2(plot.end.x - 60.0, size.y - 3.0), "Turnos", HORIZONTAL_ALIGNMENT_RIGHT, 60.0, fs, gray)
    for pi in players.size():
        var pts: PackedVector2Array = PackedVector2Array()
        for e in history:
            if pi < e["c"].size():
                var px: float = plot.position.x + plot.size.x * float(int(e["r"]) - r0) / span
                var py: float = plot.end.y - plot.size.y * float(int(e["c"][pi])) / top_v
                pts.append(Vector2(px, py))
        if pts.size() >= 2:
            draw_polyline(pts, Color(players[pi]["color"]), 2.0, true)
    var lx: float = left
    for pi in players.size():
        var nm: String = str(players[pi]["name"])
        draw_rect(Rect2(lx, 9, 10, 10), Color(players[pi]["color"]))
        draw_string(font, Vector2(lx + 14.0, 18), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
        lx += 14.0 + font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 14.0
