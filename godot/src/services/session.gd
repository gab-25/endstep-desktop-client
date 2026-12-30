extends Node
## Autoload `Session`: stato di accesso, jar dei cookie su disco e socket principale.
## Senza `class_name` (il nome è quello dell'autoload); i test istanziano lo script direttamente.

signal signed_in(user: Dictionary)
signal signed_out()
## Uscita volontaria dall'account (`logout`), prima che jar e socket cambino: `client` è un client
## con una copia del jar dell'utente che esce, valido per `LEAVING_CLIENT_SECS`. Chi ha scritture
## da completare (eliminazioni in attesa, la coda) le manda con lui, senza aspettare.
signal leaving(client: ApiClient)
## Chiusura definitiva del socket (4426 build obsoleta, 4403 sessione revocata).
signal fatal_close(code: int, reason: String)
signal _refresh_done()

const JAR_PATH := "user://session.jar"

## Tentativi di recupero (refresh + riconnessione) di fila prima di uscire.
const MAX_UNAUTH_STREAK := 3
## Vita del client di `leaving`: oltre il timeout di `ApiClient` (30 s).
const LEAVING_CLIENT_SECS := 35.0
## Attesa massima delle scritture di `leaving` prima del `POST /api/auth/logout`.
const LOGOUT_WAIT := 3.0

## Testi d'errore dell'accesso (si traducono con TranslationServer quando si usano).
const MSG_WRONG := "Wrong username or password."
const MSG_BANNED := "This account has been banned."
const MSG_NETWORK := "Can't reach Endstep. Check your connection and try again."
const MSG_OTHER := "Login failed. Try again in a moment."

var api: ApiClient
var socket: EndstepSocket
## Instradamento condiviso verso la cell (rotte e bearer per cell), legato al socket principale.
var cell_api: CellApi
var user: Dictionary = {}
var jar_path: String = JAR_PATH
## Nei test si disattiva per non aprire il WebSocket reale.
var open_socket: bool = true
## Iniettabili (test): se non vuoti sostituiscono la configurazione del socket.
var socket_base_url: String = ""
var socket_params: Dictionary = {}
var socket_backoff: Array = []
## Attese tra i tentativi di refresh dopo 4401 con rete/5xx.
var reauth_backoff: Array = [2.0, 5.0, 15.0, 30.0, 60.0]

## Sessione "ricordata" (accesso con "Remember me", ospite o ripristino da disco): il jar si
## salva su file a ogni cookie cambiato (CookieJar.changed), anche fuori da refresh e /me.
var _remember := false
var _bound_jar: CookieJar = null
var _logging_out := false
var _recovering: EndstepSocket = null ## socket per cui è in corso un recupero
## 4401 consecutivi senza essere arrivati a `ready`: oltre il limite si esce.
var _unauth_streak := 0
var _refreshing := false
var _refresh_ok := false
var _refresh_status := 0


func _ready() -> void:
	_ensure_api()


func _ensure_api() -> void:
	if api == null:
		api = ApiClient.from_config(ClientConfig.load_config())
		add_child(api)
	if cell_api == null:
		cell_api = CellApi.new(api, socket)


func restore() -> bool:
	_ensure_api()
	var jar := CookieJar.load(jar_path)
	if jar.is_empty():
		return false
	_use_jar(jar, true) # era su disco: sessione ricordata
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	if r.status == 401 or r.status == 403:
		if await refresh():
			r = await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
		elif _refresh_status != 401 and _refresh_status != 403:
			# Rete, 5xx o JSON non valido sul refresh: la sessione non è revocata, il jar resta.
			_use_jar(CookieJar.new(), false)
			return false
	if r.ok and r.data is Dictionary and r.data.get("user") is Dictionary:
		_enter(r.data["user"]) # i cookie rinnovati sono già su disco (_on_jar_changed)
		return true
	if r.status == 401 or r.status == 403:
		_forget_jar() # cookie scaduti o revocati
	else:
		# Rete assente, 5xx o JSON non valido: il jar resta su disco per il prossimo avvio.
		_use_jar(CookieJar.new(), false)
	return false


## Rinnova i cookie con il refresh_token (il jar lo manda solo al path di refresh).
## La risposta può contenere `socketTicket`: non viene letto né loggato.
## Chiamate concorrenti attendono lo stesso esito.
func refresh() -> bool:
	_ensure_api()
	if _refreshing:
		await _refresh_done
		return _refresh_ok
	_refreshing = true
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/refresh", {})
	_refresh_status = r.status
	_refresh_ok = r.ok
	# I cookie nuovi si salvano da soli se la sessione è ricordata (_on_jar_changed).
	_refreshing = false
	_refresh_done.emit()
	return _refresh_ok


func login(username: String, password: String, remember: bool) -> LoginResult:
	_ensure_api()
	_use_jar(CookieJar.new(), false)
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/login",
			{"username": username, "password": password})
	return _finish_login(r, remember)


func login_guest() -> LoginResult:
	_ensure_api()
	_use_jar(CookieJar.new(), false)
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/guest", {})
	return _finish_login(r, true)


func logout() -> void:
	if _logging_out:
		return
	_logging_out = true
	if api != null:
		# Client dedicato con una copia del jar: le risposte (Set-Cookie di cancellazione) non
		# devono finire nel jar di un eventuale nuovo accesso. Prima le scritture di chi esce
		# (`leaving`), poi il logout; nessuna delle due si aspetta.
		var c := ApiClient.new()
		c.base_url = api.base_url
		c.user_agent = api.user_agent
		c.jar = api.jar.copy()
		add_child(c)
		get_tree().create_timer(LEAVING_CLIENT_SECS, true, false, true).timeout.connect(c.queue_free)
		if not user.is_empty():
			leaving.emit(c)
		if not c.jar.is_empty():
			_fire_logout(c)
	_leave()
	_logging_out = false


func _fire_logout(c: ApiClient) -> void:
	# Le scritture di `leaving` partono prima: il logout aspetta le loro risposte (al massimo
	# `LOGOUT_WAIT` secondi), così non arrivano al server con la sessione già chiusa.
	var t0 := Time.get_ticks_msec()
	while c.in_flight > 0 and Time.get_ticks_msec() - t0 < int(LOGOUT_WAIT * 1000.0):
		await get_tree().process_frame
	await c.request(HTTPClient.METHOD_POST, "/api/auth/logout", {})


func _finish_login(r: ApiResult, remember: bool) -> LoginResult:
	if r.ok and r.data is Dictionary and r.data.get("user") is Dictionary:
		_remember = remember
		if remember:
			api.jar.save(jar_path)
		else:
			_delete_jar_file()
		_enter(r.data["user"])
		return LoginResult.success()
	_use_jar(CookieJar.new(), false)
	return LoginResult.failure(_error_message(r))


static func _error_message(r: ApiResult) -> String:
	if r.error == "network":
		return TranslationServer.translate(MSG_NETWORK)
	if r.status == 401:
		return TranslationServer.translate(MSG_WRONG)
	if r.status == 403 and _looks_banned(r.data):
		var reason := _ban_reason(r.data)
		var banned := TranslationServer.translate(MSG_BANNED)
		return banned if reason == "" else banned + " " + reason
	return TranslationServer.translate(MSG_OTHER)


static func _looks_banned(data: Variant) -> bool:
	if data is Dictionary and data.get("banned") == true:
		return true
	return _contains_ban_notice(data)


static func _contains_ban_notice(v: Variant) -> bool:
	if v is String:
		return v.contains("ban-notice")
	if v is Dictionary:
		for k in v:
			if _contains_ban_notice(v[k]):
				return true
	elif v is Array:
		for x in v:
			if _contains_ban_notice(x):
				return true
	return false


static func _ban_reason(data: Variant) -> String:
	if data is Dictionary and data.get("reason") is String:
		return data["reason"].strip_edges()
	return ""


func _enter(u: Dictionary) -> void:
	user = u
	if open_socket:
		_close_socket()
		socket = EndstepSocket.new()
		socket.unauthorized.connect(_on_unauthorized)
		socket.fatal_close.connect(_on_fatal_close)
		socket.ready_changed.connect(_on_socket_ready)
		_unauth_streak = 0
		if socket_base_url != "":
			socket.base_url = socket_base_url
			socket.ws_params = socket_params
		if not socket_backoff.is_empty():
			socket.backoff = socket_backoff
		add_child(socket)
		socket.connect_gateway(api.jar)
	if cell_api == null:
		cell_api = CellApi.new(api, socket)
	else:
		cell_api.reset(socket, api)
	signed_in.emit(user)


func _on_socket_ready(is_ready: bool) -> void:
	if is_ready:
		_unauth_streak = 0


## L'access_token dura un'ora: la chiusura 4401 di solito significa solo "scaduto".
## Si rinnova e si riconnette; si esce se il server rifiuta il refresh (401/403) o se i 4401
## continuano per MAX_UNAUTH_STREAK tentativi di fila senza arrivare a `ready`.
func _on_unauthorized() -> void:
	var sock := socket
	if sock == null or _recovering == sock:
		return
	_recovering = sock
	_unauth_streak += 1
	if _unauth_streak > MAX_UNAUTH_STREAK:
		_leave()
		_recovering = null
		return
	var attempt := 0
	if _unauth_streak > 1:
		# Refresh riuscito ma di nuovo 4401: si aspetta prima di riprovare.
		await get_tree().create_timer(float(reauth_backoff[mini(_unauth_streak - 2, reauth_backoff.size() - 1)])).timeout
	while not user.is_empty() and sock != null and socket == sock:
		var ok := await refresh()
		if user.is_empty() or socket != sock:
			break # nel frattempo logout o nuovo accesso
		if ok:
			sock.connect_gateway(api.jar)
			break
		if _refresh_status == 401 or _refresh_status == 403:
			_leave()
			break
		# Rete o 5xx: il jar resta, si riprova più tardi.
		var wait := float(reauth_backoff[mini(attempt, reauth_backoff.size() - 1)])
		attempt += 1
		await get_tree().create_timer(wait).timeout
	if _recovering == sock:
		_recovering = null


func _on_fatal_close(code: int, reason: String) -> void:
	if code == 4403:
		_leave() # prima di emettere: la UI mostra il login e poi il messaggio
	fatal_close.emit(code, reason)


func _leave() -> void:
	_close_socket()
	if cell_api != null:
		cell_api.reset(null)
	if api != null:
		_use_jar(CookieJar.new(), false)
	_remember = false
	_delete_jar_file()
	var was_in := not user.is_empty()
	user = {}
	if was_in:
		signed_out.emit()


func _forget_jar() -> void:
	_use_jar(CookieJar.new(), false)
	_delete_jar_file()


## Mette `jar` nel client e ascolta solo lui: un jar sostituito non scrive più sul file.
func _use_jar(jar: CookieJar, remember: bool) -> void:
	_remember = remember
	api.jar = jar
	if _bound_jar == jar:
		return
	if _bound_jar != null and _bound_jar.changed.is_connected(_on_jar_changed):
		_bound_jar.changed.disconnect(_on_jar_changed)
	_bound_jar = jar
	jar.changed.connect(_on_jar_changed)


func _on_jar_changed() -> void:
	if _remember and api != null and api.jar == _bound_jar:
		api.jar.save(jar_path)


func _close_socket() -> void:
	if socket != null:
		socket.close()
		socket.queue_free()
		socket = null


func _delete_jar_file() -> void:
	if FileAccess.file_exists(jar_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(jar_path))
