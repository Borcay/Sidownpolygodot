extends Control
## Pantalla principal. Tres modos: menú, LOCAL (todos en este PC) y ONLINE (Steam).
## En ONLINE el anfitrión ejecuta las reglas y publica el estado; los demás envían acciones y reciben el estado.

const GameStateScript = preload("res://scripts/game_state.gd")
const BoardViewScript = preload("res://scripts/board_view.gd")
const NetScript = preload("res://scripts/steam_net.gd")
const AudioScript = preload("res://scripts/audio_manager.gd")
const ChartScript = preload("res://scripts/money_chart.gd")
const VERSION: String = "v1.0.1"
const SquareCardScript = preload("res://scripts/square_card.gd")
const RULE_INFO: Array = [
	{"key": "double_rent_fullset", "title": "x2 de renta en sets completos", "desc": "Si un jugador tiene todo un grupo de color, la renta base se duplica."},
	{"key": "vacation_cash", "title": "Dinero de vacaciones", "desc": "Quien caiga en Vacation se queda con todo el dinero recaudado de impuestos y pagos al banco."},
	{"key": "auction", "title": "Subasta", "desc": "Si alguien decide no comprar la propiedad en la que cayó, se vende al mejor postor."},
	{"key": "auction_time", "title": "Tiempo de la subasta", "desc": "Segundos que dura la subasta (0 = sin límite). Al acabar, gana la oferta más alta.", "kind": "number"},
	{"key": "no_rent_in_jail", "title": "No cobrar renta si el dueño está en prisión", "desc": "No se cobra renta al caer en propiedades cuyo dueño está en prisión."},
	{"key": "mortgage", "title": "Hipoteca", "desc": "Hipoteca propiedades para ganar el 50% de su costo, pero no cobrarás renta cuando otros caigan en ellas."},
	{"key": "even_build", "title": "Construcción pareja", "desc": "Las casas y hoteles deben construirse y venderse de forma pareja dentro de un grupo."},
	{"key": "start_cash", "title": "Dinero inicial", "desc": "Cuánto dinero recibe cada jugador al empezar. Escríbelo con el teclado.", "kind": "number"},
	{"key": "random_order", "title": "Orden de jugadores aleatorio", "desc": "Reordena a los jugadores al azar al comenzar la partida."},
]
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
var square_card: Control
var props_box: VBoxContainer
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
var center_ui: Control
var rules_scroll: ScrollContainer
var rule_spins: Dictionary = {}
var rule_rows: Dictionary = {}
var colors_box: VBoxContainer
var negotiate_id: int = -1
var auction_deadline_ms: int = 0
var auction_seen_id: int = -1
var auction_time_label: Label
var cash_before: Array = []
var show_fps: bool = false
var fps_label: Label
var fps_check: CheckBox
var _fps_t: float = 0.0
var fx_layer: Control
var changelog_dialog: AcceptDialog
var changelog_text: RichTextLabel
var rule_checks: Dictionary = {}


func _ready() -> void:
	var board_path: String = "res://data/board.json"
	var using_default: bool = false
	if not FileAccess.file_exists(board_path):
		board_path = "res://data/board_default.json"
		using_default = true
	var txt: String = FileAccess.get_file_as_string(board_path)
	board_data = JSON.parse_string(txt)
	game = GameStateScript.new(board_data)
	DisplayServer.window_set_title("SidownPoly")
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
	_build_fps_label()
	audio.play_music("menu")
	_refresh()
	if using_default:
		_toast("Falta data/board.json: se usan los precios por defecto")


# ---------- ajustes guardados ----------
func _load_settings() -> void:
	var cf: ConfigFile = ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		audio.volume = float(cf.get_value("audio", "volume", 0.6))
		audio.pack_id = str(cf.get_value("audio", "pack", "deltarune"))
		audio.music_volume = float(cf.get_value("audio", "music_volume", 0.4))
		fullscreen = bool(cf.get_value("video", "fullscreen", false))
		show_fps = bool(cf.get_value("video", "show_fps", false))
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
	cf.set_value("video", "show_fps", show_fps)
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

	# --- centro del tablero: dados -> botones -> historial (o las reglas antes de empezar) ---
	center_ui = Control.new()
	center_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board_view.add_child(center_ui)
	var cv: VBoxContainer = VBoxContainer.new()
	cv.set_anchors_preset(Control.PRESET_FULL_RECT)
	cv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cv.add_theme_constant_override("separation", 8)
	center_ui.add_child(cv)
	actions_box = HFlowContainer.new()
	actions_box.alignment = FlowContainer.ALIGNMENT_CENTER
	cv.add_child(actions_box)
	log_label = RichTextLabel.new()
	log_label.bbcode_enabled = true
	log_label.scroll_following = false
	log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cv.add_child(log_label)
	_build_rules_panel(cv)
	square_card = SquareCardScript.new()
	square_card.bv = board_view
	square_card.game = game
	square_card.hide()
	board_view.add_child(square_card)
	board_view.resized.connect(_fit_overlay)

	var side: VBoxContainer = VBoxContainer.new()
	side.custom_minimum_size = Vector2(390, 0)
	hb.add_child(side)

	var head: HBoxContainer = HBoxContainer.new()
	side.add_child(head)
	var title: Label = _label("SidownPoly")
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
	spin.value_changed.connect(func(_v: float) -> void: _sync_local_players())
	setup_box.add_child(spin)
	setup_box.add_child(_label("Ajusta las reglas en el tablero y pulsa Iniciar partida."))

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
	trades_box = VBoxContainer.new()
	side.add_child(trades_box)


	var sc: ScrollContainer = ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(sc)
	props_box = VBoxContainer.new()
	props_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(props_box)

	# --- chat (solo online) ---
	chat_box = VBoxContainer.new()
	chat_box.custom_minimum_size = Vector2(0, 170)
	chat_box.hide()
	side.add_child(chat_box)
	chat_box.add_child(_label("Chat"))
	chat_log = RichTextLabel.new()
	chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log.scroll_following = true
	chat_box.add_child(chat_log)
	chat_edit = LineEdit.new()
	chat_edit.placeholder_text = "Escribe y pulsa Enter"
	chat_edit.max_length = 200
	chat_edit.text_submitted.connect(_on_chat_submit)
	chat_box.add_child(chat_edit)

	var bk: Button = Button.new()
	bk.text = "Bancarrota"
	_style_button(bk, Color("#e5532d"))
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
	fx_layer = Control.new()
	fx_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	fx_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fx_layer)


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
	fps_check = CheckBox.new()
	fps_check.text = "Mostrar FPS"
	fps_check.set_pressed_no_signal(show_fps)
	fps_check.toggled.connect(_on_fps)
	v.add_child(fps_check)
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
	_sync_local_players()


func _on_start_local() -> void:
	var err: String = game.act(game.host_id(), {"type": "start"})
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
	chat_box.show()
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
	if str(a.get("type", "")) == "auction_timeout":
		return
	if str(a.get("type", "")) == "roll":
		cash_before = _cash_list()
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
		var before: Array = _cash_list()
		game.s = ns
		_update_my_pid()
		if got_first_state and int(ns["roll_seq"]) != old_roll:
			cash_before = before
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


# ---------- acciones ----------
# Quién debe actuar ahora (deuda y compra pendiente tienen prioridad sobre el turno).
func _actor() -> int:
	var st: Dictionary = game.s
	if not st["debt"].is_empty():
		return int(st["debt"]["pid"])
	if not st["auction"].is_empty():
		return int(st["auction"]["turn"])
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
	var pid: int = game.host_id()
	if game.s["phase"] == "play":
		pid = _actor()
	if mode == "online":
		pid = my_pid
	elif as_pid >= 0:
		pid = as_pid
	if str(a.get("type", "")) == "roll":
		cash_before = _cash_list()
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
		if not busy:
			board_view.sync_positions()
		if t == "start":
			_rebuild_pid_map()
		_refresh()


func _play_roll() -> void:
	busy = true
	_refresh()
	audio.play("dice")
	board_view.rolling = true
	await get_tree().create_timer(0.65).timeout
	board_view.rolling = false
	board_view.dice_override = game.s["dice"].duplicate()
	board_view.refresh_all()
	await board_view.animate_moves(game.s["moves"])
	board_view.dice_override = []
	busy = false
	var lc: Dictionary = game.s["last_card"]
	if not lc.is_empty() and int(lc["seq"]) != last_card_seq:
		last_card_seq = int(lc["seq"])
		audio.play("card")
	_refresh()
	_show_deltas()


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
	board_view.refresh_all()
	var st: Dictionary = game.s
	var me_v: int = -1
	if st["phase"] == "play":
		me_v = _viewer_pid()
	var can_trade: bool = (not busy) and me_v >= 0 and me_v < st["players"].size() and not st["players"][me_v]["bankrupt"]
	if not busy:
		_refresh_players(st, me_v, can_trade)
	_track_auction()
	_refresh_actions()
	_refresh_trades()
	_refresh_props()
	if not busy:
		log_label.text = _log_bbcode(st["log"])
		log_label.scroll_to_line(0)
		board_view.pot_shown = int(st["pot"])
	_refresh_rules()
	setup_box.visible = mode == "local" and st["phase"] == "lobby"
	_refresh_end()
	_fit_overlay()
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
		if mode == "local":
			var b_go: Button = Button.new()
			b_go.text = "Iniciar partida"
			b_go.pressed.connect(_on_start_local)
			actions_box.add_child(b_go)
		elif mode == "online":
			if net.is_host:
				_btn(actions_box, "Iniciar partida", {"type": "start"}, st["players"].size() < 2)
			else:
				actions_box.add_child(_label("Esperando a que el anfitrión inicie..."))
		return
	if st["phase"] == "ended":
		actions_box.add_child(_label("Ganador: %s" % st["players"][int(st["winner"])]["name"]))
		return
	if not st["auction"].is_empty():
		var au: Dictionary = st["auction"]
		var bid: int = int(au["bid"])
		var who: String = "nadie" if int(au["bidder"]) < 0 else str(st["players"][int(au["bidder"])]["name"])
		var info_l: Label = _label("Subasta de %s - oferta: $%d (%s)" % [game.squares[int(au["idx"])]["name"], bid, who])
		if int(au["bidder"]) >= 0:
			info_l.add_theme_color_override("font_color", Color(st["players"][int(au["bidder"])]["color"]))
		actions_box.add_child(info_l)
		auction_time_label = null
		if auction_deadline_ms > 0:
			auction_time_label = _label("Tiempo: %d s" % maxi(int(ceil(float(auction_deadline_ms - Time.get_ticks_msec()) / 1000.0)), 0))
			actions_box.add_child(auction_time_label)
		var turn_pid: int = int(au["turn"])
		if mode == "online" and turn_pid != my_pid:
			actions_box.add_child(_label("Turno de %s..." % st["players"][turn_pid]["name"]))
			return
		var cash_t: int = int(st["players"][turn_pid]["cash"])
		for inc in [10, 50, 100]:
			_btn(actions_box, "+$%d" % inc, {"type": "auction_bid", "amount": bid + inc}, cash_t < bid + inc)
		_btn(actions_box, "Pasar", {"type": "auction_pass"})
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
		var debt_l: Label = _label("Debes $%d: vende o hipoteca propiedades para pagarlo, o declárate en bancarrota" % int(st["debt"]["amount"]))
		debt_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		debt_l.custom_minimum_size = Vector2(320, 0)
		debt_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		actions_box.add_child(debt_l)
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
	var pcol: Color = Color(st["players"][me]["color"])
	var head_l: Label = _label("Propiedades de %s" % st["players"][me]["name"])
	head_l.add_theme_color_override("font_color", pcol)
	props_box.add_child(head_l)
	var any: bool = false
	for i in game.squares.size():
		if not st["props"].has(i) or st["props"][i]["owner"] != me:
			continue
		any = true
		var pr: Dictionary = st["props"][i]
		var row: HBoxContainer = HBoxContainer.new()
		var name_l: Label = _label("%s %s%s" % [game.squares[i]["name"], "H".repeat(int(pr["houses"])), " (hip.)" if pr["mortgaged"] else ""])
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.add_theme_color_override("font_color", pcol)
		row.add_child(name_l)
		if game.squares[i]["type"] == "property" and game.owns_group(me, i):
			_btn(row, "+", {"type": "build", "idx": i})
			_btn(row, "-", {"type": "sell_house", "idx": i})
		if st["rules"]["mortgage"]:
			if pr["mortgaged"]:
				_btn(row, "Deship.", {"type": "unmortgage", "idx": i})
			else:
				_btn(row, "Hip.", {"type": "mortgage", "idx": i})
		if int(pr["houses"]) == 0 and not pr["mortgaged"] and not _group_has_houses(i):
			_btn(row, "Vender $%d" % int(float(game.squares[i]["price"]) / 2.0), {"type": "sell_property", "idx": i})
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
		var cf: Color = Color(st["players"][f]["color"])
		var ct: Color = Color(st["players"][to]["color"])
		var hdr: HBoxContainer = HBoxContainer.new()
		var h1: Label = _label(str(st["players"][f]["name"]))
		h1.add_theme_color_override("font_color", cf)
		var h2: Label = _label("  ->  ")
		var h3: Label = _label(str(st["players"][to]["name"]))
		h3.add_theme_color_override("font_color", ct)
		hdr.add_child(h1)
		hdr.add_child(h2)
		hdr.add_child(h3)
		v.add_child(hdr)
		var l1: Label = _label("Da: %s" % _desc(t["give"]))
		l1.add_theme_color_override("font_color", cf)
		l1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l1.custom_minimum_size = Vector2(260, 0)
		v.add_child(l1)
		var l2: Label = _label("A cambio de: %s" % _desc(t["get"]))
		l2.add_theme_color_override("font_color", ct)
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.custom_minimum_size = Vector2(260, 0)
		v.add_child(l2)
		var row: HBoxContainer = HBoxContainer.new()
		v.add_child(row)
		if mode == "local" or to == my_pid:
			_btn(row, "Aceptar", {"type": "trade_accept", "id": t["id"]}, false, to)
			_btn(row, "Rechazar", {"type": "trade_reject", "id": t["id"]}, false, to)
			var nb: Button = Button.new()
			nb.text = "Negociar"
			nb.pressed.connect(_open_negotiate.bind(t))
			row.add_child(nb)
		elif f == my_pid:
			v.add_child(_label("Esperando respuesta..."))
			_btn(row, "Retirar oferta", {"type": "trade_reject", "id": t["id"]}, false, f)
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


func _trade_column(parent: Control, owner_id: int, title: String, pre_props: Array, pre_cash: int) -> Dictionary:
	var col: VBoxContainer = VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(col)
	var ccol: Color = Color(game.s["players"][owner_id]["color"])
	var title_l: Label = _label(title)
	title_l.add_theme_color_override("font_color", ccol)
	col.add_child(title_l)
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
		for cn in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			cb.add_theme_color_override(cn, ccol)
		cb.button_pressed = pre_props.has(i) and not blocked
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
	cash.value = mini(pre_cash, int(cash.max_value))
	col.add_child(cash)
	return {"boxes": boxes, "cash": cash}


func _open_trade(to: int) -> void:
	if busy:
		return
	_open_trade_dialog(_viewer_pid(), to, {}, -1)


# Negociar: se abre la oferta recibida con los papeles invertidos para poder cambiarla.
func _open_negotiate(t: Dictionary) -> void:
	if busy:
		return
	_open_trade_dialog(int(t["to"]), int(t["from"]), t, int(t["id"]))


func _open_trade_dialog(from_pid: int, to_pid: int, base: Dictionary, nid: int) -> void:
	trade_from = from_pid
	trade_to = to_pid
	negotiate_id = nid
	trade_dialog.title = "Negociar trato" if nid >= 0 else "Proponer trato"
	trade_dialog.ok_button_text = "Enviar contraoferta" if nid >= 0 else "Enviar oferta"
	_clear(trade_content)
	var st: Dictionary = game.s
	var give_pre: Array = []
	var give_cash: int = 0
	var get_pre: Array = []
	var get_cash: int = 0
	if not base.is_empty():
		give_pre = base["get"]["props"]
		give_cash = int(base["get"]["cash"])
		get_pre = base["give"]["props"]
		get_cash = int(base["give"]["cash"])
	trade_content.add_child(_label("Trato entre %s y %s" % [st["players"][from_pid]["name"], st["players"][to_pid]["name"]]))
	var cols: HBoxContainer = HBoxContainer.new()
	trade_content.add_child(cols)
	trade_give = _trade_column(cols, from_pid, "Tú das", give_pre, give_cash)
	trade_get = _trade_column(cols, to_pid, "Tú recibes", get_pre, get_cash)
	trade_dialog.popup_centered()


func _picked(col: Dictionary) -> Array:
	var res: Array = []
	for e in col["boxes"]:
		if e[1].button_pressed:
			res.append(e[0])
	return res


func _send_trade() -> void:
	var a: Dictionary = {
		"type": "trade_offer", "to": trade_to,
		"give": {"cash": int(trade_give["cash"].value), "props": _picked(trade_give)},
		"get": {"cash": int(trade_get["cash"].value), "props": _picked(trade_get)},
	}
	if negotiate_id >= 0:
		a["type"] = "trade_counter"
		a["id"] = negotiate_id
	_do(a, trade_from)


# ---------- ficha de casilla ----------
func _on_cell(i: int) -> void:
	if i < 0:
		square_card.hide()
		return
	var t: String = str(game.squares[i]["type"])
	if not (t in ["property", "airport", "utility", "tax"]):
		square_card.hide()
		return
	var r: Rect2 = board_view.cell_rect(i)
	var mid_x: float = board_view.origin().x + board_view.board_size() / 2.0
	var x: float = r.end.x + 24.0
	if r.get_center().x > mid_x:
		x = r.position.x - SquareCardScript.CW - 24.0
	var y: float = clampf(r.get_center().y - SquareCardScript.CH / 2.0, 8.0, maxf(8.0, board_view.size.y - SquareCardScript.CH - 8.0))
	square_card.open(i, Vector2(x, y))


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
	var t: Label = _label("SidownPoly")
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
	var b_log: Button = Button.new()
	b_log.text = "ChangeLog"
	b_log.flat = true
	b_log.anchor_left = 1.0
	b_log.anchor_right = 1.0
	b_log.anchor_top = 1.0
	b_log.anchor_bottom = 1.0
	b_log.offset_left = -130.0
	b_log.offset_top = -40.0
	b_log.offset_right = -14.0
	b_log.offset_bottom = -10.0
	b_log.pressed.connect(_show_changelog)
	title_screen.add_child(b_log)


func _fit_overlay() -> void:
	if center_ui == null or end_overlay == null or game == null:
		return
	var o: Vector2 = board_view.origin()
	var w: float = board_view.board_size()
	var cn: float = w * 84.0 / 720.0
	end_overlay.position = o
	end_overlay.size = Vector2(w, w)
	var top: float = w * 208.0 / 720.0
	if game.s["phase"] == "lobby":
		top = cn + 10.0
	center_ui.position = o + Vector2(cn + 10.0, top)
	center_ui.size = Vector2(w - 2.0 * cn - 20.0, w - cn - 10.0 - top)


func _refresh_end() -> void:
	var st: Dictionary = game.s
	var show_it: bool = st["phase"] == "ended" and not busy
	end_overlay.visible = show_it
	center_ui.visible = mode != "menu" and st["phase"] != "ended"
	if not show_it:
		return
	var w: Dictionary = st["players"][int(st["winner"])]
	end_title.text = "¡Ganó %s!" % w["name"]
	end_title.add_theme_color_override("font_color", Color(w["color"]))
	chart.set_data(st["history"], st["players"])
	_fit_overlay()


# ---------- reglas de la partida (se muestran en el centro antes de empezar) ----------
func _build_rules_panel(parent: Control) -> void:
	rules_scroll = ScrollContainer.new()
	rules_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rules_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rules_scroll.hide()
	parent.add_child(rules_scroll)
	var list: VBoxContainer = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rules_scroll.add_child(list)
	colors_box = VBoxContainer.new()
	list.add_child(colors_box)
	var head: Label = _label("Reglas de la partida")
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	list.add_child(head)
	for info in RULE_INFO:
		var key: String = str(info["key"])
		var holder: VBoxContainer = VBoxContainer.new()
		list.add_child(holder)
		rule_rows[key] = holder
		holder.add_child(HSeparator.new())
		if str(info.get("kind", "")) == "number":
			var row: HBoxContainer = HBoxContainer.new()
			var tl: Label = _label(str(info["title"]))
			tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(tl)
			var sp: SpinBox = SpinBox.new()
			sp.min_value = 0
			sp.max_value = 1000000 if key == "start_cash" else 600
			sp.step = 1
			sp.custom_arrow_step = 100 if key == "start_cash" else 10
			if key == "start_cash":
				sp.prefix = "$"
			else:
				sp.suffix = " s"
			sp.value_changed.connect(_on_num_rule.bind(key))
			row.add_child(sp)
			holder.add_child(row)
			rule_spins[key] = sp
		else:
			var cb: CheckButton = CheckButton.new()
			cb.text = str(info["title"])
			cb.toggled.connect(_on_rule_toggled.bind(key))
			holder.add_child(cb)
			rule_checks[key] = cb
		var d: Label = _label(str(info["desc"]))
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.add_theme_font_size_override("font_size", 11)
		d.modulate = Color(1, 1, 1, 0.6)
		holder.add_child(d)


func _on_rule_toggled(on: bool, key: String) -> void:
	_do({"type": "set_rule", "key": key, "value": on})


func _on_num_rule(value: float, key: String) -> void:
	_do({"type": "set_rule", "key": key, "value": int(value)})


func _refresh_rules() -> void:
	var st: Dictionary = game.s
	var show_it: bool = st["phase"] == "lobby" and mode != "menu"
	rules_scroll.visible = show_it
	log_label.visible = not show_it
	if not show_it:
		return
	var editable: bool = mode == "local" or (mode == "online" and net.is_host)
	for key in rule_checks:
		rule_checks[key].set_pressed_no_signal(bool(st["rules"][key]))
		rule_checks[key].disabled = not editable
	for key in rule_spins:
		rule_spins[key].set_value_no_signal(float(st["rules"][key]))
		rule_spins[key].editable = editable
	rule_rows["auction_time"].visible = bool(st["rules"]["auction"])
	_refresh_colors()


# Selector de color: cada jugador (o todos, en local) elige entre los 12 colores; los usados quedan bloqueados.
func _refresh_colors() -> void:
	_clear(colors_box)
	var head: Label = _label("Jugadores y colores")
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	colors_box.add_child(head)
	for p in game.s["players"]:
		var pid: int = int(p["id"])
		var can: bool = mode == "local" or (mode == "online" and pid == my_pid)
		var nm: Label = _label("%s%s" % [p["name"], " (tú)" if mode == "online" and pid == my_pid else ""])
		nm.add_theme_color_override("font_color", Color(p["color"]))
		colors_box.add_child(nm)
		var fl: HFlowContainer = HFlowContainer.new()
		colors_box.add_child(fl)
		for c in GameStateScript.PALETTE:
			var taken: bool = false
			for o in game.s["players"]:
				if int(o["id"]) != pid and o["color"] == c:
					taken = true
			fl.add_child(_swatch(str(c), p["color"] == c, taken, can, pid))


func _swatch(color_hex: String, selected: bool, taken: bool, can_click: bool, pid: int) -> Button:
	var b: Button = Button.new()
	b.custom_minimum_size = Vector2(24, 24)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(color_hex)
	sb.set_corner_radius_all(12)
	if selected:
		sb.set_border_width_all(3)
		sb.border_color = Color.WHITE
	for st_name in ["normal", "hover", "pressed", "disabled", "focus"]:
		b.add_theme_stylebox_override(st_name, sb)
	if taken and not selected:
		b.modulate = Color(1, 1, 1, 0.25)
	b.disabled = taken or not can_click
	b.pressed.connect(_do.bind({"type": "set_color", "color": color_hex}, pid))
	return b


# Historial centrado, lo más reciente arriba, cada línea con el color del jugador de ese turno.
func _log_bbcode(lines: Array) -> String:
	var out: Array = []
	var n: int = game.s["players"].size()
	for k in range(lines.size() - 1, -1, -1):
		if not (lines[k] is Dictionary):
			continue
		var col: String = "#ffffff"
		var pi: int = int(lines[k]["p"])
		if pi >= 0 and pi < n:
			col = str(game.s["players"][pi]["color"])
		out.append("[center][color=%s]%s[/color][/center]" % [col, str(lines[k]["t"]).replace("[", "[lb]")])
	return "\n".join(PackedStringArray(out))


# Con el orden aleatorio los jugadores cambian de número: se vuelve a asociar cada Steam ID.
func _rebuild_pid_map() -> void:
	steam_to_pid.clear()
	for p in game.s["players"]:
		if str(p.get("steam_id", "")) != "":
			steam_to_pid[str(p["steam_id"]).to_int()] = int(p["id"])
	_update_my_pid()


# ---------- modo local: los jugadores se crean al elegir la cantidad (para poder elegir su color) ----------
func _sync_local_players() -> void:
	var want: int = int(spin.value)
	while game.s["players"].size() < want:
		game.add_player("Jugador %d" % (game.s["players"].size() + 1))
	while game.s["players"].size() > want:
		if not game.remove_last_player():
			break
	_refresh()


# ---------- subasta con límite de tiempo ----------
func _track_auction() -> void:
	var au: Dictionary = game.s["auction"]
	if au.is_empty():
		auction_seen_id = -1
		auction_deadline_ms = 0
		return
	if int(au["aid"]) != auction_seen_id:
		auction_seen_id = int(au["aid"])
		var secs: int = int(au.get("seconds", 0))
		auction_deadline_ms = Time.get_ticks_msec() + secs * 1000 if secs > 0 else 0


func _process(delta: float) -> void:
	if show_fps and fps_label != null:
		_fps_t += delta
		if _fps_t >= 0.25:
			_fps_t = 0.0
			fps_label.text = "FPS: %d" % int(Engine.get_frames_per_second())
	if game == null or auction_deadline_ms <= 0 or game.s["auction"].is_empty():
		return
	var left: int = int(ceil(float(auction_deadline_ms - Time.get_ticks_msec()) / 1000.0))
	if is_instance_valid(auction_time_label):
		auction_time_label.text = "Tiempo: %d s" % maxi(left, 0)
	if left <= 0 and not busy and (mode == "local" or (mode == "online" and net.is_host)):
		_do({"type": "auction_timeout"})


# Lista de jugadores y bote de vacaciones (se salta mientras los dados giran para no adelantar resultados).
func _refresh_players(st: Dictionary, me_v: int, can_trade: bool) -> void:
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
		if not st["debt"].is_empty() and int(st["debt"]["pid"]) == int(p["id"]):
			var dl: Label = Label.new()
			dl.text = "-$%d" % int(st["debt"]["amount"])
			dl.add_theme_color_override("font_color", Color("#ff5a4f"))
			prow.add_child(dl)
		if can_trade and int(p["id"]) != me_v and not p["bankrupt"]:
			var tb: Button = Button.new()
			tb.text = "Tradear"
			tb.pressed.connect(_open_trade.bind(int(p["id"])))
			prow.add_child(tb)
		players_box.add_child(prow)


# ---------- botones de color, changelog y cambio de dinero de cada tirada ----------
func _style_button(b: Button, color: Color) -> void:
	for st_name in ["normal", "hover", "pressed", "focus"]:
		var sb: StyleBoxFlat = StyleBoxFlat.new()
		sb.bg_color = color
		if st_name == "hover":
			sb.bg_color = color.lightened(0.12)
		elif st_name == "pressed":
			sb.bg_color = color.darkened(0.15)
		sb.set_corner_radius_all(5)
		sb.set_content_margin_all(8.0)
		b.add_theme_stylebox_override(st_name, sb)
	b.add_theme_color_override("font_color", Color.WHITE)


func _group_has_houses(i: int) -> bool:
	for k in game.group_squares(i):
		if int(game.s["props"][k]["houses"]) > 0:
			return true
	return false


func _show_changelog() -> void:
	if changelog_dialog == null:
		changelog_dialog = AcceptDialog.new()
		changelog_dialog.title = "ChangeLog"
		changelog_dialog.ok_button_text = "Cerrar"
		changelog_text = RichTextLabel.new()
		changelog_text.custom_minimum_size = Vector2(640, 420)
		changelog_text.selection_enabled = true
		changelog_dialog.add_child(changelog_text)
		add_child(changelog_dialog)
	changelog_text.clear()
	var path: String = "res://Changelog.txt"
	if FileAccess.file_exists(path):
		changelog_text.add_text(FileAccess.get_file_as_string(path))
	else:
		changelog_text.add_text("No se encontró Changelog.txt en la carpeta del proyecto.")
	changelog_dialog.popup_centered()


func _cash_list() -> Array:
	var res: Array = []
	for p in game.s["players"]:
		res.append(int(p["cash"]))
	return res


# Al terminar una tirada: junto al nombre de cada jugador sale la diferencia TOTAL de dinero de esa tirada.
func _show_deltas() -> void:
	var players: Array = game.s["players"]
	var deltas: Array = []
	if cash_before.size() == players.size():
		for p in players:
			var d: int = int(p["cash"]) - int(cash_before[int(p["id"])])
			if d != 0:
				deltas.append([int(p["id"]), d])
	cash_before = []
	if deltas.is_empty():
		return
	# Las filas se acaban de crear: hay que esperar a que el contenedor las acomode para leer su posición real.
	await get_tree().process_frame
	await get_tree().process_frame
	for e in deltas:
		_float_delta(int(e[0]), int(e[1]))


func _float_delta(pid: int, d: int) -> void:
	if pid >= players_box.get_child_count():
		return
	var row: Node = players_box.get_child(pid)
	if not (row is HBoxContainer) or row.get_child_count() == 0:
		return
	var lb: Control = row.get_child(0)
	var rect: Rect2 = lb.get_global_rect()
	var l: Label = Label.new()
	l.text = ("+%d" if d > 0 else "%d") % d
	l.add_theme_color_override("font_color", Color("#4cd964") if d > 0 else Color("#ff5a4f"))
	l.add_theme_font_size_override("font_size", 20)
	fx_layer.add_child(l)
	l.position = Vector2(rect.position.x + lb.get_minimum_size().x + 10.0, rect.position.y - 3.0)
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", l.position.y - 26.0, 2.2)
	tw.tween_property(l, "modulate:a", 0.0, 1.4).set_delay(0.8)
	tw.finished.connect(l.queue_free)


# ---------- indicador de FPS (esquina superior izquierda) ----------
func _build_fps_label() -> void:
	var cl: CanvasLayer = CanvasLayer.new()
	cl.layer = 100
	add_child(cl)
	fps_label = Label.new()
	fps_label.position = Vector2(8, 4)
	fps_label.add_theme_font_size_override("font_size", 16)
	fps_label.add_theme_color_override("font_color", Color("#7cfc7c"))
	fps_label.add_theme_color_override("font_outline_color", Color.BLACK)
	fps_label.add_theme_constant_override("outline_size", 4)
	fps_label.visible = show_fps
	cl.add_child(fps_label)


func _on_fps(on: bool) -> void:
	show_fps = on
	fps_label.visible = on
	_save_settings()
