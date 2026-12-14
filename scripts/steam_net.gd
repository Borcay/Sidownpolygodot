extends Node
## Capa de red con Steam (plugin GodotSteam GDExtension) usando LOBBIES:
##  - El anfitrión guarda el estado completo del juego en los datos del lobby (clave "state").
##  - Los demás jugadores envían sus acciones como mensajes de chat del lobby; el anfitrión las valida con las reglas.
## Steam se usa de forma dinámica (Engine.get_singleton) para que el proyecto abra aunque el plugin no esté instalado.
## Todo lo importante se imprime en la consola de Godot con el prefijo [Net].

signal lobby_ready(lobby_id: int)
signal state_received(s: Dictionary)
signal hello_received(sender: int, player_name: String)
signal action_received(sender: int, a: Dictionary)
signal error_received(msg: String)
signal chat_received(sender: int, player_name: String, text: String)
signal status(msg: String)

const APP_ID: String = "480"   # Spacewar: App ID de pruebas de Steam
const MAX_STATE_CHARS: int = 7000

var steam = null
var ready_ok: bool = false
var my_id: int = 0
var my_name: String = "Jugador"
var lobby_id: int = 0
var is_host: bool = false
var _last_state: String = ""


func _log(m: String) -> void:
    print("[Net] ", m)


func _say(m: String) -> void:
    _log(m)
    status.emit(m)


func _process(_delta: float) -> void:
    if ready_ok:
        steam.run_callbacks()


func _exit_tree() -> void:
    if ready_ok and lobby_id != 0:
        steam.leaveLobby(lobby_id)


# Devuelve "" si todo salió bien, o el texto del problema.
func init_steam() -> String:
    if ready_ok:
        return ""
    if not Engine.has_singleton("Steam"):
        return "No se encontró el plugin GodotSteam. Instálalo desde AssetLib (GodotSteam GDExtension), reinicia el editor y vuelve a intentar."
    steam = Engine.get_singleton("Steam")
    OS.set_environment("SteamAppId", APP_ID)
    OS.set_environment("SteamGameId", APP_ID)
    var res = null
    if steam.has_method("steamInitEx"):
        res = steam.steamInitEx()
    else:
        res = steam.steamInit()
    _log("Resultado de iniciar Steam: %s" % str(res))
    var ok: bool = false
    if res is Dictionary:
        ok = int(res.get("status", 1)) == 0
    elif res is bool:
        ok = res
    if not ok:
        return "Steam no se pudo iniciar (¿está Steam abierto y con sesión iniciada?). Respuesta: %s" % str(res)
    my_id = int(steam.getSteamID())
    my_name = str(steam.getPersonaName())
    _link("lobby_created", func(a = null, b = null, _c = null, _d = null) -> void: _on_lobby_created(a, b))
    _link("lobby_joined", func(a = null, _b = null, _c = null, d = null) -> void: _on_lobby_joined(a, d))
    _link("lobby_message", func(_a = null, b = null, c = null, _d = null) -> void: _on_message(b, c))
    _link("lobby_data_update", func(_a = null, _b = null, _c = null, _d = null) -> void: _read_state())
    _link("join_requested", func(a = null, _b = null, _c = null, _d = null) -> void: _on_join_requested(a))
    ready_ok = true
    _log("Steam listo. Mi ID: %d, nombre: %s" % [my_id, my_name])
    return ""


func _link(sig: String, cb: Callable) -> void:
    if steam.has_signal(sig):
        steam.connect(sig, cb)
    else:
        _log("Aviso: esta versión de GodotSteam no tiene la señal '%s'" % sig)


# ---------- lobby ----------
func create_lobby() -> void:
    is_host = true
    _say("Creando sala...")
    steam.createLobby(1, 8)   # 1 = solo amigos, hasta 8 jugadores


func join_lobby(id: int) -> void:
    is_host = false
    _say("Uniéndome a la sala %d..." % id)
    steam.joinLobby(id)


func invite_friends() -> void:
    if ready_ok and lobby_id != 0:
        steam.activateGameOverlayInviteDialog(lobby_id)


func _on_lobby_created(result: Variant, id: Variant) -> void:
    _log("lobby_created resultado=%s id=%s" % [str(result), str(id)])
    if int(result) != 1:
        is_host = false
        _say("No se pudo crear la sala (código %s). Con Spacewar a veces falla: prueba de nuevo en unos minutos." % str(result))
        return
    lobby_id = int(id)
    steam.setLobbyData(lobby_id, "game", "Sidownopoly")
    steam.setLobbyJoinable(lobby_id, true)
    _say("Sala creada")
    lobby_ready.emit(lobby_id)


func _on_lobby_joined(id: Variant, response: Variant) -> void:
    _log("lobby_joined id=%s respuesta=%s" % [str(id), str(response)])
    if is_host and int(id) == lobby_id:
        return
    if int(response) != 1:
        _say("No se pudo entrar a la sala (código %s)" % str(response))
        return
    lobby_id = int(id)
    is_host = false
    _say("Dentro de la sala")
    lobby_ready.emit(lobby_id)
    _send({"k": "hello", "name": my_name})
    _read_state()


func _on_join_requested(id: Variant) -> void:
    if lobby_id == 0:
        join_lobby(int(id))


# ---------- mensajes ----------
func _enc(v: Variant) -> String:
    var raw: PackedByteArray = var_to_bytes(v)
    var comp: PackedByteArray = raw.compress(FileAccess.COMPRESSION_DEFLATE)
    return "%d:%s" % [raw.size(), Marshalls.raw_to_base64(comp)]


func _dec(txt: String) -> Variant:
    var parts: PackedStringArray = txt.split(":", false, 1)
    if parts.size() != 2:
        return null
    var raw: PackedByteArray = Marshalls.base64_to_raw(parts[1]).decompress(int(parts[0]), FileAccess.COMPRESSION_DEFLATE)
    if raw.is_empty():
        return null
    return bytes_to_var(raw)


func _send(msg: Dictionary) -> void:
    if lobby_id != 0:
        steam.sendLobbyChatMsg(lobby_id, _enc(msg))


func send_action(a: Dictionary) -> void:
    _send({"k": "act", "a": a})


func send_chat(text: String) -> void:
    _send({"k": "chat", "name": my_name, "text": text})


func send_error(to: int, msg: String) -> void:
    _send({"k": "err", "to": to, "msg": msg})


func _on_message(sender: Variant, text: Variant) -> void:
    if int(sender) == my_id:
        return
    var m: Variant = _dec(str(text))
    if not (m is Dictionary):
        return
    match str(m.get("k", "")):
        "hello":
            if is_host:
                hello_received.emit(int(sender), str(m.get("name", "Jugador")))
        "act":
            if is_host and m.get("a") is Dictionary:
                action_received.emit(int(sender), m["a"])
        "chat":
            chat_received.emit(int(sender), str(m.get("name", "?")).left(14), str(m.get("text", "")).left(200))
        "err":
            if int(m.get("to", 0)) == my_id:
                error_received.emit(str(m.get("msg", "")))


# ---------- estado ----------
func publish_state(s: Dictionary) -> void:
    if not is_host or lobby_id == 0:
        return
    var copy: Dictionary = s.duplicate(true)
    copy["history"] = _compact_history(s["history"]) if s["phase"] == "ended" else []
    var txt: String = ""
    for keep in [25, 15, 8, 3]:
        copy["log"] = s["log"].slice(-keep)
        txt = _enc(copy)
        if txt.length() <= MAX_STATE_CHARS:
            break
    if txt.length() > MAX_STATE_CHARS:
        _log("Aviso: el estado mide %d caracteres, puede superar el límite de Steam" % txt.length())
    steam.setLobbyData(lobby_id, "state", txt)


# Reduce el historial a ~60 puntos para no pasar el límite de datos del lobby.
func _compact_history(h: Array) -> Array:
    var maxn: int = 60
    if h.size() <= maxn:
        return h
    var res: Array = []
    for k in maxn:
        res.append(h[int(round(float(k) * float(h.size() - 1) / float(maxn - 1)))])
    return res


func _read_state() -> void:
    if is_host or lobby_id == 0:
        return
    var txt: String = str(steam.getLobbyData(lobby_id, "state"))
    if txt == "" or txt == _last_state:
        return
    _last_state = txt
    var v: Variant = _dec(txt)
    if v is Dictionary:
        state_received.emit(v)
    else:
        _log("No pude leer el estado recibido")
