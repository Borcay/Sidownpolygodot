extends Control
## Pantalla principal. Tres modos: menú, LOCAL (todos en este PC) y ONLINE (Steam).
## En ONLINE el anfitrión ejecuta las reglas y publica el estado; los demás envían acciones y reciben el estado.

const GameStateScript = preload("res://scripts/game_state.gd")
const BoardViewScript = preload("res://scripts/board_view.gd")
const NetScript = preload("res://scripts/steam_net.gd")
const AudioScript = preload("res://scripts/audio_manager.gd")
const ChartScript = preload("res://scripts/money_chart.gd")
const VERSION: String = "v0.3"
const SETTINGS_PATH: String = "user://settings.cfg"

var game = null
var net = null
var audio = null
var board_data: Dictionary = {}
var mode: String = "menu"
var my_pid: int = -1
var steam_to_pid: Dictionary = {}
var state_queue: Array = []
var pumping: bool = false
var got_first_state: bool = false
var busy: bool = false
var last_card_seq: int = 0
var fullscreen: bool = false
var debug_on: bool = false
var last_ev: int = 0
var events_primed: bool = false
var last_turn: int = -1
var turn_primed: bool = false
var seen_trades: Dictionary = {}
var trades_primed: bool = false
var chat_unread: int = 0
var trade_from: int = -1
var trade_to: int = -1
var trade_give: Dictionary = {}
var trade_get: Dictionary = {}

var board_view: Control
var menu_box: VBoxContainer
var setup_box: VBoxContainer
var lobby_box: VBoxContainer
var debug_box: VBoxContainer
var players_box: VBoxContainer
var actions_box: HFlowContainer
var trades_box: VBoxContainer
var info_label: RichTextLabel
var props_box: VBoxContainer
var tabs: TabContainer
var log_label: RichTextLabel
var chat_box: VBoxContainer
var chat_log: RichTextLabel
var chat_edit: LineEdit
var toast_label: Label
var status_label: Label
var confirm_dialog: ConfirmationDialog
var options_dialog: AcceptDialog
var trade_dialog: ConfirmationDialog
var trade_content: VBoxContainer
var vol_slider: HSlider
var pack_option: OptionButton
var fs_check: CheckBox
var spin: SpinBox
var join_edit: LineEdit
var lobby_id_edit: LineEdit
var dbg_d1: SpinBox
var dbg_d2: SpinBox
var title_screen: Control
var end_overlay: Control
var end_title: Label
var chart: Control
var music_slider: HSlider


func _ready() -> void:
	var txt: String = FileAccess.get_file_as_string("res://data/board.json")
	board_data = JSON.parse_string(txt)
	game = GameStateScript.new(board_data)
	audio = AudioScript.new()
	add_child(audio)
	_load_settings()
	net = NetScript.new()
	add_child(net)
	net.lobby_ready.connect(_on_lobby_ready)
	net.state_received.connect(_on_state_received)
	net.hello_received.connect(_on_hello)
	net.action_received.connect(_on_action)
	net.error_received.connect(_toast)
	net.chat_received.connect(_on_chat_received)
	net.status.connect(func(m: String) -> void: status_label.text = m)
	_build_ui()
	_build_options()
	_build_trade_dialog()
	board_view.setup(game, board_data)
	_build_title()
	audio.play_music("menu")
	_refresh()


# ---------- ajustes guardados ----------
func _load_settings() -> void:
	var cf: ConfigFile = ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		audio.volume = float(cf.get_value("audio", "volume", 0.6))
		audio.pack_id = str(cf.get_value("audio", "pack", "deltarune"))
		audio.music_volume = float(cf.get_value("audio", "music_volume", 0.4))
		fullscreen = bool(cf.get_value("video", "fullscreen", false))
	audio.load_pack(audio.pack_id)
	audio.set_volume(audio.volume)
	audio.set_music_volume(audio.music_volume)
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _save_settings() -> void:
	var cf: ConfigFile = ConfigFile.new()
	cf.set_value("audio", "volume", audio.volume)
	cf.set_value("audio", "pack", audio.pack_id)
	cf.set_value("audio", "music_volume", audio.music_volume)
	cf.set_value("video", "fullscreen", fullscreen)
	cf.save(SETTINGS_PATH)


# ---------- construcción de la interfaz ----------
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

	# --- pantalla de fin de partida, en el centro del tablero ---
	end_overlay = CenterContainer.new()
	end_overlay.set_anchors_preset(Control.PRESET_TOP_LEFT)
	end_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	end_overlay.hide()
	board_view.add_child(end_overlay)
	var end_panel: PanelContainer = PanelContainer.new()
	end_overlay.add_child(end_panel)
	var end_v: VBoxContainer = VBoxContainer.new()
	end_panel.add_child(end_v)
	end_title = _label("")
	end_title.add_theme_font_size_override("font_size", 24)
	end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	end_v.add_child(end_title)
	chart = ChartScript.new()
	chart.custom_minimum_size = Vector2(420, 230)
	end_v.add_child(chart)
	var b_restart: Button = Button.new()
	b_restart.text = "Reiniciar partida"
	b_restart.pressed.connect(_do.bind({"type": "restart"}, -1))
	end_v.add_child(b_restart)
	board_view.resized.connect(_fit_overlay)

	var side: VBoxContainer = VBoxContainer.new()
	side.custom_minimum_size = Vector2(390, 0)
	hb.add_child(side)

	var head: HBoxContainer = HBoxContainer.new()
	side.add_child(head)
	var title: Label = _label("Sidownopoly")
	title.add_theme_font_size_override("font_size", 28)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var b_opt: Button = Button.new()
	b_opt.text = "Opciones"
	b_opt.pressed.connect(func() -> void: options_dialog.popup_centered())
	head.add_child(b_opt)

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

	# --- panel debug (tecla G) ---
	debug_box = VBoxContainer.new()
	debug_box.hide()
	side.add_child(debug_box)
	debug_box.add_child(_label("MODO DEBUG (tecla G para salir)"))
	var r1: HFlowContainer = HFlowContainer.new()
	debug_box.add_child(r1)
	_btn(r1, "+$10,000", {"type": "debug_money", "amount": 10000})
	_btn(r1, "Dinero infinito (on/off)", {"type": "debug_infinite"})
	_btn(r1, "Comprar todo lo libre", {"type": "debug_buy_all"})
	var r2: HBoxContainer = HBoxContainer.new()
	debug_box.add_child(r2)
	r2.add_child(_label("Próximos dados:"))
	dbg_d1 = SpinBox.new()
	dbg_d1.min_value = 1
	dbg_d1.max_value = 6
	dbg_d1.value = 1
	r2.add_child(dbg_d1)
	dbg_d2 = SpinBox.new()
	dbg_d2.min_value = 1
	dbg_d2.max_value = 6
	dbg_d2.value = 1
	r2.add_child(dbg_d2)
	var b_force: Button = Button.new()
	b_force.text = "Forzar"
	b_force.pressed.connect(func() -> void: _do({"type": "debug_dice", "d1": int(dbg_d1.value), "d2": int(dbg_d2.value)}))
	r2.add_child(b_force)

	players_box = VBoxContainer.new()
	side.add_child(players_box)
	actions_box = HFlowContainer.new()
	side.add_child(actions_box)
	trades_box = VBoxContainer.new()
	side.add_child(trades_box)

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

	# --- historial y chat en pestañas ---
	tabs = TabContainer.new()
	tabs.custom_minimum_size = Vector2(0, 190)
	tabs.tab_changed.connect(_on_tab_changed)
	side.add_child(tabs)
	log_label = RichTextLabel.new()
	log_label.name = "Historial"
	log_label.scroll_following = true
	tabs.add_child(log_label)
	chat_box = VBoxContainer.new()
	chat_box.name = "Chat"
	tabs.add_child(chat_box)
	chat_log = RichTextLabel.new()
	chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log.scroll_following = true
	chat_box.add_child(chat_log)
	chat_edit = LineEdit.new()
	chat_edit.placeholder_text = "Escribe y pulsa Enter"
	chat_edit.max_length = 200
	chat_edit.text_submitted.connect(_on_chat_submit)
	chat_box.add_child(chat_edit)
	tabs.set_tab_hidden(1, true)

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


func _build_options() -> void:
	options_dialog = AcceptDialog.new()
	options_dialog.title = "Opciones"
	options_dialog.ok_button_text = "Cerrar"
	var v: VBoxContainer = VBoxContainer.new()
	v.custom_minimum_size = Vector2(340, 0)
	options_dialog.add_child(v)
	v.add_child(_label("Volumen de sonidos"))
	vol_slider = HSlider.new()
	vol_slider.min_value = 0
	vol_slider.max_value = 100
	vol_slider.step = 1
	vol_slider.value = audio.volume * 100.0
	vol_slider.value_changed.connect(_on_volume)
	vol_slider.drag_ended.connect(func(_changed: bool) -> void: audio.play("buy"))
	v.add_child(vol_slider)
	v.add_child(_label("Volumen de la música"))
	music_slider = HSlider.new()
	music_slider.min_value = 0
	music_slider.max_value = 100
	music_slider.step = 1
	music_slider.value = audio.music_volume * 100.0
	music_slider.value_changed.connect(_on_music_volume)
	v.add_child(music_slider)
	v.add_child(_label("Pack de sonidos"))
	pack_option = OptionButton.new()
	var sel: int = 0
	for k in audio.packs.size():
		pack_option.add_item(str(audio.packs[k]["name"]), k)
		if str(audio.packs[k]["id"]) == audio.pack_id:
			sel = k
	pack_option.select(sel)
	pack_option.item_selected.connect(_on_pack)
	v.add_child(pack_option)
	fs_check = CheckBox.new()
	fs_check.text = "Pantalla completa (F11)"
	fs_check.set_pressed_no_signal(fullscreen)
	fs_check.toggled.connect(_on_fullscreen)
	v.add_child(fs_check)
	add_child(options_dialog)


func _on_volume(value: float) -> void:
	audio.set_volume(value / 100.0)
	_save_settings()


func _on_music_volume(value: float) -> void:
	audio.set_music_volume(value / 100.0)
	_save_settings()


func _on_pack(index: int) -> void:
	audio.load_pack(str(audio.packs[index]["id"]))
	audio.play("buy")
	_save_settings()


func _on_fullscreen(on: bool) -> void:
	fullscreen = on
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)
	_save_settings()


func _toast(msg: String) -> void:
	toast_label.text = msg
	toast_label.modulate = Color(1, 1, 1, 1)
	var tw: Tween = create_tween()
	tw.tween_interval(1.8)
	tw.tween_property(toast_label, "modulate:a", 0.0, 0.6)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_G:
			_toggle_debug()
		elif event.keycode == KEY_F11:
			fs_check.button_pressed = not fs_check.button_pressed


func _toggle_debug() -> void:
	if mode == "menu":
		return
	if mode == "online" and not net.is_host:
		_toast("Solo el anfitrión puede usar el modo debug")
		return
	debug_on = not debug_on
	game.debug_allowed = debug_on
	debug_box.visible = debug_on
	_toast("Modo debug %s" % ("ACTIVADO" if debug_on else "desactivado"))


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
	title_screen.hide()
	menu_box.hide()
	setup_box.hide()
	lobby_box.show()
	tabs.set_tab_hidden(1, false)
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
	await _finish_action(a)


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
			if not got_first_state:
				events_primed = false
				trades_primed = false
			board_view.sync_positions()
			_refresh()
		got_first_state = true
	pumping = false


func _update_my_pid() -> void:
	for p in game.s["players"]:
		if str(p.get("steam_id", "")) == str(net.my_id):
			my_pid = int(p["id"])


# ---------- chat ----------
func _my_color() -> Color:
	if my_pid >= 0 and my_pid < game.s["players"].size():
		return Color(game.s["players"][my_pid]["color"])
	return Color.WHITE


func _on_chat_submit(text: String) -> void:
	var t: String = text.strip_edges().left(200)
	chat_edit.clear()
	if t == "" or mode != "online":
		return
	net.send_chat(t)
	_add_chat(net.my_name, _my_color(), t, false)


func _on_chat_received(sender: int, pname: String, text: String) -> void:
	var color: Color = Color.WHITE
	for p in game.s["players"]:
		if str(p.get("steam_id", "")) == str(sender):
			color = Color(p["color"])
	_add_chat(pname, color, text, true)


func _add_chat(pname: String, color: Color, text: String, notify: bool) -> void:
	chat_log.push_color(color)
	chat_log.add_text(pname + ": ")
	chat_log.pop()
	chat_log.add_text(text + "\n")
	if notify:
		audio.play("chat")
		if tabs.current_tab != 1:
			chat_unread += 1
			_update_chat_title()


func _on_tab_changed(i: int) -> void:
	if i == 1:
		chat_unread = 0
		_update_chat_title()


func _update_chat_title() -> void:
	tabs.set_tab_title(1, "Chat (%d)" % chat_unread if chat_unread > 0 else "Chat")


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


# as_pid solo se usa en modo local (para que Aceptar/Rechazar actúen como el jugador correcto).
func _do(a: Dictionary, as_pid: int = -1) -> void:
	if busy or mode == "menu":
		return
	if mode == "online" and not net.is_host:
		net.send_action(a)
		return
	var pid: int = _actor()
	if mode == "online":
		pid = my_pid
	elif as_pid >= 0:
		pid = as_pid
	var err: String = game.act(pid, a)
	if err != "":
		_toast(err)
		return
	if mode == "online":
		net.publish_state(game.s)
	await _finish_action(a)


func _finish_action(a: Dictionary) -> void:
	var t: String = str(a.get("type", ""))
	if t == "roll":
		await _play_roll()
	else:
		if t == "restart":
			board_view.sync_positions()
		_refresh()


func _play_roll() -> void:
	busy = true
	_refresh()
	audio.play("dice")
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
		audio.play("card")
	_refresh()


# ---------- sonidos de eventos del juego ----------
func _play_events() -> void:
	var mx: int = last_ev
	for e in game.s["events"]:
		var sq: int = int(e["seq"])
		if sq > last_ev:
			if events_primed:
				audio.play(str(e["type"]))
			mx = maxi(mx, sq)
	last_ev = mx
	events_primed = true


func _check_turn() -> void:
	var st: Dictionary = game.s
	if st["phase"] != "play":
		return
	var t: int = int(st["turn"])
	if t != last_turn:
		last_turn = t
		if mode == "online" and t == my_pid and turn_primed:
			audio.play("turn")
		turn_primed = true


func _check_new_trades() -> void:
	for t in game.s["trades"]:
		var id: int = int(t["id"])
		if seen_trades.has(id):
			continue
		seen_trades[id] = true
		if trades_primed and mode == "online" and int(t["to"]) == my_pid:
			_toast("%s te propone un trato" % game.s["players"][int(t["from"])]["name"])
	trades_primed = true


# ---------- refresco de la interfaz ----------
func _clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


func _btn(parent: Control, text: String, action: Dictionary, disabled: bool = false, as_pid: int = -1) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.disabled = disabled
	b.pressed.connect(_do.bind(action, as_pid))
	parent.add_child(b)
	return b


func _refresh() -> void:
	board_view.queue_redraw()
	var st: Dictionary = game.s
	var me_v: int = -1
	if st["phase"] == "play":
		me_v = _viewer_pid()
	var can_trade: bool = (not busy) and me_v >= 0 and me_v < st["players"].size() and not st["players"][me_v]["bankrupt"]
	_clear(players_box)
	for p in st["players"]:
		var prow: HBoxContainer = HBoxContainer.new()
		var lb: Label = Label.new()
		var mark: String = "> " if (st["phase"] == "play" and game.cur()["id"] == p["id"]) else "  "
		var extra: String = ""
		if p["in_jail"]:
			extra = " [prisión]"
		if p["bankrupt"]:
			extra = " [quiebra]"
		if st["infinite"].has(int(p["id"])):
			extra += " [inf]"
		if mode == "online" and int(p["id"]) == my_pid:
			extra += " (tú)"
		lb.text = "%s%s%s   $%d" % [mark, p["name"], extra, int(p["cash"])]
		lb.add_theme_color_override("font_color", Color(p["color"]))
		lb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		prow.add_child(lb)
		if can_trade and int(p["id"]) != me_v and not p["bankrupt"]:
			var tb: Button = Button.new()
			tb.text = "Tradear"
			tb.pressed.connect(_open_trade.bind(int(p["id"])))
			prow.add_child(tb)
		players_box.add_child(prow)
	_refresh_actions()
	_refresh_trades()
	_refresh_props()
	log_label.text = "\n".join(PackedStringArray(st["log"]))
	_refresh_end()
	audio.play_music("menu" if st["phase"] == "lobby" else "game")
	if not busy:
		_play_events()
		_check_turn()
		_check_new_trades()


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


# ---------- tratos ----------
func _desc(side: Dictionary) -> String:
	var parts: Array = []
	for i in side["props"]:
		parts.append(str(game.squares[int(i)]["name"]))
	if int(side["cash"]) > 0:
		parts.append("$%d" % int(side["cash"]))
	if parts.is_empty():
		return "nada"
	return ", ".join(PackedStringArray(parts))


func _refresh_trades() -> void:
	_clear(trades_box)
	var st: Dictionary = game.s
	if st["phase"] != "play" or busy:
		return
	for t in st["trades"]:
		var f: int = int(t["from"])
		var to: int = int(t["to"])
		if mode == "online" and f != my_pid and to != my_pid:
			continue
		var panel: PanelContainer = PanelContainer.new()
		var v: VBoxContainer = VBoxContainer.new()
		panel.add_child(v)
		var l: Label = _label("%s -> %s\nDa: %s\nA cambio de: %s" % [st["players"][f]["name"], st["players"][to]["name"], _desc(t["give"]), _desc(t["get"])])
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(l)
		var row: HBoxContainer = HBoxContainer.new()
		v.add_child(row)
		if mode == "local" or to == my_pid:
			_btn(row, "Aceptar", {"type": "trade_accept", "id": t["id"]}, false, to)
			_btn(row, "Rechazar", {"type": "trade_reject", "id": t["id"]}, false, to)
		if mode == "local" or f == my_pid:
			_btn(row, "Cancelar oferta", {"type": "trade_reject", "id": t["id"]}, false, f)
		trades_box.add_child(panel)


func _build_trade_dialog() -> void:
	trade_dialog = ConfirmationDialog.new()
	trade_dialog.title = "Proponer trato"
	trade_dialog.ok_button_text = "Enviar oferta"
	trade_dialog.cancel_button_text = "Cancelar"
	trade_dialog.min_size = Vector2i(620, 440)
	trade_dialog.confirmed.connect(_send_trade)
	add_child(trade_dialog)
	trade_content = VBoxContainer.new()
	trade_dialog.add_child(trade_content)


func _trade_column(parent: Control, owner_id: int, title: String) -> Dictionary:
	var col: VBoxContainer = VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(col)
	col.add_child(_label(title))
	var sc: ScrollContainer = ScrollContainer.new()
	sc.custom_minimum_size = Vector2(0, 230)
	col.add_child(sc)
	var list: VBoxContainer = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(list)
	var boxes: Array = []
	for i in game.squares.size():
		if not game.s["props"].has(i) or game.s["props"][i]["owner"] != owner_id:
			continue
		var blocked: bool = false
		for k in game.group_squares(i):
			if game.s["props"][k]["houses"] > 0:
				blocked = true
		var cb: CheckBox = CheckBox.new()
		cb.text = "%s%s" % [game.squares[i]["name"], " (hip.)" if game.s["props"][i]["mortgaged"] else ""]
		cb.disabled = blocked
		if blocked:
			cb.tooltip_text = "Tiene casas en su grupo: véndelas antes"
		list.add_child(cb)
		boxes.append([i, cb])
	if boxes.is_empty():
		list.add_child(_label("(sin propiedades)"))
	col.add_child(_label("Dinero:"))
	var cash: SpinBox = SpinBox.new()
	cash.min_value = 0
	cash.max_value = int(game.s["players"][owner_id]["cash"])
	col.add_child(cash)
	return {"boxes": boxes, "cash": cash}


func _open_trade(to: int) -> void:
	if busy:
		return
	trade_from = _viewer_pid()
	trade_to = to
	_clear(trade_content)
	var st: Dictionary = game.s
	trade_content.add_child(_label("Trato entre %s y %s" % [st["players"][trade_from]["name"], st["players"][to]["name"]]))
	var cols: HBoxContainer = HBoxContainer.new()
	trade_content.add_child(cols)
	trade_give = _trade_column(cols, trade_from, "Tú das")
	trade_get = _trade_column(cols, to, "Tú recibes")
	trade_dialog.popup_centered()


func _picked(col: Dictionary) -> Array:
	var res: Array = []
	for e in col["boxes"]:
		if e[1].button_pressed:
			res.append(e[0])
	return res


func _send_trade() -> void:
	_do({
		"type": "trade_offer", "to": trade_to,
		"give": {"cash": int(trade_give["cash"].value), "props": _picked(trade_give)},
		"get": {"cash": int(trade_get["cash"].value), "props": _picked(trade_get)},
	}, trade_from)


# ---------- ficha de casilla ----------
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


# ---------- pantalla de título y fin de partida ----------
func _build_title() -> void:
	title_screen = ColorRect.new()
	title_screen.color = Color("#0f0d1a")
	title_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(title_screen)
	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_screen.add_child(center)
	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	center.add_child(v)
	var t: Label = _label("Sidownopoly")
	t.add_theme_font_size_override("font_size", 72)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var b_play: Button = Button.new()
	b_play.text = "Jugar"
	b_play.custom_minimum_size = Vector2(220, 52)
	b_play.pressed.connect(func() -> void: title_screen.hide())
	v.add_child(b_play)
	var b_opts: Button = Button.new()
	b_opts.text = "Opciones"
	b_opts.custom_minimum_size = Vector2(220, 44)
	b_opts.pressed.connect(func() -> void: options_dialog.popup_centered())
	v.add_child(b_opts)
	var ver: Label = _label(VERSION)
	ver.anchor_top = 1.0
	ver.anchor_bottom = 1.0
	ver.offset_left = 14.0
	ver.offset_top = -32.0
	ver.offset_right = 140.0
	ver.offset_bottom = -8.0
	title_screen.add_child(ver)


func _fit_overlay() -> void:
	var w: float = minf(board_view.size.x, board_view.size.y)
	end_overlay.position = Vector2.ZERO
	end_overlay.size = Vector2(w, w)


func _refresh_end() -> void:
	var st: Dictionary = game.s
	var show_it: bool = st["phase"] == "ended" and not busy
	end_overlay.visible = show_it
	if not show_it:
		return
	var w: Dictionary = st["players"][int(st["winner"])]
	end_title.text = "¡Ganó %s!" % w["name"]
	end_title.add_theme_color_override("font_color", Color(w["color"]))
	chart.set_data(st["history"], st["players"])
	_fit_overlay()
