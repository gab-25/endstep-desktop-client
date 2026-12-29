extends GutTest

const PATH := "user://test_settings.cfg"
var s: Node


func before_each() -> void:
	DirAccess.remove_absolute(PATH)
	s = _make()


func after_each() -> void:
	DirAccess.remove_absolute(PATH)


func _make() -> Node:
	var n: Node = load("res://src/services/settings.gd").new()
	n.path = PATH
	n.load_file()
	add_child_autofree(n)
	return n


func test_defaults() -> void:
	assert_eq(s.get_value("sound", "enabled"), true)
	assert_eq(s.get_value("sound", "master"), 50)
	assert_eq(s.get_value("sound", "ui"), 40)
	assert_eq(s.get_value("sound", "game"), 60)
	assert_eq(s.get_value("sound", "music"), 15)
	assert_eq(s.get_value("visuals", "animation_speed"), 1.0)
	assert_eq(s.get_value("visuals", "effects"), "full")
	assert_eq(s.get_value("gameplay", "confirm_empty_attack"), false)
	var keys := {"pass": "Space", "pass_until_combat": "C", "pass_until_end_turn": "E",
		"pass_until_my_turn": "T", "pass_until_before_my_turn": "B", "pass_until_action": "R",
		"undo": "Ctrl+Z", "yield_to_stack": "F3", "yield_turn": "F4", "yield_always": "F6"}
	for k in keys:
		assert_eq(s.get_value("keys", k), keys[k], k)


func test_persists_and_reloads() -> void:
	s.set_value("sound", "master", 80)
	s.set_value("keys", "pass", "P")
	var s2 := _make()
	assert_eq(s2.get_value("sound", "master"), 80)
	assert_eq(s2.get_value("keys", "pass"), "P")
	assert_eq(s2.get_value("sound", "ui"), 40)


func test_changed_signal() -> void:
	watch_signals(s)
	s.set_value("visuals", "effects", "off")
	assert_signal_emitted_with_parameters(s, "changed", ["visuals", "effects"])
	assert_signal_emit_count(s, "changed", 1)
	s.set_value("visuals", "effects", "off")
	assert_signal_emit_count(s, "changed", 1)


func test_wrong_type_falls_back_to_default() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("sound", "master", "alto")
	cfg.save(PATH)
	assert_eq(_make().get_value("sound", "master"), 50)


func test_set_float_on_int_key_is_stored_as_int() -> void:
	s.set_value("sound", "master", 80.0)
	var v: Variant = s.get_value("sound", "master")
	assert_eq(v, 80)
	assert_eq(typeof(v), TYPE_INT)


func test_set_nonsense_is_rejected() -> void:
	watch_signals(s)
	s.set_value("sound", "master", "alto")
	assert_signal_not_emitted(s, "changed")
	assert_eq(s.get_value("sound", "master"), 50)


func test_ranges_are_restricted() -> void:
	s.set_value("sound", "master", 150)
	assert_eq(s.get_value("sound", "master"), 50)
	s.set_value("sound", "master", -1)
	assert_eq(s.get_value("sound", "master"), 50)
	s.set_value("visuals", "animation_speed", 3.0)
	assert_eq(s.get_value("visuals", "animation_speed"), 1.0)
	s.set_value("visuals", "animation_speed", 0.5)
	assert_eq(s.get_value("visuals", "animation_speed"), 0.5)
	s.set_value("visuals", "effects", "boh")
	assert_eq(s.get_value("visuals", "effects"), "full")


func test_corrupted_file_falls_back_to_defaults() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	f.store_string("[sound\nmaster = = =\n\"")
	f.close()
	var s2 := _make()
	assert_eq(s2.get_value("sound", "master"), 50)
	for e in get_errors():
		e.handled = true


## Elenco dei deck (Task 16): vista, ordinamento e cartelle chiuse, come il localStorage del sito.
func test_decks_section() -> void:
	assert_eq(s.get_value("decks", "by_folder"), true)
	assert_eq(s.get_value("decks", "sort"), "edited")
	assert_eq(s.get_value("decks", "view"), "grid")
	assert_eq(s.get_value("decks", "collapsed"), [])
	s.set_value("decks", "sort", "manual")
	s.set_value("decks", "view", "list")
	s.set_value("decks", "collapsed", ["f1", 3])
	var again := _make()
	assert_eq(again.get_value("decks", "sort"), "manual")
	assert_eq(again.get_value("decks", "view"), "list")
	assert_eq(again.get_value("decks", "collapsed"), ["f1"])
	s.set_value("decks", "sort", "boh")
	assert_eq(s.get_value("decks", "sort"), "edited")
