extends Node
## Autoload `Session`: stato di accesso, jar dei cookie su disco e socket principale.
## Senza `class_name` (il nome è quello dell'autoload); i test istanziano lo script direttamente.

signal signed_in(user: Dictionary)
signal signed_out()

const JAR_PATH := "user://session.jar"

const MSG_WRONG := "Username o password non corretti."
const MSG_BANNED := "Questo account è sospeso."
const MSG_NETWORK := "Non riesco a raggiungere Endstep. Controlla la connessione."
const MSG_OTHER := "Accesso non riuscito. Riprova tra poco."

var api: ApiClient
var socket: EndstepSocket
var user: Dictionary = {}
var jar_path: String = JAR_PATH
## Nei test si disattiva per non aprire il WebSocket reale.
var open_socket: bool = true

var _logging_out := false


func _ready() -> void:
	_ensure_api()


func _ensure_api() -> void:
	if api == null:
		api = ApiClient.from_config(ClientConfig.load_config())
		add_child(api)


func restore() -> bool:
	_ensure_api()
	var jar := CookieJar.load(jar_path)
	if jar.is_empty():
		return false
	api.jar = jar
	var before := jar.header_for(api.base_url + "/")
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	if (r.status == 401 or r.status == 403) and await refresh():
		r = await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	if r.ok and r.data is Dictionary and r.data.get("user") is Dictionary:
		if api.jar.header_for(api.base_url + "/") != before:
			api.jar.save(jar_path) # il server ha rinnovato i cookie
		_enter(r.data["user"])
		return true
	if r.status == 401 or r.status == 403:
		_forget_jar() # cookie scaduti o revocati
	else:
		# Rete assente, 5xx o JSON non valido: il jar resta su disco per il prossimo avvio.
		api.jar = CookieJar.new()
	return false


## Rinnova i cookie con il refresh_token (il jar lo manda solo al path di refresh).
## La risposta può contenere `socketTicket`: non viene letto né loggato.
func refresh() -> bool:
	_ensure_api()
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/refresh", {})
	if not r.ok:
		return false
	if FileAccess.file_exists(jar_path):
		api.jar.save(jar_path) # solo se la sessione era "ricordata"
	return true


func login(username: String, password: String, remember: bool) -> LoginResult:
	_ensure_api()
	api.jar = CookieJar.new()
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/login",
			{"username": username, "password": password})
	return _finish_login(r, remember)


func login_guest() -> LoginResult:
	_ensure_api()
	api.jar = CookieJar.new()
	var r: ApiResult = await api.request(HTTPClient.METHOD_POST, "/api/auth/guest", {})
	return _finish_login(r, true)


func logout() -> void:
	if _logging_out:
		return
	_logging_out = true
	if api != null and not api.jar.is_empty():
		await api.request(HTTPClient.METHOD_POST, "/api/auth/logout", {})
	_leave()
	_logging_out = false


func _finish_login(r: ApiResult, remember: bool) -> LoginResult:
	if r.ok and r.data is Dictionary and r.data.get("user") is Dictionary:
		if remember:
			api.jar.save(jar_path)
		else:
			_delete_jar_file()
		_enter(r.data["user"])
		return LoginResult.success()
	api.jar = CookieJar.new()
	return LoginResult.failure(_error_message(r))


static func _error_message(r: ApiResult) -> String:
	if r.error == "network":
		return MSG_NETWORK
	if r.status == 401:
		return MSG_WRONG
	if r.status == 403 and _looks_banned(r.data):
		var reason := _ban_reason(r.data)
		return MSG_BANNED if reason == "" else MSG_BANNED + " " + reason
	return MSG_OTHER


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
		add_child(socket)
		socket.connect_gateway(api.jar)
	signed_in.emit(user)


func _on_unauthorized() -> void:
	_leave()


func _leave() -> void:
	_close_socket()
	if api != null:
		api.jar = CookieJar.new()
	_delete_jar_file()
	var was_in := not user.is_empty()
	user = {}
	if was_in:
		signed_out.emit()


func _forget_jar() -> void:
	api.jar = CookieJar.new()
	_delete_jar_file()


func _close_socket() -> void:
	if socket != null:
		socket.close()
		socket.queue_free()
		socket = null


func _delete_jar_file() -> void:
	if FileAccess.file_exists(jar_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(jar_path))
