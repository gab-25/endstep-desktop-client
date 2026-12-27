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
