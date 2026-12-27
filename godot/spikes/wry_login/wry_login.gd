extends Control
## Spike usa e getta (Task 10): accesso da webview godot-wry e recupero dei cookie di sessione.
##
## Installazione (godot-wry è opzionale e non installato di default; nel container endstep-dev):
##   bash scripts/get-godot.sh --with-wry && bash scripts/godot.sh --headless --import
## Uso (serve un display X11, anche XWayland):
##   GDK_BACKEND=x11 bash scripts/godot.sh --display-driver x11 --audio-driver Dummy res://spikes/wry_login/wry_login.tscn
## (--audio-driver Dummy evita che WirePlumber registri il volume dello stream in ~/.local/state)
## Nella webview fa "Gioca come ospite" (mai account reali), poi prova a ottenere i cookie:
## (a) API di godot-wry, (b) profilo WebKitGTK su disco, (c) document.cookie. Con i cookie
## ottenuti riempie un CookieJar e chiama GET /api/auth/me con ApiClient. Stampa solo nomi e
## attributi dei cookie, mai i valori. A fine prova cancella il profilo della webview (contiene i
## cookie in chiaro). Non è collegato al resto dell'app. Per togliere l'estensione dopo la prova:
## rm -rf godot/addons/godot_wry.

const SITE := "https://endstep.cc/"
const DATA_DIR := "user://spikes/wry_login/webview"
const TIMEOUT := 120.0

var _wv: Control
var _elapsed := 0.0
var _phase := "load" # load -> clicked -> logged -> done
var _poll_acc := 0.0
var _clicked_at := 0.0
var _js_cookie_names: Array = []


func _ready() -> void:
	if not ClassDB.class_exists("WebView"):
		_finish(1, "FAIL classe WebView assente: godot-wry non caricato")
		return
	print("INFO data_directory = ", ProjectSettings.globalize_path(DATA_DIR))
	_wv = ClassDB.instantiate("WebView")
	_wv.set("url", SITE)
	_wv.set("data_directory", DATA_DIR)
	_wv.set("devtools", false)
	_wv.set("full_window_size", true)
	_wv.set_anchors_preset(Control.PRESET_FULL_RECT)
	_wv.connect("page_load_finished", _on_page_loaded)
	_wv.connect("ipc_message", _on_ipc)
	add_child(_wv)
	# (a) API dei cookie in godot-wry
	var cookie_methods: Array = []
	for m in ClassDB.class_get_method_list("WebView"):
		if String(m["name"]).to_lower().contains("cookie"):
			cookie_methods.append(m["name"])
	print("INFO (a) metodi WebView con 'cookie' nel nome: ", cookie_methods)


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed > TIMEOUT and _phase != "done":
		_finish(1, "FAIL timeout nella fase " + _phase)
		return
	if _phase == "clicked":
		_poll_acc += delta
		if _poll_acc > 2.0:
			_poll_acc = 0.0
			_eval_me()
		if _elapsed - _clicked_at > 20.0 and _phase == "clicked":
			print("INFO click non ha portato all'accesso, ripiego: POST /api/auth/guest dalla pagina")
			_clicked_at = _elapsed
			_wv.call("eval", "fetch('/api/auth/guest',{method:'POST',credentials:'include',headers:{'content-type':'application/json'},body:'{}'}).then(r=>window.ipc.postMessage(JSON.stringify({kind:'guest_fetch',status:r.status})))")


func _on_page_loaded(url: String) -> void:
	print("INFO pagina caricata: ", Redact.url(url))
	if _phase != "load" or not url.begins_with("https://endstep.cc"):
		return
	# Lascia montare la SPA, poi cerca il pulsante ospite.
	await get_tree().create_timer(3.0).timeout
	var js := """
(function(){
  var els = Array.from(document.querySelectorAll('button, a, [role=button]'));
  var texts = els.map(function(e){return (e.innerText||'').trim()}).filter(function(t){return t}).slice(0,40);
  var g = els.find(function(e){return /guest|ospite/i.test(e.innerText||'')});
  if (g) g.click();
  window.ipc.postMessage(JSON.stringify({kind:'click', found: !!g, label: g ? (g.innerText||'').trim() : '', texts: texts}));
})();
"""
	_wv.call("eval", js)


func _eval_me() -> void:
	_wv.call("eval", "fetch('/api/auth/me',{credentials:'include'}).then(r=>r.text().then(t=>{var u='';try{u=JSON.parse(t).user.username}catch(e){};window.ipc.postMessage(JSON.stringify({kind:'me',status:r.status,username:u,cookieNames:document.cookie.split(';').map(c=>c.split('=')[0].trim()).filter(x=>x)}))}))")


func _on_ipc(msg: String) -> void:
	var d = JSON.parse_string(msg)
	if not d is Dictionary:
		return
	match d.get("kind", ""):
		"click":
			print("INFO pulsante ospite trovato=", d["found"], " etichetta=", d["label"])
			if not d["found"]:
				print("INFO testi dei pulsanti: ", d["texts"])
			_phase = "clicked"
			_clicked_at = _elapsed
		"guest_fetch":
			print("INFO POST /api/auth/guest dalla pagina: ", d["status"])
		"me":
			print("INFO /api/auth/me nella webview: ", d["status"], " username=", d["username"])
			if d["status"] == 200 and String(d["username"]).begins_with("guest_") and _phase == "clicked":
				_phase = "logged"
				_js_cookie_names = d["cookieNames"]
				_extract()


func _extract() -> void:
	# (c) document.cookie: solo i nomi (i cookie HttpOnly non compaiono)
	print("INFO (c) nomi visibili in document.cookie: ", _js_cookie_names)
	# (b) profilo WebKitGTK su disco: attende che il processo di rete scriva
	await get_tree().create_timer(3.0).timeout
	var root := ProjectSettings.globalize_path(DATA_DIR)
	var files: Array = []
	_walk(root, "", files)
	print("INFO (b) file nel data_directory: ", files)
	var cookies: Array = []
	for rel in files:
		var p: String = root.path_join(rel)
		var head := FileAccess.get_file_as_bytes(p).slice(0, 16).get_string_from_ascii()
		if head.begins_with("SQLite format 3"):
			var rows := _read_sqlite(p)
			if not rows.is_empty():
				print("INFO (b) tabella moz_cookies in ", rel, ": ", rows.size(), " righe")
				cookies.append_array(rows)
		elif rel.get_file().to_lower().contains("cookie"):
			var rows_t := _read_text(p)
			print("INFO (b) file di testo ", rel, ": ", rows_t.size(), " righe")
			cookies.append_array(rows_t)
	var mine: Array = cookies.filter(func(c): return String(c["host"]).trim_prefix(".").ends_with("endstep.cc"))
	for c in mine:
		print("INFO cookie name=%s host=%s path=%s secure=%s httpOnly=%s sameSite=%s expiry=%s" % [
			c["name"], c["host"], c["path"], c["secure"], c["httpOnly"], c.get("sameSite", "?"),
			Time.get_datetime_string_from_unix_time(int(c["expiry"])) + "Z" if int(c["expiry"]) > 0 else "sessione"])
	if mine.is_empty():
		_finish(1, "FAIL (b) nessun cookie endstep.cc trovato su disco")
		return
	# Step 3: CookieJar + ApiClient
	var api := ApiClient.new()
	add_child(api)
	var headers := PackedStringArray()
	for c in mine:
		var line := "Set-Cookie: %s=%s; Path=%s" % [c["name"], c["value"], c["path"]]
		if String(c["host"]).begins_with("."):
			line += "; Domain=" + String(c["host"]).trim_prefix(".")
		if c["secure"]:
			line += "; Secure"
		if int(c["expiry"]) > 0:
			line += "; Max-Age=%d" % maxi(1, int(c["expiry"]) - int(Time.get_unix_time_from_system()))
		headers.append(line)
	api.jar.store_from_headers(SITE, headers)
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	var username := ""
	if r.data is Dictionary and r.data.get("user") is Dictionary:
		username = str(r.data["user"].get("username", ""))
	print("INFO ApiClient GET /api/auth/me con i cookie del disco: status=", r.status, " username=", username)
	if r.status == 200 and username.begins_with("guest_"):
		_finish(0, "OK metodo (b) profilo WebKitGTK su disco: sessione riusata da ApiClient")
	else:
		_finish(1, "FAIL ApiClient non autenticato con i cookie del disco")


func _walk(root: String, rel: String, out: Array) -> void:
	var d := DirAccess.open(root.path_join(rel))
	if d == null:
		return
	for f in d.get_files():
		out.append(rel.path_join(f) if rel != "" else f)
	for sub in d.get_directories():
		_walk(root, rel.path_join(sub) if rel != "" else sub, out)


func _read_sqlite(path: String) -> Array:
	# Lettura in sola lettura con immutable=1 per non toccare il file vivo.
	var py := "import sqlite3,sys,json\ntry:\n c=sqlite3.connect('file:'+sys.argv[1]+'?mode=ro&immutable=1',uri=True)\n cols=[r[1] for r in c.execute('pragma table_info(moz_cookies)')]\n rows=[dict(zip(cols,r)) for r in c.execute('select * from moz_cookies')]\nexcept Exception as e:\n rows=[]\nprint(json.dumps(rows))"
	var out: Array = []
	if OS.execute("python3", ["-I", "-c", py, path], out) != 0 or out.is_empty():
		return []
	var data = JSON.parse_string(out[0])
	var res: Array = []
	if data is Array:
		for r in data:
			res.append({"name": r["name"], "value": r["value"], "host": r["host"], "path": r["path"],
				"expiry": r["expiry"], "secure": int(r["isSecure"]) == 1, "httpOnly": int(r["isHttpOnly"]) == 1,
				"sameSite": r.get("sameSite", "?")})
	return res


func _read_text(path: String) -> Array:
	# Formato Netscape cookies.txt; le righe HttpOnly hanno il prefisso "#HttpOnly_".
	var res: Array = []
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var http_only := line.begins_with("#HttpOnly_")
		var l := line.trim_prefix("#HttpOnly_")
		if l.begins_with("#") or l.strip_edges() == "":
			continue
		var f := l.split("\t")
		if f.size() < 7:
			continue
		res.append({"name": f[5], "value": f[6], "host": f[0], "path": f[2],
			"expiry": int(f[4]), "secure": f[3] == "TRUE", "httpOnly": http_only})
	return res


func _finish(code: int, msg: String) -> void:
	if _phase == "done":
		return
	_phase = "done"
	print(msg)
	# Il profilo della webview contiene i cookie in chiaro: chiude la webview e lo cancella.
	if _wv != null:
		_wv.queue_free()
		await get_tree().process_frame
		await get_tree().create_timer(0.5).timeout
	var root := ProjectSettings.globalize_path(DATA_DIR)
	_remove_tree(root)
	print("INFO profilo della webview cancellato: ", not DirAccess.dir_exists_absolute(root))
	get_tree().quit(code)


func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)
