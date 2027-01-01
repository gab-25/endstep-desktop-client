extends GutTest
## Schermata Limited: intestazione, rating, avvisi di chiusura, offerta, pod e conferma.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const R := preload("res://tests/helpers/ranked_fakes.gd")
## 2027-01-01T12:00:00Z.
const NOW := 1798804800000


class ScreenShell extends Fakes.FakeShell:
	var shown := ""
	func show_screen(id: String) -> void:
		shown = id


var ranked: R.FakeRanked
var shell: ScreenShell
var lobby: Fakes.FakeLobby
var table_svc: Fakes.FakeTableService
var screen: LimitedScreen
var now := NOW


func before_each() -> void:
	now = NOW
	ranked = R.FakeRanked.new()
	add_child_autofree(ranked)
	shell = ScreenShell.new()
	add_child_autofree(shell)
	lobby = Fakes.FakeLobby.new()
	add_child_autofree(lobby)
	table_svc = null


func _make(hub_name: String = "") -> LimitedScreen:
	if hub_name != "":
		ranked.set_hub(R.fx(hub_name))
	var s := LimitedScreen.new()
	s.ranked = ranked
	s.shell = shell
	s.clock = func() -> int: return now
	s.lobby = lobby
	var st := Fakes.FakeSettings.new()
	add_child_autofree(st)
	s.settings = st
	s.make_table_service = func() -> Node:
		table_svc = Fakes.FakeTableService.new()
		table_svc.reply = {"id": "new-table", "name": "Draft", "status": "waiting", "config": {"format": "booster"}, "seats": []}
		return table_svc
	s.size = Vector2(1280, 800)
	add_child_autofree(s)
	screen = s
	return s


func _offer_hub() -> Dictionary:
	return R.fx("hub_recent_bundle")


func test_intestazione() -> void:
	var s := _make("hub_guest")
	assert_eq(s.header_text(), "Limited")
	assert_string_contains(s.header_meta(), "Ranked runs and open tables for draft and sealed.")
	assert_string_contains(s.rating_text(), "None yet")
	assert_string_contains(s.rating_text(), "Your first finished run sets it.")


func test_rating() -> void:
	var s := _make("hub_recent_bundle")
	assert_string_contains(s.rating_text(), "1,520")
	assert_string_contains(s.rating_text(), "6 rated matches")
	assert_string_contains(s.rating_text(), "+14 from your last run")


func test_ospite() -> void:
	var s := _make("hub_guest")
	assert_eq(s.notice_title(), "Ranked isn’t open to you yet")
	assert_eq(s.notice_text(), "Ranked needs a named account. Choose a username first. Open tables below are open to everyone.")
	assert_true(s.settings_button().visible)
	s.settings_button().pressed.emit()
	assert_eq(shell.shown, "settings")
	assert_eq(s.frames().size(), 0)


func test_account_nuovo() -> void:
	var s := _make("hub_named")
	assert_eq(s.notice_title(), "Ranked isn’t open to you yet")
	assert_false(s.settings_button().visible)


func test_chiuso() -> void:
	var s := _make("hub_closed_disabled_bundle")
	assert_eq(s.notice_title(), "Ranked is closed right now")


func test_nessun_prodotto() -> void:
	var s := _make("hub_no_products_bundle")
	assert_eq(s.empty_text(), "No ranked cube or set is open right now")
	assert_eq(s.notice_text(), "When one opens, it will be here. Open tables are still running draft and sealed.")
	assert_eq(s.frames().size(), 0)


func test_offerta_pod() -> void:
	ranked.set_hub(_offer_hub())
	var s := _make()
	assert_eq(s.frames().size(), 1)
	var f: RankedFrame = s.frames()[0]
	assert_eq(f.caption_text(), "Ranked · Draft")
	assert_eq(f.name_text(), "Vintage Cube")
	assert_eq(f.kind_text(), "Cube · 540 cards")
	assert_eq(f.action_text(), "Join the draft")
	assert_string_contains(f.status_text(), "3 of 8 waiting for a pod")
	assert_string_contains(f.status_text(), "The draft starts when eight players have joined.")
	assert_eq(f.tiles_title(), "How a run works")
	assert_eq(f.tile_texts(), ["Draft", "A pod of eight", "Every seat is a player", "Build", "Your deck", "After the draft, at your own pace", "Play", "Three matches", "Best of three, within seven days"])
	assert_eq(f.footer_text(), "Your Limited rating moves once, when the run ends. Leaving a run early can cost rating.")
	f.action_button().pressed.emit()
	assert_eq(ranked.calls, [["join_pod", _offer_hub()["products"][0]["id"]]])


func test_offerta_sealed() -> void:
	var h := _offer_hub()
	h["products"][0]["mode"] = "sealed"
	h["products"][0]["queued"] = 1
	ranked.set_hub(h)
	var f: RankedFrame = _make().frames()[0]
	assert_eq(f.caption_text(), "Ranked · Sealed")
	assert_eq(f.action_text(), "Start sealed")
	assert_string_contains(f.status_text(), "1 player looking for a match")
	assert_string_contains(f.note_text(), "Opens your packs and starts your run.")
	f.action_button().pressed.emit()
	assert_eq(ranked.calls[0][0], "start_sealed")


func test_pulsante_spento_in_volo() -> void:
	ranked.set_hub(_offer_hub())
	var s := _make()
	ranked.busy = true
	ranked.changed.emit()
	assert_true(s.frames()[0].action_button().disabled)
	ranked.changed.emit()
	assert_true(s.frames()[0].action_button().disabled)
	ranked.busy = false
	ranked.changed.emit()
	assert_false(s.frames()[0].action_button().disabled)


func test_attesa_del_cooldown() -> void:
	var h := _offer_hub()
	h["podCooldownUntil"] = "2027-01-01T12:01:30.000Z"
	ranked.set_hub(h)
	var f: RankedFrame = _make().frames()[0]
	assert_string_contains(f.status_text(), "You can join a pod again in 1:30")
	assert_string_contains(f.status_text(), "You left a draft recently, so the pod queue is closed to you for a while.")
	assert_true(f.action_button().disabled)


func test_pod_in_attesa() -> void:
	var s := _make("hub_pod_bundle")
	var f: RankedFrame = s.frames()[0]
	assert_eq(f.caption_text(), "Ranked · Draft")
	assert_string_contains(f.status_text(), "Waiting for the pod")
	assert_string_contains(f.status_text(), "5 of 8 seats taken.")
	assert_eq(f.tiles_title(), "What happens next")
	assert_eq(f.footer_text(), "Leaving the pod is free. Once the draft starts, quitting it ends the run and can hold you out of the pod queue for a while.")
	assert_eq(f.leave_button().text, "Leave the pod")
	f.leave_button().pressed.emit()
	assert_eq(ranked.calls, [["leave_pod"]])


func test_conferma_nella_cornice() -> void:
	var s := _make("hub_pod_ready_bundle")
	var f: RankedFrame = s.frames()[0]
	assert_string_contains(f.status_text(), "Your pod is ready")
	assert_string_contains(f.status_text(), "1:00")
	assert_string_contains(f.status_text(), "3 of 8 confirmed. The draft starts when everyone has.")
	assert_eq(f.action_text(), "I’m ready")
	assert_string_contains(f.note_text(), "Anyone who doesn’t confirm in time loses their place.")
	f.action_button().pressed.emit()
	assert_eq(ranked.calls, [["confirm"]])


func test_errore_di_lettura() -> void:
	ranked.hub = {}
	ranked.loaded = false
	ranked.read_failed = true
	var s := _make()
	assert_eq(s.error_text(), "Ranked could not be read.")
	s.retry_button().pressed.emit()
	assert_eq(ranked.calls, [["refresh"]])


func test_errore_dell_azione() -> void:
	var s := _make("hub_recent_bundle")
	ranked.failed.emit("Wait a moment")
	assert_eq(s.action_error_text(), "Wait a moment")


func test_carte_del_prodotto() -> void:
	ranked.cards = {"name": "Vintage Cube", "cards": [{"name": "Black Lotus", "count": 1}, {"name": "Ancestral Recall", "count": 1}]}
	var f: RankedFrame = _make("hub_recent_bundle").frames()[0]
	assert_eq(f.cards_title(), "In this cube")
	await f.open_cards()
	assert_eq(f.card_list(), ["Ancestral Recall", "Black Lotus"])
	f.card_search().text = "lot"
	f.card_search().text_changed.emit("lot")
	assert_eq(f.card_list(), ["Black Lotus"])


func test_guarda_mentre_aperta() -> void:
	var s := _make("hub_guest")
	assert_true(ranked.watching)
	remove_child(s)
	assert_false(ranked.watching)
	add_child(s)
	assert_true(ranked.watching)



func _table(id: String, fmt: String, name: String, host: String = "h") -> Dictionary:
	return {"id": id, "name": name, "status": "waiting", "host_user_id": host, "is_private": false,
		"visibility": "public", "gamesPerMatch": 1, "stakes": "casual",
		"config": {"format": fmt, "formatId": "casual", "podSize": 8},
		"seats": [{"seat_number": 0, "user_id": host, "username": host}]}


func test_tavoli_limited() -> void:
	lobby.tables = Fakes.tables_of([_table("a", "booster", "Cube night"), _table("b", "sealed", "Sealed fun"), _table("c", "constructed", "Pauper")])
	var s := _make("hub_guest")
	assert_eq(s.table_rows().size(), 2)
	assert_string_contains(s.table_rows()[0], "Cube night")
	assert_string_contains(s.table_rows()[0], "Join")
	assert_eq(s.interest_lists(), ["lobbies", "lobbiesMine"])
	lobby.tables = Fakes.tables_of([_table("a", "booster", "Cube night")])
	lobby.list_updated.emit("lobbies")
	assert_eq(s.table_rows().size(), 1)


func test_entra_in_un_tavolo() -> void:
	lobby.tables = Fakes.tables_of([_table("a", "booster", "Cube night")])
	var s := _make("hub_guest")
	var err: String = await s.join_table("a")
	assert_eq(err, "")
	assert_eq(table_svc.calls, [["join", "a"]])
	assert_eq(shell.tables[0][0], "new-table")


func test_nuovo_tavolo_draft() -> void:
	var s := _make("hub_guest")
	var menu := s.new_table_menu()
	assert_eq(menu.get_item_text(0), "Draft table")
	assert_eq(menu.get_item_text(1), "Sealed table")
	menu.id_pressed.emit(menu.get_item_id(0))
	await wait_frames(5)
	assert_eq(table_svc.calls[0], ["create", "draft", ""])
	assert_eq(shell.tables[0][0], "new-table")


func test_cerca_tavoli() -> void:
	lobby.tables = Fakes.tables_of([_table("a", "booster", "Cube night"), _table("b", "sealed", "Sealed fun")])
	var s := _make("hub_guest")
	s.table_search().text = "seal"
	s.table_search().text_changed.emit("seal")
	assert_eq(s.table_rows().size(), 1)
	assert_string_contains(s.table_rows()[0], "Sealed fun")


func test_nessun_tavolo() -> void:
	var s := _make("hub_guest")
	assert_eq(s.table_rows(), [])
	assert_eq(s.tables_empty_text(), "No open tables.")



func test_campi_nulli() -> void:
	var h := R.fx("hub_pod_ready_bundle")
	h["readyCheck"]["confirmedCount"] = null
	h["readyCheck"]["seats"] = null
	h["pod"]["seats"] = null
	h["rating"] = {"rating": 1500, "matchesPlayed": null}
	h["recent"] = null
	var s := _make()
	ranked.set_hub(h)
	assert_string_contains(s.frames()[0].status_text(), "Your pod is ready")
	assert_string_contains(s.rating_text(), "1,500")
	assert_eq(s.recent_rows(), [])
	var r := R.fx("hub_recent_bundle")
	r["recent"][0]["settled"]["ratingBefore"] = null
	r["recent"][0]["settled"]["leaveDelta"] = null
	ranked.set_hub(r)
	assert_eq(s.recent_rows().size(), 2)
