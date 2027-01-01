extends GutTest
## Costruzione del deck limited: divisione iniziale, sposta tra mazzo e pool, terre base,
## 40 carte, salvataggio con claim (ripreso senza duplicare il deck), errori.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const FIX := "res://tests/fixtures/draft/"
const JSON_H := ["Content-Type: application/json"]
const DRAFT := "bd6622dd-a504-4fe9-ac9f-ae1d769470d7"
const SEALED_LOBBY := "5208555a-4027-46a4-965b-d106d58860da"
const DECK_ID := "71de987e-f72e-4ebe-a008-953992aa17ca"


class Sock extends Node:
	var cell_origin := ""
	var cell_bearer := "cellsecretAAA111"


class FakeSession extends Node:
	var api: ApiClient
	var cell_api: CellApi
	var user: Dictionary = {"id": "me", "username": "me"}


class SideDraft extends Node:
	var on_side: Array[String] = []
	var pending: Dictionary = {}
	var cleared := 0
	func pending_deck(ref: Dictionary) -> String:
		return str(pending.get("%s:%s" % [ref.get("source"), ref.get("id")], ""))
	func set_pending_deck(ref: Dictionary, id: String) -> void:
		pending["%s:%s" % [ref.get("source"), ref.get("id")]] = id
	func clear_pool() -> void:
		cleared += 1


class BuildShell extends Fakes.FakeShell:
	var screens: Array = []
	var decks_opened: Array = []
	var shown := ""
	func show_screen(id: String) -> void:
		screens.append(id)
		shown = id
	func open_deck(id: String, _back: Dictionary = {}) -> void:
		decks_opened.append(id)


var http: FakeHttpServer
var session: FakeSession
var shell: BuildShell
var side: SideDraft
var screen: LimitedBuildScreen


func before_each() -> void:
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	session = FakeSession.new()
	add_child_autofree(session)
	session.api = ApiClient.new()
	session.api.base_url = http.url()
	session.add_child(session.api)
	var sock := Sock.new()
	sock.cell_origin = http.url()
	session.add_child(sock)
	session.cell_api = CellApi.new(session.api, sock)
	session.cell_api.trusted_test_origin = http.url()
	shell = BuildShell.new()
	add_child_autofree(shell)
	side = SideDraft.new()
	add_child_autofree(side)
	http.set_route("/api/drafts/%s/pool" % DRAFT, 200, FileAccess.get_file_as_string(FIX + "draft_pool.json"), JSON_H)
	http.set_route("/api/lobbies/%s/sealed-pool" % SEALED_LOBBY, 200, FileAccess.get_file_as_string(FIX + "sealed_pool.json"), JSON_H)


func _make() -> LimitedBuildScreen:
	var s := LimitedBuildScreen.new()
	s.session = session
	s.shell = shell
	s.draft_service = side
	s.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(s.catalog)
	s.size = Vector2(1280, 720)
	add_child_autofree(s)
	screen = s
	return s


func _reqs(path: String) -> Array:
	return http.requests.filter(func(r): return r["path"].split("?")[0] == path)


func test_draft_parte_nel_mazzo() -> void:
	side.on_side = ["Pet Sehlat"]
	var s := _make()
	assert_true(await s.open({"source": "draft", "id": DRAFT}))
	assert_eq(s.deck_names().size(), 41)
	assert_eq(s.pool_names(), ["Pet Sehlat"])
	assert_string_contains(s.title_text(), tr("Draft pool"))


func test_sealed_parte_nel_pool() -> void:
	var s := _make()
	assert_true(await s.open({"source": "sealed", "id": SEALED_LOBBY}))
	assert_true(s.deck_names().is_empty())
	assert_eq(s.pool_names().size(), 84)
	assert_string_contains(s.title_text(), tr("Sealed pool"))


func test_quaranta() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	s.move(s.deck_names()[0], false)
	s.move(s.deck_names()[0], false)
	s.move(s.deck_names()[0], false)
	s.move(s.deck_names()[0], false)
	assert_eq(s.count_text(), "38/40")
	assert_true(s.save_button().disabled)
	assert_eq(s.rule_text(), tr("Mainboard must be at least 40 cards"))
	s.basics_panel().add("Island", 2)
	assert_eq(s.count_text(), "40/40")
	assert_false(s.save_button().disabled)
	assert_eq(s.basics_panel().counts()["Island"], 2)


func test_piu_e_meno_restano_nel_pool() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	var n: String = s.deck_names()[0]
	var before := s.deck_names().size()
	s.build_draft().add("Black Lotus", "main")
	assert_eq(s.deck_names().size(), before, "+ non crea carte fuori dal pool")
	s.build_draft().remove(n, "main")
	assert_has(s.pool_names(), n, "− rimanda la carta nel pool")
	s.build_draft().add(n, "main")
	assert_does_not_have(s.pool_names(), n)


func test_salva_e_reclama() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	s.basics_panel().add("Island", 1)
	http.set_route("/api/decks", 201, JSON.stringify(JSON.parse_string(FileAccess.get_file_as_string(FIX + "draft_deck_save.json"))["response"]), JSON_H)
	http.set_route("/api/drafts/%s/pool/claim" % DRAFT, 200, '{"ok":true,"registered":false}', JSON_H)
	await s.save()
	var body: Dictionary = JSON.parse_string(_reqs("/api/decks")[0]["body"])
	assert_eq(body["name"], "Draft pool — " + Time.get_date_string_from_system())
	assert_eq(body["format"], "draft")
	var islands: Array = body["cards"].filter(func(c: Dictionary) -> bool: return c["name"] == "Island")
	assert_eq(islands.size(), 1)
	assert_eq(int(islands[0]["quantity"]), 1)
	assert_eq(JSON.parse_string(_reqs("/api/drafts/%s/pool/claim" % DRAFT)[0]["body"]), {"deckId": DECK_ID})
	assert_has(shell.toasts, [tr("Saved to your decks"), tr("Open")])
	assert_eq(shell.screens, ["play"])


func test_claim_ripreso() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	http.set_route("/api/decks", 201, JSON.stringify(JSON.parse_string(FileAccess.get_file_as_string(FIX + "draft_deck_save.json"))["response"]), JSON_H)
	http.set_route_seq("/api/drafts/%s/pool/claim" % DRAFT, [{"status": 500, "body": "{}", "headers": JSON_H},
		{"status": 200, "body": '{"ok":true}', "headers": JSON_H}])
	await s.save()
	assert_eq(shell.screens, [])
	assert_false(s.save_button().disabled, "si può riprovare")
	assert_eq(shell.toasts.size(), 1)
	await s.save()
	assert_eq(_reqs("/api/decks").size(), 1, "il deck non si duplica")
	assert_eq(_reqs("/api/drafts/%s/pool/claim" % DRAFT).size(), 2)
	assert_eq(shell.screens, ["play"])


func test_sposta() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	s.move("Temporal Conqueror", false)
	assert_has(s.pool_names(), "Temporal Conqueror")
	s.move("Temporal Conqueror", true)
	assert_does_not_have(s.pool_names(), "Temporal Conqueror")
	assert_has(s.deck_names(), "Temporal Conqueror")


func test_pool_non_caricato() -> void:
	http.set_route("/api/drafts/XX/pool", 404, '{"error":"not found"}', JSON_H)
	var s := _make()
	assert_false(await s.open({"source": "draft", "id": "XX"}))
	assert_string_contains(s.note_text(), tr("Failed to load pool"))


func test_indietro_conferma() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	s.go_back()
	assert_true(s.back_dialog().visible)
	s.back_dialog().confirmed.emit()
	assert_eq(shell.screens, ["play"])


func test_claim_ripreso_da_un_altra_schermata() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	http.set_route("/api/decks", 201, JSON.stringify(JSON.parse_string(FileAccess.get_file_as_string(FIX + "draft_deck_save.json"))["response"]), JSON_H)
	http.set_route_seq("/api/drafts/%s/pool/claim" % DRAFT, [{"status": 500, "body": "{}", "headers": JSON_H},
		{"status": 200, "body": '{"ok":true}', "headers": JSON_H}])
	await s.save()
	s.queue_free()
	await wait_process_frames(1)
	var s2 := _make()
	await s2.open({"source": "draft", "id": DRAFT})
	await s2.save()
	assert_eq(_reqs("/api/decks").size(), 1, "riaperta la costruzione, il deck non si duplica")
	assert_eq(side.cleared, 1)


func test_indietro_spento_durante_il_salvataggio() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	http.set_route("/api/decks", 201, JSON.stringify(JSON.parse_string(FileAccess.get_file_as_string(FIX + "draft_deck_save.json"))["response"]), JSON_H)
	http.set_route("/api/drafts/%s/pool/claim" % DRAFT, 200, '{"ok":true}', JSON_H)
	s.save()
	assert_true(s.back_button().disabled)


func test_menu_della_carta_sposta() -> void:
	var s := _make()
	await s.open({"source": "draft", "id": DRAFT})
	s.piles().card_menu.emit("Temporal Conqueror", "main", Vector2.ZERO)
	assert_has(s.pool_names(), "Temporal Conqueror")
	s.pool_strip().card_menu.emit("Temporal Conqueror", "sideboard", Vector2.ZERO)
	assert_does_not_have(s.pool_names(), "Temporal Conqueror")



const RFIX := "res://tests/fixtures/ranked/"


func _serve_run(name: String) -> void:
	http.set_route("/api/ranked-draft/run/cards", 200, FileAccess.get_file_as_string(RFIX + name + ".json"), JSON_H)


func test_apre_la_run_con_deck_salvato() -> void:
	_serve_run("run_cards_saved_bundle")
	var s := _make()
	assert_true(await s.open({"source": "run"}))
	var basics := Array(LimitedCore.basics())
	assert_eq(s.deck_names().filter(func(n): return not n in basics).size(), 4)
	assert_eq(s.deck_names().size(), 9)
	var c: Dictionary = s.basics_panel().counts()
	assert_eq(c["Island"], 3)
	assert_eq(c["Forest"], 2)
	assert_eq(s.count_text(), "9/40")
	assert_eq(s.pool_names().size(), 12)
	assert_string_contains(s.title_text(), tr("Draft pool"))
	assert_string_contains(s.hint_text(), "Take as long as you need.")
	assert_eq(_reqs("/api/ranked-draft/run/cards").size(), 1)


func test_banner_a_fine_draft() -> void:
	_serve_run("run_cards_bundle")
	var s := _make()
	await s.open({"source": "run", "banner": true})
	assert_string_contains(s.banner_text(), "Draft complete. Build a deck of at least 40 cards")
	var t := _make()
	_serve_run("run_cards_bundle")
	await t.open({"source": "run"})
	assert_eq(t.banner_text(), "")


func test_sealed_run_tutto_nel_pool() -> void:
	var v: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RFIX + "run_cards_bundle.json"))
	v["mode"] = "sealed"
	http.set_route("/api/ranked-draft/run/cards", 200, JSON.stringify(v), JSON_H)
	var s := _make()
	assert_true(await s.open({"source": "run"}))
	assert_true(s.deck_names().is_empty())
	assert_eq(s.pool_names().size(), 16)
	assert_string_contains(s.title_text(), tr("Sealed pool"))


func _forty(s: LimitedBuildScreen) -> void:
	s.basics_panel().add("Island", 40 - s.deck_names().size())


func test_salva_la_run() -> void:
	_serve_run("run_cards_bundle")
	http.set_route("/api/ranked-draft/run/deck", 200, "{}", JSON_H)
	var s := _make()
	await s.open({"source": "run"})
	s.move("Shock", false)
	_forty(s)
	await s.save()
	var put := _reqs("/api/ranked-draft/run/deck")
	assert_eq(put.size(), 1)
	assert_eq(put[0]["method"], "PUT")
	var body: Dictionary = JSON.parse_string(put[0]["body"])
	assert_eq(body["mainboard"].size(), 40)
	assert_eq(body["sideboard"], ["Shock"])
	assert_eq(_reqs("/api/decks").size(), 0)
	assert_eq(shell.shown, "limited")
	assert_eq(side.cleared, 1)


func test_run_illegale() -> void:
	_serve_run("run_cards_bundle")
	http.set_route("/api/ranked-draft/run/deck", 400, FileAccess.get_file_as_string(RFIX + "run_deck_illegal_bundle.json"), JSON_H)
	var s := _make()
	await s.open({"source": "run"})
	_forty(s)
	await s.save()
	assert_string_contains(s.note_text(), "Mainboard has 39 cards")
	assert_string_contains(s.note_text(), "This deck can't be used.")
	assert_eq(shell.shown, "")
	assert_false(s.save_button().disabled)


func test_indietro_dalla_run() -> void:
	_serve_run("run_cards_bundle")
	var s := _make()
	await s.open({"source": "run"})
	s.go_back()
	s.back_dialog().confirmed.emit()
	assert_eq(shell.shown, "limited")
	assert_eq(s.back_dialog().dialog_text, tr("Your pool stays with your run: you can build it later from Limited."))
