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
## `verdict` porta `{format, legal: true|false|null, issues: [{cardName?, code, message}],
## by_format: {formato: {legal, issues}}, error}`. `legal` null vuol dire "non controllato":
## errore (`error` non vuoto, mai "illegal") oppure deck vuoto.

signal verdict(result: Dictionary)

const VALIDATE_DELAY := 0.6
const CACHE_SECS := 60.0
const SITE_FORMATS := ["Standard", "Pioneer", "Modern", "Legacy", "Vintage", "Pauper", "Premodern"]
const MAX_NAME := 200
## Verdetti tenuti al massimo (i più vecchi escono); gli scaduti si tolgono a ogni inserimento.
const CACHE_MAX := 32
const CHECK_ERROR := "Legality could not be checked."

## Iniettabili (test). Senza `api` si usa `Session.api`.
var api: ApiClient = null
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var _timer: Timer
var _latest: Dictionary = {} # {key, format, body} dell'ultima `check`
var _in_flight := false
var _waiting := false # ritardo scaduto con una richiesta in volo: parte alla sua risposta
## Condivisa tra le istanze (una per apertura dell'editor), come la cache `deckLegality` del sito:
## un verdetto vale `CACHE_SECS`.
static var _cache: Dictionary = {} # chiave -> {at, result}


## Svuota la cache dei verdetti (test).
static func clear_cache() -> void:
	_cache.clear()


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
## esempio quello del tavolo, `nn` di TableView); vuoto: quello del deck (`own_format`).
func check(deck: Deck, format_id: String = "") -> void:
	_latest = request_for(deck, format_id)
	_timer.start()


## Formato del deck per il verdetto (`t` di `_n`): Commander se il deck commander non ne ha uno,
## `casual` se manca anche per gli altri (il sito lì non mostra un verdetto proprio).
static func own_format(deck: Deck) -> String:
	if deck.format_id != "":
		return deck.format_id
	return "Commander" if deck.format == "commander" else Formats.CASUAL


## `{key, format, body, empty}` della richiesta per `deck`, fotografata adesso; `format_id` come
## in `check`.
static func request_for(deck: Deck, format_id: String = "") -> Dictionary:
	var own := format_id if format_id != "" else own_format(deck)
	var formats: Array = SITE_FORMATS.duplicate()
	for f in [own, Formats.CASUAL]:
		if not formats.has(f):
			formats.append(f)
	var main := _copies(deck.main)
	var side := _copies(deck.sideboard)
	var cmd: Array = []
	for n in deck.commanders:
		cmd.append(_cut(n))
	var body := {"formats": formats, "mainboard": main, "sideboard": side, "commanders": cmd}
	if deck.companion != "":
		body["companion"] = _cut(deck.companion)
	var sm := main.duplicate()
	sm.sort()
	var ss := side.duplicate()
	ss.sort()
	var sc := cmd.duplicate()
	sc.sort()
	var key := JSON.stringify([formats, sm, ss, sc, deck.companion])
	return {"key": key, "format": own, "body": body, "empty": main.size() + cmd.size() == 0}


static func _copies(cards: Array[DeckCard]) -> Array:
	var out: Array = []
	for c in cards:
		for i in maxi(c.count, 0):
			out.append(_cut(c.name))
	return out


static func _cut(n: String) -> String:
	return n.substr(0, MAX_NAME)


func _on_timer() -> void:
	var req := _latest
	if req.is_empty():
		return
	if req["empty"]:
		verdict.emit(_result(req["format"], null, [], {}, ""))
		return
	var hit: Dictionary = _cache.get(req["key"], {})
	if not hit.is_empty() and _now() - float(hit["at"]) < CACHE_SECS:
		verdict.emit(hit["result"])
		return
	if _in_flight:
		_waiting = true
		return
	_send(req)


func _send(req: Dictionary) -> void:
	var client := _api()
	if client == null:
		verdict.emit(_result(req["format"], null, [], {}, tr(CHECK_ERROR)))
		return
	_in_flight = true
	var r: ApiResult = await client.request(HTTPClient.METHOD_POST, "/api/forge/validate-deck", req["body"])
	var by_format: Variant = null
	if r.ok and r.data is Dictionary:
		by_format = r.data
	elif r.status == 404:
		by_format = await _fallback(client, req)
	_in_flight = false
	var latest: bool = _latest.get("key") == req["key"]
	if latest:
		var result := _to_result(req["format"], by_format)
		if result["legal"] != null:
			_cache_put(req["key"], result)
		verdict.emit(result)
	if _waiting:
		_waiting = false
		_on_timer()


## Mette un verdetto in cache togliendo gli scaduti e, oltre `CACHE_MAX`, i più vecchi.
func _cache_put(key: String, result: Dictionary) -> void:
	var t := _now()
	for k in _cache.keys():
		if t - float(_cache[k]["at"]) >= CACHE_SECS:
			_cache.erase(k)
	_cache.erase(key)
	_cache[key] = {"at": t, "result": result}
	while _cache.size() > CACHE_MAX:
		var oldest: Variant = null
		for k in _cache:
			if oldest == null or float(_cache[k]["at"]) < float(_cache[oldest]["at"]):
				oldest = k
		_cache.erase(oldest)


## Numero di verdetti in cache (test).
static func cache_size() -> int:
	return _cache.size()


## Ripiego del sito su 404: `POST /api/forge/formats/{formato}/validate-deck`, qui solo per il
## formato del deck (un verdetto, una richiesta).
func _fallback(client: ApiClient, req: Dictionary) -> Variant:
	var body: Dictionary = req["body"].duplicate()
	body.erase("formats")
	var r: ApiResult = await client.request(HTTPClient.METHOD_POST,
			"/api/forge/formats/%s/validate-deck" % str(req["format"]).uri_encode(), body)
	if r.ok and r.data is Dictionary:
		return {req["format"]: r.data}
	return null


func _to_result(own: String, by_format: Variant) -> Dictionary:
	if not by_format is Dictionary:
		return _result(own, null, [], {}, tr(CHECK_ERROR))
	var all := {}
	for f in by_format:
		var v: Variant = by_format[f]
		if v is Dictionary and v.has("legal"):
			all[str(f)] = {"legal": v["legal"] == true, "issues": _issues(v.get("issues"))}
	if not all.has(own):
		return _result(own, null, [], all, tr(CHECK_ERROR))
	return _result(own, all[own]["legal"], all[own]["issues"], all, "")


static func _issues(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for i in v:
			if i is Dictionary:
				out.append(i)
	return out


static func _result(own: String, legal: Variant, issues: Array, by_format: Dictionary,
		error: String) -> Dictionary:
	return {"format": own, "legal": legal, "issues": issues, "by_format": by_format, "error": error}


func _now() -> float:
	return float(clock.call())
