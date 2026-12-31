extends GutTest
## Schermata del draft: pacchetto, selezione e scelta, attesa, timer, annulla, "On the side",
## pod, fine (costruzione) e uscita. Il servizio `Draft` è finto.

const Fakes := preload("res://tests/helpers/play_fakes.gd")
const FIX := "res://tests/fixtures/draft/"
const DRAFT := "bd6622dd-a504-4fe9-ac9f-ae1d769470d7"


class FakeDraft extends Node:
	signal state_changed(state: Dictionary)
	signal pack_ready()
	signal idle_warning(seconds: int)
	signal completed(pool_ref: Dictionary)
	signal ended(message: String)
	signal seat_released(message: String)
	signal failed(message: String)
	var state: Dictionary = {}
	var on_side: Array[String] = []
	var selected := ""
	var picking := false
	var picks: Array = []
	var left := false
	var secs: Variant = null
	var undos := 0
	func is_active() -> bool:
		return not state.is_empty()
	func select(n: String) -> void:
		selected = n
	func pick(n: String) -> bool:
		if picking:
			return false
		picking = true
		picks.append(n)
		await (Engine.get_main_loop() as SceneTree).process_frame
		picking = false
		return true
	func undo() -> bool:
		undos += 1
		return true
	func leave() -> bool:
		left = true
		return true
	func move_to_side(card: String, on: bool) -> void:
		if on:
			on_side.append(card)
		else:
			on_side.erase(card)
	func seconds_left() -> Variant:
		return secs
	var ref: Dictionary = {}
	func pool_ref() -> Dictionary:
		return ref


class BuildShell extends Fakes.FakeShell:
	var screens: Array = []
	var builds: Array = []
	func show_screen(id: String) -> void:
		screens.append(id)
	func open_build(ref: Dictionary) -> void:
		builds.append(ref)


var draft: FakeDraft
var shell: BuildShell
var screen: DraftScreen


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _make(state: Dictionary) -> DraftScreen:
	draft = FakeDraft.new()
	draft.state = state
	add_child_autofree(draft)
	shell = BuildShell.new()
	add_child_autofree(shell)
	var s := DraftScreen.new()
	s.draft = draft
	s.shell = shell
	s.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(s.catalog)
	s.size = Vector2(1280, 720)
	add_child_autofree(s)
	screen = s
	return s


func _first() -> Dictionary:
	return LimitedCore.parse_state(_fx("draft_state_first"))


func test_mostra_pacchetto() -> void:
	var s := _make(_first())
	assert_eq(s.pack_names().size(), 14)
	assert_string_contains(s.header_text(), "Pack 1 · pick 1")
	assert_false(s.pick_button().visible and not s.pick_button().disabled, "niente selezione: Pick spento")


func test_selezione_e_pick() -> void:
	var s := _make(_first())
	s.click_card("Temporal Conqueror")
	assert_eq(draft.selected, "Temporal Conqueror")
	assert_eq(s.pick_button().text, tr("Pick %s") % "Temporal Conqueror")
	s.double_click_card("Temporal Conqueror")
	s.double_click_card("Temporal Conqueror")
	await wait_process_frames(2)
	assert_eq(draft.picks, ["Temporal Conqueror"])


func test_attesa() -> void:
	var st := _first()
	st["pack"] = []
	var s := _make(st)
	assert_eq(s.note_text(), tr("Waiting for your next pack"))
	assert_eq(s.pack_names(), [])


func test_timer() -> void:
	var s := _make(_first())
	draft.secs = 42
	s.tick()
	assert_eq(s.timer_text(), tr("%s left to pick") % "42s")
	draft.secs = 75
	s.tick()
	assert_eq(s.timer_text(), tr("%s left to pick") % "1:15")
	draft.secs = null
	s.tick()
	assert_eq(s.timer_text(), "")


func test_undo_visibile() -> void:
	var st := _first()
	st["canUndo"] = true
	var s := _make(st)
	assert_true(s.undo_button().visible)
	s.undo_button().pressed.emit()
	assert_eq(draft.undos, 1)
	st["canUndo"] = null
	draft.state = st
	draft.state_changed.emit(st)
	assert_false(s.undo_button().visible)


func test_lato() -> void:
	var st: Dictionary = LimitedCore.parse_state(_fx("draft_pick")["response"])
	var s := _make(st)
	var all: Array = []
	for k in s.picks_by_colour():
		all.append_array(s.picks_by_colour()[k])
	assert_has(all, "Temporal Conqueror")
	s.move_to_side("Temporal Conqueror", true)
	assert_eq(s.side_names(), ["Temporal Conqueror"])
	all = []
	for k in s.picks_by_colour():
		all.append_array(s.picks_by_colour()[k])
	assert_does_not_have(all, "Temporal Conqueror")
	s.move_to_side("Temporal Conqueror", false)
	assert_eq(s.side_names(), [])


func test_fine_apre_costruzione() -> void:
	var s := _make(_first())
	draft.completed.emit({"source": "draft", "id": DRAFT})
	assert_eq(s.note_text(), tr("Draft complete") + " · " + tr("Opening deck building…"))
	await wait_seconds(0.8)
	assert_eq(shell.builds, [{"source": "draft", "id": DRAFT}])


func test_lascia() -> void:
	var s := _make(_first())
	s.leave_draft()
	assert_true(s.leave_dialog().visible)
	s.leave_dialog().confirmed.emit()
	await wait_process_frames(2)
	assert_true(draft.left)
	assert_eq(shell.screens, ["play"])


func test_pod() -> void:
	var s := _make(_first())
	var lines := s.players_text()
	assert_eq(lines.size(), 8)
	assert_eq(lines[1], "Bot 1 · " + tr("Bot seat · picks at once"))
	assert_string_contains(s.table_title(), "8")


func test_errore_toast() -> void:
	_make(_first())
	draft.failed.emit("Failed to pick: can't reach Endstep.")
	assert_has(shell.toasts, ["Failed to pick: can't reach Endstep.", ""])


func test_before_leave_non_blocca() -> void:
	var s := _make(_first())
	s.before_leave()
	assert_true(draft.is_active(), "uscire dalla schermata non abbandona il draft")
	assert_false(draft.left)


func test_sessione_finita_apre_costruzione() -> void:
	var st: Dictionary = LimitedCore.parse_state(_fx("draft_pick_complete")["response"])
	var d := FakeDraft.new()
	d.state = st
	d.ref = {"source": "draft", "id": DRAFT}
	add_child_autofree(d)
	shell = BuildShell.new()
	add_child_autofree(shell)
	var s := DraftScreen.new()
	s.draft = d
	s.shell = shell
	s.catalog = Fakes.FakeCatalog.new()
	add_child_autofree(s.catalog)
	add_child_autofree(s)
	assert_eq(s.note_text(), tr("Draft complete") + " · " + tr("Opening deck building…"))
	await wait_seconds(0.8)
	assert_eq(shell.builds, [{"source": "draft", "id": DRAFT}])
