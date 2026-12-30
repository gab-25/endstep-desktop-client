extends SceneTree
## Verifica go/no-go sul server reale: un ospite gioca un'azione contro un bot e abbandona.
##
## Uso: bash scripts/godot.sh --headless -s tools/smoke_go_nogo.gd
## Stampa `OK <n> <descrizione>` per passo, `FAIL <n> <errore>` ed esce con 1 al primo errore.
## Solo account ospite (cookie in user://smoke/guest.jar, riusato finché /api/auth/me è 200)
## e tavolo privato contro bot. Fa sempre pulizia: abbandono, tavolo chiuso, deck eliminato.

const JAR_PATH := "user://smoke/guest.jar"
const TOTAL_TIMEOUT := 90.0
const CLEANUP_RESERVE := 15.0
const TIMEOUT_CLEANUP := 10.0 # pulizia dopo il timeout complessivo, poi uscita forzata

var _api: ApiClient
var _sock: EndstepSocket
var _game: GameSocket
var _elapsed := 0.0
var _done := false
var _step := 0
var _cleaning := false
var _cleaned := false
var _timed_out := false

var _deck_id := ""
var _lobby_id := ""
var _match_id := ""
var _launched := false
var _cell_creds: Dictionary = {} # cell -> {origin, bearer}

var _main_msgs: Array = [] # [{type, payload}]
var _states: Array = [] # GameState
var _events: Array = []
var _action_errors: Array = []
var _game_over: Array = []
var _game_closed := ""
var _attached: Dictionary = {}
var _protocol_errors: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and not _timed_out and _elapsed >= TOTAL_TIMEOUT:
		_timed_out = true
		print("FAIL %d timeout complessivo di %ds" % [_step, int(TOTAL_TIMEOUT)])
		_cleanup_then_exit.call_deferred()
	if not _done and _elapsed >= TOTAL_TIMEOUT + TIMEOUT_CLEANUP:
		print("pulizia interrotta: scadenza di %ds" % int(TIMEOUT_CLEANUP))
		_done = true
		quit(1)
	return false


func _cleanup_then_exit() -> void:
	if _cleaning:
		await _wait(func() -> bool: return _cleaned, TIMEOUT_CLEANUP, true) # pulizia già avviata da _fail
	else:
		await _cleanup()
	_finish(1, true)


func _run() -> void:
	var cfg := ClientConfig.load_config()
	_api = ApiClient.from_config(cfg)
	root.add_child(_api)
	_api.protocol_error.connect(func(w, d): _protocol_errors.append("%s: %s" % [w, d]))
	DirAccess.make_dir_recursive_absolute("user://smoke")
	Log.info("smoke: avvio", {"ws": cfg.ws_params, "ua": cfg.user_agent})

	if not await _step_guest():
		return
	if not await _step_deck():
		return
	if not await _step_gateway():
		return
	if not await _step_lobby():
		return
	if not await _step_attach():
		return
	if not await _step_action():
		return
	await _step_concede()


# --- passi -------------------------------------------------------------------

func _step_guest() -> bool:
	_step = 1
	var jar := CookieJar.load(JAR_PATH)
	if not jar.is_empty():
		_api.jar = jar
		var me := await _api.request(HTTPClient.METHOD_GET, "/api/auth/me")
		if me.status == 200 and not _is_guest(me.data):
			# Mai usare un account vero: il jar viene scartato e si crea un ospite nuovo.
			print("il jar in %s non è di un ospite: scartato" % JAR_PATH)
			DirAccess.remove_absolute(JAR_PATH)
		elif me.status == 200:
			_print_shape("auth/me", me.data)
			_ok("ospite riusato (GET /api/auth/me 200)")
			return true
		Log.info("smoke: jar ospite non più valido", {"status": me.status})
	_api.jar = CookieJar.new()
	var r := await _api.request(HTTPClient.METHOD_POST, "/api/auth/guest", "{}")
	if not r.ok:
		return await _fail("POST /api/auth/guest: " + _describe(r))
	_print_shape("auth/guest", r.data)
	if _api.jar.is_empty():
		return await _fail("POST /api/auth/guest: nessun cookie di sessione")
	_api.jar.save(JAR_PATH)
	_ok("ospite creato (POST /api/auth/guest %d)" % r.status)
	return true


## /api/auth/me non ha un campo "ospite" (role è "player"): gli ospiti si chiamano guest_….
static func _is_guest(me: Variant) -> bool:
	return me is Dictionary and me.get("user") is Dictionary \
		and str(me["user"].get("username", "")).begins_with("guest_")


func _step_deck() -> bool:
	_step = 2
	var body := {"name": "smoke", "format": "constructed",
		"cards": [{"name": "Forest", "quantity": 60}], "sideboard": []}
	var r := await _api.request(HTTPClient.METHOD_POST, "/api/decks", body)
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		return await _fail("POST /api/decks: " + _describe(r))
	_deck_id = str(r.data["id"])
	_ok("deck creato (%d, id %s)" % [r.status, _deck_id])
	return true


func _step_gateway() -> bool:
	_step = 3
	_sock = EndstepSocket.new()
	root.add_child(_sock)
	_sock.message.connect(func(t, p): _main_msgs.append({"type": t, "payload": p}))
	_sock.protocol_error.connect(func(w, d): _protocol_errors.append("ws %s: %s" % [w, d]))
	var unauthorized := [false]
	_sock.unauthorized.connect(func(): unauthorized[0] = true)
	_sock.connect_gateway(_api.jar)
	var ok := await _wait(func(): return _sock.state == "ready" or unauthorized[0], 20.0)
	if unauthorized[0]:
		return await _fail("socket principale: non autorizzato (4401)")
	if not ok:
		return await _fail("socket principale non pronto (stato %s, url %s, messaggi %s, errori %s)" % [
			_sock.state, _sock.last_url, _types(_main_msgs), _protocol_errors])
	if _sock.cell_origin == "" or _sock.cell_bearer == "":
		return await _fail("socket principale pronto ma senza cellCredential")
	_ok("socket principale pronto sulla cell %s (messaggi %s)" % [_sock.cell_origin, _types(_main_msgs)])
	return true


func _step_lobby() -> bool:
	_step = 4
	var r := await _cell_request(HTTPClient.METHOD_POST, "/lobbies", {"name": "smoke",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		return await _fail("POST /api/lobbies: " + _describe(r))
	_lobby_id = str(r.data["id"])
	_print_shape("lobbies", r.data)
	r = await _cell_request(HTTPClient.METHOD_PATCH, "/lobbies/" + _lobby_id, {"vsBot": true, "aiOpponent": true})
	if not r.ok:
		return await _fail("PATCH /api/lobbies/{id}: " + _describe(r))
	r = await _cell_request(HTTPClient.METHOD_PUT, "/lobbies/%s/seats/me/deck" % _lobby_id, {"deckId": _deck_id})
	if not r.ok:
		return await _fail("PUT /api/lobbies/{id}/seats/me/deck: " + _describe(r))
	r = await _cell_request(HTTPClient.METHOD_POST, "/lobbies/%s/launch" % _lobby_id, null)
	if r.status == 409 and r.data is Dictionary and str(r.data.get("code", "")) == "ALREADY_IN_GAME" \
			and str(r.data.get("matchId", "")) != "":
		# Partita rimasta aperta da un run precedente: si abbandona e si riprova una volta.
		var old := str(r.data["matchId"])
		print("partita precedente ancora aperta (%s): CONCEDE_MATCH %s" % [old, await _concede_match(old)])
		r = await _cell_request(HTTPClient.METHOD_POST, "/lobbies/%s/launch" % _lobby_id, null)
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("matchId", "")) == "":
		return await _fail("POST /api/lobbies/{id}/launch: " + _describe(r))
	_launched = true
	_match_id = str(r.data["matchId"])
	_print_shape("launch", r.data)
	_ok("tavolo privato contro bot avviato (lobby %s, match %s)" % [_lobby_id, _match_id])
	return true


func _step_attach() -> bool:
	_step = 5
	# Subito dopo il lancio il server può rispondere `refused: not_here`: la sessione viene
	# spostata sull'istanza che ospita la partita (REAUTH_OK + RESUMED sul socket principale,
	# osservato al run 4). Si attende quello spostamento e si riprova, al massimo 4 volte.
	var p: Dictionary = {}
	var refusals: Array = []
	for attempt in 4:
		var from := _main_msgs.size()
		if not _sock.send("GAME_ATTACH", Messages.game_attach(_match_id)["payload"]):
			return await _fail("GAME_ATTACH non inviato")
		var ticket_msg := [{}]
		var got_ticket := func() -> bool:
			for i in range(from, _main_msgs.size()):
				var m: Dictionary = _main_msgs[i]
				if m["type"] == "GAME_ATTACH_TICKET" and str(m["payload"].get("matchId", "")) == _match_id:
					ticket_msg[0] = m["payload"]
					return true
			return false
		if not await _wait(got_ticket, 10.0):
			return await _fail("nessun GAME_ATTACH_TICKET (messaggi %s)" % _types(_main_msgs.slice(from)))
		p = ticket_msg[0]
		if not p.has("refused"):
			break
		refusals.append(str(p.get("refused")))
		print("GAME_ATTACH rifiutato (%s), tentativo %d" % [Redact.text(str(p.get("refused"))), attempt + 1])
		var mark := _main_msgs.size()
		var moved := func() -> bool:
			for i in range(mark, _main_msgs.size()):
				if _main_msgs[i]["type"] in ["RESUMED", "HELLO_SNAPSHOT"]:
					return true
			return false
		await _wait(moved, 5.0)
		await _wait(func() -> bool: return false, 0.5)
	if p.has("refused"):
		return await _fail("GAME_ATTACH rifiutato %d volte: %s (messaggi %s)" % [refusals.size(), refusals, _types(_main_msgs)])
	var path := str(p.get("path", ""))
	var ticket := str(p.get("ticket", ""))
	if path == "" or ticket == "":
		return await _fail("GAME_ATTACH_TICKET senza path o ticket: %s" % [Redact.value(p).keys()])
	_game = GameSocket.new()
	_game.jar = _api.jar
	root.add_child(_game)
	_game.attached.connect(func(info): _attached = info)
	_game.state_received.connect(func(s): _states.append(s))
	_game.event_received.connect(func(e): _events.append(e))
	_game.action_error.connect(func(e): _action_errors.append(e))
	_game.game_over.connect(func(e): _game_over.append(e))
	_game.closed.connect(func(reason): _game_closed = reason)
	_game.protocol_error.connect(func(w, d): _protocol_errors.append("game %s: %s" % [w, d]))
	_game.open(_sock.cell_origin, path, ticket)
	var ok := await _wait(func(): return not _attached.is_empty() or _game_closed != "", 15.0)
	if not ok or _attached.is_empty():
		return await _fail("nessun ATTACHED (chiuso: %s, url %s, errori %s)" % [_game_closed, _game.last_url, _protocol_errors])
	ok = await _wait(func(): return not _states.is_empty() or _game_closed != "", 20.0)
	if not ok or _states.is_empty():
		return await _fail("nessun GAME_STATE dopo ATTACHED (chiuso: %s, errori %s)" % [_game_closed, _protocol_errors])
	_ok("partita agganciata (ATTACHED %s, primo GAME_STATE seq %d)" % [
		Redact.value(_attached).keys(), (_states[0] as GameState).sequence_number])
	return true


func _step_action() -> bool:
	_step = 6
	var handled := ["YES_NO", "MULLIGAN", "PRIORITY"]
	var target := [null]
	var got_prompt := func() -> bool:
		for s in _states:
			var p: PendingAction = (s as GameState).pending_action
			if p != null and handled.has(p.type):
				target[0] = p
				return true
		return _game_closed != ""
	var ok := await _wait(got_prompt, 25.0)
	var pa: PendingAction = target[0]
	if not ok or pa == null:
		var seen := []
		for s in _states:
			var a: PendingAction = (s as GameState).pending_action
			seen.append(a.type if a != null else "null")
		return await _fail("nessuna pendingAction gestita (viste %s, chiuso: %s)" % [seen, _game_closed])
	var action := {}
	match pa.type:
		"YES_NO":
			action = {"type": "YES", "stringValue": str(pa.string_options[0]) if pa.string_options.size() > 0 else ""}
		"MULLIGAN":
			action = {"type": "KEEP_HAND", "keepHand": true}
		"PRIORITY":
			action = {"type": "PASS_PRIORITY"}
	var states_before := _states.size()
	var events_before := _events.size()
	# Come il sito: azioni sul socket di partita solo se ATTACHED dice `acts: true`,
	# altrimenti GAME_ACTION sul socket principale.
	var env := Messages.game_action(_match_id, action, pa.prompt_version)
	var via := "partita" if _attached.get("acts") == true else "principale"
	var sent := _game.send_action(env) if via == "partita" else _sock.send(env["type"], env["payload"])
	if not sent:
		return await _fail("azione %s non inviata (socket %s)" % [action["type"], via])
	var got_reply := func() -> bool:
		return _states.size() > states_before or _events.size() > events_before \
			or not _action_errors.is_empty() or _game_closed != ""
	ok = await _wait(got_reply, 20.0)
	if not _action_errors.is_empty():
		return await _fail("ACTION_ERROR: %s" % [Redact.value(_action_errors[0])])
	if not ok:
		return await _fail("nessuna risposta all'azione %s (chiuso: %s)" % [action["type"], _game_closed])
	_ok("risposto a %s \"%s\" con %s (promptVersion %d, socket %s): %d GAME_STATE, %d GAME_EVENT nuovi" % [
		pa.type, pa.message, action["type"], pa.prompt_version, via,
		_states.size() - states_before, _events.size() - events_before])
	return true


func _step_concede() -> void:
	_step = 7
	# Come da piano: CONCEDE con numberValue (= numero del game) sul socket principale. Abbandona
	# solo il game corrente: la partita (al meglio di 3) resta aperta, quindi poi CONCEDE_MATCH
	# (azione del sito "abbandona la partita") per non lasciarla attiva.
	var from := _main_msgs.size()
	var sent := _sock.send("GAME_ACTION", Messages.game_action(_match_id, {"type": "CONCEDE", "numberValue": 1})["payload"])
	if not sent:
		await _fail("CONCEDE non inviato")
		return
	var got_end := func() -> bool:
		if not _game_over.is_empty():
			return true
		for i in range(from, _main_msgs.size()):
			if _main_msgs[i]["type"] in ["GAME_OVER", "GAME_GONE"]:
				return true
		return false
	var game_ok := await _wait(got_end, 8.0)
	var after := _types(_main_msgs.slice(from))
	var mid := _match_id
	var match_res := await _concede_match(mid)
	_match_id = ""
	var r := await _api.request(HTTPClient.METHOD_DELETE, "/api/decks/" + _deck_id)
	if not r.ok:
		await _fail("DELETE /api/decks/{id}: " + _describe(r))
		return
	_deck_id = ""
	if not match_res.begins_with("confermato"):
		await _fail("CONCEDE_MATCH: " + match_res)
		return
	_ok("CONCEDE game 1 (conferma: %s, main %s, GAME_OVER %d), CONCEDE_MATCH %s, deck eliminato (%d)" % [
		"sì" if game_ok else "no", after, _game_over.size(), match_res, r.status])
	_finish(0)


## Abbandona la partita intera (CONCEDE_MATCH sul socket principale) e attende la conferma.
## Osservato al run 6: arriva GAME_OVER sul socket principale con matchScore.isMatchOver true
## (poi REPLAY_READY), nessun MATCH_STATUS. Il matchId di GAME_OVER sta nell'involucro, che
## EndstepSocket non espone: con una sola partita in corso basta isMatchOver.
func _concede_match(mid: String, cleanup := false) -> String:
	if _sock == null:
		return "socket assente"
	var from := _main_msgs.size()
	if not _sock.send("GAME_ACTION", Messages.game_action(mid, {"type": "CONCEDE_MATCH"})["payload"]):
		return "non inviato"
	var how := [""]
	var ended := func() -> bool:
		for i in range(from, _main_msgs.size()):
			var m: Dictionary = _main_msgs[i]
			var p: Dictionary = m["payload"]
			if m["type"] == "GAME_OVER" and p.get("matchScore") is Dictionary and p["matchScore"].get("isMatchOver") == true:
				how[0] = "GAME_OVER isMatchOver"
				return true
			if m["type"] == "MATCH_STATUS" and str(p.get("matchId", "")) == mid and str(p.get("status", "")) != "active":
				how[0] = "MATCH_STATUS " + str(p.get("status", ""))
				return true
		return false
	var ok := await _wait(ended, 8.0, cleanup)
	var seen := _types(_main_msgs.slice(from))
	return ("confermato (%s, main %s)" % [how[0], seen]) if ok else ("non confermato (main %s)" % [seen])


# --- richieste verso la cell ---------------------------------------------------

## Come il sito: le rotte /lobbies vanno alla cell del socket con Bearer; su 421
## CELL_MISDIRECTED chiede un bearer per l'altra cell (POST /api/cells/token) e riprova.
func _cell_request(method: int, path: String, body: Variant) -> ApiResult:
	var origin := _sock.cell_origin
	var bearer := _sock.cell_bearer
	var r := await _api.request(method, origin.trim_suffix("/") + "/api" + path, body, bearer)
	if r.status != 421 or not (r.data is Dictionary) or str(r.data.get("code", "")) != "CELL_MISDIRECTED":
		return r
	var cell := str(r.data.get("cell", ""))
	Log.info("smoke: 421 CELL_MISDIRECTED", {"path": path, "cell": cell})
	if not _cell_creds.has(cell):
		var t := await _api.request(HTTPClient.METHOD_POST, "/api/cells/token", {"cell": cell})
		if not t.ok or not (t.data is Dictionary):
			return t
		_cell_creds[cell] = {"origin": str(t.data.get("origin", "")), "bearer": str(t.data.get("bearer", ""))}
	var c: Dictionary = _cell_creds[cell]
	return await _api.request(method, str(c["origin"]).trim_suffix("/") + "/api" + path, body, str(c["bearer"]))


# --- supporto ----------------------------------------------------------------

func _deadline_left() -> float:
	return TOTAL_TIMEOUT - CLEANUP_RESERVE - _elapsed


## Attende che `cond` sia vera, al massimo `timeout` secondi (e mai oltre la riserva di pulizia).
## Con `cleanup` il limite è la fine del tempo complessivo invece della riserva di pulizia.
func _wait(cond: Callable, timeout: float, cleanup := false) -> bool:
	var hard := TOTAL_TIMEOUT + TIMEOUT_CLEANUP if _timed_out else TOTAL_TIMEOUT
	var left := (hard - 1.0 - _elapsed) if cleanup else _deadline_left()
	var limit := _elapsed + minf(timeout, maxf(left, 0.0))
	while _elapsed < limit:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _ok(desc: String) -> void:
	if _timed_out:
		return
	print("OK %d %s" % [_step, Redact.text(desc)])
	Log.info("smoke: OK %d %s" % [_step, desc])


func _fail(err: String) -> bool:
	if _timed_out or _cleaning:
		return false # la pulizia è già in corso (timeout complessivo o altro errore)
	print("FAIL %d %s" % [_step, Redact.text(err)])
	Log.error("smoke: FAIL %d %s" % [_step, err])
	await _cleanup()
	_finish(1)
	return false


func _cleanup() -> void:
	if _cleaning:
		return
	_cleaning = true
	if _match_id != "" and _sock != null:
		print("pulizia: CONCEDE_MATCH %s" % await _concede_match(_match_id, true))
		_match_id = ""
	if _lobby_id != "" and not _launched:
		var r := await _cell_request(HTTPClient.METHOD_DELETE, "/lobbies/" + _lobby_id, null)
		print("pulizia: DELETE /api/lobbies/{id} -> %d" % r.status)
	if _deck_id != "":
		var r := await _api.request(HTTPClient.METHOD_DELETE, "/api/decks/" + _deck_id)
		print("pulizia: DELETE /api/decks/{id} -> %d" % r.status)
	_cleaned = true


## Dopo il timeout complessivo esce solo _cleanup_then_exit, a pulizia finita.
func _finish(code: int, after_timeout := false) -> void:
	if _done or (_timed_out and not after_timeout):
		return
	_done = true
	if _game != null:
		_game.close()
	if _sock != null:
		_sock.close()
	if not _api.jar.is_empty():
		_api.jar.save(JAR_PATH)
	quit(code)


func _describe(r: ApiResult) -> String:
	return Redact.text("%s status %d %s" % [r.error, r.status, JSON.stringify(Redact.value(r.data))])


func _types(msgs: Array) -> Array:
	var out := []
	for m in msgs:
		out.append(m["type"])
	return out


## Forma della risposta (chiavi e tipi), con i valori oscurati, per la mappa delle API.
func _print_shape(label: String, data: Variant) -> void:
	var shape: Variant = _shape(data)
	print("shape %s: %s" % [label, JSON.stringify(shape)])
	Log.info("smoke: risposta " + label, data)


func _shape(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = "<redacted>" if Redact.secret_keys().has(str(k).to_lower()) else _shape(v[k])
		return out
	if v is Array:
		return [_shape(v[0])] if v.size() > 0 else []
	return type_string(typeof(v))
