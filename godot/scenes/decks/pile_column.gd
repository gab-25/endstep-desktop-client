class_name PileColumn
extends Control
## Una pila dell'editor dei deck (mockup b7c2): intestazione "LANDS 10" e carte sovrapposte, con
## le copie in un tondo oro. Al passaggio del mouse la carta sotto il cursore sale sopra le altre
## e mostra − ("One fewer") e + ("One more"). Le carte si trascinano (una copia) verso la
## sideboard o un'altra pila; lasciata qui, una carta della sideboard torna nel main. Tra due pile
## del main non cambia nulla: i raggruppamenti sono automatici.
##
## Con `heading` false e una carta sola è la tessera della vista "Gallery".

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const DARK := Color("#1a1006")
const HEAD_H := 24.0
## Parte visibile di una carta coperta dalla successiva, in proporzione alla larghezza (il
## `margin-bottom: -118%` del mockup).
const STRIP := 0.22
const RATIO := 88.0 / 63.0
const DRAG_KIND := "deck_card"
## Zona di una carta trascinata dalla ricerca (Task 18): lasciata su una zona, se ne aggiunge una.
const SEARCH_ZONE := "search"

## Tasto destro su una carta (Task 18): il menu della carta nel deck.
signal menu_requested(card_name: String, zone: String, at: Vector2)

var key := ""
var label := ""
var zone := "main"
var cards: Array[DeckCard] = []
var card_w := 128.0
var heading := true
## Chi riceve le modifiche (`add`, `remove`, `move`).
var draft: DeckDraft = null
## Callable(DeckCard) -> Texture2D o null (immagine non ancora pronta): la stampa scelta della
## carta, se c'è, altrimenti l'immagine predefinita del nome.
var texture_of: Callable

var _hover := -1
var _slots: Array = []
var _minus: Button
var _plus: Button
var _font_b: FontVariation
var _font: FontVariation


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	_font_b = PlayScreen.inter(700)
	_font = PlayScreen.inter(600)
	_minus = _round_button("−", tr("One fewer"))
	_minus.pressed.connect(_on_minus)
	add_child(_minus)
	_plus = _round_button("+", tr("One more"))
	_plus.pressed.connect(_on_plus)
	add_child(_plus)


func setup(group: Dictionary, width: float) -> void:
	key = group.get("key", "")
	label = group.get("label", "")
	cards = group.get("cards", [] as Array[DeckCard])
	card_w = width
	refresh()


## Ridisegna dopo un cambiamento delle copie (le carte sono le stesse).
func refresh() -> void:
	if _hover >= cards.size():
		_hover = -1
	custom_minimum_size = Vector2(card_w, _top() + _card_y(maxi(0, cards.size() - 1)) + card_h())
	_sync_slots()
	_place_buttons()
	queue_redraw()


func card_h() -> float:
	return roundf(card_w * RATIO)


func strip_h() -> float:
	return maxf(22.0, roundf(card_w * STRIP))


func total() -> int:
	return DeckDraft.total(cards)


func names() -> Array:
	return cards.map(func(c: DeckCard) -> String: return c.name)


func has_card(card_name: String) -> bool:
	return names().has(card_name)


func plus_button() -> Button:
	return _plus


func minus_button() -> Button:
	return _minus


func hovered_name() -> String:
	return cards[_hover].name if _hover >= 0 and _hover < cards.size() else ""


## Come il passaggio del mouse sulla carta (test e tastiera).
func hover_card(card_name: String) -> void:
	_set_hover(names().find(card_name))


func card_rect(i: int) -> Rect2:
	return Rect2(Vector2(0, _top() + _card_y(i)), Vector2(card_w, card_h()))


## Dati del trascinamento di una copia di `card_name`.
func drag_data(card_name: String) -> Dictionary:
	return {"kind": DRAG_KIND, "name": card_name, "zone": zone}


# --- input ---

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_set_hover(_index_at(event.position))
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		var i := _index_at(mb.position)
		if i >= 0:
			accept_event()
			menu_requested.emit(cards[i].name, zone, get_global_mouse_position())


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		_set_hover(-1)


func _index_at(p: Vector2) -> int:
	if _hover >= 0 and _hover < cards.size() and card_rect(_hover).has_point(p):
		return _hover
	for i in range(cards.size() - 1, -1, -1):
		if card_rect(i).has_point(p):
			return i
	return -1


func _set_hover(i: int) -> void:
	if i == _hover:
		return
	_hover = i
	_sync_slots()
	_place_buttons()


func _place_buttons() -> void:
	var on := _hover >= 0 and _hover < cards.size() and draft != null
	_minus.visible = on
	_plus.visible = on
	if not on:
		return
	var r := card_rect(_hover)
	var s := _plus.get_combined_minimum_size()
	var y := r.end.y - r.size.y * 0.06 - s.y
	_minus.position = Vector2(r.position.x + r.size.x * 0.08, y)
	_plus.position = Vector2(r.end.x - r.size.x * 0.08 - s.x, y)


func _on_plus() -> void:
	var n := hovered_name()
	if n != "" and draft != null:
		draft.add(n, zone)


func _on_minus() -> void:
	var n := hovered_name()
	if n != "" and draft != null:
		draft.remove(n, zone)


func _get_drag_data(at: Vector2) -> Variant:
	var i := _index_at(at)
	if i < 0 or draft == null:
		return null
	var tex := _tex(cards[i])
	if tex != null:
		var p := TextureRect.new()
		p.texture = tex
		p.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		p.stretch_mode = TextureRect.STRETCH_SCALE
		p.size = Vector2(card_w, card_h()) * 0.8
		p.modulate.a = 0.85
		p.material = CardView.rounded_material()
		set_drag_preview(p)
	else:
		var l := Label.new()
		l.text = cards[i].name
		l.add_theme_font_size_override("font_size", 13)
		set_drag_preview(l)
	return drag_data(cards[i].name)


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return can_take(data)


func _drop_data(_at: Vector2, data: Variant) -> void:
	take(data, zone, draft)


## true per una carta trascinata dall'editor (dalle zone del deck o dalla ricerca).
static func can_take(data: Variant) -> bool:
	return data is Dictionary and data.get("kind") == DRAG_KIND \
			and (data.get("zone") in DeckDraft.ZONES or data.get("zone") == SEARCH_ZONE) \
			and str(data.get("name", "")) != ""


## Sposta una copia nella zona `to_zone` (nella stessa zona niente); dalla ricerca ne aggiunge una.
static func take(data: Variant, to_zone: String, d: DeckDraft) -> void:
	if not can_take(data) or d == null or data["zone"] == to_zone:
		return
	if data["zone"] == SEARCH_ZONE:
		d.add(data["name"], to_zone, 1)
		return
	d.move(data["name"], data["zone"], to_zone, 1)


# --- disegno ---

func _top() -> float:
	return HEAD_H if heading else 0.0


func _card_y(i: int) -> float:
	return i * strip_h()


func _tex(card: DeckCard) -> Texture2D:
	return texture_of.call(card) if texture_of.is_valid() else null


## Rifà le carte (una `CardSlot` ciascuna, angoli arrotondati con lo shader delle carte): la
## carta sotto il mouse è l'ultima, sopra le altre; − e + sopra tutto.
func _sync_slots() -> void:
	while _slots.size() > cards.size():
		var s: CardSlot = _slots.pop_back()
		remove_child(s)
		s.queue_free()
	while _slots.size() < cards.size():
		var s := CardSlot.new()
		add_child(s)
		_slots.append(s)
	for i in cards.size():
		var s: CardSlot = _slots[i]
		s.card = cards[i]
		s.hot = i == _hover
		s.position = card_rect(i).position
		s.size = card_rect(i).size
		s.set_texture(_tex(cards[i]))
		s.queue_redraw_all()
		move_child(s, i)
	if _hover >= 0 and _hover < _slots.size():
		move_child(_slots[_hover], _slots.size() - 1)
	move_child(_minus, get_child_count() - 1)
	move_child(_plus, get_child_count() - 1)


func _draw() -> void:
	if heading:
		draw_string(_font, Vector2(2, 16), tr(label).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, card_w - 40, 12, DIM)
		draw_string(_font_b, Vector2(0, 16), str(total()), HORIZONTAL_ALIGNMENT_RIGHT, card_w - 2, 13, INK)


## Una carta della pila: ombra, immagine con gli angoli arrotondati, poi nome, copie e bordo oro
## al passaggio del mouse. Senza immagine, un fondo scuro con il nome.
class CardSlot extends Control:
	var card: DeckCard = null
	var hot := false
	var _art: TextureRect
	var _over: Control
	var _font_b: FontVariation

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font_b = PlayScreen.inter(700)
		_art = TextureRect.new()
		_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_art.stretch_mode = TextureRect.STRETCH_SCALE
		_art.set_anchors_preset(Control.PRESET_FULL_RECT)
		_art.material = CardView.rounded_material()
		add_child(_art)
		_over = Control.new()
		_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_over.set_anchors_preset(Control.PRESET_FULL_RECT)
		_over.draw.connect(_draw_over)
		add_child(_over)

	func set_texture(t: Texture2D) -> void:
		_art.texture = t

	func queue_redraw_all() -> void:
		queue_redraw()
		_over.queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var radius := int(roundf(size.x * CardView.CORNER))
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color("#2a2218") if _art.texture == null else Color(0, 0, 0, 0.0)
		sh.border_color = Color(0, 0, 0, 0.6)
		sh.set_border_width_all(1 if _art.texture == null else 0)
		sh.shadow_color = Color(0, 0, 0, 0.75 if hot else 0.5)
		sh.shadow_size = 14 if hot else 6
		sh.shadow_offset = Vector2(0, 5 if hot else 3)
		sh.set_corner_radius_all(radius)
		draw_style_box(sh, r.grow(-1))

	## Il testo che sta in `w` px, con i puntini se va tagliato.
	func _fit(text: String, w: float, fs: int) -> String:
		if _font_b.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= w:
			return text
		var t := text
		while t.length() > 1 and _font_b.get_string_size(t + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w:
			t = t.left(-1)
		return t.strip_edges() + "…"

	func _draw_over() -> void:
		if card == null:
			return
		var r := Rect2(Vector2.ZERO, size)
		var radius := int(roundf(size.x * CardView.CORNER))
		# Nome leggibile (come il mockup): la scritta stampata sull'immagine è troppo piccola.
		var bar := Rect2(Vector2(size.x * 0.06, size.x * 0.045), Vector2(size.x * 0.88, 18))
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Color(1.0, 0.965, 0.882, 0.9)
		bsb.set_corner_radius_all(3)
		_over.draw_style_box(bsb, bar)
		_over.draw_string(_font_b, bar.position + Vector2(24, 13), _fit(card.name, bar.size.x - 27, 11),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#1b140c"))
		if hot:
			var hb := StyleBoxFlat.new()
			hb.draw_center = false
			hb.border_color = GOLD
			hb.set_border_width_all(2)
			hb.set_corner_radius_all(radius + 1)
			hb.expand_margin_left = 1
			hb.expand_margin_right = 1
			hb.expand_margin_top = 1
			hb.expand_margin_bottom = 1
			_over.draw_style_box(hb, r)
		# Copie: tondo oro in alto a sinistra, sopra l'inizio del nome.
		var txt := str(card.count)
		var tw := _font_b.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var bw := maxf(21.0, tw + 10.0)
		var badge := Rect2(Vector2(2, 2), Vector2(bw, 21))
		var gsb := StyleBoxFlat.new()
		gsb.bg_color = GOLD
		gsb.set_corner_radius_all(11)
		gsb.shadow_color = Color(0, 0, 0, 0.6)
		gsb.shadow_size = 3
		_over.draw_style_box(gsb, badge)
		_over.draw_string(_font_b, badge.position + Vector2((bw - tw) / 2.0, 15.5), txt,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, DARK)


static func _round_button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(28, 28)
	b.add_theme_font_override("font", PlayScreen.inter(700))
	b.add_theme_font_size_override("font_size", 16)
	for st in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(st, GOLD2)
	for st in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0.9 if st == "hover" else 0.75)
		sb.border_color = GOLD2 if st == "hover" else GOLD
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(14)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		sb.content_margin_top = 0
		sb.content_margin_bottom = 2
		b.add_theme_stylebox_override(st, sb)
	b.visible = false
	return b
