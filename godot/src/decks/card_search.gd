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
## Richieste, filtro e cache sono nel core Rust (`CardSearchCore`); qui restano i ritardi e
## l'attesa dei dati di `CardCatalog`.

signal suggestions(q: String, names: Array)
signal results(q: String, names: Array)
## Autocompletamento o ricerca non riusciti (il testo del sito è `SEARCH_ERROR`).
signal failed(q: String, message: String)
## Risultati della ricerca nel catalogo locale (`search_local`): al più 200 nomi, `total` tutti.
signal local_results(q: String, names: Array, total: int)

const AUTOCOMPLETE_DELAY := 0.25
## Ritardo della ricerca locale: evita solo di ridisegnare la griglia a ogni tasto.
const LOCAL_DELAY := 0.15
const MIN_CHARS := 2
const MAX_SUGGESTIONS := 12
static var SEARCH_ERROR: String = CardSearchCore.search_error()
## Colori del filtro: W, U, B, R, G e C (incolore).
const COLORLESS := "C"
## Attesa massima dei colori da `CardCatalog` prima di dare i risultati.
const INFO_TIMEOUT := 10.0

## Iniettabili (test). Senza `api` si usa `Session.api`, senza `catalog` l'autoload `CardCatalog`,
## senza `local` l'autoload `LocalCatalog`.
var api: ApiClient = null
var catalog: Node = null
var local: Node = null
var last_error: String = ""

var _ac_timer: Timer
var _ac_q := ""
var _ac_seq := 0
var _search_timer: Timer
var _search_q := ""
var _search_colors: Array = []
var _search_seq := 0
var _local_timer: Timer
var _local_q := ""
var _local_filters: Dictionary = {}


func _init() -> void:
	_ac_timer = _make_timer(_send_autocomplete)
	_search_timer = _make_timer(_send_search)
	_local_timer = _make_timer(_send_local)
	_local_timer.wait_time = LOCAL_DELAY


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
	var res: Dictionary = await CardSearchCore.start_fetch_names(client, q)
	if res["names"] == null:
		last_error = res["error"]
		return null
	return res["names"]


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
	return CardSearchCore.matches_colors(info, colors)


## Svuota la cache delle stampe (test).
static func clear_cache() -> void:
	CardSearchCore.clear_cache()


# --- ricerca nel catalogo locale ------------------------------------------------------------------

func _local() -> Node:
	return local if local != null else get_node_or_null("/root/LocalCatalog")


## Cerca `q` con `filters` (`{colors, kind, costs, text, format}`) nel catalogo locale, `LOCAL_DELAY`
## dopo l'ultima chiamata; una chiamata più recente sostituisce quella in attesa. Senza filtri
## attivi (nome corto e nessun altro filtro: il formato da solo non basta) risponde subito vuoto.
func search_local(q: String, filters: Dictionary) -> void:
	_local_timer.stop()
	# Una ricerca dal server in attesa o in volo non serve più.
	_search_timer.stop()
	_search_seq += 1
	var f := filters.duplicate()
	f["name"] = q
	if not LocalCatalogCore.filters_active(f):
		local_results.emit(q, [], 0)
		return
	_local_q = q
	_local_filters = f
	_local_timer.start()


func _send_local() -> void:
	var lc := _local()
	if lc == null:
		local_results.emit(_local_q, [], 0)
		return
	var r: Dictionary = lc.search(_local_filters)
	local_results.emit(_local_q, Array(r["names"]), int(r["total"]))


# --- stampe -------------------------------------------------------------------------------------

## Stampe di una carta `{id, set, set_name, collector_number, printing, image}` (`printing` =
## "set:numero" come `DeckCard.printing`), dalla cache della sessione se già chieste. [] se la
## richiesta fallisce (non si mette in cache, `last_error` ha il motivo). La cache è nel core e
## condivisa tra le istanze; richieste uguali in volo insieme ne fanno una sola.
func printings(card_name: String) -> Array:
	var cached: Variant = CardSearchCore.cached_printings(card_name)
	if cached != null:
		return cached
	if not await _load_page(card_name, 1):
		return []
	cached = CardSearchCore.cached_printings(card_name)
	return cached if cached != null else []


## true se il server ha altre stampe oltre quelle in cache.
func has_more_printings(card_name: String) -> bool:
	return CardSearchCore.has_more_printings(card_name)


## Pagina successiva delle stampe (come "load more" del sito), aggiunta alla cache senza doppioni.
func more_printings(card_name: String) -> Array:
	if not has_more_printings(card_name):
		return await printings(card_name)
	await _load_page(card_name, CardSearchCore.printings_page(card_name) + 1)
	var cached: Variant = CardSearchCore.cached_printings(card_name)
	return cached if cached != null else []


func _load_page(card_name: String, page: int) -> bool:
	var client := _api()
	if client == null:
		last_error = tr("Not signed in.")
		return false
	var res: Dictionary = await CardSearchCore.start_load_page(client, card_name, page)
	if not res["ok"]:
		last_error = res["error"]
	return res["ok"]
