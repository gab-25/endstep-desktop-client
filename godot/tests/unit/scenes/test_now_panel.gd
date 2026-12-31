extends GutTest
## Gioca, pannello "What's happening now" (Task 14): schede Tables, In queue, Live e Yours con i
## conteggi di `Lobby`, ricerca, "Join"/"Full"/"Open" dei tavoli, "Queue" (le scelte di quel
## giocatore in "Find a match"), "Watch" o "Closed to watchers", "Return" e "Back" delle proprie
## cose, interesse della `Lobby` per scheda (`spectatable` solo con Live aperta). Servizi finti.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const MY_TABLE := "00000000-0000-4000-8000-000000000030"
const MY_MATCH := "00000000-0000-4000-8000-000000000005"

var session: Fakes.FakeSession
var lobby: Fakes.FakeLobby
var shell: Fakes.FakeShell
var play: PlayScreen
var services: Array = []
var now := 1798555200.0 # 2026-12-29T14:40:00Z


func before_each() -> void:
	services = []
	session = Fakes.FakeSession.new()
	add_child_autofree(session)
	lobby = Fakes.FakeLobby.new()
	_fill(lobby)
	add_child_autofree(lobby)
	shell = Fakes.FakeShell.new()
	add_child_autofree(shell)
	play = _make()


func after_each() -> void:
	for s in services:
		if is_instance_valid(s) and s.get_parent() == null:
			s.free()


func _fill(l: Fakes.FakeLobby) -> void:
	l.queue_info = Fakes.fixture("queue_get.json")
	l.queue_entries = l.queue_info["rows"]
	var open: Array = Fakes.fixture("lobbies_get.json")
	open.append({"id": "t-pauper", "name": "masciu's Constructed table", "status": "waiting",
		"host_user_id": "h2", "is_private": false, "visibility": "public", "gamesPerMatch": 3,
		"stakes": "casual", "config": {"format": "constructed", "formatId": "Pauper", "podSize": 2},
		"seats": [{"seat_number": 0, "user_id": "h2", "username": "masciu"}]})
	open.append({"id": "t-full", "name": "jolu's Constructed table", "status": "waiting",
		"host_user_id": "h3", "is_private": false, "visibility": "public", "gamesPerMatch": 3,
		"stakes": "casual", "config": {"format": "constructed", "formatId": "Premodern", "podSize": 2},
		"seats": [{"seat_number": 0, "user_id": "h3", "username": "jolu"},
			{"seat_number": 1, "user_id": "h4", "username": "kev"}]})
	l.tables = Fakes.tables_of(open)
	var mine: Dictionary = Fakes.fixture("lobby_create_vsbot.json")
	mine["name"] = "player_a's practice table"
	l.my_tables = Fakes.tables_of([mine])
	l.my_matches = Fakes.matches_of(Fakes.fixture("matches_active.json"))
	var live: Array = Fakes.fixture("matches_live.json")["games"]
	live[2]["watchable"] = false
	live.append({"matchId": "m-mine", "format": "constructed", "formatId": "Pauper",
		"participants": [{"username": "player_a"}, {"username": "Forge AI"}], "watchable": true})
	l.live_matches = Fakes.matches_of(live)
	l.matches_in_progress = 401


func _make(size := Vector2(1280, 720)) -> PlayScreen:
	var p := PlayScreen.new()
	p.session = session
	p.lobby = lobby
	p.matchmaking = Fakes.FakeMatchmaking.new()
	add_child_autofree(p.matchmaking)
	p.decks = Fakes.FakeDecks.new()
	add_child_autofree(p.decks)
	p.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(p.catalog)
	p.shell = shell
	p.clock = func() -> float: return now
	p.make_table_service = func() -> Node:
		var s := Fakes.FakeTableService.new()
		s.reply = {"id": "t-pauper", "name": "masciu's Constructed table"}
		services.append(s)
		return s
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	host.add_child(p)
	return p


func _now() -> NowPanel:
	return play.now_panel()


func _titles() -> Array:
	return _now().rows().map(func(r: NowPanel.NowRow) -> String: return r.title_text())


func _row(title: String) -> NowPanel.NowRow:
	for r in _now().rows():
		if r.title_text() == title:
			return r
	return null


func test_tab_counts_from_lobby() -> void:
	var n := _now()
	assert_eq(n.tab_count("tables"), "3")
	assert_eq(n.tab_count("queue"), "7")
	assert_eq(n.tab_count("live"), "~401", "partite in corso dal contatore, come il sito")
	assert_eq(n.tab_count("yours"), "2", "un tavolo e una partita")
	assert_eq(n.current_tab(), "yours", "con qualcosa di proprio si apre Yours, come il sito")
	n.show_tab("live")
	assert_eq(n.tab_count("live"), "3", "con Live aperta: le righe, come il sito")
	n.show_tab("yours")
	n._user_tab = "" # di nuovo la scelta automatica
	lobby.my_tables = Fakes.tables_of([])
	lobby.my_matches = Fakes.matches_of([])
	lobby.list_updated.emit("lobbiesMine")
	assert_eq(n.tab_count("yours"), "0")
	assert_eq(n.current_tab(), "tables", "senza nulla di proprio: Tables")
	lobby.tables = Fakes.tables_of([])
	lobby.list_updated.emit("lobbies")
	assert_eq(n.tab_count("tables"), "0")
	assert_eq(n.empty_text(), "No open tables. 7 in the queue.")


func test_interest_by_tab() -> void:
	watch_signals(play)
	var base := ["lobbies", "lobbiesMine", "activeMatches", "activeDrafts", "queue"]
	assert_eq(play.interest_lists(), base, "i conteggi delle quattro schede, su ogni scheda")
	_now().show_tab("live")
	assert_signal_emitted(play, "interest_changed")
	assert_eq(play.interest_lists(), base + ["spectatable"], "spectatable solo con Live aperta")
	play.show_tab("open")
	assert_eq(play.interest_lists(), base + ["spectatable"])
	_now().show_tab("tables")
	assert_eq(play.interest_lists(), base)


func test_tables_rows_join_full_open() -> void:
	var n := _now()
	n.show_tab("tables")
	var t := _row("masciu's Constructed table")
	assert_eq(t.meta_text(), "Pauper · Bo3 · 1/2 seated")
	assert_eq(t.tag_text(), "Casual")
	assert_eq(t.action_button().text, "Join")
	var full := _row("jolu's Constructed table")
	assert_eq(full.action_button().text, "Full")
	assert_true(full.action_button().disabled)
	var mine := _row("player_a's practice table")
	assert_not_null(mine, "il proprio tavolo privato sta sotto \"Your table\"")
	assert_eq(mine.action_button().text, "Open")
	assert_eq(mine.tag_text(), "Host")
	t.action_button().pressed.emit()
	t.action_button().pressed.emit()
	await wait_process_frames(3)
	assert_eq(services.size(), 1)
	assert_eq(services[0].calls, [["join", "t-pauper"]])
	assert_eq(shell.tables, [["t-pauper", services[0]]])
	_row("player_a's practice table").action_button().pressed.emit()
	assert_eq(shell.tables[1], [MY_TABLE, null], "il proprio tavolo si apre senza entrare di nuovo")


func test_watch_opens_spectate() -> void:
	var n := _now()
	n.show_tab("live")
	assert_eq(_titles(), ["player_j vs player_k", "player_x · player_h · player_i",
		"player_f vs player_g"], "dalla più recente; le proprie partite non stanno in Live (bx del sito)")
	var r := _row("player_f vs player_g")
	assert_string_starts_with(r.meta_text(), "Constructed · 0 watching")
	assert_eq(r.action_button().text, "Watch")
	r.action_button().pressed.emit()
	assert_eq(shell.spectates, ["00000000-0000-4000-8000-000000000012"])


func test_closed_to_watchers_has_no_button() -> void:
	_now().show_tab("live")
	var r := _row("player_j vs player_k")
	assert_null(r.action_button(), "nessun Watch")
	assert_eq(r.note_text(), "Closed to watchers")


func test_search_filters_rows() -> void:
	var n := _now()
	n.show_tab("live")
	n.search_edit().text = "commander"
	n.search_edit().text_changed.emit("commander")
	assert_eq(_titles(), ["player_x · player_h · player_i"], "per formato")
	n.search_edit().text = "PLAYER_J"
	n.search_edit().text_changed.emit("PLAYER_J")
	assert_eq(_titles(), ["player_j vs player_k"], "per giocatore, senza maiuscole")
	n.show_tab("tables")
	n.search_edit().text = "masciu"
	n.search_edit().text_changed.emit("masciu")
	assert_eq(_titles(), ["masciu's Constructed table"], "per host")
	n.search_edit().text = "kev"
	n.search_edit().text_changed.emit("kev")
	assert_eq(_titles(), ["jolu's Constructed table"], "per giocatore seduto")
	n.search_edit().text = "premodern"
	n.search_edit().text_changed.emit("premodern")
	assert_eq(_titles(), ["jolu's Constructed table"], "per formato")
	n.search_edit().text = "draft"
	n.search_edit().text_changed.emit("draft")
	assert_eq(_titles(), [], "i tavoli Limited restano nascosti anche cercando")
	assert_eq(n.hidden_text(), "1 limited table not shown")
	n.search_edit().text = "nothing here"
	n.search_edit().text_changed.emit("nothing here")
	assert_eq(_titles(), [])
	assert_eq(n.empty_text(), "No tables match.")
	n.show_tab("queue")
	assert_eq(n.empty_text(), "Nobody matches.")
	n.show_tab("yours")
	assert_eq(n.empty_text(), "Nothing of yours matches.")
	n.show_tab("live")
	assert_eq(n.empty_text(), "No games match.")


func test_yours_resume_opens_game() -> void:
	var n := _now()
	assert_eq(n.current_tab(), "yours")
	var g := _row("vs Forge AI")
	assert_eq(g.meta_text(), "Constructed · In progress")
	assert_eq(g.action_button().text, "Back")
	g.action_button().pressed.emit()
	assert_eq(shell.games, [MY_MATCH])
	var t := _row("player_a's practice table")
	assert_eq(t.meta_text(), "Constructed · 1/2 seated · Private")
	assert_eq(t.action_button().text, "Return")
	t.action_button().pressed.emit()
	assert_eq(shell.tables, [[MY_TABLE, null]])


func test_queue_sets_to_theirs() -> void:
	var n := _now()
	n.show_tab("queue")
	var r := _row("Pioneer")
	assert_not_null(r)
	assert_string_contains(r.meta_text(), "player_l")
	assert_eq(r.tag_text(), "Casual")
	assert_eq(r.action_button().text, "Queue")
	r.action_button().pressed.emit()
	assert_eq(play.current_tab(), "find", "le scelte di quel giocatore in Find a match")
	assert_eq(play.find_panel().ticked(), ["Pioneer"])
	assert_eq(shell.toasts.size(), 1)
	assert_string_starts_with(shell.toasts[0][0], "Set to theirs: Pioneer")
	assert_eq(shell.toasts[0][1], "Undo")


func test_text_never_below_11px_at_1280() -> void:
	for tab in ["tables", "queue", "live", "yours"]:
		_now().show_tab(tab)
		await wait_process_frames(2)
		for c in play.find_children("*", "Control", true, false):
			if (c is Label or c is Button or c is LineEdit) and c.is_visible_in_tree():
				assert_gte((c as Control).get_theme_font_size("font_size"), 11, tab + ": " + str(c.get("text")))


## Come il sito (`FS(lobbies, "constructed")`): i tavoli Draft e Sealed non si mostrano finché
## l'utente non preme "Show all tables"; poi si entra con "Join" come negli altri.
func test_limited_tables_hidden_by_default() -> void:
	var n := _now()
	n.show_tab("tables")
	assert_null(_row("player_c's Draft pod"), "nascosto: famiglia Constructed")
	assert_eq(n.hidden_text(), "1 limited table not shown")
	assert_true(n.show_all_button().is_visible_in_tree())
	assert_eq(n.tab_count("tables"), "3", "il conteggio è quello di tutti i tavoli")
	n.show_all_button().pressed.emit()
	var d := _row("player_c's Draft pod")
	assert_not_null(d)
	assert_eq(d.meta_text(), "Draft · Bo3 · 3/8 seated")
	assert_eq(d.action_button().text, "Join")
	assert_false(d.action_button().disabled, "Join attivo anche per i tavoli Limited")
	assert_eq(n.hidden_text(), "")
	d.action_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(services.size(), 1, "join del tavolo draft")
	# Solo tavoli Limited: il testo del sito per la famiglia vuota.
	lobby.tables = Fakes.tables_of([Fakes.fixture("lobbies_get.json")[0]])
	lobby.my_tables = Fakes.tables_of([])
	var p2 := _make()
	p2.now_panel().show_tab("tables")
	assert_eq(p2.now_panel().empty_text(), "No constructed tables open.")
	assert_eq(p2.now_panel().hidden_text(), "1 limited table not shown")


func _open_tables(ids: Array) -> Array[TableInfo]:
	var out: Array = []
	for id in ids:
		out.append({"id": id, "name": "%s's table" % id, "status": "waiting", "host_user_id": "h-" + id,
			"is_private": false, "visibility": "public", "gamesPerMatch": 1, "stakes": "casual",
			"config": {"format": "constructed", "formatId": "Pauper", "podSize": 2},
			"seats": [{"seat_number": 0, "user_id": "h-" + id, "username": id}]})
	return Fakes.tables_of(out)


func _paged_titles() -> Array:
	return _now().rows().filter(func(r: NowPanel.NowRow) -> bool: return r.key.begins_with("t-")) \
		.map(func(r: NowPanel.NowRow) -> String: return r.title_text())


## Fix finale (P1): pagine da 8 righe come il sito ("8 of 12 tables", "Show 4 more", "Show
## fewer"), che tornano alla prima quando cambia la ricerca.
func test_tables_paginate_like_site() -> void:
	var n := _now()
	n.pointer_inside = func() -> bool: return false
	n.show_tab("tables")
	var ids: Array = []
	for i in 12:
		ids.append("p%02d" % i)
	lobby.tables = _open_tables(ids)
	lobby.list_updated.emit("lobbies")
	assert_eq(_paged_titles().size(), 8)
	assert_eq(n.more_text(), "8 of 12 tables")
	assert_eq(n.more_button().text, "Show 4 more")
	assert_not_null(_row("player_a's practice table"), "\"Your table\" resta fuori dalle pagine")
	n.more_button().pressed.emit()
	assert_eq(_paged_titles().size(), 12)
	assert_eq(n.more_text(), "12 of 12 tables")
	assert_eq(n.more_button().text, "Show fewer")
	n.more_button().pressed.emit()
	assert_eq(_paged_titles().size(), 8)
	n.more_button().pressed.emit()
	n.search_edit().text_changed.emit("p0")
	assert_eq(_paged_titles().size(), 8, "una nuova ricerca torna alla prima pagina")
	assert_eq(n.more_text(), "8 of 10 tables")
	n.search_edit().text_changed.emit("p11")
	assert_eq(n.more_text(), "", "una pagina sola: niente riga")
	# Coda e Live: stessi testi del sito.
	n.search_edit().text_changed.emit("")
	n.show_tab("queue")
	assert_eq(n.more_text(), "", "7 in coda: una pagina")


## Fix finale (P1): con il puntatore sull'elenco le righe restano ferme; le nuove aspettano in
## "N new tables" con "Show", la sparita resta spenta ("Full"), così un clic su "Join" non cade
## sul tavolo arrivato sotto il cursore. Uscendo dall'elenco si aggiorna.
func test_rows_hold_still_under_pointer() -> void:
	var n := _now()
	var inside := [false]
	n.pointer_inside = func() -> bool: return inside[0]
	n.show_tab("tables")
	lobby.tables = _open_tables(["a", "b", "c"])
	lobby.list_updated.emit("lobbies")
	assert_eq(_paged_titles(), ["a's table", "b's table", "c's table"])
	inside[0] = true
	n._process(0.0)
	lobby.tables = _open_tables(["x", "y", "a", "c"])
	lobby.list_updated.emit("lobbies")
	assert_eq(_paged_titles(), ["a's table", "b's table", "c's table"], "righe ferme")
	assert_eq(n.waiting_text(), "2 new tables")
	var gone := _row("b's table")
	assert_eq(gone.action_button().text, "Full")
	assert_true(gone.action_button().disabled)
	assert_false(_row("a's table").action_button().disabled)
	# "Show": l'elenco nuovo, le righe nuove evidenziate.
	n.waiting_button().pressed.emit()
	assert_eq(_paged_titles(), ["x's table", "y's table", "a's table", "c's table"])
	assert_eq(n.waiting_text(), "")
	# Di nuovo fermo; un tavolo nuovo aspetta, poi il puntatore esce e l'elenco si aggiorna.
	lobby.tables = _open_tables(["z", "x", "y", "a", "c"])
	lobby.list_updated.emit("lobbies")
	assert_eq(n.waiting_text(), "1 new table")
	assert_eq(_paged_titles().size(), 4)
	inside[0] = false
	n._process(0.0)
	assert_eq(_paged_titles(), ["z's table", "x's table", "y's table", "a's table", "c's table"])
	assert_eq(n.waiting_text(), "")


## La riga delle righe nuove e quella delle pagine non scendono sotto gli 11 px.
func test_paging_rows_text_size() -> void:
	var n := _now()
	for c in [n.waiting_button(), n.more_button()]:
		assert_true((c as Button).get_theme_font_size("font_size") >= 11)


# --- draft in "Yours" (fase 4) ---

class YoursDraft extends Node:
	var resumed: Array = []
	var ref: Dictionary = {}
	func resume_from_lobby(lid: String) -> bool:
		resumed.append(lid)
		return true
	func pool_ref() -> Dictionary:
		return ref


class DraftShell extends Fakes.FakeShell:
	var drafts := 0
	var builds: Array = []
	func open_draft() -> void:
		drafts += 1
	func open_build(r: Dictionary) -> void:
		builds.append(r)


func test_yours_draft_in_corso() -> void:
	var running: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/draft/drafts_active_running.json"))
	lobby.active_drafts = running
	var sh := DraftShell.new()
	add_child_autofree(sh)
	play.shell = sh
	var d := YoursDraft.new()
	add_child_autofree(d)
	var n := _now()
	n.draft = d
	n.show_tab("yours")
	var r := _row(tr("Booster draft"))
	assert_not_null(r)
	assert_eq(r.action_button().text, tr("Rejoin"))
	assert_string_contains(r.meta_text(), "Pack 1 · pick 3")
	r.action_button().pressed.emit()
	await wait_process_frames(2)
	assert_eq(d.resumed, [running[0]["lobbyId"]])
	assert_eq(sh.drafts, 1)
	assert_true(n.tab_count("yours").to_int() >= 1)


func test_yours_build() -> void:
	var sh := DraftShell.new()
	add_child_autofree(sh)
	play.shell = sh
	var d := YoursDraft.new()
	d.ref = {"source": "sealed", "id": "L7"}
	add_child_autofree(d)
	var n := _now()
	n.draft = d
	n.show_tab("yours")
	var r := _row(tr("Sealed pool"))
	assert_not_null(r)
	assert_eq(r.action_button().text, tr("Build"))
	r.action_button().pressed.emit()
	assert_eq(sh.builds, [{"source": "sealed", "id": "L7"}])
