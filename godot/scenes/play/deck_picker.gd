class_name DeckPicker
extends PopupPanel
## Scelta del deck per un formato della coda ("Choose a {format} deck" / "Change your {format}
## deck", U17) o per la partita contro il bot. Mostra solo i deck adatti (`fitting`, regola `AC`
## del sito, `Formats.deck_fits_table`), con la copertina e il numero di carte.

signal picked(deck_id: String)

## Iniettabile: `texture(name, size)` (CardCatalog).
var catalog: Node = null

var _heading: Label
var _list: VBoxContainer
var _scroll: ScrollContainer
var _empty: Label
var _ids: Array = []


## Deck che vanno bene per il formato `{bucket, format_id}` di `formatOptions`, nell'ordine dato.
static func fitting(decks: Array, bucket: String, format_id: String) -> Array[Deck]:
	var out: Array[Deck] = []
	for d in decks:
		if d is Deck and Formats.deck_fits_table(d, bucket if bucket != "" else "constructed", format_id):
			out.append(d)
	return out


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1c150e")
	sb.border_color = Color(PlayScreen.GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.shadow_color = Color(0, 0, 0, 0.8)
	sb.shadow_size = 18
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	add_theme_stylebox_override("panel", sb)
	transparent_bg = true
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 12)
	add_child(box)
	_heading = Label.new()
	_heading.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_heading.add_theme_font_size_override("font_size", 18)
	_heading.add_theme_color_override("font_color", PlayScreen.GOLD2)
	box.add_child(_heading)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 80)
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 4)
	_scroll.add_child(_list)
	_empty = Label.new()
	_empty.add_theme_font_size_override("font_size", 14)
	_empty.add_theme_color_override("font_color", PlayScreen.DIM)
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_empty)
	var cancel := Button.new()
	cancel.text = tr("Cancel")
	cancel.size_flags_horizontal = Control.SIZE_SHRINK_END
	cancel.add_theme_font_size_override("font_size", 14)
	cancel.pressed.connect(hide)
	box.add_child(cancel)


## Apre l'elenco dei deck `decks` (già filtrati) con il titolo `heading`. `current_id` è il deck
## scelto ora (in evidenza); `empty_text` si mostra senza deck.
func open(decks: Array, heading: String, current_id: String = "", empty_text: String = "") -> void:
	title = heading
	_heading.text = heading
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_ids = []
	for d in decks:
		if not (d is Deck):
			continue
		_ids.append(d.id)
		_list.add_child(_row(d, d.id == current_id))
	_empty.text = empty_text
	_empty.visible = _ids.is_empty() and empty_text != ""
	_scroll.visible = not _ids.is_empty()
	var rows := mini(_ids.size(), 7)
	_scroll.custom_minimum_size.y = maxf(52.0, rows * 52.0)
	reset_size()
	popup_centered()


func deck_ids() -> Array:
	return _ids.duplicate()


func pick(deck_id: String) -> void:
	if not (deck_id in _ids):
		return
	hide()
	picked.emit(deck_id)


func _row(d: Deck, current: bool) -> Button:
	var b := Button.new()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text = d.name if d.name != "" else tr("Untitled")
	if d.card_count > 0:
		b.text += "  ·  " + (tr("%d cards") % d.card_count)
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_constant_override("h_separation", 12)
	b.add_theme_constant_override("icon_max_width", 56)
	if current:
		b.add_theme_color_override("font_color", PlayScreen.GOLD2)
	if catalog != null and d.cover != "":
		var t: Texture2D = catalog.texture(d.cover, "artCrop")
		if t != null:
			b.icon = t
			b.expand_icon = true
	b.pressed.connect(pick.bind(d.id))
	return b
