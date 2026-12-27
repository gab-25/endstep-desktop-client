extends GutTest

const PATH := "user://test_sfx_settings.cfg"
const IDS := ["draw", "land", "cast", "resolve", "attack", "block", "damage", "life_loss",
	"life_gain", "counter", "shuffle", "reveal", "tap", "turn_start", "your_priority",
	"win", "lose", "click", "hover"]
var settings: Node
var sfx: Node


func before_each() -> void:
	DirAccess.remove_absolute(PATH)
	settings = load("res://src/services/settings.gd").new()
	settings.path = PATH
	add_child_autofree(settings)
	sfx = load("res://src/services/sfx.gd").new()
	sfx.settings = settings
	add_child_autofree(sfx)


func after_each() -> void:
	for b in ["Master", "UI", "Game", "Music"]:
		var i := AudioServer.get_bus_index(b)
		if i != -1:
			AudioServer.set_bus_mute(i, false)
			AudioServer.set_bus_volume_db(i, 0.0)
	DirAccess.remove_absolute(PATH)


func test_all_ids_have_a_stream() -> void:
	for id in IDS:
		assert_true(sfx._streams.has(id), id)


func test_known_id_plays() -> void:
	sfx.play("click")
	assert_eq(sfx._players[0].stream, sfx._streams["click"])
	assert_eq(sfx._players[0].bus, &"UI")


func test_unknown_sfx_is_ignored() -> void:
	sfx.play("non_esiste")
	for p in sfx._players:
		assert_null(p.stream)


func test_bus_volume_follows_settings() -> void:
	var idx := AudioServer.get_bus_index("Master")
	settings.set_value("sound", "master", 0)
	assert_true(AudioServer.is_bus_mute(idx) or AudioServer.get_bus_volume_db(idx) <= -80.0)
	settings.set_value("sound", "master", 50)
	assert_almost_eq(AudioServer.get_bus_volume_db(idx), -6.02, 0.1)
	settings.set_value("sound", "master", 100)
	assert_false(AudioServer.is_bus_mute(idx))
	assert_almost_eq(AudioServer.get_bus_volume_db(idx), 0.0, 0.01)
	settings.set_value("sound", "enabled", false)
	assert_true(AudioServer.is_bus_mute(idx))
	for b in ["UI", "Game", "Music"]:
		assert_ne(AudioServer.get_bus_index(b), -1, b)
