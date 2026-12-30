class_name CellApi
extends RefCounted
## Instradamento delle rotte `/lobbies…` (e `/matches/`, `/queue`, …) verso la cell, come il sito
## (client-*.js: `ke`, `F`, `we`, `N`, `I`, `T`, `xe`).
## - Senza una cell nota la chiamata va a `<cell_origin>/api<path>` con il Bearer della cell del
##   socket principale (senza cookie).
## - La chiave di instradamento si ricava dal path (`/lobbies/<id>…` → `lobby:<id>`, `/queue` →
##   `queue:self`, …); se la chiave è legata a una cell, la chiamata va subito lì con un bearer di
##   quella cell (`POST /api/cells/token {cell}`, con i cookie, tenuto finché mancano più di 5 s
##   alla scadenza, al massimo 5 minuti).
## - Su 421 `CELL_MISDIRECTED {cell}` si lega la chiave a quella cell e si riprova **una volta**:
##   la cell sbagliata non ha eseguito la richiesta.
## - Dopo un `POST /lobbies` riuscito su una cell nota, l'id del tavolo nuovo si lega a quella cell.
## - Un 401 della cell cancella il suo bearer, senza nuovi tentativi.
## - Un `POST /lobbies` mandato a una cell che risponde 421 `CELL_MISDIRECTED` con cell `c1` si
##   ripete una volta sul gateway con il cookie (`ke` del sito: `i&&c.cell==="c1" → a ? n() : s`).
## - `reset` fa crescere una generazione (`k` del sito): un token o una risposta arrivati dopo
##   un'uscita o un nuovo accesso si scartano, senza scrivere credenziali o rotte vecchie.
## L'istanza condivisa è `Session.cell_api`: Lobby, Matchmaking e TableService imparano le stesse
## rotte. Bearer e codici d'invito non finiscono mai nei log.

const CELL_RE := "^c[0-9]{1,3}$"
const BEARER_RE := "^[A-Za-z0-9_.-]+$"
## Durata massima tenuta per un bearer della cell, e margine prima della scadenza.
const MAX_TTL_MS := 300000
const RENEW_MARGIN_MS := 5000
const MAX_ROUTES := 64
const MAX_CREDS := 8
const QUEUE_ROUTE := "queue:self"
const ROUTE_PREFIXES := {"/matches/": "match", "/lobbies/": "lobby", "/drafts/": "draft",
	"/tournaments/": "tournament"}

## Solo test: se non vuota, l'origine del token deve essere esattamente questa (il server finto è
## http su 127.0.0.1) invece di `https://<cell>.<host del gateway>`.
var trusted_test_origin := ""
## Orologio in ms (sostituibile nei test).
var now_ms: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)

var _api: ApiClient
var _sock: Object
## cell → {origin, bearer, expires_at}.
var _creds := {}
## route_key → cell, in ordine d'uso (le più vecchie escono oltre MAX_ROUTES).
var _routes := {}
## Cresce a ogni `reset`.
var _gen := 0

static var _cell_re := _compile(CELL_RE)
static var _bearer_re := _compile(BEARER_RE)


func _init(api: ApiClient, sock: Object) -> void:
	_api = api
	_sock = sock


## Nuovo socket principale (nuovo accesso o uscita): rotte e bearer si dimenticano.
func reset(sock: Object, api: ApiClient = null) -> void:
	_gen += 1
	_sock = sock
	if api != null:
		_api = api
	_creds.clear()
	_routes.clear()


## true se il socket ha le credenziali della cell (`cell_origin` e `cell_bearer`).
func is_ready() -> bool:
	return _api != null and _sock != null and _prop("cell_origin") != "" and _prop("cell_bearer") != ""


## Lega `route_key` (per esempio `lobby:<id>`, vedi `route_key_for`) a `cell`, per esempio
## da `cellSocket.cell` della risposta di create o join, o di `NOTIFICATION queue_matched`.
func bind(route_key: String, cell: String) -> void:
	if route_key == "" or _cell_re.search(cell) == null:
		return
	_routes.erase(route_key)
	_routes[route_key] = cell
	while _routes.size() > MAX_ROUTES:
		_routes.erase(_routes.keys()[0])


## Cell legata a `route_key`, "" se nessuna.
func cell_for(route_key: String) -> String:
	return str(_routes.get(route_key, ""))


## Chiave di instradamento ricavata dal path, come `xe` del sito: "" se il path non ne ha.
static func route_key_for(path: String) -> String:
	if path == "/queue" or path.begins_with("/queue/"):
		return "queue:self"
	for prefix in ROUTE_PREFIXES:
		if path.begins_with(prefix):
			var rest := path.substr(prefix.length())
			var cut := rest.length()
			for sep in ["/", "?", "#"]:
				var i := rest.find(sep)
				if i >= 0 and i < cut:
					cut = i
			var id := rest.substr(0, cut)
			return "" if id == "" else "%s:%s" % [ROUTE_PREFIXES[prefix], id]
	return ""


## `path` senza `/api`, per esempio `"/lobbies/abc"`. `route_key` vuota: ricavata dal path.
func request(method: int, path: String, body: Variant = null, route_key: String = "") -> ApiResult:
	if route_key == "":
		route_key = route_key_for(path)
	var creating := path == "/lobbies" and method == HTTPClient.METHOD_POST
	var cell := cell_for(route_key) if route_key != "" else ""
	var gen := _gen
	var r: ApiResult
	if cell != "":
		r = await _to_cell(cell, method, path, body)
	else:
		r = await _api.request(method, _url(_prop("cell_origin"), path), body, _prop("cell_bearer"))
	if gen != _gen:
		return r # uscita o nuovo accesso durante la richiesta: niente rotte vecchie
	if r.status != 421 or not (r.data is Dictionary) or str(r.data.get("code", "")) != "CELL_MISDIRECTED":
		if creating and cell != "":
			_bind_created(cell, r)
		return r
	var target := str(r.data.get("cell", ""))
	Log.info("CellApi: 421 CELL_MISDIRECTED", {"path": Redact.url(path), "cell": target})
	if creating and target == "c1":
		# Come il sito: la creazione rifiutata da una cell verso c1 si ripete sul gateway.
		return await _api.request(method, "/api" + path, body)
	if _cell_re.search(target) == null:
		return r
	if route_key != "":
		bind(route_key, target)
	var again := await _to_cell(target, method, path, body)
	if again.error == "cell_auth" or gen != _gen:
		return r if again.error == "cell_auth" else again
	if creating:
		_bind_created(target, again)
	return again


## La coda (`/api/queue`, U9), come `ke` del sito: sul gateway con il cookie; con `queue:self`
## legata a una cell, sulla cell. Su 421 `CELL_MISDIRECTED` si lega la chiave e si ripete una volta
## sulla cell. Unico punto per POST, DELETE e GET della coda (Matchmaking e l'elenco di Lobby).
## `cells` null: solo il gateway.
static func queue_request(api: ApiClient, cells: CellApi, method: int, body: Variant = null) -> ApiResult:
	if cells != null and cells.cell_for(QUEUE_ROUTE) != "":
		return await cells.request(method, "/queue", body, QUEUE_ROUTE)
	var r: ApiResult = await api.request(method, "/api/queue", body)
	if cells == null or r.status != 421 or not (r.data is Dictionary) \
			or str(r.data.get("code", "")) != "CELL_MISDIRECTED":
		return r
	var cell := str(r.data.get("cell", ""))
	cells.bind(QUEUE_ROUTE, cell)
	if cells.cell_for(QUEUE_ROUTE) != cell:
		return r # cell non valida: nessuna ripetizione
	Log.info("CellApi: 421 CELL_MISDIRECTED sulla coda", {"cell": cell})
	return await cells.request(method, "/queue", body, QUEUE_ROUTE)


## Chiamata alla cell `cell` con un suo bearer. Errore `cell_auth` se il bearer non si ottiene.
func _to_cell(cell: String, method: int, path: String, body: Variant) -> ApiResult:
	var c := await _credentials(cell)
	if c.is_empty():
		var fail := ApiResult.new()
		fail.error = "cell_auth"
		return fail
	var r := await _api.request(method, _url(c["origin"], path), body, c["bearer"])
	if r.status == 401:
		Log.warn("CellApi: 401 dalla cell, bearer dimenticato", {"cell": cell})
		_creds.erase(cell)
	return r


func _credentials(cell: String) -> Dictionary:
	var c: Dictionary = _creds.get(cell, {})
	if not c.is_empty() and int(now_ms.call()) + RENEW_MARGIN_MS < int(c["expires_at"]):
		return c
	_creds.erase(cell)
	var gen := _gen
	var t := await _api.request(HTTPClient.METHOD_POST, "/api/cells/token", {"cell": cell})
	if gen != _gen:
		Log.warn("CellApi: sessione cambiata durante il token, scartato", {"cell": cell})
		return {}
	c = _accept_token(cell, t.data) if t.ok else {}
	if c.is_empty():
		Log.warn("CellApi: token per la cell non ottenuto", {"cell": cell, "status": t.status})
		return {}
	_creds[cell] = c
	while _creds.size() > MAX_CREDS:
		_creds.erase(_creds.keys()[0])
	return c


## Credenziali da una risposta di `/api/cells/token`, validate come `N` del sito; {} se non valide.
func _accept_token(cell: String, data: Variant) -> Dictionary:
	if not (data is Dictionary) or str(data.get("cell", "")) != cell:
		return {}
	var origin: Variant = data.get("origin")
	var bearer: Variant = data.get("bearer")
	if not (origin is String) or not (bearer is String):
		return {}
	if trusted_test_origin != "":
		if origin != trusted_test_origin:
			return {}
	elif not valid_origin(cell, origin, _gateway_host()):
		return {}
	if bearer == "" or bearer.length() > 8192 or _bearer_re.search(bearer) == null:
		return {}
	var now := int(now_ms.call())
	var exp: Variant = data.get("expiresAt")
	var session_exp: Variant = data.get("sessionExpiresAt")
	if not _is_int(exp) or not _is_int(session_exp) or int(exp) <= now or int(exp) > int(session_exp):
		return {}
	return {"origin": origin, "bearer": bearer, "expires_at": mini(int(exp), now + MAX_TTL_MS)}


## `https://<cell>.<host>`, senza porta, credenziali, path né slash finale (come `M` del sito).
static func valid_origin(cell: String, origin: String, host: String) -> bool:
	return _cell_re.search(cell) != null and host != "" and origin == "https://%s.%s" % [cell, host]


func _bind_created(cell: String, r: ApiResult) -> void:
	if r.ok and r.data is Dictionary and r.data.get("id") is String and r.data["id"] != "":
		bind("lobby:" + r.data["id"], cell)


func _gateway_host() -> String:
	return str(CookieJar.parse_url(_api.base_url).get("host", "")) if _api != null else ""


func _prop(name: String) -> String:
	if _sock == null:
		return ""
	var v: Variant = _sock.get(name)
	return "" if v == null else str(v)


static func _is_int(v: Variant) -> bool:
	return v is int or (v is float and v == floorf(v) and absf(v) < 9007199254740992.0)


static func _url(origin: String, path: String) -> String:
	return origin.trim_suffix("/") + "/api" + path


static func _compile(pattern: String) -> RegEx:
	var re := RegEx.new()
	re.compile(pattern)
	return re
