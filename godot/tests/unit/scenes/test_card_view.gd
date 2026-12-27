extends GutTest

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var back: Texture2D = CardCatalog._make_tex(Color.BLUE, Color.WHITE)
	var real: Texture2D = CardCatalog._make_tex(Color.GREEN, Color.WHITE)
	var ready_names: Dictionary = {}
	func texture(n: String, _s: String = "normal") -> Texture2D:
		return real if ready_names.has(n) else ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return back
	func info(_n: String) -> Dictionary:
		return {}


var cat: FakeCatalog


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)


func _make(d: Dictionary) -> CardView:
	var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
	v.catalog = cat
	add_child_autofree(v)
	v.bind(Card.from_dict(d))
	return v


func test_bind_hidden_shows_back() -> void:
	var v := _make({"id": 1, "name": "Hidden card"})
	assert_eq(v._art.texture, cat.back)
	assert_false(v._name_label.visible)
	watch_signals(v)
	v._on_mouse_entered()
	assert_signal_not_emitted(v, "hovered")
	assert_eq(v.scale, Vector2.ONE)


func test_highlight_colors() -> void:
	var v := _make({"id": 1, "name": "Bear"})
	v.highlight = "playable"
	assert_eq(v.highlight_color(), Color("#7ee06a"))
	v.highlight = "attacking"
	assert_eq(v.highlight_color(), Color("#ff6a5a"))
	v.highlight = "target"
	assert_eq(v.highlight_color(), Color("#5fb4ff"))
	v.highlight = ""
	assert_eq(v.highlight_color().a, 0.0)


func test_tapped_rotation() -> void:
	var v := _make({"id": 1, "name": "Bear", "tapped": true})
	assert_eq(v.rotation_degrees, 90.0)
	assert_eq(v.pivot_offset, v.size / 2.0)
	v.bind(Card.from_dict({"id": 1, "name": "Bear"}))
	assert_eq(v.rotation_degrees, 0.0)


func test_placeholder_shows_name_when_no_texture() -> void:
	var v := _make({"id": 2, "name": "Llanowar Elves", "manaCost": "{G}"})
	assert_true(v._name_label.visible)
	assert_eq(v._name_label.text, "Llanowar Elves")
	assert_eq(v._cost_label.text, "{G}")
	cat.ready_names["Llanowar Elves"] = true
	cat.texture_ready.emit("Llanowar Elves", "normal")
	assert_eq(v._art.texture, cat.real)
	assert_false(v._name_label.visible)


func test_click_signal() -> void:
	var v := _make({"id": 42, "name": "Bear"})
	watch_signals(v)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	v._on_gui_input(ev)
	assert_signal_emitted_with_parameters(v, "clicked", [42, MOUSE_BUTTON_RIGHT])


func test_creature_pt_damage_counters() -> void:
	var v := _make({"id": 3, "name": "Bear", "types": ["Creature"], "power": 2, "toughness": 3, "damage": 1, "counters": {"+1/+1": 2}})
	assert_true(v._pt_panel.visible)
	assert_eq(v._pt_label.text, "2/3 -1")
	assert_eq(v._counters.get_child_count(), 1)
	var land := _make({"id": 4, "name": "Forest", "types": ["Land"]})
	assert_false(land._pt_panel.visible)


func test_preview_hides_on_null() -> void:
	var p: CardPreview = load("res://scenes/game/card_preview.tscn").instantiate()
	p.catalog = cat
	add_child_autofree(p)
	p.show_card(Card.from_dict({"id": 1, "name": "Bear", "oracleText": "Testo"}))
	assert_true(p.visible)
	assert_eq(p._text.text, "Testo")
	p.show_card(null)
	assert_false(p.visible)
