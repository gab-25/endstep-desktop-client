extends GutTest
## DecisionBar: decisioni proprie della barra (YES_NO, numeri, scelte, nome carta, modalità).
## Le richieste ricalcano quelle della mappa API ("Azioni di gioco e decisioni").

const BarScene := preload("res://scenes/game/decision_bar.tscn")

var bar: DecisionBar
var sent: Array = []


func before_each() -> void:
	sent = []
	bar = BarScene.instantiate()
	bar.send = func(a: Dictionary) -> bool:
		sent.append(a)
		return true
	add_child_autofree(bar)


func _p(d: Dictionary) -> PendingAction:
	return PendingAction.from_dict(d)


func test_yes_no_with_options_sends_original_value() -> void:
	var ok := bar.show_prompt(_p({"type": "YES_NO", "message": "Play or draw?",
		"stringOptions": ["Play first", "Draw first"], "promptVersion": 3}))
	assert_true(ok)
	assert_eq(bar.message_text(), "Play or draw?")
	assert_not_null(bar.button("Play first"), "le opzioni del server restano in inglese, come sul sito")
	bar.button("Draw first").pressed.emit()
	assert_eq(sent, [{"type": "YES", "stringValue": "Draw first"}])


func test_yes_no_plain() -> void:
	bar.show_prompt(_p({"type": "YES_NO", "message": "Pay {2}?", "sourceCardName": "Mana Leak"}))
	assert_eq(bar.sub_text(), "Mana Leak")
	bar.button("No").pressed.emit()
	bar.button("Yes").pressed.emit()
	assert_eq(sent, [{"type": "NO"}, {"type": "YES"}])


func test_number_bounds() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_NUMBER", "message": "Choose X", "min": 0, "max": 2}))
	assert_eq(bar.number_value(), 0)
	bar.step_number(-1)
	assert_eq(bar.number_value(), 0)
	bar.step_number(1)
	bar.step_number(1)
	bar.step_number(1)
	assert_eq(bar.number_value(), 2)
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_NUMBER", "numberValue": 2}])


## Come il sito: i limiti sono `minValue` e `maxValue`. Dal vivo (replay, "Announce X") lo stato
## porta ancora `min`/`max` della richiesta precedente, che non valgono per il numero.
func test_number_uses_min_value_and_max_value() -> void:
	assert_true(bar.show_prompt(_p({"type": "CHOOSE_NUMBER", "message": "Announce X", "min": 0, "max": 0,
		"minValue": 1, "maxValue": 1000000, "promptVersion": 247})))
	assert_eq(bar.number_value(), 1)
	bar.step_number(4)
	assert_eq(bar.number_value(), 5)
	bar.step_number(-10)
	assert_eq(bar.number_value(), 1)
	assert_true(bar.accepts(_p({"type": "CHOOSE_NUMBER", "minValue": 0, "maxValue": 3})), "maxValue basta")


func test_ability_sends_mode_index() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_ABILITY", "message": "Choose ability",
		"modeOptions": [{"index": 4, "description": "Draw a card"}, {"index": 7, "description": "Gain 2 life"}]}))
	bar.button("Gain 2 life").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_ABILITY", "numberValue": 7}])


func test_string_choices() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_TYPE", "message": "Choose a type", "stringOptions": ["Creature", "Land", "Elf"]}))
	assert_not_null(bar.button("Creature"))
	bar.button("Creature").pressed.emit()
	bar.show_prompt(_p({"type": "CHOOSE_COLOR", "message": "Color", "stringOptions": ["White", "Blue"]}))
	bar.button("Blue").pressed.emit()
	bar.show_prompt(_p({"type": "CHOOSE_MANA", "message": "Mana", "stringOptions": ["{G}"]}))
	bar.button("{G}").pressed.emit()
	assert_eq(sent, [
		{"type": "CHOOSE_TYPE", "stringValue": "Creature"},
		{"type": "CHOOSE_COLOR", "stringValue": "Blue"},
		{"type": "CHOOSE_MANA", "stringValue": "{G}"}])


func test_pile_sends_id_shows_label() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_PILE", "message": "Choose a pile",
		"piles": [{"id": "p1", "label": "Pila 1"}, {"id": "p2", "label": "Pila 2"}]}))
	bar.button("Pila 2").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_PILE", "stringValue": "p2"}])


func test_card_name_with_options_uses_buttons() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_CARD_NAME", "message": "Name", "stringOptions": ["Island", "Swamp"]}))
	bar.button("Swamp").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_CARD_NAME", "stringValue": "Swamp"}])


func test_card_name_autocomplete() -> void:
	var srv := FakeHttpServer.new()
	add_child_autofree(srv)
	srv.start()
	srv.set_route("/api/cards/autocomplete", 200, '{"data":["Bolt Bend","Lightning Bolt"]}',
		["Content-Type: application/json"])
	var api := ApiClient.new()
	api.base_url = srv.url()
	add_child_autofree(api)
	bar.api = api
	bar.show_prompt(_p({"type": "CHOOSE_CARD_NAME", "message": "Name a card"}))
	assert_true(bar.button("CONFIRM").disabled)
	# Digitazione veloce: una sola richiesta dopo il debounce.
	bar.type_name("b")
	bar.type_name("bo")
	bar.type_name("bol")
	assert_eq(srv.requests.size(), 0, "niente richieste prima del debounce")
	await wait_until(func(): return bar.suggestions().size() > 0, 3.0)
	assert_eq(bar.suggestions(), ["Bolt Bend", "Lightning Bolt"])
	assert_eq(srv.requests.size(), 1)
	assert_eq(srv.requests[0]["path"], "/api/cards/autocomplete?q=bol")
	bar.pick_suggestion(1)
	assert_false(bar.button("CONFIRM").disabled)
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_CARD_NAME", "stringValue": "Lightning Bolt"}])


func _mode_prompt(mn: int, mx: int, cancellable: bool) -> PendingAction:
	return _p({"type": "CHOOSE_MODE", "message": "Choose two", "min": mn, "max": mx, "cancellable": cancellable,
		"modeOptions": [{"index": 0, "description": "Mode A"}, {"index": 1, "description": "Mode B"},
			{"index": 2, "description": "Mode C"}]})


func test_mode_min_max() -> void:
	bar.show_prompt(_mode_prompt(1, 2, false))
	assert_true(bar.button("CONFIRM").disabled, "sotto il minimo")
	bar.button("Mode A").set_pressed(true)
	assert_false(bar.button("CONFIRM").disabled)
	bar.button("Mode C").set_pressed(true)
	bar.button("Mode B").set_pressed(true) # oltre il massimo: ignorato
	assert_eq(bar.selected_modes(), [0, 2])
	assert_false(bar.button("Mode B").button_pressed)
	assert_null(bar.button("Cancel"))
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_MODE", "orderedCards": [0, 2]}])


func test_mode_cancel() -> void:
	bar.show_prompt(_mode_prompt(2, 2, true))
	bar.button("Cancel").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_MODE", "orderedCards": [], "cancel": true}])


func test_unknown_type_returns_false() -> void:
	assert_false(bar.show_prompt(_p({"type": "ARRANGE_CARDS", "message": "x"})))
	assert_false(bar.show_prompt(null))


func test_mode_order_is_selection_order() -> void:
	bar.show_prompt(_mode_prompt(2, 3, false))
	bar.button("Mode C").set_pressed(true)
	bar.button("Mode A").set_pressed(true)
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_MODE", "orderedCards": [2, 0]}])


func test_mode_skip_when_min_zero() -> void:
	bar.show_prompt(_mode_prompt(0, 2, false))
	bar.button("Skip").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_MODE", "orderedCards": []}])


func test_mode_allow_repeat() -> void:
	var p := _mode_prompt(2, 3, false)
	p.raw["allowRepeat"] = true
	bar.show_prompt(p)
	var b: Button = bar.button("Mode B")
	b.pressed.emit()
	b.pressed.emit()
	b.pressed.emit()
	b.pressed.emit() # oltre il massimo
	assert_eq(bar.selected_modes(), [1, 1, 1])
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_MODE", "orderedCards": [1, 1, 1]}])


func test_ability_multi_when_max_above_one() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_ABILITY", "message": "Abilities", "min": 1, "max": 2,
		"modeOptions": [{"index": 3, "description": "X"}, {"index": 5, "description": "Y"}]}))
	bar.button("Y").set_pressed(true)
	bar.button("X").set_pressed(true)
	bar.button("CONFIRM").pressed.emit()
	assert_eq(sent, [{"type": "CHOOSE_ABILITY", "orderedCards": [5, 3]}])


func test_number_without_max_is_generic() -> void:
	assert_false(bar.show_prompt(_p({"type": "CHOOSE_NUMBER", "message": "How many?", "min": 0})))


func test_content_cleared_by_message_and_old_click_sends_nothing() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_TYPE", "message": "Type", "stringOptions": ["Elf"], "promptVersion": 1}))
	var old: Button = bar.button("Elf")
	bar.show_message("Priorità", "")
	bar.set_buttons([{"label": "PASS", "primary": true, "action": func() -> void: pass}])
	assert_null(bar.button("Elf"))
	old.pressed.emit()
	assert_eq(sent, [])


func test_old_widget_after_new_bar_prompt_sends_nothing() -> void:
	bar.show_prompt(_p({"type": "CHOOSE_TYPE", "message": "Type", "stringOptions": ["Elf"], "promptVersion": 1}))
	var old: Button = bar.button("Elf")
	bar.show_prompt(_p({"type": "CHOOSE_COLOR", "message": "Color", "stringOptions": ["Red"], "promptVersion": 2}))
	old.pressed.emit()
	assert_eq(sent, [])


func test_autocomplete_one_in_flight_and_stale_reply() -> void:
	var srv := FakeHttpServer.new()
	add_child_autofree(srv)
	srv.start()
	srv.set_route("/api/cards/autocomplete", 200, '{"data":["Old Card"]}', ["Content-Type: application/json"])
	srv.held["/api/cards/autocomplete"] = true
	var api := ApiClient.new()
	api.base_url = srv.url()
	add_child_autofree(api)
	bar.api = api
	bar.show_prompt(_p({"type": "CHOOSE_CARD_NAME", "message": "Name"}))
	bar.type_name("ol")
	await wait_until(func(): return srv.requests.size() == 1, 3.0)
	bar._fetch_suggestions() # una richiesta è già in volo
	await wait_seconds(0.2)
	assert_eq(srv.requests.size(), 1, "una sola richiesta in volo")
	# Nuova richiesta della barra: la risposta vecchia non deve comparire.
	bar.show_prompt(_p({"type": "CHOOSE_CARD_NAME", "message": "Name 2"}))
	bar.type_name("ne")
	# La richiesta 2 parte mentre la 1 è ancora trattenuta dal server.
	await wait_until(func(): return srv.requests.size() == 2, 3.0)
	assert_eq(srv.requests.size(), 2)
	assert_eq(srv.requests[1]["path"], "/api/cards/autocomplete?q=ne")
	srv.release("/api/cards/autocomplete")
	await wait_until(func(): return bar.suggestions().size() > 0, 3.0)
	assert_eq(bar.suggestions(), ["Old Card"], "solo la risposta della richiesta corrente")
	assert_eq(srv.requests.size(), 2)


func test_scroll_wheel() -> void:
	var opts: Array = []
	for i in 30:
		opts.append({"index": i, "description": "Mode %d" % i})
	bar.set_anchors_preset(Control.PRESET_TOP_LEFT)
	bar.position = Vector2(100, 100)
	bar.size = Vector2(700, 500)
	bar.show_prompt(_p({"type": "CHOOSE_MODE", "message": "Many", "min": 1, "max": 1, "modeOptions": opts}))
	await wait_process_frames(3)
	var sc: ScrollContainer = bar.find_child("Scroll", true, false)
	assert_lt(sc.size.y, sc.get_child(0).size.y, "contenuto più alto dell'area visibile")
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_DOWN
	ev.pressed = true
	ev.position = sc.get_global_rect().get_center()
	ev.global_position = ev.position
	get_viewport().push_input(ev)
	await wait_process_frames(2)
	assert_gt(sc.scroll_vertical, 0)
