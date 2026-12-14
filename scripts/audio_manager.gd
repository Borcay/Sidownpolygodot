extends Node
## Sonidos con packs: res://assets/sounds/<pack>/<nombre>.wav|mp3|ogg
## Los packs disponibles se listan en res://assets/sounds/packs.json. Si falta un archivo, ese sonido simplemente no suena.

const NAMES: Array = ["dice", "step", "buy", "rent", "tax", "salary", "build", "jail", "card", "bankrupt", "win", "turn", "trade", "chat"]
const EXT: Array = ["wav", "mp3", "ogg"]
const POOL_SIZE: int = 8

var packs: Array = [{"id": "deltarune", "name": "Deltarune"}, {"id": "richup", "name": "Richup.io"}, {"id": "meme", "name": "Meme"}]
var pack_id: String = "deltarune"
var volume: float = 0.6
var streams: Dictionary = {}
var _pool: Array = []
var _next: int = 0


func _ready() -> void:
    var path: String = "res://assets/sounds/packs.json"
    if FileAccess.file_exists(path):
        var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
        if data is Array and not data.is_empty():
            packs = data
    for i in POOL_SIZE:
        var p: AudioStreamPlayer = AudioStreamPlayer.new()
        add_child(p)
        _pool.append(p)


func load_pack(id: String) -> void:
    pack_id = id
    streams.clear()
    for n in NAMES:
        for e in EXT:
            var path: String = "res://assets/sounds/%s/%s.%s" % [id, n, e]
            if ResourceLoader.exists(path):
                streams[n] = load(path)
                break


func set_volume(v: float) -> void:
    volume = clampf(v, 0.0, 1.0)
    var bus: int = AudioServer.get_bus_index("Master")
    AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(volume, 0.0001)))
    AudioServer.set_bus_mute(bus, volume <= 0.001)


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
