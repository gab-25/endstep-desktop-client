extends SceneTree
## Osservazione dal vivo del draft classificato (progetto D), SOLO in lettura: hub, storico e, se
## c'è un prodotto aperto, le carte di uno solo.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/recon_ranked.gd [-- name|password]
## (senza argomento: nuovo ospite e letture; `name` dà un nome casuale all'ospite del jar, `password`
## gli imposta una password casuale in tools/recon_ranked/password.txt; entrambi rileggono l'hub).
##
## Regole: solo un account ospite creato da questo strumento (cookie jar in
## tools/recon_ranked/guest.jar, mai tools/xdg), solo GET in sequenza con pause (oltre a
## POST /api/auth/guest). Niente pod-queue, ready, run/queue, run/deck, run/leave. Le risposte
## (segreti oscurati) vanno in tools/sitebundle/live/ranked_*.json.

const JAR_DIR := "res://../tools/recon_ranked"
const OUT_DIR := "res://../tools/sitebundle/live"
const PAUSE := 0.6
const TOTAL_TIMEOUT := 120.0

var _elapsed := 0.0
var _s: Node
var _out := ""
var _jar_dir := ""


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if _elapsed >= TOTAL_TIMEOUT:
		print("FAIL timeout complessivo")
		quit(1)
	return false


func _run() -> void:
	_s = root.get_node_or_null("Session")
	if _s == null:
		print("FAIL autoload Session assente")
		quit(1)
		return
	var jar_dir := ProjectSettings.globalize_path(JAR_DIR).simplify_path()
	_out = ProjectSettings.globalize_path(OUT_DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(jar_dir)
	DirAccess.make_dir_recursive_absolute(_out)
	_s.jar_path = jar_dir.path_join("guest.jar")
	_jar_dir = jar_dir
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if not args.is_empty() else "read"
	if mode == "name" or mode == "password":
		if not await _reuse():
			quit(1)
			return
		if mode == "name":
			await _rename()
		else:
			await _password()
		await _fetch("/auth/me", "ranked_me_named")
		await _fetch("/ranked-draft", "ranked_hub_named")
		_finish()
		return
	if not await _guest():
		quit(1)
		return
	var hub := await _fetch("/ranked-draft", "ranked_hub")
	await _fetch("/ranked-draft/runs", "ranked_runs")
	var products: Variant = hub.data.get("products") if hub.data is Dictionary else null
	if products is Array and not (products as Array).is_empty() and products[0] is Dictionary:
		var id := str(products[0].get("id", ""))
		if id != "":
			await _fetch("/ranked-draft/products/%s/cards" % id.uri_encode(), "ranked_product_cards")
	else:
		print("nessun prodotto nell'hub: niente richiesta delle carte")
	_finish()


func _finish() -> void:
	if _s.socket != null:
		_s.socket.close()
	print("FINE")
	quit(0)


## Riusa l'account del jar di questo strumento: deve essere nato ospite (guest_… o esrecon…).
func _reuse() -> bool:
	if not FileAccess.file_exists(_s.jar_path) or not await _s.restore():
		print("FAIL jar dell'ospite assente o scaduto")
		return false
	var name := str(_s.user.get("username", ""))
	if not (BotMatch.is_guest(_s.user) or name.begins_with("esrecon")):
		print("FAIL l'account del jar non è l'ospite dello strumento: stop")
		return false
	print("OK account riusato %s" % name)
	return true


## `PATCH /api/auth/username {username}` con un nome neutro casuale.
func _rename() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var body := {"username": "esrecon%06d" % rng.randi_range(0, 999999)}
	await _send(HTTPClient.METHOD_PATCH, "/auth/username", body, "ranked_username")


## `POST /api/auth/change-password {newPassword}` con una password casuale, salvata solo in
## tools/recon_ranked/password.txt.
func _password() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var pw := ""
	for i in 24:
		pw += "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"[rng.randi_range(0, 55)]
	var f := FileAccess.open(_jar_dir.path_join("password.txt"), FileAccess.WRITE)
	f.store_string(pw)
	f.close()
	await _send(HTTPClient.METHOD_POST, "/auth/change-password", {"newPassword": pw}, "ranked_password",
			{"newPassword": "<redacted>"})


func _send(method: int, path: String, body: Dictionary, name: String, shown: Variant = null) -> ApiResult:
	await create_timer(PAUSE).timeout
	var r: ApiResult = await _s.api.request(method, "/api" + path, body)
	var d := {"request": "%s /api%s" % ["PATCH" if method == HTTPClient.METHOD_PATCH else "POST", path],
		"body": shown if shown != null else body, "status": r.status, "response": _redact(r.data)}
	var f := FileAccess.open(_out.path_join(name + ".json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "  "))
	f.close()
	print("OK %s %d %s" % [d["request"], r.status, JSON.stringify(_redact(r.data)).left(400)])
	return r


func _fetch(path: String, name: String) -> ApiResult:
	await create_timer(PAUSE).timeout
	var r: ApiResult = await _s.api.request(HTTPClient.METHOD_GET, "/api" + path)
	var d := {"request": "GET /api" + path, "status": r.status, "response": _redact(r.data)}
	var f := FileAccess.open(_out.path_join(name + ".json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "  "))
	f.close()
	print("OK GET %s %d %s" % [path, r.status, JSON.stringify(r.data).left(300)])
	return r


func _guest() -> bool:
	if FileAccess.file_exists(_s.jar_path):
		DirAccess.remove_absolute(_s.jar_path)
	var res: LoginResult = await _s.login_guest()
	if not res.ok:
		print("FAIL login ospite: " + Redact.text(res.message))
		return false
	if not BotMatch.is_guest(_s.user):
		print("FAIL l'account non risulta un ospite: stop")
		return false
	print("OK ospite %s" % _s.user.get("username", "?"))
	return true


func _redact(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = "<redacted>" if Redact.secret_keys().has(str(k).to_lower()) else _redact(v[k])
		return out
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return _redact(x))
	return v
