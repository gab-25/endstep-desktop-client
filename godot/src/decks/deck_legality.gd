class_name DeckLegality
extends Node
## Legalità dal vivo del deck nell'editor (mappa API, U6 e U8; `_n` di `DeckEditorPage` e `Ie` di
## `useAuth` del sito). Gateway con il cookie (`Session.api`).
##
## `check` aspetta `VALIDATE_DELAY` dopo l'ultima chiamata e poi manda
## `POST /api/forge/validate-deck {formats, mainboard, sideboard, commanders, companion?}`, con i
## formati del sito (`SITE_FORMATS`, quello del deck e `casual`) e un nome per ogni copia. Al
## massimo una richiesta in volo: la più recente parte quando la precedente risponde, e una
## risposta superata si scarta. Verdetti in cache per `CACHE_SECS` (`deckLegality` del sito).
## Un deck senza carte in main né comandanti non si manda, come il sito.
##
## Corpo, verdetti, cache e richiesta (con il ripiego su 404) sono nel core Rust
## (`DeckLegalityCore`); qui restano il timer del ritardo e l'ordine delle richieste.
##
## `verdict` porta `{format, legal: true|false|null, issues: [{cardName?, code, message}],
## by_format: {formato: {legal, issues}}, error}`. `legal` null vuol dire "non controllato":
## errore (`error` non vuoto, mai "illegal") oppure deck vuoto.

signal verdict(result: Dictionary)

const VALIDATE_DELAY := 0.6
const CACHE_SECS := 60.0
static var SITE_FORMATS: Array = DeckLegalityCore.site_formats()
const MAX_NAME := 200
## Verdetti tenuti al massimo (i più vecchi escono); gli scaduti si tolgono a ogni inserimento.
const CACHE_MAX := 32
static var CHECK_ERROR: String = DeckLegalityCore.check_error()

## Iniettabili (test). Senza `api` si usa `Session.api`.
var api: ApiClient = null
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var _timer: Timer
var _latest: Dictionary = {} # {key, format, body, empty} dell'ultima `check`
var _in_flight := false
var _waiting := false # ritardo scaduto con una richiesta in volo: parte alla sua risposta


## Svuota la cache dei verdetti (test).
static func clear_cache() -> void:
	DeckLegalityCore.clear_cache()


func _init() -> void:
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = VALIDATE_DELAY
	_timer.timeout.connect(_on_timer)
	add_child(_timer)


func _api() -> ApiClient:
	if api != null:
		return api
	var s := get_node_or_null("/root/Session")
	return s.api if s != null else null


## Controlla `deck` (dopo `VALIDATE_DELAY`). `format_id` sceglie il formato del verdetto (per
## esempio quello del tavolo); vuoto: quello del deck (`own_format`).
func check(deck: Deck, format_id: String = "") -> void:
	_latest = request_for(deck, format_id)
	_timer.start()


## Formato del deck per il verdetto: Commander se il deck commander non ne ha uno, `casual` se
## manca anche per gli altri.
static func own_format(deck: Deck) -> String:
	return DeckLegalityCore.own_format(deck)


## `{key, format, body, empty}` della richiesta per `deck`, fotografata adesso.
static func request_for(deck: Deck, format_id: String = "") -> Dictionary:
	return DeckLegalityCore.request_for(deck, format_id)


func _on_timer() -> void:
	var req := _latest
	if req.is_empty():
		return
	if req["empty"]:
		verdict.emit(DeckLegalityCore.empty_result(req["format"]))
		return
	var hit := DeckLegalityCore.cached(req["key"], _now())
	if not hit.is_empty():
		verdict.emit(hit)
		return
	if _in_flight:
		_waiting = true
		return
	_send(req)


func _send(req: Dictionary) -> void:
	var client := _api()
	if client == null:
		verdict.emit(DeckLegalityCore.error_result(req["format"]))
		return
	_in_flight = true
	var result: Dictionary = await DeckLegalityCore.start_validate(client, req)
	_in_flight = false
	if _latest.get("key") == req["key"]:
		if result["legal"] != null:
			DeckLegalityCore.cache_put(req["key"], result, _now())
		verdict.emit(result)
	if _waiting:
		_waiting = false
		_on_timer()


## Numero di verdetti in cache (test).
static func cache_size() -> int:
	return DeckLegalityCore.cache_size()


func _now() -> float:
	return float(clock.call())
