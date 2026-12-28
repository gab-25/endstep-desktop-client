class_name ReplayFeed
extends GameFeed
## GameFeed che riproduce un file .esreplay. Sola lettura: non invia mai azioni.

signal position_changed(game: int, turn: int, frame_index: int)
## Fine di una gara intermedia. `game_over` arriva una sola volta, a fine match.
signal game_ended(game: int)

## Pausa massima tra due frame in riproduzione (ms di registrazione).
const MAX_GAP_MS := 1500.0
const TICK_SECONDS := 0.03

var speed: float = 1.0
## Orologio in ms, sostituibile nei test.
var clock: Callable = func() -> int: return Time.get_ticks_msec()

var _file: ReplayFile = null
var _states: Array = []  # GameState o null, per indice di frame
var _games: PackedInt32Array = PackedInt32Array()
var _turns: PackedInt32Array = PackedInt32Array()
var _timeline: Array = []
var _index: int = 0
var _playing: bool = false
var _budget_ms: float = 0.0
var _last_tick: int = 0
var _timer: Timer = null
var _ended: bool = false
var _over_sent: bool = false
var _last_end_idx: int = -1


func _init() -> void:
	is_replay = true
	can_act = false


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = TICK_SECONDS
	_timer.one_shot = false
	_timer.timeout.connect(_tick)
	add_child(_timer)
	if _playing:
		_timer.start()


func load_file(path: String) -> bool:
	return _load(ReplayFile.load(path))


func load_bytes(data: PackedByteArray) -> bool:
	return _load(ReplayFile.from_bytes(data))


func _load(f: ReplayFile) -> bool:
	pause()
	if f == null or f.frames.is_empty():
		return false
	_file = f
	state = null
	prompt = null
	_last_end_idx = -1
	_over_sent = false
	_states.clear()
	_timeline.clear()
	_games.resize(f.frames.size())
	_turns.resize(f.frames.size())
	var cur: Variant = null
	var game := 1
	var turn := 0
	var seen := {}
	for i in f.frames.size():
		var fr: Dictionary = f.frames[i]
		var st: GameState = null
		match fr.get("k"):
			"key":
				if fr.get("state") is Dictionary:
					cur = fr["state"]
					st = GameState.from_dict(cur)
			"diff":
				if cur != null and fr.get("patch") is Dictionary:
					cur = Patch.apply(cur, fr["patch"])
					if cur is Dictionary:
						st = GameState.from_dict(cur)
			"chapter":
				if fr.get("edge") == "start":
					game = Card.to_int(fr.get("game"))
					_last_end_idx = -1
				elif fr.get("edge") == "end":
					_last_end_idx = i
		if st != null:
			turn = st.turn_number
		_states.append(st)
		_games[i] = game
		_turns[i] = turn
		if st != null and not seen.has(Vector2i(game, turn)):
			seen[Vector2i(game, turn)] = true
			_timeline.append({"game": game, "turn": turn, "frame_index": i, "t": _t(i)})
	local_seat = Card.to_int(f.header.get("seat", -1))
	_ended = false
	_goto(0, false)
	return true


func play() -> void:
	if _file == null or _playing:
		return
	if _ended:
		_goto(0, true)
		_ended = false
	_playing = true
	_budget_ms = 0.0
	_last_tick = int(clock.call())
	if _timer != null:
		_timer.start()


func pause() -> void:
	_playing = false
	if _timer != null:
		_timer.stop()


func is_playing() -> bool:
	return _playing


## true se la riproduzione ha raggiunto la fine (e non ci si è spostati indietro da allora).
func is_ended() -> bool:
	return _ended


## Durata della registrazione in ms (tempo dell'ultimo frame), 0 se non c'è un file.
func duration_ms() -> float:
	if _file == null:
		return 0.0
	return _t(_file.frames.size() - 1)


## Header del file caricato (giocatori, posto, formato, esito); vuoto se non c'è un file.
func header() -> Dictionary:
	return _file.header.duplicate(true) if _file != null else {}


## Avanza (o torna indietro, se negativo) di `frames` frame di stato o evento. Indietro si
## ricostruisce lo stato senza riemettere gli eventi.
func step(frames: int) -> void:
	if _file == null or frames == 0:
		return
	if frames > 0:
		for _n in frames:
			if not _advance_one():
				break
	else:
		var target := _index
		var left := -frames
		while left > 0 and target > 0:
			target -= 1
			if _countable(target):
				left -= 1
		_goto(target, true)


func seek(game: int, turn: int) -> void:
	for e in _timeline:
		if e["game"] == game and e["turn"] == turn:
			_ended = false
			_goto(e["frame_index"], true)
			return


func timeline() -> Array:
	return _timeline.duplicate(true)


func current_position() -> Dictionary:
	if _file == null:
		return {}
	return {"game": _games[_index], "turn": _turns[_index], "frame_index": _index,
			"t": _t(_index), "frame_count": _file.frames.size()}


## Fa avanzare l'orologio di riproduzione di `delta_ms` reali. Usato dal Timer e dai test.
func advance(delta_ms: float) -> void:
	if _file == null or not _playing:
		return
	_budget_ms += delta_ms
	while _playing:
		var j := _next_countable(_index)
		if j < 0:
			_finish()
			return
		var gap := minf(_t(j) - _t(_index), MAX_GAP_MS) / maxf(speed, 0.01)
		if _budget_ms < gap:
			return
		_budget_ms -= gap
		_advance_one()


func send_action(_action: Dictionary) -> bool:
	return false


func _tick() -> void:
	var now := int(clock.call())
	var d := now - _last_tick
	_last_tick = now
	advance(float(d))


func _t(i: int) -> float:
	return float(Card.to_int(_file.frames[i].get("t")))


func _countable(i: int) -> bool:
	return _file.frames[i].get("k") in ["key", "diff", "event"]


func _next_countable(from: int) -> int:
	for i in range(from + 1, _file.frames.size()):
		if _countable(i):
			return i
	return -1


## Applica in avanti fino al prossimo frame di stato o evento. false se il file è finito.
func _advance_one() -> bool:
	var j := _next_countable(_index)
	if j < 0:
		_finish()
		return false
	# Frame non rilevanti in mezzo (azioni, capitoli): solo i capitoli hanno effetto.
	for i in range(_index + 1, j + 1):
		_apply(i)
	_index = j
	position_changed.emit(_games[j], _turns[j], j)
	if _next_countable(_index) < 0:
		_finish()
	return true


func _apply(i: int) -> void:
	var fr: Dictionary = _file.frames[i]
	match fr.get("k"):
		"event":
			if fr.get("event") is Dictionary:
				event_received.emit(fr["event"])
		"chapter":
			if fr.get("edge") == "end":
				if i == _last_end_idx:
					_emit_game_over(Card.to_int(fr.get("game")))
				else:
					game_ended.emit(Card.to_int(fr.get("game")))
		_:
			if _states[i] != null:
				_set_state(_states[i])


func _finish() -> void:
	if _ended:
		return
	# Applica i frame finali non contati (capitoli di chiusura) così game_over arriva.
	for i in range(_index + 1, _file.frames.size()):
		_apply(i)
	_index = _file.frames.size() - 1
	if _last_end_idx < 0 and _file.header.get("complete", false):
		_emit_game_over(_games[_index])
	_ended = true
	pause()
	end_reason = ""
	position_changed.emit(_games[_index], _turns[_index], _index)
	connection_changed.emit("ended")


func _emit_game_over(game: int) -> void:
	if _over_sent:
		return
	_over_sent = true
	var score := {}
	if state != null and state.raw.get("matchScore") is Dictionary:
		score = (state.raw["matchScore"] as Dictionary).duplicate(true)
	score["isMatchOver"] = true
	game_over.emit({"matchScore": score, "game": game,
			"result": str(_file.header.get("result", ""))})


## Salta a un frame ricostruendo lo stato, senza eventi.
func _goto(target: int, notify: bool) -> void:
	target = clampi(target, 0, _file.frames.size() - 1)
	_index = target
	if target != _file.frames.size() - 1:
		_ended = false
		_over_sent = false
	var i := target
	while i >= 0 and _states[i] == null:
		i -= 1
	if i >= 0:
		_set_state(_states[i], true)
	if notify:
		position_changed.emit(_games[target], _turns[target], target)


func _set_state(s: GameState, force_prompt := false) -> void:
	state = s
	state_changed.emit(s)
	var np := s.pending_action
	var changed := (np == null) != (prompt == null) or (np != null and np.raw != prompt.raw)
	if changed or force_prompt:
		prompt = np
		prompt_changed.emit(np)
