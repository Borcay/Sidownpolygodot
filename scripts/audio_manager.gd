extends Node
## Sonidos con packs: res://assets/sounds/<pack>/<nombre>.wav|mp3|ogg  (lista de packs en assets/sounds/packs.json)
## Música de fondo:   res://assets/music/<nombre>.wav|mp3|ogg          (listas en assets/music/tracks.json)
## Hay dos buses separados: "SFX" (sonidos) y "Music" (música), cada uno con su volumen.

const NAMES: Array = ["dice", "buy", "rent", "tax", "salary", "build", "jail", "card", "bankrupt", "win", "turn", "trade", "chat", "sell_property", "sell_house", "jail_out", "mortgage"]
const EXT: Array = ["wav", "mp3", "ogg"]
const POOL_SIZE: int = 8

var packs: Array = [{"id": "deltarune", "name": "Deltarune"}, {"id": "richup", "name": "Richup.io"}, {"id": "meme", "name": "Meme"}]
var pack_id: String = "deltarune"
var volume: float = 0.6
var music_volume: float = 0.4
var music_cfg: Dictionary = {"menu": ["menu"], "game": ["game1"]}
var streams: Dictionary = {}
var _pool: Array = []
var _next: int = 0
var _music: AudioStreamPlayer
var _ctx: String = ""
var _list: Array = []
var _idx: int = 0


func _ready() -> void:
    _ensure_bus("SFX")
    _ensure_bus("Music")
    var path: String = "res://assets/sounds/packs.json"
    if FileAccess.file_exists(path):
        var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
        if data is Array and not data.is_empty():
            packs = data
    var mpath: String = "res://assets/music/tracks.json"
    if FileAccess.file_exists(mpath):
        var mdata: Variant = JSON.parse_string(FileAccess.get_file_as_string(mpath))
        if mdata is Dictionary:
            music_cfg = mdata
    for i in POOL_SIZE:
        var p: AudioStreamPlayer = AudioStreamPlayer.new()
        p.bus = "SFX"
        add_child(p)
        _pool.append(p)
    _music = AudioStreamPlayer.new()
    _music.bus = "Music"
    _music.finished.connect(_on_music_finished)
    add_child(_music)


func _ensure_bus(bus_name: String) -> void:
    if AudioServer.get_bus_index(bus_name) != -1:
        return
    AudioServer.add_bus()
    var idx: int = AudioServer.bus_count - 1
    AudioServer.set_bus_name(idx, bus_name)
    AudioServer.set_bus_send(idx, "Master")


func _set_bus(bus_name: String, v: float) -> void:
    _ensure_bus(bus_name)
    var bus: int = AudioServer.get_bus_index(bus_name)
    AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(v, 0.0001)))
    AudioServer.set_bus_mute(bus, v <= 0.001)


func set_volume(v: float) -> void:
    volume = clampf(v, 0.0, 1.0)
    _set_bus("SFX", volume)


func set_music_volume(v: float) -> void:
    music_volume = clampf(v, 0.0, 1.0)
    _set_bus("Music", music_volume)


func _find_stream(base: String) -> AudioStream:
    for e in EXT:
        var path: String = "%s.%s" % [base, e]
        if ResourceLoader.exists(path):
            return load(path) as AudioStream
    return null


func load_pack(id: String) -> void:
    pack_id = id
    streams.clear()
    for n in NAMES:
        var st: AudioStream = _find_stream("res://assets/sounds/%s/%s" % [id, n])
        if st != null:
            streams[n] = st


func play(sound: String) -> void:
    if not streams.has(sound):
        return
    for p in _pool:
        if not p.playing:
            p.stream = streams[sound]
            p.play()
            return
    var q: AudioStreamPlayer = _pool[_next]
    _next = (_next + 1) % POOL_SIZE
    q.stream = streams[sound]
    q.play()


# ---------- música de fondo ----------
func play_music(ctx: String) -> void:
    if ctx == _ctx and _music.playing:
        return
    _ctx = ctx
    _list = []
    for n in music_cfg.get(ctx, []):
        var st: AudioStream = _find_stream("res://assets/music/%s" % str(n))
        if st != null:
            _list.append(st)
    if ctx == "game" and _list.size() > 1:
        _list.shuffle()
    _idx = 0
    if _list.is_empty():
        _music.stop()
        return
    _music.stream = _list[0]
    _music.play()


func _on_music_finished() -> void:
    if _list.is_empty():
        return
    _idx = (_idx + 1) % _list.size()
    _music.stream = _list[_idx]
    _music.play()
