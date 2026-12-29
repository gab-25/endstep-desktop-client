class_name DeckImport
extends RefCounted
## Import di un deck da link e controllo dei nomi prima di applicare un import (mappa API, U5 e U7).
##
## - Da link: `POST /api/decks/import-link {url}` (gateway, cookie) → `{text, label, name?}`; il
##   testo passa da `DeckText.parse`. Errori `{code, error}` (`unsupported_site`, `fetch_blocked`):
##   il testo del server com'è, e `code` per offrire "Paste the list instead". Una richiesta sola,
##   mai ripetuta in automatico. La risposta di successo viene dal bundle: dal vivo si è visto solo
##   `unsupported_site`.
## - Nomi: `unknown_names` chiede i dati a `CardCatalog` (`cards/batch`, U7) e restituisce i nomi che
##   il server dice di non conoscere, da mostrare prima di applicare (Review Focus 3).

const IMPORT_FAILED := "The import failed."
const CAME_EMPTY := "The %s deck came through empty."
const UNCHECKED := "Some card names could not be checked."
## Attesa massima delle risposte di `CardCatalog`.
const INFO_TIMEOUT := 10.0

## Iniettabili (test). Senza `api` si usa `Session.api`, senza `catalog` l'autoload `CardCatalog`.
var api: ApiClient = null
var catalog: Node = null
var last_error: String = ""
## Nomi dell'ultimo `unknown_names` che non si sono potuti controllare (batch non riuscito o
## risposta non arrivata in tempo): non sono "sconosciuti", ma nemmeno confermati.
var unchecked: Array = []


func _root() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root if tree != null else null


func _api() -> ApiClient:
	if api != null:
		return api
	var root := _root()
	var s := root.get_node_or_null("Session") if root != null else null
	return s.api if s != null else null


func _catalog() -> Node:
	if catalog != null:
		return catalog
	var root := _root()
	return root.get_node_or_null("CardCatalog") if root != null else null


## Deck letto da un link: la forma di `DeckText.parse` più `error` ("" se riuscito), `code` (del
## server, per esempio "unsupported_site") e `label` (il sito, per esempio "Moxfield"). `name` è
## quello del sito se c'è. Si usa con `await`.
func from_link(url: String) -> Dictionary:
	var out := DeckText.parse("")
	out["error"] = ""
	out["code"] = ""
	out["label"] = ""
	var u := url.strip_edges()
	var client := _api()
	if u == "" or client == null:
		out["error"] = tr(IMPORT_FAILED) if u == "" else tr("Not signed in.")
		return out
	var r: ApiResult = await client.request(HTTPClient.METHOD_POST, "/api/decks/import-link", {"url": u})
	if not r.ok:
		out["error"] = _error_text(r)
		var d: Dictionary = r.data if r.data is Dictionary else {}
		if d.get("code") is String:
			out["code"] = d["code"]
		return out
	if not (r.data is Dictionary and r.data.get("text") is String):
		out["error"] = tr(IMPORT_FAILED)
		return out
	var label := str(r.data["label"]) if r.data.get("label") is String else ""
	if label == "":
		label = DeckText.link_source(u)
	var parsed := DeckText.parse(r.data["text"])
	for k in parsed:
		out[k] = parsed[k]
	out["label"] = label
	var site_name := ""
	if r.data.get("name") is String:
		site_name = RegEx.create_from_string("[\\r\\n]+").sub(r.data["name"], " ", true).strip_edges()
	if site_name != "":
		out["name"] = site_name
	if out["main"].is_empty() and out["sideboard"].is_empty() and out["commanders"].is_empty():
		out["error"] = tr(CAME_EMPTY) % label
	return out


## Testo dell'errore come `pe` del sito: `error` (o `message`) del server com'è, tranne i testi
## "Failed query…"; altrimenti "The import failed.". Rete assente: il testo di `ApiErrors`.
func _error_text(r: ApiResult) -> String:
	if r.error == "network":
		return ApiErrors.describe(tr("Import"), r)
	var d: Dictionary = r.data if r.data is Dictionary else {}
	for key in ["error", "message"]:
		var v: Variant = d.get(key)
		if v is String and v != "":
			return tr(IMPORT_FAILED) if v.begins_with("Failed query") else v
	return tr(IMPORT_FAILED)


## Nomi che `cards/batch` non conosce, nell'ordine dato e senza doppioni. I nomi non controllabili
## (batch non riuscito) finiscono in `unchecked`, con `last_error`. Si usa con `await`.
func unknown_names(names: Array) -> Array:
	last_error = ""
	unchecked = []
	var uniq: Array = []
	for n in names:
		var s := str(n)
		if s != "" and not uniq.has(s):
			uniq.append(s)
	var unknown: Array = []
	if uniq.is_empty():
		return unknown
	var cat := _catalog()
	if cat == null:
		unchecked = uniq
		last_error = tr(UNCHECKED)
		return unknown
	cat.request(uniq)
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + int(INFO_TIMEOUT * 1000.0)
	while tree != null and uniq.any(func(n): return cat.is_pending(n)) \
			and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	for n in uniq:
		if not cat.info(n).is_empty():
			continue
		if cat.is_absent(n):
			unknown.append(n)
		else:
			unchecked.append(n)
	if not unchecked.is_empty():
		last_error = tr(UNCHECKED)
	return unknown
