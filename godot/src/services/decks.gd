extends Node
## Autoload `Decks`: elenco dei deck e delle cartelle dell'utente, deck completo, salvataggi in
## ordine ed eliminazione con annulla (mappa API, U1, U2 e U6). Tutto sul gateway con il cookie
## (`Session.api`), mai sulla cell.
##
## Salvataggio: al massimo un `PUT` in volo per deck; le modifiche arrivate nel frattempo diventano
## un solo `PUT` successivo con il contenuto più recente. Un errore lascia il deck "non salvato"
## (`is_dirty`) e non si ripete da solo: riprova solo `retry_save` (o un nuovo `save`). Il `PUT`
## porta solo i campi cambiati rispetto all'ultima versione nota del server, come il sito.
## Il ritardo di 500 ms dopo l'ultima modifica (U6) è dell'editor, non di questo servizio.

signal list_changed()
signal deck_saved(id: String)
signal save_failed(id: String, message: String)
signal delete_pending(id: String)
signal deck_deleted(id: String)
## Il `DELETE` partito alla fine della finestra è fallito: il deck torna nell'elenco.
signal delete_failed(id: String, message: String)

## Finestra dell'annulla: il sito rimanda il `DELETE` di 60 s (`Notice`, `E=6e4`, anche la
## finestra di Ctrl+Z), il toast con "Undo" resta 8 s (`UNDO_TOAST_SECS`, per la UI).
const UNDO_SECS := 60.0
const UNDO_TOAST_SECS := 8.0
## Campi che il `PUT /api/decks/{id}` accetta (U2). `folderId` passa da `PATCH`, la copertina pure.
const PUT_FIELDS := ["name", "format", "formatId", "cards", "sideboard", "commanders", "companion"]

## Iniettabili (test). Senza `api` si usa `Session.api`.
var api: ApiClient = null
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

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
var _failed: Dictionary = {} # id -> true dopo un errore, fino a retry_save o a un nuovo save
var _deleting: Dictionary = {} # id -> {at: istante del DELETE, deck: Deck, index: int}
## Deck con il `DELETE` partito (in volo o riuscito): niente più `PUT`, esiti ignorati, fuori
## dall'elenco anche dopo un `load_list`.
var _gone: Dictionary = {}
## Cresce a ogni uscita dall'account: gli esiti arrivati dopo appartengono all'utente di prima.
var _gen := 0


func _ready() -> void:
	var s := get_node_or_null("/root/Session")
	if s != null and s != self and s.has_signal("signed_out"):
		s.signed_out.connect(_on_signed_out)


func _notification(what: int) -> void:
	# All'uscita un'eliminazione in attesa non parte: il deck resta, che è il caso sicuro. Le
	# eliminazioni in attesa si annullano (i deck tornano nell'elenco), così se la chiusura viene
	# annullata non resta nessun deck sparito ma non eliminato. I salvataggi non si toccano: il
	# flush dell'editor all'uscita deve partire.
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if _deleting.is_empty():
			return
		for id in _deleting.keys():
			_restore(_deleting[id])
		_deleting.clear()
		if what == NOTIFICATION_WM_CLOSE_REQUEST:
			list_changed.emit()


func _process(_dt: float) -> void:
	if _deleting.is_empty():
		return
	var t := _now()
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
	var r := await a.request(HTTPClient.METHOD_GET, "/api/decks")
	if not r.ok or not (r.data is Array):
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't load your decks"), r)
		return false
	var fr := await a.request(HTTPClient.METHOD_GET, "/api/folders")
	if gen != _gen:
		return false
	if not fr.ok or not (fr.data is Dictionary):
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't load your folders"), fr)
		return false
	var list: Array[Deck] = []
	for e in r.data:
		if e is Dictionary:
			var d := Deck.from_dict(e)
			if d.id != "" and not _deleting.has(d.id) and not _gone.has(d.id):
				list.append(d)
	decks = list
	var fl: Array[Dictionary] = []
	if fr.data.get("folders") is Array:
		for f in fr.data["folders"]:
			if f is Dictionary and Card.to_str(f.get("id")) != "":
				fl.append(_folder(f))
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
	var r := await a.request(HTTPClient.METHOD_GET, "/api/decks/" + id.uri_encode())
	if gen != _gen:
		return null
	if not r.ok or not (r.data is Dictionary) or Card.to_str(r.data.get("id")) == "":
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't open the deck"), r)
		return null
	var d := Deck.from_dict(r.data)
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
	var r := await a.request(HTTPClient.METHOD_POST, "/api/decks", body)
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
		var r := await a.request(HTTPClient.METHOD_PUT, "/api/decks/" + id.uri_encode(), body)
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
			_replace_entry(Deck.from_dict(r.data))
	if _failed.has(id) or _gone.has(id):
		return
	if _dirty.has(id) and not _want.has(id):
		_dirty.erase(id)
		deck_saved.emit(id)


func _fail_save(id: String, want: Dictionary, message: String) -> void:
	# La modifica arrivata durante il PUT, se c'è, è più recente e la contiene.
	if not _want.has(id):
		_want[id] = want
	_failed[id] = true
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


func _send_delete(id: String) -> void:
	var p: Dictionary = _deleting[id]
	_deleting.erase(id)
	_gone[id] = true
	var gen := _gen
	var a := _api()
	var r: ApiResult = null
	if a != null:
		r = await a.request(HTTPClient.METHOD_DELETE, "/api/decks/" + id.uri_encode())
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

## `POST /api/folders {name, parentId: null}`: l'id della cartella, oppure "".
func create_folder(folder_name: String) -> String:
	last_error = ""
	var a := _api()
	if a == null:
		last_error = TranslationServer.translate("Not connected to Endstep yet.")
		return ""
	var r := await a.request(HTTPClient.METHOD_POST, "/api/folders", {"name": folder_name, "parentId": null})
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
	var r := await a.request(HTTPClient.METHOD_PATCH, "/api/folders/" + id.uri_encode(), {"name": folder_name})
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
	var r := await a.request(HTTPClient.METHOD_DELETE, "/api/folders/" + id.uri_encode())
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
	var r := await a.request(HTTPClient.METHOD_PATCH, "/api/decks/" + deck_id.uri_encode(),
			{"folderId": folder_id if folder_id != "" else null})
	if not r.ok:
		last_error = ApiErrors.describe(TranslationServer.translate("Couldn't move the deck"), r)
		return false
	if r.data is Dictionary and Card.to_str(r.data.get("id")) == deck_id:
		_replace_entry(Deck.from_dict(r.data))
	else:
		var i := _index_of(deck_id)
		if i >= 0:
			decks[i].folder_id = folder_id
	list_changed.emit()
	return true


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
	var p := d.to_payload()
	var out := {}
	for k in PUT_FIELDS:
		out[k] = p.get(k)
	return out


## Solo i campi cambiati rispetto a `base` (tutti se `base` è vuoto); `format` e `formatId`
## viaggiano insieme.
func _diff(base: Dictionary, want: Dictionary) -> Dictionary:
	var out := {}
	for k in PUT_FIELDS:
		if base.is_empty() or JSON.stringify(base.get(k), "", true) != JSON.stringify(want.get(k), "", true):
			out[k] = want.get(k)
	if out.has("format") or out.has("formatId"):
		out["format"] = want.get("format")
		out["formatId"] = want.get("formatId")
	return out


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
	return {"id": Card.to_str(f.get("id")), "name": Card.to_str(f.get("name")),
		"parent_id": Card.to_str(f.get("parentId"))}


func _on_signed_out() -> void:
	# Nessun DELETE in attesa parte per un altro utente: i deck restano.
	decks.clear()
	folders.clear()
	loaded_at = -1.0
	_base.clear()
	_want.clear()
	_dirty.clear()
	_failed.clear()
	_saving.clear()
	_deleting.clear()
	_gone.clear()
	_gen += 1
	list_changed.emit()
