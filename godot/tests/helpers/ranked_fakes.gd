extends RefCounted
## Finti per la schermata Limited e la shell (progetto D).

const FIX := "res://tests/fixtures/ranked/"


static func fx(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


## `RankedDraft` finto: stato impostato dal test, azioni registrate in `calls`.
class FakeRanked extends Node:
	signal changed()
	signal failed(message: String)
	signal ready_check(check: Dictionary)
	signal ready_check_ended()
	signal open_requested(what: String, id: String)
	signal notice(text: String)
	var hub: Dictionary = {}
	var kind := ""
	var view := ""
	var busy := false
	var loaded := true
	var read_failed := false
	var last_error := ""
	var watching := false
	var calls: Array = []
	var cards: Dictionary = {}
	var run_drafts: Array = []
	var run_matches: Array = []
	var live := ""

	func set_hub(h: Dictionary) -> void:
		hub = h
		kind = RankedCore.page_state(h)
		view = RankedCore.page_view(h)
		loaded = true
		changed.emit()

	func set_watching(on: bool) -> void:
		watching = on

	func refresh() -> void:
		calls.append(["refresh"])

	func _act(c: Array) -> bool:
		if busy:
			return false
		calls.append(c)
		return true

	func join_pod(id: String) -> bool:
		return _act(["join_pod", id])

	func leave_pod() -> bool:
		return _act(["leave_pod"])

	func start_sealed(id: String) -> bool:
		return _act(["start_sealed", id])

	func confirm() -> bool:
		return _act(["confirm"])

	func find_match(r: Variant) -> bool:
		return _act(["find_match", r])

	func stop_looking() -> bool:
		return _act(["stop_looking"])

	func leave_run() -> bool:
		return _act(["leave_run"])

	func product_cards(id: String) -> Dictionary:
		calls.append(["product_cards", id])
		return cards

	func is_run_draft(lid: String) -> bool:
		return lid in run_drafts

	func is_run_match(mid: String) -> bool:
		return mid in run_matches

	func live_match_id() -> String:
		return live
