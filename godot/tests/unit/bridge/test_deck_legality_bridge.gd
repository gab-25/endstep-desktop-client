extends GutTest

const JSON_H := ["Content-Type: application/json"]
const FIX := "res://tests/fixtures/decks/"
const VALIDATE := "/api/forge/validate-deck"

var server: FakeHttpServer
var client: ApiClient
var legality: DeckLegality
var now := 100.0


func before_each() -> void:
	DeckLegality.clear_cache()
	now = 100.0
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	client = ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	legality = DeckLegality.new()
	legality.api = client
	legality.clock = func() -> float: return now
	add_child_autofree(legality)
	watch_signals(legality)


func _fix(name: String) -> String:
	return FileAccess.get_file_as_string(FIX + name + ".json")


func _deck(name: String) -> Deck:
	return Deck.from_dict(JsonUtil.parse(_fix(name)))


func _reqs(path: String) -> Array:
	return server.requests.filter(func(r): return r["path"] == path)


func _verdicts() -> int:
	return get_signal_emit_count(legality, "verdict")


func test_validate_body_shape() -> void:
	server.set_route(VALIDATE, 200, _fix("validate_deck"), JSON_H)
	var d := _deck("deck_detail")
	d.companion = "Lurrus of the Dream-Den"
	legality.check(d)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	var reqs := _reqs(VALIDATE)
	assert_eq(reqs.size(), 1)
	assert_eq(reqs[0]["method"], "POST")
	var b: Dictionary = JsonUtil.parse(reqs[0]["body"])
	# Come il sito (U6): i formati fissi, quello del deck e casual, senza doppioni.
	assert_eq(b["formats"], ["Standard", "Pioneer", "Modern", "Legacy", "Vintage", "Pauper",
		"Premodern", "casual"])
	# Un nome per ogni copia (U8).
	assert_eq(b["mainboard"].size(), d.count("main"))
	assert_eq(b["sideboard"].size(), d.count("sideboard"))
	assert_eq(b["mainboard"].count(d.main[0].name), d.main[0].count)
	assert_eq(b["commanders"], [])
	assert_eq(b["companion"], "Lurrus of the Dream-Den")
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_eq(v["format"], "Pauper")
	assert_eq(v["legal"], true)
	assert_eq(v["issues"], [])
	assert_eq(v["error"], "")
	assert_true(v["by_format"].has("Standard"))


func test_validate_commander_body_and_issues() -> void:
	var resp := {"Commander": {"legal": false, "issues": [{"cardName": "Sol Ring", "code": "BANNED",
		"message": "Sol Ring is banned in Commander"}]}}
	server.set_route(VALIDATE, 200, JSON.stringify(resp), JSON_H)
	var d := _deck("deck_detail_commander")
	d.format_id = ""
	legality.check(d)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	var b: Dictionary = JsonUtil.parse(_reqs(VALIDATE)[0]["body"])
	assert_true(b["formats"].has("Commander"))
	assert_eq(b["commanders"], Array(d.commanders))
	assert_false(b.has("companion"))
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_eq(v["format"], "Commander")
	assert_eq(v["legal"], false)
	assert_eq(v["issues"].size(), 1)
	assert_eq(v["issues"][0]["code"], "BANNED")


func test_validate_debounced() -> void:
	server.set_route(VALIDATE, 200, _fix("validate_deck"), JSON_H)
	var d := _deck("deck_detail")
	for i in 5:
		d.main[0].count = i + 1
		legality.check(d)
		await wait_seconds(0.05)
	await wait_seconds(DeckLegality.VALIDATE_DELAY - 0.1)
	assert_eq(_reqs(VALIDATE).size(), 0)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	assert_eq(_reqs(VALIDATE).size(), 1)
	var b: Dictionary = JsonUtil.parse(_reqs(VALIDATE)[0]["body"])
	assert_eq(b["mainboard"].count(d.main[0].name), 5)


func test_validate_latest_wins() -> void:
	server.set_route(VALIDATE, 200, _fix("validate_deck"), JSON_H)
	server.held[VALIDATE] = true
	var d := _deck("deck_detail")
	legality.check(d)
	await wait_until(func(): return _reqs(VALIDATE).size() == 1, 3.0)
	d.main[0].count = 7
	legality.check(d)
	await wait_seconds(0.1)
	d.main[0].count = 9
	legality.check(d)
	await wait_seconds(DeckLegality.VALIDATE_DELAY + 0.3)
	# Al massimo una richiesta in volo.
	assert_eq(_reqs(VALIDATE).size(), 1)
	server.release(VALIDATE)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	await wait_seconds(0.2)
	var reqs := _reqs(VALIDATE)
	assert_eq(reqs.size(), 2)
	var b: Dictionary = JsonUtil.parse(reqs[1]["body"])
	assert_eq(b["mainboard"].count(d.main[0].name), 9)
	# Il verdetto superato non arriva mai.
	assert_eq(_verdicts(), 1)


func test_validate_error_is_not_illegal() -> void:
	var dead := ApiClient.new()
	add_child_autofree(dead)
	dead.base_url = "http://127.0.0.1:1"
	legality.api = dead
	legality.check(_deck("deck_detail"))
	await wait_until(func(): return _verdicts() == 1, 5.0)
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_null(v["legal"])
	assert_ne(v["error"], "")
	assert_eq(v["issues"], [])


func test_validate_server_error_is_not_illegal() -> void:
	server.set_route(VALIDATE, 500, "{\"error\":\"boom\"}", JSON_H)
	legality.check(_deck("deck_detail"))
	await wait_until(func(): return _verdicts() == 1, 3.0)
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_null(v["legal"])
	assert_ne(v["error"], "")


func test_validate_empty_deck_sends_nothing() -> void:
	server.set_route(VALIDATE, 200, _fix("validate_deck"), JSON_H)
	var d := Deck.new()
	d.format = "constructed"
	d.format_id = "Modern"
	d.sideboard = DeckCard.list_from([{"name": "Duress", "quantity": 2}])
	legality.check(d)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	assert_eq(_reqs(VALIDATE).size(), 0)
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_null(v["legal"])
	assert_eq(v["error"], "")


func test_validate_cached_for_a_minute() -> void:
	server.set_route(VALIDATE, 200, _fix("validate_deck"), JSON_H)
	var d := _deck("deck_detail")
	legality.check(d)
	await wait_until(func(): return _verdicts() == 1, 3.0)
	legality.check(d)
	await wait_until(func(): return _verdicts() == 2, 3.0)
	assert_eq(_reqs(VALIDATE).size(), 1)
	now += DeckLegality.CACHE_SECS + 1.0
	legality.check(d)
	await wait_until(func(): return _verdicts() == 3, 3.0)
	assert_eq(_reqs(VALIDATE).size(), 2)


## Fix finale: la cache condivisa non cresce senza limite: gli scaduti escono a ogni inserimento
## e oltre `CACHE_MAX` escono i più vecchi.
func test_cache_drops_expired_and_is_bounded() -> void:
	for i in DeckLegality.CACHE_MAX + 5:
		DeckLegalityCore.cache_put("k%d" % i, {"legal": true}, now)
		now += 0.5
	assert_eq(DeckLegality.cache_size(), DeckLegality.CACHE_MAX)
	assert_true(DeckLegalityCore.cached("k0", now).is_empty(), "il più vecchio esce")
	now += DeckLegality.CACHE_SECS
	DeckLegalityCore.cache_put("fresh", {"legal": true}, now)
	assert_eq(DeckLegality.cache_size(), 1, "gli scaduti escono")


func test_validate_falls_back_on_404() -> void:
	server.set_route(VALIDATE, 404, "{\"error\":\"Not found\"}", JSON_H)
	var fb := "/api/forge/formats/Pauper/validate-deck"
	server.set_route(fb, 200, JSON.stringify({"legal": true, "issues": []}), JSON_H)
	legality.check(_deck("deck_detail"))
	await wait_until(func(): return _verdicts() == 1, 3.0)
	var reqs := _reqs(fb)
	assert_eq(reqs.size(), 1)
	assert_false(JsonUtil.parse(reqs[0]["body"]).has("formats"))
	var v: Dictionary = get_signal_parameters(legality, "verdict")[0]
	assert_eq(v["legal"], true)
