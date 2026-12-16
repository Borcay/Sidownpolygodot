extends Control
## Tarjeta con la información de una casilla (precio, rentas, casa y hotel) y la bandera difuminada de fondo.
## Se cierra al hacer clic sobre ella o en cualquier parte vacía del tablero.

const CW: float = 270.0
const CH: float = 340.0

var bv = null      # board_view (para la fuente, las banderas y el recorte redondeado)
var game = null
var idx: int = -1


func _init() -> void:
    size = Vector2(CW, CH)
    mouse_filter = Control.MOUSE_FILTER_STOP


func open(i: int, where: Vector2) -> void:
    idx = i
    position = where
    show()
    queue_redraw()


func _gui_input(event: InputEvent) -> void:
    if event is InputEventMouseButton and event.pressed:
        hide()
        accept_event()


func _draw() -> void:
    if idx < 0 or bv == null or game == null:
        return
    var sq: Dictionary = game.squares[idx]
    var t: String = str(sq["type"])
    var font: Font = bv.font_custom if bv.font_custom != null else ThemeDB.fallback_font
    var rc: Rect2 = Rect2(0, 0, CW, CH)
    var panel: StyleBoxFlat = StyleBoxFlat.new()
    panel.bg_color = Color("#2d2947")
    panel.set_corner_radius_all(14)
    panel.shadow_size = 12
    panel.shadow_color = Color(0, 0, 0, 0.5)
    draw_style_box(panel, rc)
    if t == "property":
        var grp: String = str(sq["group"])
        bv._flag(grp)
        var blur: Texture2D = bv.flags_blur.get(grp)
        if blur != null:
            var pts: PackedVector2Array = bv._rounded_points(rc, 14.0)
            var uvs: PackedVector2Array = PackedVector2Array()
            for p in pts:
                uvs.append(p / rc.size)
            draw_colored_polygon(pts, Color(1, 1, 1, 0.5), uvs, blur)
    var gray: Color = Color(1, 1, 1, 0.6)
    draw_string(font, Vector2(0, 44), str(sq["name"]), HORIZONTAL_ALIGNMENT_CENTER, CW, 28, Color.WHITE)
    if game.s["props"].has(idx) and int(game.s["props"][idx]["owner"]) >= 0:
        var pr: Dictionary = game.s["props"][idx]
        var o: Dictionary = game.s["players"][int(pr["owner"])]
        var tag: String = " (hipotecada)" if pr["mortgaged"] else ""
        draw_string(font, Vector2(0, 66), "Dueño: %s%s" % [o["name"], tag], HORIZONTAL_ALIGNMENT_CENTER, CW, 14, Color(o["color"]))
    var rows: Array = []
    var footer: Array = []
    if t == "property":
        var names: Array = ["con renta", "con una casa", "con dos casas", "con tres casas", "con cuatro casas", "con un hotel"]
        for k in 6:
            rows.append([names[k], "$%d" % int(sq["rent"][k])])
        footer = [["Precio", "$%d" % int(sq["price"])], ["Casa", "$%d" % int(sq["houseCost"])], ["Hotel", "$%d" % int(sq["houseCost"])]]
    elif t == "airport":
        var ar: Array = game.cfg["airportRent"]
        for k in ar.size():
            rows.append(["con %d aeropuerto%s" % [k + 1, "s" if k > 0 else ""], "$%d" % int(ar[k])])
        footer = [["Precio", "$%d" % int(sq["price"])]]
    elif t == "utility":
        var um: Array = game.cfg["utilityMult"]
        for k in um.size():
            rows.append(["con %d servicio%s" % [k + 1, "s" if k > 0 else ""], "%d× los dados" % int(um[k])])
        footer = [["Precio", "$%d" % int(sq["price"])]]
    elif t == "tax":
        rows.append(["Impuesto", ("%d%%" % int(sq["percent"])) if sq.has("percent") else ("$%d" % int(sq["amount"]))])
    draw_string(font, Vector2(24, 104), "cuando", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, gray)
    draw_string(font, Vector2(0, 104), "cobras", HORIZONTAL_ALIGNMENT_RIGHT, CW - 24.0, 14, gray)
    draw_line(Vector2(24, 110), Vector2(CW - 24.0, 110), Color(1, 1, 1, 0.25))
    var y: float = 138.0
    for row in rows:
        draw_string(font, Vector2(24, y), str(row[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
        draw_string(font, Vector2(0, y), str(row[1]), HORIZONTAL_ALIGNMENT_RIGHT, CW - 24.0, 16, Color.WHITE)
        y += 28.0
    if footer.size() > 0:
        draw_line(Vector2(50, 288), Vector2(CW - 50.0, 288), Color(1, 1, 1, 0.2))
        for k in footer.size():
            var cx: float = CW * (float(k) + 0.5) / float(footer.size())
            draw_string(font, Vector2(cx - 50.0, 310), str(footer[k][0]), HORIZONTAL_ALIGNMENT_CENTER, 100.0, 14, gray)
            draw_string(font, Vector2(cx - 50.0, 332), str(footer[k][1]), HORIZONTAL_ALIGNMENT_CENTER, 100.0, 18, Color.WHITE)
