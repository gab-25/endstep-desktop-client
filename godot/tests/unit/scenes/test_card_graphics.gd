extends GutTest
## Grafica delle carte: anteprima (immagine o testo, posizione), campo che si adatta al numero
## di permanenti, angoli arrotondati, ombra e mipmap.

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var back: Texture2D = CardCatalog._make_tex(Color.BLUE, Color.WHITE)
	var large: Texture2D = CardCatalog._make_tex(Color.GREEN, Color.WHITE)
	var normal: Texture2D = CardCatalog._make_tex(Color.YELLOW, Color.WHITE)
	var ready_large: Dictionary = {}
	var ready_normal: Dictionary = {}
	func texture(n: String, s: String = "normal") -> Texture2D:
		if s == "large":
			return large if ready_large.has(n) else ph
		return normal if ready_normal.has(n) else ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return back
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


class FakeFeed:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		state_changed.emit(state)
		prompt = state.pending_action
		prompt_changed.emit(prompt)


var cat: FakeCatalog


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)


func _preview() -> CardPreview:
	var p: CardPreview = load("res://scenes/game/card_preview.tscn").instantiate()
	p.catalog = cat
	add_child_autofree(p)
	p.fit_to(Rect2(0, 0, 320, 320 / CardPreview.ASPECT))
	return p


# --- anteprima --------------------------------------------------------------------------------

func test_preview_image_only_when_available() -> void:
	cat.ready_large["Avenging Hunter"] = true
	var p := _preview()
	p.show_card(Card.from_dict({"id": 1, "name": "Avenging Hunter", "oracleText": "Testo"}))
	assert_eq(p.mode(), "image")
	assert_eq(p._art.texture, cat.large, "la large")
	assert_true(p._art.visible)
	assert_false(p._text_panel.visible, "niente riquadro di testo sotto l'immagine")


func test_preview_uses_normal_while_large_loads() -> void:
	cat.ready_normal["Avenging Hunter"] = true
	var p := _preview()
	p.show_card(Card.from_dict({"id": 1, "name": "Avenging Hunter"}))
	assert_eq(p.mode(), "image")
	assert_eq(p._art.texture, cat.normal)
	cat.ready_large["Avenging Hunter"] = true
	cat.texture_ready.emit("Avenging Hunter", "large")
	assert_eq(p._art.texture, cat.large)


func test_preview_text_fallback_without_image() -> void:
	var p := _preview()
	p.show_card(Card.from_dict({"id": 1, "name": "Avenging Hunter", "oracleText": "Testo"}))
	assert_eq(p.mode(), "text")
	assert_false(p._art.visible)
	assert_true(p._text_panel.visible)
	assert_eq(p._text.text, "Testo")
	cat.ready_large["Avenging Hunter"] = true
	cat.texture_ready.emit("Avenging Hunter", "large")
	assert_eq(p.mode(), "image", "l'immagine arrivata sostituisce il testo")


func test_preview_title_fits_without_breaking_words() -> void:
	var p := _preview()
	var long_name := "Asmoranomardicadaistinaculdacar, the Unpronounceable"
	p.show_card(Card.from_dict({"id": 1, "name": "Avenging Hunter"}))
	assert_lte(p.title_font_size(), 24, "titolo di misura normale, non 40")
	var font: Font = p._name.get_theme_font("font")
	var w := font.get_string_size("Avenging Hunter", HORIZONTAL_ALIGNMENT_LEFT, -1, p.title_font_size()).x
	assert_lt(w, 320.0, "il nome corto sta su una riga")
	p.show_card(Card.from_dict({"id": 2, "name": long_name}))
	assert_lt(p.title_font_size(), CardPreview.TITLE_MAX, "il nome lungo riduce il titolo")
	assert_eq(p._name.autowrap_mode, TextServer.AUTOWRAP_WORD, "a capo solo tra le parole")


# --- posizione dell'anteprima sul tavolo ------------------------------------------------------

func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false}
	d.merge(extra, true)
	return d


func _state(bf1: Array, n_players := 2) -> Dictionary:
	var players: Array = []
	for i in n_players:
		players.append({"id": str(i), "name": "P%d" % i, "life": 20, "librarySize": 40, "handSize": 0,
			"hand": [], "battlefield": bf1 if i == 1 else [], "graveyard": [], "exile": []})
	return {"gameId": "g", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 3, "sequenceNumber": 1,
		"players": players, "stack": [], "pendingAction": null}


func _table() -> Table:
	var t: Table = load("res://scenes/game/table.tscn").instantiate()
	t.catalog = cat
	_viewport().add_child(t)
	return t


## Finestra di prova 1600×900: il tavolo a tutta finestra come in GameScreen.
func _viewport() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = Vector2i(1600, 900)
	add_child_autofree(vp)
	return vp


func test_preview_avoids_huds_chat_and_decision_bar() -> void:
	cat.ready_large["Avenging Hunter"] = true
	var table := _table()
	var feed := FakeFeed.new()
	add_child_autofree(feed)
	feed.local_seat = 1
	table.set_feed(feed)
	var bf: Array = []
	for i in 6:
		bf.append(_card(10 + i, "Avenging Hunter"))
	feed.push(_state(bf))
	# Il pulsante della chat come in GameScreen (in basso a sinistra, 190 px dal fondo).
	var chat := Button.new()
	chat.text = "Chat"
	chat.position = Vector2(24, table.size.y - 190 - 40)
	chat.size = Vector2(300, 40)
	add_child_autofree(chat)
	table.preview_obstacles = [chat]
	# Una barra delle decisioni nel suo ancoraggio.
	var bar := PanelContainer.new()
	bar.custom_minimum_size = Vector2(400, 120)
	table.decision_anchor().add_child(bar)
	await get_tree().process_frame
	await get_tree().process_frame
	for id in [10, 15]:
		var v := table.view_for(id)
		v.hovered.emit(id, true)
		var r := table.preview_rect()
		assert_gt(r.size.x, table.size.x * 0.18, "anteprima grande (circa 300 px a 1600)")
		assert_almost_eq(r.size.x / r.size.y, CardPreview.ASPECT, 0.01)
		for c: Control in [chat, bar, table.hud_root("top"), table.hud_root("bottom")]:
			assert_false(r.intersects(c.get_global_rect()), "nessuna sovrapposizione con %s" % c.name)
		assert_false(r.intersects(v.global_bounds()), "non copre la carta indicata")
		assert_true(Rect2(Vector2.ZERO, table.size).encloses(r), "dentro il tavolo %s" % r)
		v.hovered.emit(id, false)


func test_preview_avoids_chat_in_game_screen() -> void:
	cat.ready_large["Avenging Hunter"] = true
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.catalog = cat
	screen.match_id = "m1"
	_viewport().add_child(screen)
	var feed := FakeFeed.new()
	feed.local_seat = 1
	add_child_autofree(feed)
	screen.open_feed(feed)
	feed.push(_state([_card(10, "Avenging Hunter")]))
	await get_tree().process_frame
	await get_tree().process_frame
	for open in [false, true]:
		screen.chat().set_open(open)
		await get_tree().process_frame
		screen.table().view_for(10).hovered.emit(10, true)
		var r := screen.table().preview_rect()
		assert_gt(r.size.x, 150.0)
		assert_false(r.intersects(screen.chat().get_global_rect()), "chat aperta=%s" % open)
	screen.chat().set_open(false)
	await get_tree().process_frame
	await get_tree().process_frame


# --- campo di battaglia -----------------------------------------------------------------------

func _area_heights(n: int) -> float:
	var area := PlayerArea.new()
	area.size = Vector2(920, 330)
	add_child_autofree(area)
	var views: Array = []
	for i in n:
		var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
		v.catalog = cat
		add_child_autofree(v)
		v.bind(Card.from_dict(_card(i + 1, "Bear")))
		views.append(v)
	area.set_cards(views)
	return (views[0] as CardView).scale.y * CardView.DEFAULT_SIZE.y


func test_battlefield_cards_big_when_few_and_shrink_when_many() -> void:
	var few := _area_heights(3)
	assert_gt(few, 330.0 * 0.45, "poche carte: grandi (prima erano il 42% dell'area)")
	var prev := few
	for n in [6, 9, 12, 16]:
		var h := _area_heights(n)
		assert_lte(h, prev + 0.01, "%d carte non più grandi di meno carte" % n)
		prev = h
	assert_lt(prev, few * 0.75, "a file piene le carte si riducono")


# --- finitura ---------------------------------------------------------------------------------

func test_card_view_rounded_shadow_and_mipmap_filter() -> void:
	var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
	v.catalog = cat
	add_child_autofree(v)
	v.bind(Card.from_dict(_card(1, "Bear")))
	assert_eq(v._art.texture_filter, CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS)
	var m := v._art.material as ShaderMaterial
	assert_not_null(m, "angoli arrotondati via shader")
	assert_almost_eq(float(m.get_shader_parameter("radius")), 0.045, 0.001)
	var sb := v._shadow.get_theme_stylebox("panel") as StyleBoxFlat
	assert_gt(sb.shadow_size, 0, "ombra sotto la carta")
	assert_almost_eq(float(sb.corner_radius_top_left), v.size.x * 0.045, 1.0)
	var ring := v._ring(Color("#7ee06a"), 3.0, 2)
	assert_gt(ring.corner_radius_top_left, 0, "l'alone segue gli angoli arrotondati")


func test_card_texture_has_mipmaps() -> void:
	var img := Image.create(488, 680, false, Image.FORMAT_RGB8)
	var t := CardCatalog.card_texture(img)
	assert_true(img.has_mipmaps())
	assert_eq(t.get_width(), 488)
