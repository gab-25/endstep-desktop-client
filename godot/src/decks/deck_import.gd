class_name DeckImport
extends RefCounted
## Import di un deck da link e controllo dei nomi prima di applicare un import (mappa API, U5 e U7).
## L'import da link è nel core Rust (`DeckImportCore`); il controllo dei nomi resta qui perché
## interroga l'autoload `CardCatalog`.
##
## - Da link: `POST /api/decks/import-link {url}` (gateway, cookie) → `{text, label, name?}`; il
##   testo passa da `DeckText.parse`. Errori `{code, error}` (`unsupported_site`, `fetch_blocked`):
##   il testo del server com'è, e `code` per offrire "Paste the list instead". Una richiesta sola,
##   mai ripetuta in automatico. La risposta di successo viene dal bundle: dal vivo si è visto solo
##   `unsupported_site`.
## - Nomi: `unknown_names` chiede i dati a `CardCatalog` (`cards/batch`, U7) e restituisce i nomi che
##   il server dice di non conoscere, da mostrare prima di applicare (Review Focus 3).

static var IMPORT_FAILED: String = DeckImportCore.import_failed()
static var CAME_EMPTY: String = DeckImportCore.came_empty()
static var UNCHECKED: String = DeckImportCore.unchecked()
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
## quello del sito se c'è. Si usa con `await`. La richiesta e la lettura sono nel core Rust.
func from_link(url: String) -> Dictionary:
	var client := _api()
	if url.strip_edges() != "" and client == null:
		var out := DeckText.parse("")
		out["error"] = tr("Not signed in.")
		out["code"] = ""
		out["label"] = ""
		return out
	if client == null:
		client = ApiClient.new()
	return await DeckImportCore.start_from_link(client, url)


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
