class_name CardSearch
extends Node
## Ricerca delle carte per l'editor dei deck (mappa API, U3, U6 e U7). Tutto sul gateway con il
## cookie (`Session.api`).
##
## - Autocompletamento: `GET /api/cards/autocomplete?q=` → `{data:[nomi]}`, come `useCardSearch` del
##   sito: 250 ms dopo l'ultimo tasto, almeno 2 caratteri, al massimo 12 nomi. Un testo più corto
##   annulla l'attesa e svuota i suggerimenti senza chiedere nulla; le risposte superate si scartano.
## - Ricerca con filtro per colore: il sito non ha un endpoint con filtro (U7). I nomi arrivano
##   dall'autocompletamento (stessi ritardi), i colori da `cards/batch` via `CardCatalog`, e il
##   filtro si applica qui.
## - Stampe: `GET /api/cards/printings?name=` (U3), prima pagina come il sito, in cache per la
##   sessione; `more_printings` chiede la pagina dopo solo se il server dice `hasMore`.

signal suggestions(q: String, names: Array)
signal results(q: String, names: Array)
## Autocompletamento o ricerca non riusciti (il testo del sito è `SEARCH_ERROR`).
signal failed(q: String, message: String)
signal _printings_done(card_name: String)

const AUTOCOMPLETE_DELAY := 0.25
const MIN_CHARS := 2
const MAX_SUGGESTIONS := 12
const SEARCH_ERROR := "Search unavailable — check your connection and try again."
## Colori del filtro: W, U, B, R, G e C (incolore).
const COLORLESS := "C"
## Attesa massima dei colori da `CardCatalog` prima di dare i risultati.
const INFO_TIMEOUT := 10.0

## Iniettabili (test). Senza `api` si usa `Session.api`, senza `catalog` l'autoload `CardCatalog`.
var api: ApiClient = null
var catalog: Node = null
var last_error: String = ""

var _ac_timer: Timer
var _ac_q := ""
var _ac_seq := 0
var _search_timer: Timer
var _search_q := ""
var _search_colors: Array = []
var _search_seq := 0
## Condivisa tra le istanze (ogni apertura dell'editor ne crea una), come la `Map` a livello di
## modulo di `scryfall` del sito: vale per tutta la sessione; una risposta vuota non resta.
static var _printings: Dictionary = {} # nome -> {items: Array, page: int, has_more: bool}
var _printings_wait: Dictionary = {} # nome -> true con la richiesta in volo


func _init() -> void:
	_ac_timer = _make_timer(_send_autocomplete)
	_search_timer = _make_timer(_send_search)


func _make_timer(cb: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = AUTOCOMPLETE_DELAY
	t.timeout.connect(cb)
	add_child(t)
	return t


func _api() -> ApiClient:
	if api != null:
		return api
	var s := get_node_or_null("/root/Session")
	return s.api if s != null else null


func _catalog() -> Node:
	return catalog if catalog != null else get_node_or_null("/root/CardCatalog")


# --- autocompletamento ---------------------------------------------------------------------------

func autocomplete(q: String) -> void:
	_ac_seq += 1
	_ac_timer.stop()
	if q.strip_edges().length() < MIN_CHARS:
		suggestions.emit(q, [])
		return
	_ac_q = q
	_ac_timer.start()


func _send_autocomplete() -> void:
	var seq := _ac_seq
	var q := _ac_q
	var names: Variant = await _fetch_names(q)
	if seq != _ac_seq:
		return
	if names == null:
		failed.emit(q, tr(SEARCH_ERROR))
		return
	suggestions.emit(q, names.slice(0, MAX_SUGGESTIONS))


## Nomi dell'autocompletamento, null se la richiesta non è riuscita.
func _fetch_names(q: String) -> Variant:
	var client := _api()
	if client == null:
		return null
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET,
			"/api/cards/autocomplete?q=" + _encode(q))
	if not (r.ok and r.data is Dictionary):
		last_error = ApiErrors.describe(tr("Search"), r)
		return null
	var out: Array = []
	var data: Variant = r.data.get("data")
	if data is Array:
		for n in data:
			if n is String and n != "":
				out.append(n)
	return out


# --- ricerca con filtro ---------------------------------------------------------------------------

## Nomi per `q` (come l'autocompletamento), tenuti solo quelli con almeno uno dei `colors`
## (W, U, B, R, G; C = incolore). `colors` vuoto: nessun filtro. Con un filtro, i nomi senza dati
## (sconosciuti o batch fallito) restano fuori.
func search(q: String, colors: Array) -> void:
	_search_seq += 1
	_search_timer.stop()
	if q.strip_edges().length() < MIN_CHARS:
		results.emit(q, [])
		return
	_search_q = q
	_search_colors = colors.duplicate()
	_search_timer.start()


func _send_search() -> void:
	var seq := _search_seq
	var q := _search_q
	var colors := _search_colors
	var names: Variant = await _fetch_names(q)
	if seq != _search_seq:
		return
	if names == null:
		failed.emit(q, tr(SEARCH_ERROR))
		return
	if not colors.is_empty():
		await _wait_info(names)
		if seq != _search_seq:
			return
		names = names.filter(func(n): return matches_colors(_info(n), colors))
	results.emit(q, names)


## Chiede i dati delle carte a `CardCatalog` e aspetta che arrivino (o che il catalogo rinunci).
func _wait_info(names: Array) -> void:
	var cat := _catalog()
	if cat == null:
		return
	cat.request(names)
	var deadline := Time.get_ticks_msec() + int(INFO_TIMEOUT * 1000.0)
	while names.any(func(n): return cat.is_pending(n)) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _info(card_name: String) -> Dictionary:
	var cat := _catalog()
	return cat.info(card_name) if cat != null else {}


## true se la carta ha almeno uno dei colori del filtro; "C" vale per le carte senza colori.
## Senza dati (`info` vuoto) false.
static func matches_colors(info: Dictionary, colors: Array) -> bool:
	if colors.is_empty():
		return true
	if info.is_empty():
		return false
	var own: Array = info.get("colors") if info.get("colors") is Array else []
	if own.is_empty():
		return colors.has(COLORLESS)
	for c in own:
		if colors.has(str(c).to_upper()):
			return true
	return false


## Svuota la cache delle stampe (test).
static func clear_cache() -> void:
	_printings.clear()


# --- stampe -------------------------------------------------------------------------------------

## Stampe di una carta `{id, set, set_name, collector_number, printing, image}` (`printing` =
## "set:numero" come `DeckCard.printing`), dalla cache della sessione se già chieste. [] se la
## richiesta fallisce (non si mette in cache, `last_error` ha il motivo).
func printings(card_name: String) -> Array:
	if _printings.has(card_name):
		return _printings[card_name]["items"].duplicate(true)
	if not await _load_page(card_name, 1) or not _printings.has(card_name):
		return []
	return _printings[card_name]["items"].duplicate(true)


## true se il server ha altre stampe oltre quelle in cache.
func has_more_printings(card_name: String) -> bool:
	return _printings.has(card_name) and _printings[card_name]["has_more"]


## Pagina successiva delle stampe (come "load more" del sito), aggiunta alla cache senza doppioni.
func more_printings(card_name: String) -> Array:
	if not has_more_printings(card_name):
		return await printings(card_name)
	await _load_page(card_name, int(_printings[card_name]["page"]) + 1)
	return _printings[card_name]["items"].duplicate(true) if _printings.has(card_name) else []


func _load_page(card_name: String, page: int) -> bool:
	if _printings_wait.has(card_name):
		while _printings_wait.has(card_name):
			await _printings_done
		return _printings.has(card_name) and int(_printings[card_name]["page"]) >= page
	var client := _api()
	if client == null:
		last_error = tr("Not signed in.")
		return false
	_printings_wait[card_name] = true
	var path := "/api/cards/printings?name=" + _encode(card_name)
	if page > 1:
		path += "&page=%d" % page
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, path)
	_printings_wait.erase(card_name)
	var ok := r.ok and r.data is Dictionary and r.data.get("printings") is Array
	if ok:
		var entry: Dictionary = _printings.get(card_name, {"items": [], "page": 0, "has_more": false})
		var seen := {}
		for p in entry["items"]:
			seen[p["printing"]] = true
		for p in r.data["printings"]:
			if not p is Dictionary:
				continue
			var item := _printing(p)
			if item["set"] == "" or item["collector_number"] == "" or seen.has(item["printing"]):
				continue
			seen[item["printing"]] = true
			entry["items"].append(item)
		entry["page"] = page
		entry["has_more"] = r.data.get("hasMore") == true
		if not (entry["items"] as Array).is_empty():
			_printings[card_name] = entry
	else:
		last_error = ApiErrors.describe(tr("Printings"), r)
	_printings_done.emit(card_name)
	return ok


static func _printing(p: Dictionary) -> Dictionary:
	var set_code := Card.to_str(p.get("set")).to_lower()
	var number := Card.to_str(p.get("collectorNumber"))
	return {"id": Card.to_str(p.get("scryfallId")), "set": set_code,
		"set_name": Card.to_str(p.get("setName")), "collector_number": number,
		"printing": "%s:%s" % [set_code, number], "image": Card.to_str(p.get("normal"))}


## Come encodeURIComponent del sito.
static func _encode(s: String) -> String:
	return s.uri_encode().replace("%21", "!").replace("%27", "'").replace("%28", "(") \
			.replace("%29", ")").replace("%2A", "*")
