class_name CellApi
extends RefCounted
## Instradamento delle rotte `/lobbies…` verso la cell, come il sito: la chiamata va a
## `<cell_origin>/api<path>` con il Bearer della cell del socket principale (senza cookie).
## Su 421 `CELL_MISDIRECTED {cell}` si chiede un bearer per quella cell
## (`POST /api/cells/token {cell}`, con i cookie) e si riprova **una volta**: la cell sbagliata
## non ha eseguito la richiesta. Con `route_key` (per esempio l'id del tavolo) la cell trovata
## si ricorda e le chiamate seguenti con la stessa chiave ci vanno subito.
## Le credenziali si leggono dal socket a ogni chiamata (cambiano alla riconnessione).
## Bearer e codici d'invito non finiscono mai nei log.

var _api: ApiClient
var _sock: Object
## cell → {origin, bearer} ottenuti da /api/cells/token.
var _creds := {}
## route_key → cell.
var _routes := {}


func _init(api: ApiClient, sock: Object) -> void:
	_api = api
	_sock = sock


## true se il socket ha le credenziali della cell (`cell_origin` e `cell_bearer`).
func is_ready() -> bool:
	return _api != null and _sock != null and _prop("cell_origin") != "" and _prop("cell_bearer") != ""


## `path` senza `/api`, per esempio `"/lobbies/abc"`.
func request(method: int, path: String, body: Variant = null, route_key: String = "") -> ApiResult:
	var origin := _prop("cell_origin")
	var bearer := _prop("cell_bearer")
	var routed := route_key != "" and _routes.has(route_key) and _creds.has(_routes[route_key])
	if routed:
		var c: Dictionary = _creds[_routes[route_key]]
		origin = c["origin"]
		bearer = c["bearer"]
	var r := await _api.request(method, _url(origin, path), body, bearer)
	if r.status != 421 or not (r.data is Dictionary) or str(r.data.get("code", "")) != "CELL_MISDIRECTED":
		return r
	var cell := str(r.data.get("cell", ""))
	Log.info("CellApi: 421 CELL_MISDIRECTED", {"path": Redact.url(path), "cell": cell})
	var t := await _api.request(HTTPClient.METHOD_POST, "/api/cells/token", {"cell": cell})
	if not t.ok or not (t.data is Dictionary) or str(t.data.get("origin", "")) == "":
		Log.warn("CellApi: token per la cell non ottenuto", {"cell": cell, "status": t.status})
		return r
	_creds[cell] = {"origin": str(t.data["origin"]), "bearer": str(t.data.get("bearer", ""))}
	if route_key != "":
		_routes[route_key] = cell
	return await _api.request(method, _url(_creds[cell]["origin"], path), body, _creds[cell]["bearer"])


func _prop(name: String) -> String:
	if _sock == null:
		return ""
	var v: Variant = _sock.get(name)
	return "" if v == null else str(v)


static func _url(origin: String, path: String) -> String:
	return origin.trim_suffix("/") + "/api" + path
