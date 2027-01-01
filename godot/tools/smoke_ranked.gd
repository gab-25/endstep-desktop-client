extends SceneTree
## Prova dal vivo della fase 4, progetto D: pagina Limited attraverso i servizi veri del client
## (`Session`, `RankedDraft`), **solo in lettura**: hub, vista, avviso di chiusura, prodotti e
## carte del primo prodotto. Nessuna azione (niente pod, run, coda, conferme).
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s res://tools/smoke_ranked.gd
## Stampa `OK <descrizione>` per passo e `FAIL <errore>` al primo errore (esce con 1).
##
## Account: quello dello strumento di ricognizione (tools/recon_ranked/guest.jar, nato ospite, con
## nome e password dati dallo strumento); se non si carica, un ospite nuovo con il jar in
## tools/smoke_ranked/. Mai tools/xdg né l'account dell'utente.

const RECON_DIR := "res://../tools/recon_ranked"
const OWN_DIR := "res://../tools/smoke_ranked"
const TIMEOUT := 90.0

var _elapsed := 0.0
var _done := false
var _s: Node
var _ranked: Node


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and _elapsed >= TIMEOUT:
		print("FAIL timeout")
		_done = true
		quit(1)
	return false


func _run() -> void:
	_s = root.get_node_or_null("Session")
	_ranked = root.get_node_or_null("RankedDraft")
	if _s == null or _ranked == null:
		_fail("autoload assenti")
		return
	if not await _account():
		return
	print("OK account %s" % _s.user.get("username", "?"))
	if not _ranked.loaded:
		_ranked.refresh()
	var t0 := _elapsed
	while not _ranked.loaded and not _ranked.read_failed and _elapsed - t0 < 20.0:
		await process_frame
	if not _ranked.loaded:
		_fail("hub non letto: " + str(_ranked.last_error))
		return
	var hub: Dictionary = _ranked.hub
	var products: Array = hub.get("products", []) if hub.get("products") is Array else []
	print("OK hub: kind %s, view %s, prodotti %d" % [_ranked.kind, _ranked.view, products.size()])
	var n: Dictionary = RankedCore.entry_notice(hub)
	print("OK avviso: %s | %s | settings %s" % [n.get("title", "-"), n.get("error", "-"), n.get("settings", false)])
	if products.is_empty():
		print("OK nessun prodotto aperto")
	else:
		var p: Dictionary = products[0]
		var cards: Dictionary = await _ranked.product_cards(str(p.get("id", "")))
		var list: Array = cards.get("cards", []) if cards.get("cards") is Array else []
		if list.is_empty():
			_fail("carte del prodotto %s non lette" % p.get("name", "?"))
			return
		print("OK carte di %s: %d" % [p.get("name", "?"), list.size()])
	print("OK nulla di aperto: solo letture")
	_done = true
	quit(0)


## Account dello strumento di ricognizione, altrimenti un ospite nuovo con un jar proprio.
func _account() -> bool:
	var recon := ProjectSettings.globalize_path(RECON_DIR).simplify_path().path_join("guest.jar")
	if FileAccess.file_exists(recon):
		_s.jar_path = recon
		if await _s.restore():
			var name := str(_s.user.get("username", ""))
			if name.begins_with("esrecon") or name.begins_with("guest_"):
				return true
			_fail("l'account del jar non è quello dello strumento: stop")
			return false
	var own := ProjectSettings.globalize_path(OWN_DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(own)
	_s.jar_path = own.path_join("guest.jar")
	if FileAccess.file_exists(_s.jar_path) and await _s.restore() and BotMatch.is_guest(_s.user):
		return true
	var res: LoginResult = await _s.login_guest()
	if not res.ok:
		_fail("login ospite: " + res.message)
		return false
	return true


func _fail(msg: String) -> void:
	print("FAIL " + msg)
	_done = true
	quit(1)
