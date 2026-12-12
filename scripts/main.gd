extends Control
## Pantalla principal. Tres modos: menú, LOCAL (todos en este PC) y ONLINE (Steam).
## En ONLINE el anfitrión ejecuta las reglas y publica el estado; los demás envían acciones y reciben el estado.

const GameStateScript = preload("res://scripts/game_state.gd")
const BoardViewScript = preload("res://scripts/board_view.gd")
const NetScript = preload("res://scripts/steam_net.gd")

var game = null
var net = null
var board_data: Dictionary = {}
var mode: String = "menu"
var my_pid: int = -1
var steam_to_pid: Dictionary = {}
var state_queue: Array = []
var pumping: bool = false
var got_first_state: bool = false
var busy: bool = false
var last_card_seq: int = 0

var board_view: Control
var menu_box: VBoxContainer
var setup_box: VBoxContainer
var lobby_box: VBoxContainer
var players_box: VBoxContainer
var actions_box: HFlowContainer
var info_label: RichTextLabel
var props_box: VBoxContainer
var log_label: RichTextLabel
var toast_label: Label
var status_label: Label
var confirm_dialog: ConfirmationDialog
var spin: SpinBox
var join_edit: LineEdit
var lobby_id_edit: LineEdit


func _ready() -> void:
	var txt: String = FileAccess.get_file_as_string("res://data/board.json")
	board_data = JSON.parse_string(txt)
	game = GameStateScript.new(board_data)
	net = NetScript.new()
	add_child(net)
	net.lobby_ready.connect(_on_lobby_ready)
	net.state_received.connect(_on_state_received)
	net.hello_received.connect(_on_hello)
	net.action_received.connect(_on_action)
	net.error_received.connect(_toast)
	net.status.connect(func(m: String) -> void: status_label.text = m)
	_build_ui()
	board_view.setup(game, board_data)
	_refresh()


func _label(text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	return l


func _build_ui() -> void:
	var hb: HBoxContainer = HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(hb)

	board_view = BoardViewScript.new()
	board_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	board_view.custom_minimum_size = Vector2(600, 600)
	board_view.cell_clicked.connect(_on_cell)
	hb.add_child(board_view)

	var side: VBoxContainer = VBoxContainer.new()
	side.custom_minimum_size = Vector2(380, 0)
	hb.add_child(side)

	var title: Label = _label("Sidownopoly")
	title.add_theme_font_size_override("font_size", 28)
	side.add_child(title)

	# --- menú inicial ---
	menu_box = VBoxContainer.new()
	side.add_child(menu_box)
	var b_local: Button = Button.new()
	b_local.text = "Jugar local (mismo PC)"
	b_local.pressed.connect(_show_local_setup)
	menu_box.add_child(b_local)
	var b_create: Button = Button.new()
	b_create.text = "Steam: crear sala"
	b_create.pressed.connect(_steam_create)
	menu_box.add_child(b_create)
	join_edit = LineEdit.new()
	join_edit.placeholder_text = "ID de la sala (te lo pasa el anfitrión)"
	menu_box.add_child(join_edit)
	var b_join: Button = Button.new()
	b_join.text = "Steam: unirme a la sala"
	b_join.pressed.connect(_steam_join)
	menu_box.add_child(b_join)
	status_label = _label("")
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	menu_box.add_child(status_label)

	# --- configuración local ---
	setup_box = VBoxContainer.new()
	setup_box.hide()
	side.add_child(setup_box)
	setup_box.add_child(_label("Cantidad de jugadores (modo local)"))
	spin = SpinBox.new()
	spin.min_value = 2
	spin.max_value = 8
	spin.value = 2
	setup_box.add_child(spin)
	var start_btn: Button = Button.new()
	start_btn.text = "Iniciar partida"
	start_btn.pressed.connect(_on_start_local)
	setup_box.add_child(start_btn)

	# --- sala de Steam ---
	lobby_box = VBoxContainer.new()
	lobby_box.hide()
	side.add_child(lobby_box)
	lobby_box.add_child(_label("ID de la sala (pásaselo a tus amigos):"))
	lobby_id_edit = LineEdit.new()
	lobby_id_edit.editable = false
	lobby_box.add_child(lobby_id_edit)
	var row: HBoxContainer = HBoxContainer.new()
	lobby_box.add_child(row)
	var b_copy: Button = Button.new()
	b_copy.text = "Copiar ID"
	b_copy.pressed.connect(func() -> void: DisplayServer.clipboard_set(lobby_id_edit.text))
	row.add_child(b_copy)
	var b_inv: Button = Button.new()
	b_inv.text = "Invitar amigos"
	b_inv.pressed.connect(func() -> void: net.invite_friends())
	row.add_child(b_inv)

	players_box = VBoxContainer.new()
	side.add_child(players_box)
	actions_box = HFlowContainer.new()
	side.add_child(actions_box)

	info_label = RichTextLabel.new()
	info_label.bbcode_enabled = true
	info_label.fit_content = true
	info_label.text = "Haz clic en una casilla para ver su ficha."
	side.add_child(info_label)

	var sc: ScrollContainer = ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(sc)
	props_box = VBoxContainer.new()
	props_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(props_box)

	log_label = RichTextLabel.new()
	log_label.custom_minimum_size = Vector2(0, 150)
	log_label.scroll_following = true
	side.add_child(log_label)

	var bk: Button = Button.new()
	bk.text = "Bancarrota"
	bk.modulate = Color(1, 1, 1, 0.6)
	bk.pressed.connect(func() -> void: confirm_dialog.popup_centered())
	side.add_child(bk)

	confirm_dialog = ConfirmationDialog.new()
	confirm_dialog.dialog_text = "¿Seguro que quieres declararte en bancarrota?"
	confirm_dialog.confirmed.connect(func() -> void: _do({"type": "bankrupt"}))
	add_child(confirm_dialog)

	toast_label = Label.new()
	toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_label.position = Vector2(500, 12)
	toast_label.modulate = Color(1, 1, 1, 0)
	add_child(toast_label)


func _toast(msg: String) -> void:
	toast_label.text = msg
	toast_label.modulate = Color(1, 1, 1, 1)
	var tw: Tween = create_tween()
	tw.tween_interval(1.8)
	tw.tween_property(toast_label, "modulate:a", 0.0, 0.6)


# ---------- modo local ----------
func _show_local_setup() -> void:
	mode = "local"
	menu_box.hide()
	setup_box.show()


func _on_start_local() -> void:
	for n in int(spin.value):
		game.add_player("Jugador %d" % (n + 1))
	var err: String = game.act(0, {"type": "start"})
	if err != "":
		_toast(err)
		return
	setup_box.hide()
	board_view.sync_positions()
	_refresh()


# ---------- modo online (Steam) ----------
func _steam_create() -> void:
	var e: String = net.init_steam()
	if e != "":
		status_label.text = e
		return
	net.create_lobby()


func _steam_join() -> void:
	var txt: String = join_edit.text.strip_edges()
	if not txt.is_valid_int():
		status_label.text = "Escribe el ID de la sala (solo números)."
		return
	var e: String = net.init_steam()
	if e != "":
		status_label.text = e
		return
	net.join_lobby(txt.to_int())


func _on_lobby_ready(id: int) -> void:
	mode = "online"
	menu_box.hide()
	setup_box.hide()
	lobby_box.show()
	lobby_id_edit.text = str(id)
	if net.is_host:
		my_pid = game.add_player(net.my_name, str(net.my_id))
		steam_to_pid[net.my_id] = my_pid
		net.publish_state(game.s)
	_refresh()


# Solo el anfitrión: un jugador nuevo se presenta.
func _on_hello(sender: int, pname: String) -> void:
	if steam_to_pid.has(sender):
		net.publish_state(game.s)
		return
	if game.s["phase"] != "lobby":
		net.send_error(sender, "La partida ya empezó")
		return
	var idx: int = game.add_player(pname, str(sender))
	if idx < 0:
		net.send_error(sender, "La sala está llena")
		return
	steam_to_pid[sender] = idx
	net.publish_state(game.s)
	_refresh()


# Solo el anfitrión: un jugador pide hacer algo.
func _on_action(sender: int, a: Dictionary) -> void:
	if not steam_to_pid.has(sender):
		return
	var err: String = game.act(int(steam_to_pid[sender]), a)
	if err != "":
		net.send_error(sender, err)
		return
	net.publish_state(game.s)
	if str(a.get("type", "")) == "roll":
		await _play_roll()
	else:
		_refresh()


# Solo los clientes: llegó un estado nuevo del anfitrión.
func _on_state_received(ns: Dictionary) -> void:
	if net.is_host:
		return
	state_queue.append(ns)
	_pump_states()


func _pump_states() -> void:
	if pumping:
		return
	pumping = true
	while not state_queue.is_empty():
		var ns: Dictionary = state_queue.pop_front()
		var old_roll: int = int(game.s["roll_seq"])
		game.s = ns
		_update_my_pid()
		if got_first_state and int(ns["roll_seq"]) != old_roll:
			await _play_roll()
		else:
			board_view.sync_positions()
			_refresh()
		got_first_state = true
	pumping = false


func _update_my_pid() -> void:
	for p in game.s["players"]:
		if str(p.get("steam_id", "")) == str(net.my_id):
			my_pid = int(p["id"])


# ---------- acciones ----------
# Quién debe actuar ahora (deuda y compra pendiente tienen prioridad sobre el turno).
func _actor() -> int:
	var st: Dictionary = game.s
	if not st["debt"].is_empty():
		return int(st["debt"]["pid"])
	if not st["pending_buy"].is_empty():
		return int(st["pending_buy"]["pid"])
	return int(game.cur()["id"])


func _viewer_pid() -> int:
	if mode == "online":
		return my_pid
	return _actor()


func _do(a: Dictionary) -> void:
	if busy or mode == "menu":
		return
	if mode == "online" and not net.is_host:
		net.send_action(a)
		return
	var pid: int = my_pid if mode == "online" else _actor()
	var err: String = game.act(pid, a)
	if err != "":
		_toast(err)
		return
	if mode == "online":
		net.publish_state(game.s)
	if str(a["type"]) == "roll":
		await _play_roll()
	else:
		_refresh()


func _play_roll() -> void:
	busy = true
	_refresh()
	board_view.rolling = true
	await get_tree().create_timer(0.65).timeout
	board_view.rolling = false
	board_view.dice_override = game.s["dice"].duplicate()
	board_view.queue_redraw()
	await board_view.animate_moves(game.s["moves"])
	board_view.dice_override = []
	busy = false
	var lc: Dictionary = game.s["last_card"]
	if not lc.is_empty() and int(lc["seq"]) != last_card_seq:
		last_card_seq = int(lc["seq"])
		_toast("Carta: %s" % lc["text"])
	_refresh()


# ---------- refresco de la interfaz ----------
func _clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


func _btn(parent: Control, text: String, action: Dictionary, disabled: bool = false) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.disabled = disabled
	b.pressed.connect(_do.bind(action))
	parent.add_child(b)
	return b


func _refresh() -> void:
	board_view.queue_redraw()
	var st: Dictionary = game.s
	_clear(players_box)
	for p in st["players"]:
		var lb: Label = Label.new()
		var mark: String = "> " if (st["phase"] == "play" and game.cur()["id"] == p["id"]) else "  "
		var extra: String = ""
		if p["in_jail"]:
			extra = " [prisión]"
		if p["bankrupt"]:
			extra = " [quiebra]"
		if mode == "online" and int(p["id"]) == my_pid:
			extra += " (tú)"
		lb.text = "%s%s%s   $%d" % [mark, p["name"], extra, int(p["cash"])]
		lb.add_theme_color_override("font_color", Color(p["color"]))
		players_box.add_child(lb)
	_refresh_actions()
	_refresh_props()
	log_label.text = "\n".join(PackedStringArray(st["log"]))


func _refresh_actions() -> void:
	_clear(actions_box)
	var st: Dictionary = game.s
	if busy or mode == "menu":
		return
	if st["phase"] == "lobby":
		if mode == "online":
			if net.is_host:
				_btn(actions_box, "Iniciar partida", {"type": "start"}, st["players"].size() < 2)
			else:
				actions_box.add_child(_label("Esperando a que el anfitrión inicie..."))
		return
	if st["phase"] == "ended":
		actions_box.add_child(_label("Ganador: %s" % st["players"][int(st["winner"])]["name"]))
		return
	var actor: int = _actor()
	if mode == "online" and actor != my_pid:
		actions_box.add_child(_label("Esperando a %s..." % st["players"][actor]["name"]))
		return
	var p: Dictionary = st["players"][actor]
	if not st["pending_buy"].is_empty():
		var sq: Dictionary = game.squares[int(st["pending_buy"]["idx"])]
		_btn(actions_box, "Comprar %s ($%d)" % [sq["name"], int(sq["price"])], {"type": "buy"})
		_btn(actions_box, "No comprar", {"type": "decline"})
	elif not st["debt"].is_empty():
		_btn(actions_box, "Pagar deuda $%d" % int(st["debt"]["amount"]), {"type": "pay_debt"}, p["cash"] < int(st["debt"]["amount"]))
	elif st["can_roll"]:
		_btn(actions_box, "Intentar dobles" if p["in_jail"] else "Tirar dados", {"type": "roll"})
		if p["in_jail"]:
			_btn(actions_box, "Pagar $%d" % int(game.cfg["jailFine"]), {"type": "pay_jail"})
	else:
		_btn(actions_box, "Terminar turno", {"type": "end_turn"})


func _refresh_props() -> void:
	_clear(props_box)
	var st: Dictionary = game.s
	if st["phase"] != "play":
		return
	var me: int = _viewer_pid()
	if me < 0 or me >= st["players"].size():
		return
	props_box.add_child(_label("Propiedades de %s" % st["players"][me]["name"]))
	var any: bool = false
	for i in game.squares.size():
		if not st["props"].has(i) or st["props"][i]["owner"] != me:
			continue
		any = true
		var pr: Dictionary = st["props"][i]
		var row: HBoxContainer = HBoxContainer.new()
		var name_l: Label = _label("%s %s%s" % [game.squares[i]["name"], "H".repeat(int(pr["houses"])), " (hip.)" if pr["mortgaged"] else ""])
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_l)
		if game.squares[i]["type"] == "property":
			_btn(row, "+", {"type": "build", "idx": i})
			_btn(row, "-", {"type": "sell_house", "idx": i})
		if pr["mortgaged"]:
			_btn(row, "Deship.", {"type": "unmortgage", "idx": i})
		else:
			_btn(row, "Hip.", {"type": "mortgage", "idx": i})
		props_box.add_child(row)
	if not any:
		props_box.add_child(_label("(sin propiedades)"))


func _on_cell(i: int) -> void:
	var sq: Dictionary = game.squares[i]
	var t: String = "[b]%s[/b]" % sq["name"]
	if sq["type"] == "property":
		var names: Array = ["Base", "1 casa", "2 casas", "3 casas", "4 casas", "Hotel"]
		var parts: Array = []
		for k in 6:
			parts.append("%s $%d" % [names[k], int(sq["rent"][k])])
		t += "\nPrecio $%d  |  Casa $%d  |  Hipoteca $%d\nRenta: %s" % [int(sq["price"]), int(sq["houseCost"]), int(sq["price"]) / 2, " · ".join(PackedStringArray(parts))]
	elif sq.has("price"):
		t += "\nPrecio $%d" % int(sq["price"])
	if game.s["props"].has(i) and game.s["props"][i]["owner"] >= 0:
		t += "\nDueño: %s" % game.s["players"][game.s["props"][i]["owner"]]["name"]
	info_label.text = t
