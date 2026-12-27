extends Node
## Suoni (autoload `Sfx`). Gli id sono mappati a file in assets/sounds/sounds.json.
## Il volume dei bus (Master, UI, Game, Music) segue `Settings`.

const SOUNDS_DIR := "res://assets/sounds/"
const BUSES := {"Master": "master", "UI": "ui", "Game": "game", "Music": "music"}
const UI_IDS := ["click", "hover", "your_priority"]
const POOL_SIZE := 8

var settings: Node
var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0


func _ready() -> void:
	if settings == null:
		settings = get_node_or_null("/root/Settings")
	_ensure_buses()
	_load_map()
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	if settings:
		settings.changed.connect(func(section, _key): if section == "sound": apply_volumes())
	apply_volumes()


func _ensure_buses() -> void:
	for bus in BUSES:
		if AudioServer.get_bus_index(bus) == -1:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus)
			AudioServer.set_bus_send(idx, "Master")


func _load_map() -> void:
	var f := FileAccess.open(SOUNDS_DIR + "sounds.json", FileAccess.READ)
	if f == null:
		Log.warn("Sfx: sounds.json mancante")
		return
	var map: Variant = JSON.parse_string(f.get_as_text())
	if typeof(map) != TYPE_DICTIONARY:
		return
	for id in map:
		var stream := load(SOUNDS_DIR + String(map[id])) as AudioStream
		if stream:
			_streams[id] = stream
		else:
			Log.warn("Sfx: file mancante", {"id": id, "file": map[id]})


func apply_volumes() -> void:
	if settings == null:
		return
	var enabled: bool = settings.get_value("sound", "enabled")
	for bus in BUSES:
		var idx := AudioServer.get_bus_index(bus)
		if idx == -1:
			continue
		var pct: int = int(settings.get_value("sound", BUSES[bus]))
		var muted := not enabled or pct <= 0
		AudioServer.set_bus_mute(idx, muted)
		AudioServer.set_bus_volume_db(idx, -80.0 if muted else linear_to_db(clampf(pct / 100.0, 0.0, 1.0)))


func play(id: String) -> void:
	var stream: AudioStream = _streams.get(id)
	if stream == null:
		Log.debug("Sfx: id sconosciuto", id)
		return
	if _players.is_empty():
		return
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.bus = "UI" if id in UI_IDS else "Game"
	p.stream = stream
	p.play()
