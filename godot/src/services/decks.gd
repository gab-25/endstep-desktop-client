extends Node
## Autoload `Decks`: elenco dei deck e delle cartelle dell'utente, deck completo, salvataggi in
## ordine ed eliminazione con annulla (mappa API, U1, U2 e U6). Tutto sul gateway con il cookie
## (`Session.api`), mai sulla cell.
##
## Salvataggio: al massimo un `PUT` in volo per deck; le modifiche arrivate nel frattempo diventano
## un solo `PUT` successivo con il contenuto più recente. Un errore lascia il deck "non salvato"
## (`is_dirty`) e non si ripete da solo: riprova solo `retry_save` (o un nuovo `save`). Il `PUT`
## porta solo i campi cambiati rispetto all'ultima versione nota del server, come il sito.
## Il ritardo di 500 ms dopo l'ultima modifica (U6) è dell'editor; qui c'è quello che il sito
## riarma dopo un `PUT` riuscito con altre modifiche in coda (`REQUEUE_DELAY`).
##
## Chiusura dell'app (`NOTIFICATION_WM_CLOSE_REQUEST`, unico coordinatore, con
## `auto_accept_quit` false): `closing` fa salvare l'editor aperto, le eliminazioni in attesa di
## deck e cartelle partono subito (come `pagehide` del sito con `keepalive`; un deck con un `PUT`
## in volo aspetta la sua risposta), poi si esce quando tutto ha risposto o dopo `close_wait`
## secondi. Le stesse eliminazioni partono lasciando la schermata Decks (`flush_pending_deletes`)
## e all'uscita dall'account (`Session.leaving`, con il jar di prima).
##
## Resta GDScript per code, eliminazioni con annulla, chiusura e segnali; le regole pure (campi e
## diff del `PUT`, nomi delle copie, cartelle, sottoalberi, riordino) sono nel core Rust
## (`DecksCore`).

signal list_changed()
signal deck_saved(id: String)
signal save_failed(id: String, message: String)
## Un `PUT` è riuscito: `server_fields(id)` ha la nuova versione nota del server (anche con altri
## salvataggi ancora in coda, quando `deck_saved` non è ancora arrivato).
signal put_saved(id: String)
signal delete_pending(id: String)
signal deck_deleted(id: String)
## Il `DELETE` partito alla fine della finestra è fallito: il deck torna nell'elenco.
signal delete_failed(id: String, message: String)
## Il `DELETE` della cartella è riuscito.
signal folder_deleted(id: String)
## Il `DELETE` della cartella è fallito: la cartella torna con i suoi deck.
signal folder_delete_failed(id: String, message: String)
## Chiusura dell'app in corso: chi ha modifiche in sospeso (l'editor) le salva subito.
signal closing()

## Finestra dell'annulla: il sito rimanda il `DELETE` di 60 s (`Notice`, `E=6e4`, anche la
## finestra di Ctrl+Z), il toast con "Undo" resta 8 s (`UNDO_TOAST_SECS`, per la UI).
const UNDO_SECS := 60.0
const UNDO_TOAST_SECS := 8.0
## Campi che il `PUT /api/decks/{id}` accetta (U2). `folderId` passa da `PATCH`, la copertina pure.
static var PUT_FIELDS: Array = DecksCore.put_field_names()
## Dopo un `PUT` riuscito con altre modifiche in coda il sito riarma il suo ritardo di 500 ms.
const REQUEUE_DELAY := 0.5
## Attesa massima delle risposte alla chiusura dell'app, poi si esce comunque.
const CLOSE_WAIT := 2.0

## Iniettabili (test). Senza `api` si usa `Session.api`.
var api: ApiClient = null
## "deck" (autoload `Decks`) o "cube" (autoload `Cubes`, fase 4): sceglie percorsi, salvataggio
## (`PUT` dei deck, `PATCH` dei cube con i soli campi dei cube) e conversione del dettaglio.
var kind := "deck"
## Servizio dei cube da avvisare e aspettare alla chiusura dell'app: l'autoload `Cubes` se questo è
## l'autoload `Decks`; iniettabile (test).
var close_peer: Node = null
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Iniettabili (test): uscita dal client, attesa massima alla chiusura e ritardo del `PUT` in coda.
var quit: Callable = func() -> void: get_tree().quit()
var close_wait := CLOSE_WAIT
var requeue_delay := REQUEUE_DELAY

var decks: Array[Deck] = []
## `{id, name, parent_id}` (`parent_id` "" in cima).
var folders: Array[Dictionary] = []
var last_error: String = ""
## Istante (`clock`) dell'ultima `load_list` riuscita, -1 se mai letta.
var loaded_at: float = -1.0

var _base: Dictionary = {} # id -> campi del PUT dell'ultima versione nota del server
var _want: Dictionary = {} # id -> campi del PUT da mandare (il più recente)
var _saving: Dictionary = {} # id -> true con un PUT in volo
var _dirty: Dictionary = {} # id -> true finché l'ultima versione non è sul server
var _failed: Dictionary = {} # id -> messaggio dopo un errore, fino a retry_save o a un nuovo save
var _deleting: Dictionary = {} # id -> {at: istante del DELETE, deck: Deck, index: int}
## Deck con il `DELETE` partito (in volo o riuscito): niente più `PUT`, esiti ignorati, fuori
## dall'elenco anche dopo un `load_list`.
var _gone: Dictionary = {}
## Cartelle con il `DELETE` in attesa (come i deck, `removeFolder` del sito): id -> {at, folder,
## index, children: [{folder, index}], decks: [id dei deck tolti dalla cartella]}.
var _folder_deleting: Dictionary = {}
## Cartelle con il `DELETE` partito (in volo o riuscito), come `_gone` per i deck: un `load_list`
## arrivato nel frattempo non le fa ricomparire. Stessa forma di `_folder_deleting`.
var _folder_gone: Dictionary = {}
## Cresce a ogni uscita dall'account: gli esiti arrivati dopo appartengono all'utente di prima.
var _gen := 0
## Catalogo dei formati del server (`GET /api/forge/formats`) e istante della lettura; -1 mai letto.
var _formats: Array = []
var _formats_at := -1.0
var _formats_loading := false
## Ultima legalità dell'elenco (`GET /api/decks/legality`): {key, at, data}.
var _legality: Dictionary = {}
## `DELETE` di deck e cartelle partiti e senza risposta (la chiusura li aspetta).
var _deletes_in_flight := 0
var _closing := false
var _quit_done := false


func _ready() -> void:
	var s := get_node_or_null("/root/Session")
	if s != null and s != self and s.has_signal("signed_out"):
		s.signed_out.connect(_on_signed_out)
		if s.has_signal("leaving"):
			s.leaving.connect(_on_leaving)
	# La chiusura della finestra passa sempre da qui (`_on_close_request`), anche fuori dall'editor.
	get_tree().auto_accept_quit = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_on_close_request()


## Chiusura dell'app: salvataggio dell'editor, eliminazioni in attesa inviate subito, attesa delle
## risposte (al massimo `close_wait` secondi) e un solo `quit`. Una seconda richiesta di chiusura
## durante l'attesa non fa nulla; l'uscita non dipende dalla schermata aperta.
func _on_close_request() -> void:
	if _closing:
		return
	_closing = true
	var deadline := Time.get_ticks_msec() + int(close_wait * 1000.0)
	# Rete di sicurezza: si esce comunque poco dopo il limite.
	get_tree().create_timer(close_wait + 0.5, true, false, true).timeout.connect(_quit_once)
	closing.emit()
	flush_pending_deletes()
	# L'editor di un cube salva su `Cubes.closing`: lo si avvisa subito (l'avviso di sistema gli
	# arriverebbe dopo l'uscita), e si lascia partire il suo salvataggio prima di controllare.
	var peer := _close_peer()
	if peer != null and peer.has_method("_on_close_request"):
		peer._on_close_request()
	await get_tree().process_frame
	while _close_busy() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	_quit_once()


func _quit_once() -> void:
	if _quit_done:
		return
	_quit_done = true
	quit.call()


## true finché un salvataggio o un'eliminazione aspettano la risposta del server, qui o
## nell'altro servizio (`Cubes` per `Decks`): l'uscita aspetta entrambi.
func _close_busy() -> bool:
	if own_busy():
		return true
	var peer := _close_peer()
	return peer != null and peer.has_method("own_busy") and peer.own_busy()


func _close_peer() -> Node:
	if close_peer != null:
		return close_peer
	if kind == "deck" and get_node_or_null("/root/Decks") == self:
		var p := get_node_or_null("/root/Cubes")
		return p if p != self else null
	return null


func own_busy() -> bool:
	if not _saving.is_empty() or _deletes_in_flight > 0:
		return true
	if not _deleting.is_empty() or not _folder_deleting.is_empty():
		return true
	for id in _want:
		if not _failed.has(id) and not _gone.has(id):
			return true
	return false


## Manda subito le eliminazioni in attesa di deck e cartelle (fine della finestra dell'annulla).
## Senza `client`, un deck con un `PUT` in volo aspetta la sua risposta; con `client` (uscita
## dall'account, il jar di prima) parte subito anche lui.
func flush_pending_deletes(client: ApiClient = null) -> void:
	for id in _folder_deleting.keys():
		_send_folder_delete(id, client)
	for id in _deleting.keys():
		if client == null and _saving.has(id):
			_deleting[id]["at"] = -INF
		else:
			_send_delete(id, client)


func _process(_dt: float) -> void:
	if _deleting.is_empty() and _folder_deleting.is_empty():
		return
	var t := _now()
	for id in _folder_deleting.keys():
		if t >= float(_folder_deleting[id]["at"]):
			_send_folder_delete(id)
	for id in _deleting.keys():
		# Con un PUT in volo il DELETE aspetta la sua risposta: mai un esito di PUT su un deck eliminato.
		if t >= float(_deleting[id]["at"]) and not _saving.has(id):
			_send_delete(id)


# --- lettura ---

## `GET /api/decks` e `GET /api/folders`. false se una delle due fallisce (motivo in `last_error`).
func load_list() -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_GET, _items_path())
	if not r.ok or not (r.data is Array):
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't load your decks"), r)
		return false
	var fr := await a.request(HTTPClient.METHOD_GET, _folders_path())
	if gen != _gen:
		return false
	if not fr.ok or not (fr.data is Dictionary):
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't load your folders"), fr)
		return false
	var list: Array[Deck] = []
	for e in r.data:
		if e is Dictionary:
			var d := _from_server(e)
			if d.id != "" and not _deleting.has(d.id) and not _gone.has(d.id):
				list.append(d)
	var fl: Array[Dictionary] = []
	if fr.data.get("folders") is Array:
		for f in fr.data["folders"]:
			if f is Dictionary and Card.to_str(f.get("id")) != "":
				fl.append(_folder(f))
	# Le cartelle in attesa di eliminazione restano fuori, e i loro deck senza cartella.
	var hidden := {}
	var pending: Array = _folder_deleting.values() + _folder_gone.values()
	for p in pending:
		hidden[p["folder"]["id"]] = true
		for c in p["children"]:
			hidden[c["folder"]["id"]] = true
	if not hidden.is_empty():
		fl = fl.filter(func(f: Dictionary) -> bool: return not hidden.has(f["id"]))
		for d in list:
			if hidden.has(d.folder_id):
				for p in pending:
					if not (p["decks"] as Array).any(func(m: Dictionary) -> bool: return m["id"] == d.id) and (p["folder"]["id"] == d.folder_id or p["children"].any(
							func(c: Dictionary) -> bool: return c["folder"]["id"] == d.folder_id)):
						p["decks"].append({"id": d.id, "folder_id": d.folder_id})
				d.folder_id = ""
	decks = list
	folders = fl
	loaded_at = _now()
	list_changed.emit()
	return true


## Deck completo (`GET /api/decks/{id}`), null se fallisce (motivo in `last_error`). Diventa la
## versione nota del server per i `PUT` successivi.
func fetch(id: String) -> Deck:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return null
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_GET, _items_path() + "/" + id.uri_encode())
	if gen != _gen:
		return null
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't open the deck"), r)
		return null
	var d := _from_server(r.data)
	if not _dirty.has(d.id):
		_base[d.id] = _put_fields(d)
	return d


## Secondi dall'ultima `load_list` riuscita (INF se mai letta): Gioca rilegge l'elenco solo se
## è più vecchio della `staleTime` predefinita del sito (30 s).
func list_age() -> float:
	return INF if loaded_at < 0.0 else _now() - loaded_at


# --- scrittura ---

## `POST /api/decks`. Restituisce l'id e lo scrive in `deck` (che diventa completo: le carte sono
## quelle mandate), oppure "" con il motivo in `last_error`.
func create(deck: Deck) -> String:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return ""
	var body := deck.to_payload()
	if body.get("companion") == null:
		body.erase("companion")
	if (body.get("commanders") as Array).is_empty():
		body.erase("commanders")
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_POST, _items_path(), body)
	if gen != _gen:
		return ""
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't create the deck"), r)
		return ""
	var summary := Deck.from_dict(r.data)
	deck.id = summary.id
	deck.complete = true
	_base[deck.id] = _put_fields(deck)
	decks.append(summary)
	list_changed.emit()
	return deck.id


## Salva il deck (vedi in cima). Un deck incompleto (voce dell'elenco, senza carte) non si salva:
## il `PUT` con `cards: []` svuoterebbe il deck sul server. Va prima caricato con `fetch`.
func save(deck: Deck) -> void:
	if deck == null or deck.id == "":
		last_error = TranslationServer.translate("This deck isn't on Endstep yet.")
		save_failed.emit("" if deck == null else deck.id, last_error)
		return
	if not deck.complete:
		last_error = TranslationServer.translate("Couldn't save the deck: it isn't loaded yet.")
		Log.warn("salvataggio di un deck incompleto rifiutato", {"id": deck.id})
		save_failed.emit(deck.id, last_error)
		return
	var id := deck.id
	if _gone.has(id):
		last_error = TranslationServer.translate("This deck has been deleted.")
		Log.warn("salvataggio di un deck eliminato ignorato", {"id": id})
		return
	_want[id] = _put_fields(deck)
	_dirty[id] = true
	_failed.erase(id)
	if not _saving.has(id):
		_pump(id)


## Rimanda l'ultima versione non salvata (solo su richiesta dell'utente).
func retry_save(id: String) -> void:
	if not _dirty.has(id) or _saving.has(id) or _gone.has(id):
		return
	_failed.erase(id)
	_pump(id)


func is_dirty(id: String) -> bool:
	return _dirty.has(id)


## true dopo un salvataggio fallito, finché `retry_save` o un nuovo `save` non lo rimandano.
func has_failed(id: String) -> bool:
	return _failed.has(id)


## Messaggio dell'ultimo salvataggio fallito del deck ("" se non è fallito).
func failed_message(id: String) -> String:
	return str(_failed.get(id, "")) if _failed.has(id) else ""


## Campi del `PUT` (`name`, `format`, `formatId`, `cards`, `sideboard`, `commanders`, `companion`)
## dell'ultima versione nota del server: quella letta da `fetch`, aggiornata a ogni `PUT` riuscito.
## Vuoto se il deck non è mai stato letto né salvato.
func server_fields(id: String) -> Dictionary:
	return (_base.get(id, {}) as Dictionary).duplicate(true)


func is_saving(id: String) -> bool:
	return _saving.has(id)


func _pump(id: String) -> void:
	var gen := _gen
	while _want.has(id) and not _failed.has(id) and not _gone.has(id):
		var want: Dictionary = _want[id]
		_want.erase(id)
		var body := _diff(_base.get(id, {}), want)
		if body.is_empty():
			continue
		var a := _api()
		if a == null:
			_fail_save(id, want, TranslationServer.translate("Not connected to Endstep yet."))
			return
		_saving[id] = true
		var r := await a.request(_write_method(), _items_path() + "/" + id.uri_encode(), body)
		if gen != _gen:
			return
		_saving.erase(id)
		if _gone.has(id):
			return
		if not r.ok:
			_fail_save(id, want, ApiErrors.describe(TranslationServer.translate("Couldn't save the deck"), r))
			return
		var base: Dictionary = _base.get(id, {}).duplicate()
		base.merge(want, true)
		_base[id] = base
		if r.data is Dictionary and Card.to_str(r.data.get("id")) == id:
			_replace_entry(_from_server(r.data))
		put_saved.emit(id)
		if _want.has(id) and not _closing:
			# Come il sito: il PUT in coda parte dopo un nuovo ritardo (le modifiche di questo
			# intervallo si accorpano); alla chiusura dell'app parte subito.
			_saving[id] = true
			var until := Time.get_ticks_msec() + int(requeue_delay * 1000.0)
			while Time.get_ticks_msec() < until and not _closing:
				await get_tree().process_frame
				if gen != _gen:
					return
			_saving.erase(id)
	if _failed.has(id) or _gone.has(id):
		return
	if _dirty.has(id) and not _want.has(id):
		_dirty.erase(id)
		deck_saved.emit(id)


func _fail_save(id: String, want: Dictionary, message: String) -> void:
	# La modifica arrivata durante il PUT, se c'è, è più recente e la contiene.
	if not _want.has(id):
		_want[id] = want
	_failed[id] = message
	last_error = message
	save_failed.emit(id, message)


# --- eliminazione ---

## Toglie subito il deck dall'elenco e manda il `DELETE` dopo `UNDO_SECS`.
func delete_with_undo(id: String) -> void:
	if _deleting.has(id):
		return
	var idx := _index_of(id)
	var entry: Deck = decks[idx] if idx >= 0 else null
	if idx >= 0:
		decks.remove_at(idx)
	_deleting[id] = {"at": _now() + UNDO_SECS, "deck": entry, "index": idx}
	delete_pending.emit(id)
	list_changed.emit()


## Annulla un'eliminazione ancora in attesa: il deck torna al suo posto. false se è tardi.
func undo_delete(id: String) -> bool:
	if not _deleting.has(id):
		return false
	var p: Dictionary = _deleting[id]
	_deleting.erase(id)
	_restore(p)
	list_changed.emit()
	return true


func _send_delete(id: String, client: ApiClient = null) -> void:
	var p: Dictionary = _deleting[id]
	_deleting.erase(id)
	_gone[id] = true
	var gen := _gen
	var a := client if client != null else _api()
	var r: ApiResult = null
	if a != null:
		_deletes_in_flight += 1
		r = await a.request(HTTPClient.METHOD_DELETE, _items_path() + "/" + id.uri_encode())
		if gen == _gen:
			_deletes_in_flight -= 1
	if gen != _gen:
		return
	if r != null and r.ok:
		_base.erase(id)
		_want.erase(id)
		_dirty.erase(id)
		_failed.erase(id)
		var i := _index_of(id)
		if i >= 0:
			decks.remove_at(i)
			list_changed.emit()
		deck_deleted.emit(id)
		return
	# Il deck c'è ancora: le modifiche non salvate restano "non salvate", senza reinvio.
	_gone.erase(id)
	last_error = ApiErrors.describe(TranslationServer.translate("Couldn't delete the deck"), r) \
			if r != null else TranslationServer.translate("Not connected to Endstep yet.")
	_restore(p)
	delete_failed.emit(id, last_error)
	list_changed.emit()


func _restore(p: Dictionary) -> void:
	var entry: Deck = p.get("deck")
	if entry == null or _index_of(entry.id) >= 0:
		return
	var idx := int(p.get("index", -1))
	if idx < 0 or idx > decks.size():
		decks.append(entry)
	else:
		decks.insert(idx, entry)


# --- cartelle (U1) ---

## `POST /api/folders {name, parentId}` (`parent_id` "" = in cima, `null`): l'id della cartella,
## oppure "".
func create_folder(folder_name: String, parent_id: String = "") -> String:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return ""
	var r := await a.request(HTTPClient.METHOD_POST, _folders_path(),
			{"name": folder_name, "parentId": parent_id if parent_id != "" else null})
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't create the folder"), r)
		return ""
	var f := _folder(r.data)
	var i := _folder_index(f["id"])
	if i >= 0:
		folders[i] = f
	else:
		folders.append(f)
	list_changed.emit()
	return f["id"]


## `PATCH /api/folders/{id} {name}`.
func rename_folder(id: String, folder_name: String) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_PATCH, _folders_path() + "/" + id.uri_encode(), {"name": folder_name})
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't rename the folder"), r)
		return false
	var i := _folder_index(id)
	if i >= 0:
		folders[i]["name"] = folder_name
	list_changed.emit()
	return true


## `DELETE /api/folders/{id}`: le sottocartelle se ne vanno con lei, i suoi deck restano senza
## cartella (testo del sito: "Its decks are in no folder now").
func delete_folder(id: String) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_DELETE, _folders_path() + "/" + id.uri_encode())
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't delete the folder"), r)
		return false
	var gone := {id: true}
	var grew := true
	while grew:
		grew = false
		for f in folders:
			if not gone.has(f["id"]) and gone.has(f["parent_id"]):
				gone[f["id"]] = true
				grew = true
	folders = folders.filter(func(f: Dictionary) -> bool: return not gone.has(f["id"]))
	for d in decks:
		if gone.has(d.folder_id):
			d.folder_id = ""
	for p in _deleting.values():
		if p.get("deck") != null and gone.has(p["deck"].folder_id):
			p["deck"].folder_id = ""
	list_changed.emit()
	return true


## `PATCH /api/decks/{id} {folderId}`; `folder_id` "" = nessuna cartella (`null`).
func move_to_folder(deck_id: String, folder_id: String) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_PATCH, _items_path() + "/" + deck_id.uri_encode(),
			{"folderId": folder_id if folder_id != "" else null})
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't move the deck"), r)
		return false
	if r.data is Dictionary and Card.to_str(r.data.get("id")) == deck_id:
		_replace_entry(_from_server(r.data))
	else:
		var i := _index_of(deck_id)
		if i >= 0:
			decks[i].folder_id = folder_id
	list_changed.emit()
	return true


## `PATCH /api/folders/{id} {parentId}`; `parent_id` "" = in cima (`null`).
func move_folder(id: String, parent_id: String) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_PATCH, _folders_path() + "/" + id.uri_encode(),
			{"parentId": parent_id if parent_id != "" else null})
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't move the folder"), r)
		return false
	var i := _folder_index(id)
	if i >= 0:
		folders[i]["parent_id"] = parent_id
	list_changed.emit()
	return true


## Come i deck (`removeFolder` del sito, stessa finestra `UNDO_SECS`): la cartella e le sue
## sottocartelle spariscono subito, i loro deck restano senza cartella, il `DELETE` parte alla
## fine della finestra (o prima: chiusura dell'app, uscita da Decks o dall'account).
func delete_folder_with_undo(id: String) -> void:
	var i := _folder_index(id)
	if i < 0 or _folder_deleting.has(id):
		return
	var gone := _subtree(id)
	var children: Array = []
	for j in range(folders.size() - 1, -1, -1):
		var f: Dictionary = folders[j]
		if f["id"] != id and gone.has(f["id"]):
			children.push_front({"folder": f, "index": j})
	var moved: Array = []
	for d in decks:
		if gone.has(d.folder_id):
			moved.append({"id": d.id, "folder_id": d.folder_id})
			d.folder_id = ""
	for p in _deleting.values():
		var e: Deck = p.get("deck")
		if e != null and gone.has(e.folder_id):
			moved.append({"id": e.id, "folder_id": e.folder_id})
			e.folder_id = ""
	_folder_deleting[id] = {"at": _now() + UNDO_SECS, "folder": folders[i], "index": i,
		"children": children, "decks": moved}
	folders = folders.filter(func(f: Dictionary) -> bool: return not gone.has(f["id"]))
	list_changed.emit()


## Annulla un'eliminazione di cartella ancora in attesa. false se è tardi.
func undo_delete_folder(id: String) -> bool:
	if not _folder_deleting.has(id):
		return false
	var p: Dictionary = _folder_deleting[id]
	_folder_deleting.erase(id)
	_restore_folder(p)
	list_changed.emit()
	return true


func _restore_folder(p: Dictionary) -> void:
	var entries: Array = [{"folder": p["folder"], "index": p["index"]}]
	entries.append_array(p["children"])
	entries.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["index"]) < int(y["index"]))
	for e in entries:
		if _folder_index(e["folder"]["id"]) >= 0:
			continue
		var idx := int(e["index"])
		if idx < 0 or idx > folders.size():
			folders.append(e["folder"])
		else:
			folders.insert(idx, e["folder"])
	for m in p["decks"]:
		var i := _index_of(m["id"])
		var d: Deck = decks[i] if i >= 0 else null
		if d == null:
			for q in _deleting.values():
				if q.get("deck") != null and q["deck"].id == m["id"]:
					d = q["deck"]
		if d != null and d.folder_id == "":
			d.folder_id = m["folder_id"]


func _send_folder_delete(id: String, client: ApiClient = null) -> void:
	var p: Dictionary = _folder_deleting[id]
	_folder_deleting.erase(id)
	_folder_gone[id] = p
	var gen := _gen
	var a := client if client != null else _api()
	var r: ApiResult = null
	if a != null:
		_deletes_in_flight += 1
		r = await a.request(HTTPClient.METHOD_DELETE, _folders_path() + "/" + id.uri_encode())
		if gen == _gen:
			_deletes_in_flight -= 1
	if gen != _gen:
		return
	if r != null and r.ok:
		folder_deleted.emit(id)
		return
	_folder_gone.erase(id)
	# Come il sito: la cartella torna, con i suoi deck.
	last_error = ApiErrors.describe(TranslationServer.translate("Couldn't delete the folder"), r) \
			if r != null else TranslationServer.translate("Not connected to Endstep yet.")
	Log.warn("decks: eliminazione della cartella fallita", {"id": id})
	_restore_folder(p)
	folder_delete_failed.emit(id, last_error)
	list_changed.emit()


func _subtree(id: String) -> Dictionary:
	return DecksCore.subtree(folders, id)


## `PATCH /api/decks/reorder {folderId, orderedIds}` ("Your order"); `folder_id` "" = senza
## cartella (`null`). In locale i deck della cartella prendono quell'ordine, ai posti che occupavano.
func reorder(folder_id: String, ordered_ids: Array) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_PATCH, _items_path() + "/reorder",
			{"folderId": folder_id if folder_id != "" else null, "orderedIds": ordered_ids})
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't move the deck"), r)
		return false
	var ids: Array = decks.map(func(d: Deck) -> String: return d.id)
	var old: Array[Deck] = decks.duplicate()
	var order := DecksCore.reorder_slots(ids, ordered_ids)
	for i in order.size():
		decks[i] = old[order[i]]
	list_changed.emit()
	return true


## Nome (`PUT {name}`) di una voce dell'elenco, come "Rename" del sito.
func rename(id: String, deck_name: String) -> bool:
	return await _put_entry(id, {"name": deck_name}, "Couldn't rename the deck")


## Formato (`PUT {format, formatId}`) di una voce dell'elenco; `format_id` "" = "No format" (null).
func set_format(id: String, bucket: String, format_id: String) -> bool:
	return await _put_entry(id, {"format": bucket, "formatId": format_id if format_id != "" else null},
			"Couldn't set the format")


func _put_entry(id: String, fields: Dictionary, what: String) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var gen := _gen
	# Un PUT alla volta per deck: si aspetta quello dei salvataggi, e i salvataggi aspettano questo.
	while _saving.has(id):
		await get_tree().process_frame
		if gen != _gen:
			return false
	_saving[id] = true
	var r := await a.request(_write_method(), _items_path() + "/" + id.uri_encode(), fields)
	if gen != _gen:
		return false
	_saving.erase(id)
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate(what), r)
		_resume_pump(id)
		return false
	if _base.has(id):
		(_base[id] as Dictionary).merge(fields, true)
		put_saved.emit(id)
	# Un salvataggio in attesa (o da ritentare) porta già il nuovo nome o formato: "Retry" non
	# rimanda quello vecchio.
	if _want.has(id):
		(_want[id] as Dictionary).merge(fields, true)
	_resume_pump(id)
	if r.data is Dictionary and Card.to_str(r.data.get("id")) == id:
		_replace_entry(_from_server(r.data))
	# I campi mandati valgono anche se la risposta non li riporta.
	var i := _index_of(id)
	if i >= 0:
		if fields.has("name"):
			decks[i].name = fields["name"]
		if fields.has("format"):
			decks[i].format = fields["format"]
			decks[i].format_id = Card.to_str(fields["formatId"])
	list_changed.emit()
	return true


## Riparte la coda dei salvataggi rimasta ferma durante un PUT di `_put_entry`.
func _resume_pump(id: String) -> void:
	if _want.has(id) and not _failed.has(id) and not _saving.has(id) and not _gone.has(id):
		_pump(id)


## Copertina: `PATCH /api/decks/{id} {cover}` con `{cardName, setCode, collectorNumber}`, oppure
## null per "Automatic".
func set_cover(id: String, cover: Variant) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_PATCH, _items_path() + "/" + id.uri_encode(), {"cover": cover})
	if gen != _gen:
		return false
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't change the cover"), r)
		return false
	if r.data is Dictionary and Card.to_str(r.data.get("id")) == id:
		_replace_entry(_from_server(r.data))
	list_changed.emit()
	return true


## "Duplicate" del sito: legge il deck e ne crea una copia "<nome> (copy)" nella stessa cartella,
## con la copertina se scelta. L'id della copia, oppure "".
func duplicate_deck(id: String) -> String:
	var d: Deck = await fetch(id)
	if d == null:
		return ""
	var taken: Array = []
	for e in decks:
		taken.append(e.name)
	var copy := Deck.from_dict(d.raw)
	copy.id = ""
	copy.name = copy_name(d.name, taken).left(200)
	var new_id: String = await create(copy)
	if new_id != "" and d.cover_chosen and d.cover != "":
		await set_cover(new_id, {"cardName": d.cover,
			"setCode": d.cover_set_code if d.cover_set_code != "" else null,
			"collectorNumber": d.cover_collector_number if d.cover_collector_number != "" else null})
	return new_id


## Nome della copia (`We` del sito): "X (copy)", poi "X (copy 2)", "X (copy 3)"…
static func copy_name(deck_name: String, taken: Array) -> String:
	return DecksCore.copy_name(deck_name, taken)


## Ricerca di una carta nei deck (`GET /api/decks/search?q=`): id del deck -> nomi delle carte
## trovate, oppure null se la richiesta fallisce.
func search_cards(q: String) -> Variant:
	var a := _api()
	if a == null:
		return null
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_GET, _items_path() + "/search?q=" + q.uri_encode())
	if gen != _gen or not r.ok or not (r.data is Dictionary):
		return null
	var out := {}
	if r.data.get("results") is Array:
		for e in r.data["results"]:
			if e is Dictionary and Card.to_str(e.get("id")) != "":
				var names: Array = []
				if e.get("cards") is Array:
					for c in e["cards"]:
						names.append(Card.to_str(c))
				out[Card.to_str(e["id"])] = names
	return out


# --- formati e legalità dell'elenco ---

## Come `forgeFormats` del sito: il catalogo cambia con un deploy, si rilegge dopo 5 minuti.
const FORMATS_STALE_SECS := 300.0
## Come `deckLegality` del sito (`staleTime` 1 minuto).
const LEGALITY_STALE_SECS := 60.0

signal formats_changed()


## Catalogo dei formati già letto ([] se mai arrivato), senza rete.
func formats_known() -> Array:
	return _formats


## Catalogo dei formati (`GET /api/forge/formats`, U8), riletto solo se più vecchio di 5 minuti;
## una sola richiesta in volo. Un errore lascia il catalogo di prima ([] se non c'era) e non si
## ripete da solo prima della prossima apertura del selettore.
func format_catalog() -> Array:
	if _formats_at >= 0.0 and _now() - _formats_at < FORMATS_STALE_SECS:
		return _formats
	if _formats_loading:
		while _formats_loading:
			await get_tree().process_frame
		return _formats
	var a := _api()
	if a == null:
		return _formats
	_formats_loading = true
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_GET, "/api/forge/formats")
	_formats_loading = false
	if gen != _gen:
		return _formats
	if r.ok and r.data is Array:
		_formats = (r.data as Array).filter(func(e: Variant) -> bool: return e is Dictionary)
		_formats_at = _now()
		formats_changed.emit()
	else:
		Log.warn("catalogo dei formati non letto", {"status": r.status})
	return _formats


## Legalità dei propri deck per l'elenco (`GET /api/decks/legality` → `{pending, verdicts:{id:
## {legal, issues}}}`), legata a `key` (deck, ultima modifica e formato, come la chiave del sito).
## Con la stessa chiave e meno di un minuto dalla lettura restituisce quella; `force` la rilegge
## comunque (il `refetchInterval` del sito con `pending > 0`). null se la richiesta non riesce.
func library_legality(key: String, force: bool = false) -> Variant:
	if not force and _legality.get("key") == key and _now() - float(_legality.get("at", -INF)) < LEGALITY_STALE_SECS:
		return _legality["data"]
	var a := _api()
	if a == null:
		return null
	var gen := _gen
	var r := await a.request(HTTPClient.METHOD_GET, "/api/decks/legality")
	if gen != _gen or not r.ok or not (r.data is Dictionary):
		return null
	var verdicts := {}
	if r.data.get("verdicts") is Dictionary:
		for id in r.data["verdicts"]:
			var v: Variant = r.data["verdicts"][id]
			if v is Dictionary:
				verdicts[str(id)] = {"legal": v.get("legal") != false, "issues": int(v.get("issues", 0)) \
						if (v.get("issues") is int or v.get("issues") is float) else 0}
	var pending: Variant = r.data.get("pending")
	var data := {"pending": int(pending) if (pending is int or pending is float) else 0, "verdicts": verdicts}
	_legality = {"key": key, "at": _now(), "data": data}
	return data


# --- interni ---

func _api() -> ApiClient:
	if api != null:
		return api
	var s := get_node_or_null("/root/Session")
	return s.api if s != null and s != self else null


func _now() -> float:
	return float(clock.call())


## Campi del `PUT` (U2): `formatId` e `companion` sempre presenti (null se vuoti), niente `folderId`.
func _put_fields(d: Deck) -> Dictionary:
	return DecksCore.cube_fields(d) if kind == "cube" else DecksCore.put_fields(d)


## Solo i campi cambiati rispetto a `base` (tutti se `base` è vuoto); `format` e `formatId`
## viaggiano insieme.
func _diff(base: Dictionary, want: Dictionary) -> Dictionary:
	if kind == "cube":
		return DecksCore.diff_fields(base, want, DecksCore.cube_field_names())
	return DecksCore.diff(base, want)


# --- tipo (deck o cube) ---

func _items_path() -> String:
	return "/api/cubes" if kind == "cube" else "/api/decks"


func _folders_path() -> String:
	return "/api/cube-folders" if kind == "cube" else "/api/folders"


## Metodo dei salvataggi: `PUT` per i deck, `PATCH` per i cube (come il sito).
func _write_method() -> int:
	return HTTPClient.METHOD_PATCH if kind == "cube" else HTTPClient.METHOD_PUT


## Deck del client da una risposta del server (i cube passano dalla conversione del sito).
func _from_server(d: Dictionary) -> Deck:
	return Deck.from_dict(DecksCore.cube_to_deck(d) if kind == "cube" else d)


# --- solo cube (fase 4, progetto C) ---

## "New cube": `POST /api/cubes {name:"Untitled Cube", cards:[], source:"manual", folderId?}`.
## L'id del cube nuovo, "" se fallisce ("The cube could not be made.").
func create_cube(folder_id: String = "") -> String:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return ""
	var r := await a.request(HTTPClient.METHOD_POST, "/api/cubes", DecksCore.new_cube_body(folder_id))
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = TranslationServer.translate("The cube could not be made.")
		return ""
	var d := _from_server(r.data)
	decks.insert(0, d)
	list_changed.emit()
	return d.id


## Cube nuovo con i dati di Cube Cobra (`import_cubecobra`): `POST /api/cubes {name,
## description, cards, source:"cubecobra", cubecobraId, folderId?}`. L'id, "" se fallisce.
func create_cube_from(cube: Dictionary, folder_id: String = "") -> String:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return ""
	var body := {"name": cube.get("name", "Untitled Cube"), "description": cube.get("description"),
		"cards": cube.get("cards", []), "source": "cubecobra", "cubecobraId": cube.get("cubecobraId")}
	if folder_id != "":
		body["folderId"] = folder_id
	var r := await a.request(HTTPClient.METHOD_POST, "/api/cubes", body)
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = TranslationServer.translate("The cube could not be made.")
		return ""
	var d := _from_server(r.data)
	decks.insert(0, d)
	list_changed.emit()
	return d.id


## Legge un cube da Cube Cobra (`POST /api/cubes/import-cubecobra`, non crea nulla):
## `{ok, error, cube: {name, description, cubecobraId, cards}}`.
func import_cubecobra(text: String) -> Dictionary:
	var id := DecksCore.cubecobra_id(text)
	if id == "":
		return {"ok": false, "error": TranslationServer.translate("Enter a Cube Cobra link or ID."), "cube": {}}
	var a := _api()
	if a == null:
		return {"ok": false, "error": TranslationServer.translate("Not connected to Endstep yet."), "cube": {}}
	var r := await a.request(HTTPClient.METHOD_POST, "/api/cubes/import-cubecobra", DecksCore.import_body(id))
	if not r.ok or not (r.data is Dictionary) or not (r.data.get("cards") is Array):
		return {"ok": false, "error": ApiErrors.describe(TranslationServer.translate("The cube could not be made."), r), "cube": {}}
	return {"ok": true, "error": "", "cube": r.data}


## `PATCH /api/cubes/{id}` con `fields` (import nell'editor); aggiorna la voce dell'elenco.
func update_cube(id: String, fields: Dictionary) -> bool:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return false
	var r := await a.request(HTTPClient.METHOD_PATCH, "/api/cubes/" + id.uri_encode(), fields)
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("The cube could not be made."), r)
		return false
	if r.data is Dictionary and Card.to_str(r.data.get("id")) == id:
		_replace_entry(_from_server(r.data))
	return true


func _replace_entry(d: Deck) -> void:
	var i := _index_of(d.id)
	if i >= 0:
		decks[i] = d
		list_changed.emit()


func _index_of(id: String) -> int:
	for i in decks.size():
		if decks[i].id == id:
			return i
	return -1


func _folder_index(id: String) -> int:
	for i in folders.size():
		if folders[i]["id"] == id:
			return i
	return -1


static func _folder(f: Dictionary) -> Dictionary:
	return DecksCore.folder(f)


## Uscita dall'account (`Session.leaving`, prima che il jar cambi): le eliminazioni in attesa
## partono subito con `client`, che ha il jar dell'utente che esce. Gli esiti si scartano.
func _on_leaving(client: ApiClient) -> void:
	flush_pending_deletes(client)


func _on_signed_out() -> void:
	# Le eliminazioni in attesa sono già partite su `leaving` (uscita volontaria); con la sessione
	# scaduta o revocata non c'è più nessuno a cui mandarle.
	decks.clear()
	folders.clear()
	loaded_at = -1.0
	_base.clear()
	_want.clear()
	_dirty.clear()
	_failed.clear()
	_saving.clear()
	_deletes_in_flight = 0
	_deleting.clear()
	_folder_deleting.clear()
	_folder_gone.clear()
	_gone.clear()
	_legality.clear()
	_gen += 1
	list_changed.emit()
