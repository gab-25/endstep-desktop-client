class_name PlayScreen
extends Control
## Schermata Gioca (mockup lobby-deck-b7c2): a sinistra le schede "Find a match", "Open a table"
## (Task 14) e "Limited" (fase 4), a destra il pannello "What's happening now" (Task 14).
##
## Contratto con la Shell: `interest_lists()` dà gli elenchi di `Lobby` mostrati dalla scheda
## aperta ("Find a match" legge `GET /api/queue`, cioè l'elenco "queue": `formatOptions`,
## `lengthOptions`, `you`); a ogni cambio di scheda emette `interest_changed` e la Shell ridichiara
## l'interesse. `preselect_deck(deck_id)` ("Play with this deck" dell'editor, Task 17) spunta il
## formato del deck con quel deck e apre "Find a match".

signal interest_changed()

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const GREEN := Color("#7ee06a")
const RED := Color("#ff6a5a")
const DARK := Color("#1a1006")
const LINE := Color(1, 1, 1, 0.09)
const PANEL := Color(0.078, 0.059, 0.039, 0.72)
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const INTER := preload("res://assets/fonts/Inter.ttf")
## `staleTime` predefinita del sito (`appDefault`, 30 s): l'elenco dei deck si rilegge solo se
## è più vecchio.
const DECKS_STALE_SECS := 30.0
const TABS := ["find", "open", "limited"]
const TAB_LABELS := {"find": "Find a match", "open": "Open a table", "limited": "Limited"}

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `open_game` e `show_toast`.
var session: Node = null
var lobby: Node = null
var matchmaking: Node = null
var settings: Node = null
var decks: Node = null
var catalog: Node = null
var shell: Node = null
## Orologio in secondi epoch (come `Matchmaking`).
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()
## Partita contro il bot: `(deck: Dictionary) -> {match_id, error, resumed}`.
var start_bot: Callable = func(deck: Dictionary) -> Dictionary:
	var id: String = await BotMatch.start(deck)
	return {"match_id": id, "error": BotMatch.last_error, "resumed": BotMatch.resumed}
## Deck per "Play vs bot" quando l'elenco dei deck è vuoto: `() -> {decks: Array, created: bool}`,
## con i dizionari di `BotMatch.playable_decks`; `created` se è appena nato il deck di prova
## dell'ospite (l'unico caso in cui la partita parte senza una scelta dell'utente).
var practice_decks: Callable = func() -> Dictionary:
	var u: Variant = session.get("user") if session != null else null
	var guest := BotMatch.is_guest(u if u is Dictionary else {})
	var list: Array = await BotMatch.playable_decks(null, guest)
	return {"decks": list, "created": BotMatch.created_practice}

var _tab := "find"
var _tab_buttons: Dictionary = {}
var _pages: Dictionary = {}
var _find: FindMatchPanel


static func cinzel(weight: int = 700, spacing: int = 1) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = CINZEL
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	f.spacing_glyph = spacing
	return f


static func inter(weight: int = 600) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = INTER
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	return f


## Numero con le migliaia separate da virgole, come `toLocaleString("en-US")` del sito.
static func thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## Casella di spunta disegnata (quella del tema quasi non si vede sul fondo scuro).
static func check_icon(on: bool) -> Texture2D:
	var n := 18
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var border := GOLD if on else DIM
	for i in n:
		for j in n:
			var edge := i < 2 or j < 2 or i >= n - 2 or j >= n - 2
			if on:
				img.set_pixel(i, j, GOLD)
			elif edge:
				img.set_pixel(i, j, border)
	if on:
		# Segno di spunta: due tratti spessi.
		for t in range(0, 40):
			var f := t / 39.0
			var p: Vector2
			if f < 0.35:
				p = Vector2(4, 9).lerp(Vector2(7.5, 12.5), f / 0.35)
			else:
				p = Vector2(7.5, 12.5).lerp(Vector2(14, 5), (f - 0.35) / 0.65)
			for dx: int in [-1, 0, 1]:
				for dy: int in [-1, 0, 1]:
					var x := int(roundf(p.x)) + dx
					var y := int(roundf(p.y)) + dy
					if absi(dx) + absi(dy) <= 1 and x >= 0 and y >= 0 and x < n and y < n:
						img.set_pixel(x, y, DARK)
	return ImageTexture.create_from_image(img)


static func panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 14
	sb.shadow_offset = Vector2(0, 6)
	return sb


func _ready() -> void:
	session = _autoload(session, "Session")
	lobby = _autoload(lobby, "Lobby")
	matchmaking = _autoload(matchmaking, "Matchmaking")
	settings = _autoload(settings, "Settings")
	decks = _autoload(decks, "Decks")
	catalog = _autoload(catalog, "CardCatalog")
	_build()
	if decks != null and decks.has_method("load_list"):
		var age: float = decks.list_age() if decks.has_method("list_age") else INF
		if age > DECKS_STALE_SECS:
			decks.load_list()


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	margin.add_child(row)

	# Sinistra: schede.
	var left := PanelContainer.new()
	left.add_theme_stylebox_override("panel", panel_style())
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.25
	row.add_child(left)
	var lbox := VBoxContainer.new()
	lbox.add_theme_constant_override("separation", 0)
	left.add_child(lbox)
	lbox.add_child(_tab_bar())
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 20 if side in ["left", "right"] else 18)
	lbox.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_find = FindMatchPanel.new(self)
	_find.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_find.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(_find)
	_pages["find"] = scroll
	_pages["open"] = _later(tr("Open a table"))
	body.add_child(_pages["open"])
	_pages["limited"] = _later(tr("Limited"))
	body.add_child(_pages["limited"])

	# Destra: "What's happening now" (Task 14).
	var right := PanelContainer.new()
	right.add_theme_stylebox_override("panel", panel_style())
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	row.add_child(right)
	var rbox := VBoxContainer.new()
	rbox.alignment = BoxContainer.ALIGNMENT_CENTER
	rbox.add_theme_constant_override("separation", 10)
	right.add_child(rbox)
	var rt := Label.new()
	rt.text = tr("What's happening now")
	rt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rt.add_theme_font_override("font", cinzel(700, 1))
	rt.add_theme_font_size_override("font_size", 18)
	rt.add_theme_color_override("font_color", GOLD2)
	rbox.add_child(rt)
	var rs := Label.new()
	rs.text = tr("Coming in a later update")
	rs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rs.add_theme_font_size_override("font_size", 14)
	rs.add_theme_color_override("font_color", DIM)
	rbox.add_child(rs)
	_apply_tab()


func _tab_bar() -> Control:
	var bar := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = LINE
	sb.border_width_bottom = 1
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	bar.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	bar.add_child(row)
	for id in TABS:
		var b := Button.new()
		b.text = tr(TAB_LABELS[id])
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", inter(600))
		b.add_theme_font_size_override("font_size", 15)
		b.pressed.connect(show_tab.bind(id))
		_tab_buttons[id] = b
		row.add_child(b)
	return bar


func _tab_style(on: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = GOLD if on else Color(0, 0, 0, 0)
	sb.border_width_bottom = 2
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 11
	return sb


func _later(title: String) -> Control:
	var c := CenterContainer.new()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	c.add_child(box)
	var t := Label.new()
	t.text = title
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.add_theme_font_override("font", cinzel(700, 1))
	t.add_theme_font_size_override("font_size", 18)
	t.add_theme_color_override("font_color", GOLD2)
	box.add_child(t)
	var s := Label.new()
	s.text = tr("Coming in a later update")
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.add_theme_font_size_override("font_size", 14)
	s.add_theme_color_override("font_color", DIM)
	box.add_child(s)
	return c


## Apre la scheda `id` ("find", "open", "limited").
func show_tab(id: String) -> void:
	if not (id in TABS) or id == _tab:
		return
	_tab = id
	_apply_tab()
	interest_changed.emit()


func current_tab() -> String:
	return _tab


func _apply_tab() -> void:
	for id in TABS:
		_pages[id].visible = id == _tab
		var b: Button = _tab_buttons[id]
		var on: bool = id == _tab
		for s in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(s, _tab_style(on))
		b.add_theme_color_override("font_color", GOLD2 if on else DIM)
		b.add_theme_color_override("font_hover_color", GOLD2 if on else INK)
		b.add_theme_color_override("font_pressed_color", GOLD2)


## Elenchi di `Lobby` mostrati dalla scheda aperta (contratto della Shell).
func interest_lists() -> Array:
	return ["queue"] if _tab == "find" else []


func find_panel() -> FindMatchPanel:
	return _find


## "Play with this deck" (editor, Task 17): spunta il formato del deck con quel deck.
func preselect_deck(deck_id: String) -> void:
	show_tab("find")
	_find.preselect(deck_id)


func before_leave() -> void:
	_find.close_popups()
