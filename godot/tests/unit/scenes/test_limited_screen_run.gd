extends GutTest
## Schermata Limited, la run: draft, costruzione, ricerca con la banda di rating, partita,
## tessere delle partite, uscita, scadenza e run recenti.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const R := preload("res://tests/helpers/ranked_fakes.gd")
const NOW := 1798804800000


class RunShell extends Fakes.FakeShell:
	var shown := ""
	var calls: Array = []
	func show_screen(id: String) -> void:
		shown = id
	func open_draft() -> void:
		calls.append(["open_draft"])
	func open_build(ref: Dictionary) -> void:
		calls.append(["open_build", ref])
	func open_game(id: String) -> void:
		calls.append(["open_game", id])


var ranked: R.FakeRanked
var shell: RunShell
var now := NOW


func before_each() -> void:
	now = NOW
	ranked = R.FakeRanked.new()
	add_child_autofree(ranked)
	shell = RunShell.new()
	add_child_autofree(shell)


func _make(hub: Variant) -> LimitedScreen:
	ranked.set_hub(R.fx(hub) if hub is String else hub)
	var s := LimitedScreen.new()
	s.ranked = ranked
	s.shell = shell
	s.clock = func() -> int: return now
	s.size = Vector2(1280, 800)
	add_child_autofree(s)
	return s


func _frame(hub: Variant) -> RankedFrame:
	var s := _make(hub)
	assert_eq(s.frames().size(), 1)
	return s.frames()[0]


func test_draft_in_corso() -> void:
	var f := _frame("hub_run_drafting_bundle")
	assert_eq(f.caption_text(), "Your run · Draft")
	assert_string_contains(f.status_text(), "Drafting now")
	assert_string_contains(f.status_text(), "Your pod of eight is picking. Each pick has a 75-second clock.")
	assert_eq(f.tiles_title(), "Your run")
	assert_eq(f.footer_text(), "Quitting the draft ends the run, prices its matches like leaving, and can hold you out of the pod queue for a while.")
	assert_eq(f.action_text(), "Back to the draft")
	f.action_button().pressed.emit()
	assert_eq(shell.calls, [["open_draft"]])


func test_costruzione() -> void:
	var f := _frame("hub_run_building_bundle")
	assert_string_contains(f.status_text(), "Build your deck")
	assert_string_contains(f.status_text(), "Take as long as you need.")
	assert_true("Build your deck" in f.tile_texts())
	assert_true("From your pool, no time limit" in f.tile_texts())
	f.action_button().pressed.emit()
	assert_eq(shell.calls, [["open_build", {"source": "run"}]])


func test_cerca_partita() -> void:
	var f := _frame("hub_run_ready_bundle")
	assert_string_contains(f.status_text(), "One match played.")
	assert_string_contains(f.status_text(), "Two left to play.")
	assert_eq(f.action_text(), "Find a match")
	assert_string_contains(f.note_text(), "Anyone with a Vintage Cube run open, closest rating first.")
	f.range_picker().select(200)
	assert_string_contains(f.note_text(), "Only players within 200 of your Limited rating.")
	f.action_button().pressed.emit()
	f.range_picker().select(null)
	ranked.busy = false
	f.action_button().pressed.emit()
	assert_eq(ranked.calls, [["find_match", 200], ["find_match", null]])


func test_banda_fuori_intervallo() -> void:
	var f := _frame("hub_run_ready_bundle")
	f.range_picker().set_custom("5")
	assert_false(f.range_picker().valid())
	assert_true(f.action_button().disabled)
	f.range_picker().set_custom("300")
	assert_true(f.range_picker().valid())
	assert_eq(f.range_picker().value(), 300)
	assert_false(f.action_button().disabled)


func test_banda_resta_dopo_la_rilettura() -> void:
	var f := _frame("hub_run_ready_bundle")
	f.range_picker().select(400)
	ranked.changed.emit()
	assert_eq(f.range_picker().value(), 400)


func test_in_ricerca() -> void:
	var f := _frame("hub_run_looking_bundle")
	assert_string_contains(f.status_text(), "Looking for an opponent")
	assert_eq(f.secondary_button().text, "Stop looking")
	f.secondary_button().pressed.emit()
	assert_eq(ranked.calls, [["stop_looking"]])
	assert_true("Looking" in f.tile_texts())
	assert_true("Within ±200 of your rating" in f.tile_texts())


func test_avversario_trovato() -> void:
	var f := _frame("hub_run_match_ready_bundle")
	assert_string_contains(f.status_text(), "Opponent found")
	assert_eq(f.action_text(), "I’m ready")
	assert_string_contains(f.note_text(), "If you don’t confirm in time, you stop looking. It costs nothing.")
	f.action_button().pressed.emit()
	assert_eq(ranked.calls, [["confirm"]])
	assert_true(f.secondary_button().visible)
	assert_true("Opponent found" in f.tile_texts())


func test_partita_in_corso() -> void:
	ranked.live = "m-1111"
	var f := _frame("hub_run_playing_bundle")
	assert_string_contains(f.status_text(), "Match 2 is on.")
	assert_string_contains(f.status_text(), "Against Opponent.")
	assert_eq(f.action_text(), "Return to the match")
	assert_eq(f.footer_text(), "A match in progress always finishes, even past the deadline or if you leave the run.")
	f.action_button().pressed.emit()
	assert_eq(shell.calls, [["open_game", "m-1111"]])


func test_partita_non_ancora_risolta() -> void:
	ranked.live = ""
	var f := _frame("hub_run_playing_dbid_bundle")
	assert_eq(f.action_text(), "")


func test_chiusura_dopo_la_partita() -> void:
	var h := R.fx("hub_run_playing_bundle")
	h["run"]["pendingClose"] = true
	var f := _frame(h)
	assert_string_contains(f.status_text(), "This run ends after this match.")
	assert_false(f.leave_button().visible)


func test_tessere_delle_partite() -> void:
	var f := _frame("hub_run_ready_bundle")
	var t := f.tile_texts()
	assert_eq(f.tiles_title(), "Your matches")
	assert_true("Match 1" in t)
	assert_true("Won" in t)
	assert_true("against Opponent" in t)
	assert_true("Up next" in t)
	assert_true("Starts when you find a match" in t)
	assert_true("Not played" in t)
	assert_true("After match 2" in t)


func test_run_senza_slot() -> void:
	var h := R.fx("hub_run_ready_bundle")
	h["run"].erase("slots")
	var f := _frame(h)
	var t := f.tile_texts()
	assert_eq(t.count("Up next"), 1)
	assert_eq(t.count("Not played"), 2)
	assert_string_contains(f.status_text(), "No matches played yet.")


func test_uscita() -> void:
	var h := R.fx("hub_run_ready_bundle")
	h["run"]["leaveCostNow"] = -12
	var f := _frame(h)
	assert_eq(f.leave_text(), "Leaving now costs 12 rating")
	assert_eq(f.leave_button().text, "Leave run")
	f.leave_button().pressed.emit()
	var d := f.leave_dialog()
	assert_eq(d.title, "Leave this run?")
	assert_string_contains(d.dialog_text, "Leaving now costs 12 rating")
	assert_eq(d.ok_button_text, "Leave run")
	assert_eq(d.cancel_button_text, "Keep playing")
	d.confirmed.emit()
	assert_eq(ranked.calls, [["leave_run"]])


func test_uscita_costo_da_decidere() -> void:
	var h := R.fx("hub_run_ready_bundle")
	h["leaveCostUndecided"] = true
	var f := _frame(h)
	assert_eq(f.leave_text(), "")
	f.leave_button().pressed.emit()
	assert_string_contains(f.leave_dialog().dialog_text, "How leaving is rated has not been decided yet.")


func test_uscita_nascosta() -> void:
	var f := _frame("hub_run_drafting_bundle")
	assert_false(f.leave_button().visible)


func test_run_recenti() -> void:
	var s := _make("hub_recent_bundle")
	var rows := s.recent_rows()
	assert_eq(rows.size(), 2)
	assert_eq(rows[0], ["Vintage Cube", "Draft", "2–1", "1,506 → 1,520", "+14"])
	assert_eq(rows[1][2], "Did not count")
	assert_eq(rows[1][4], "")
	var g := _make("hub_guest")
	assert_eq(g.recent_rows(), [])


func test_scadenza() -> void:
	var f := _frame("hub_run_ready_bundle")
	assert_true(f.deadline_text().begins_with("Play your matches by "))
	assert_string_contains(f.deadline_text(), "Jan 8")
	assert_string_contains(f.footer_text(), "Matches not played by then cost the same as leaving.")
	var l := _frame("hub_run_looking_bundle")
	assert_string_contains(l.footer_text(), "While you are looking or playing, that can stretch by up to twelve hours.")
