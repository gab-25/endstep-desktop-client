extends GutTest
## `LimitedCore`: regole del Limited sulle fixture reali e operazioni contro un server finto.

const FIX := "res://tests/fixtures/draft/"
const JSON_H := ["Content-Type: application/json"]
const DECK_ID := "71de987e-f72e-4ebe-a008-953992aa17ca"


## Socket finto: `CellApi` legge solo `cell_origin` e `cell_bearer`.
class Sock extends Node:
	var cell_origin := ""
	var cell_bearer := "cellsecretAAA111"


var http: FakeHttpServer
var api: ApiClient
var cells: CellApi


func before_each() -> void:
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	api = ApiClient.new()
	api.base_url = http.url()
	add_child_autofree(api)
	var sock := Sock.new()
	sock.cell_origin = http.url()
	add_child_autofree(sock)
	cells = CellApi.new(api, sock)
	cells.trusted_test_origin = http.url()


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _reqs(path: String) -> Array:
	return http.requests.filter(func(r): return r["path"].split("?")[0] == path)


func test_parse_state() -> void:
	var s: Variant = LimitedCore.parse_state(_fx("draft_state_first"))
	assert_true(s is Dictionary)
	assert_eq(s["pack"].size(), 14)
	assert_gt(int(s["received_ms"]), 0)
	assert_null(LimitedCore.parse_state({"format": "winston", "draftId": "x"}))
	assert_null(LimitedCore.parse_state(null))


func test_is_newer() -> void:
	var a: Dictionary = LimitedCore.parse_state(_fx("draft_state_first"))
	var b: Dictionary = LimitedCore.parse_state(_fx("draft_pick")["response"])
	assert_true(LimitedCore.is_newer(a, b))
	assert_false(LimitedCore.is_newer(b, a))
	assert_true(LimitedCore.is_newer(null, a))


func test_seconds_left() -> void:
	var s: Dictionary = LimitedCore.parse_state(_fx("draft_state_first"))
	var now := 1_000_000
	s["pickDeadline"] = int(s["serverNow"]) + 30000
	s["received_ms"] = now
	assert_eq(LimitedCore.seconds_left(s, now), 30)
	s["pickDeadline"] = null
	assert_null(LimitedCore.seconds_left(s, now))
	assert_eq(LimitedCore.idle_warning_at(60), 30)


func test_blocked_e_corpi() -> void:
	assert_eq(LimitedCore.blocked({"format": "winston"}), "variant")
	assert_eq(LimitedCore.blocked({"format": "booster", "draftTournament": true}), "tournament")
	assert_eq(LimitedCore.blocked({"format": "booster"}), "")
	assert_eq(LimitedCore.pack_source_body("set", ["TRK"], 3, false, ""), _fx("lobby_draft_set")["request"])
	assert_eq(LimitedCore.summary(_fx("lobby_draft_set")["response"]["config"]), "3 × 15 · pick 1")
	assert_false(LimitedCore.has_custom_settings({}))
	assert_eq(LimitedCore.reset_body("cube", 3)["nativeBoosterSize"], false)
	var ed: Dictionary = LimitedCore.editions(_fx("draft_editions"))
	assert_eq(ed["recent"][0]["code"], "TRK")
	assert_eq(ed["all"][0]["name"], "Alchemy: Secrets of Strixhaven")


func test_pool_e_deck() -> void:
	var pool: Dictionary = LimitedCore.parse_pool(_fx("draft_pool"))
	assert_eq(pool["source"], "draft")
	assert_eq(pool["cards"].size(), 42)
	var sealed: Dictionary = LimitedCore.parse_pool(_fx("sealed_pool"))
	assert_eq(sealed["source"], "sealed")
	assert_eq(LimitedCore.printing_of(pool["art"], "Temporal Conqueror"), {"setCode": "TRK", "collectorNumber": "219"})
	var body: Dictionary = LimitedCore.deck_body(pool, "Draft pool — 2026-12-31", ["Temporal Conqueror"], [], {"Island": 2})
	assert_eq(body["cards"][-1], {"name": "Island", "quantity": 2})
	assert_eq(body["cards"][0]["setCode"], "TRK")
	assert_eq(body["format"], "draft")
	assert_eq(LimitedCore.deck_name("sealed", "2026-12-31"), "Sealed pool — 2026-12-31")
	assert_eq(LimitedCore.deck_count(["A"], {"Island": 39}), 40)
	assert_true(LimitedCore.can_save(["A"], {"Island": 39}))
	assert_false(LimitedCore.can_save(["A"], {"Island": 38}))
	assert_eq(Array(LimitedCore.basics()), ["Plains", "Island", "Swamp", "Mountain", "Forest", "Wastes"])
	assert_eq(LimitedCore.min_deck(), 40)


func test_array_tipizzati() -> void:
	var pool: Dictionary = LimitedCore.parse_pool(_fx("draft_pool"))
	var side: Array[String] = [pool["cards"][0]]
	var split: Dictionary = LimitedCore.initial_split(pool, side)
	assert_eq(split["deck"].size(), 41)
	assert_eq(split["pool"].size(), 1)


func test_pick_operazione() -> void:
	http.set_route("/api/drafts/D1/pick", 200, JSON.stringify(_fx("draft_pick")["response"]), JSON_H)
	var r: Dictionary = await LimitedCore.pick(cells, "D1", "Temporal Conqueror")
	assert_true(r["ok"])
	assert_eq(r["data"]["pack"].size(), 13)
	assert_gt(int(r["data"]["received_ms"]), 0)
	assert_eq(JSON.parse_string(_reqs("/api/drafts/D1/pick")[0]["body"]), {"cardName": "Temporal Conqueror"})


func test_errore_operazione() -> void:
	http.set_route("/api/lobbies/L1/start", 400, '{"error":"Host must select a cube before starting the draft"}', JSON_H)
	var r: Dictionary = await LimitedCore.start_draft(cells, "L1")
	assert_false(r["ok"])
	assert_eq(r["status"], 400)
	assert_string_contains(r["error"], "Host must select a cube before starting the draft")
	assert_eq(r["data"]["error"], "Host must select a cube before starting the draft")


func test_save_ripreso() -> void:
	var pool: Dictionary = LimitedCore.parse_pool(_fx("draft_pool"))
	var claim := "/api/drafts/%s/pool/claim" % pool["id"]
	http.set_route("/api/decks", 201, JSON.stringify(_fx("draft_deck_save")["response"]), JSON_H)
	http.set_route_seq(claim, [{"status": 500, "body": "{}", "headers": JSON_H}, {"status": 200, "body": '{"ok":true}', "headers": JSON_H}])
	var r: Dictionary = await LimitedCore.save_deck(api, cells, pool, {"name": "x"}, "")
	assert_false(r["ok"])
	assert_eq(r["stage"], "claim")
	assert_eq(r["deck_id"], DECK_ID)
	r = await LimitedCore.save_deck(api, cells, pool, {"name": "x"}, r["deck_id"])
	assert_true(r["ok"])
	assert_eq(r["deck_id"], DECK_ID)
	assert_eq(_reqs("/api/decks").size(), 1)
	assert_eq(_reqs(claim).size(), 2)


func _rfx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/ranked/" + name + ".json"))


func test_pool_della_run() -> void:
	http.set_route("/api/ranked-draft/run/cards", 200, JSON.stringify(_rfx("run_cards_bundle")), JSON_H)
	var r: Dictionary = await LimitedCore.fetch_run_pool(api)
	assert_true(r["ok"])
	assert_eq(r["data"]["source"], "run")
	assert_eq(r["data"]["id"], "d-run-1")
	assert_eq(r["data"]["mode"], "pod_draft")
	assert_null(r["data"]["deck"])
	assert_eq(r["data"]["cards"].size(), 16)


func test_divisione_run_salvata() -> void:
	http.set_route("/api/ranked-draft/run/cards", 200, JSON.stringify(_rfx("run_cards_saved_bundle")), JSON_H)
	var pool: Dictionary = (await LimitedCore.fetch_run_pool(api))["data"]
	assert_eq(pool["deck"]["sideboard"], ["Duress"])
	var s: Dictionary = LimitedCore.run_initial_split(pool, [])
	assert_eq(s["basics"], {"Island": 3, "Forest": 2})
	assert_eq(Array(s["deck"]), ["Lightning Bolt", "Lightning Bolt", "Counterspell", "Shock"])
	assert_eq(s["pool"].size(), 12)
	var body: Dictionary = LimitedCore.run_deck_body(pool, ["Shock"], [], {"Island": 2})
	assert_eq(body["mainboard"], ["Shock", "Island", "Island"])


func test_deck_illegale_run() -> void:
	http.set_route("/api/ranked-draft/run/deck", 400, JSON.stringify(_rfx("run_deck_illegal_bundle")), JSON_H)
	var r: Dictionary = await LimitedCore.save_run_deck(api, {"mainboard": [], "sideboard": [], "art": {}})
	assert_false(r["ok"])
	assert_eq(Array(r["issues"]), ["Mainboard has 39 cards"])
	http.set_route("/api/ranked-draft/run/deck", 200, '{}', JSON_H)
	r = await LimitedCore.save_run_deck(api, {"mainboard": [], "sideboard": [], "art": {}})
	assert_true(r["ok"])
	assert_eq(Array(r["issues"]), [])
