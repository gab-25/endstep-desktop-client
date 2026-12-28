class_name CardPreview
extends Control
## Anteprima grande di una carta. Con l'immagine disponibile mostra solo quella (la "large" se c'è,
## altrimenti la "normal" già pronta), con gli angoli arrotondati e l'ombra; senza immagine un
## riquadro di testo: nome (ridotto finché sta su una riga), tipo e testo oracolo.
## Chi la usa decide dove metterla con `fit_to(rect)`.

const ASPECT := 63.0 / 88.0
const TITLE_MAX := 22
const TITLE_MIN := 13

## Iniettabile (test); di default l'autoload CardCatalog.
var catalog: Node = null
var card: Card = null

var _box: VBoxContainer
var _shadow: Panel
var _art: TextureRect
var _name: Label
var _type: Label
var _text: Label
var _text_panel: PanelContainer
var _mode := ""


func _ready() -> void:
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	resized.connect(_layout)
	visible = false
	if card != null:
		show_card(card)


func _build() -> void:
	_shadow = Panel.new()
	_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shadow)
	_art = TextureRect.new()
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_SCALE
	_art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_art.material = CardView.rounded_material()
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_art)

	_text_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.03, 0.02, 0.94)
	sb.set_corner_radius_all(10)
	sb.border_color = Color("#e0a84a")
	sb.set_border_width_all(2)
	sb.set_content_margin_all(12)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 10
	_text_panel.add_theme_stylebox_override("panel", sb)
	_text_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_text_panel)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 6)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text_panel.add_child(_box)
	_name = Label.new()
	_name.add_theme_font_override("font", preload("res://assets/fonts/Cinzel.ttf"))
	_name.add_theme_font_size_override("font_size", TITLE_MAX)
	_name.add_theme_color_override("font_color", Color("#ffd88a"))
	# Solo tra le parole: una parola non si spezza mai (il titolo si riduce prima).
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_name)
	_type = Label.new()
	_type.add_theme_color_override("font_color", Color("#a99a82"))
	_type.add_theme_font_size_override("font_size", 13)
	_type.autowrap_mode = TextServer.AUTOWRAP_WORD
	_type.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_type)
	_text = Label.new()
	_text.add_theme_color_override("font_color", Color("#f3e9d6"))
	_text.add_theme_font_size_override("font_size", 14)
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_text)


## "image" (solo l'immagine), "text" (riquadro di testo) o "" se nascosta.
func mode() -> String:
	return _mode if visible else ""


## Rettangolo occupato da ciò che si vede, in coordinate globali.
func shown_rect() -> Rect2:
	var c: Control = _art if _mode == "image" else _text_panel
	return c.get_global_rect()


func title_font_size() -> int:
	return _name.get_theme_font_size("font_size")


## Mette l'anteprima nel rettangolo `r` (coordinate del genitore). L'immagine riempie il
## rettangolo (che ha già le proporzioni della carta); il testo sta in alto, alto quanto serve.
func fit_to(r: Rect2) -> void:
	position = r.position
	size = r.size
	_layout()


func show_card(c: Card) -> void:
	card = c
	if _art == null:
		return
	if c == null or c.is_hidden():
		card = null
		visible = false
		_mode = ""
		return
	_name.text = c.name
	var parts: Array[String] = []
	for t in c.types:
		parts.append(str(t))
	var line := " ".join(parts)
	if not c.subtypes.is_empty():
		var subs: Array[String] = []
		for s in c.subtypes:
			subs.append(str(s))
		line += " — " + " ".join(subs)
	_type.text = line
	_text.text = c.oracle_text
	_refresh_texture()
	visible = true


func _refresh_texture() -> void:
	var t: Texture2D = null
	if catalog != null and card != null:
		var ph: Texture2D = catalog.placeholder()
		t = catalog.texture(card.name, "large")
		if t == ph:
			# Intanto la "normal", se è già pronta (la "large" arriva con texture_ready).
			t = catalog.texture(card.name, "normal")
		if t == ph:
			t = null
	_art.texture = t
	_mode = "image" if t != null else "text"
	_art.visible = _mode == "image"
	_shadow.visible = _art.visible
	_text_panel.visible = _mode == "text"
	_layout()


func _layout() -> void:
	if _art == null:
		return
	var r := Rect2(Vector2.ZERO, size)
	_art.position = r.position
	_art.size = r.size
	_shadow.position = r.position
	_shadow.size = r.size
	var radius := int(round(r.size.x * CardView.CORNER))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = 18
	sb.shadow_offset = Vector2(0, 6)
	_shadow.add_theme_stylebox_override("panel", sb)
	_text_panel.position = Vector2.ZERO
	_text_panel.custom_minimum_size.x = size.x
	_text_panel.size = Vector2(size.x, 0)
	_fit_title()


## Riduce il titolo finché il nome sta su una riga (fino a TITLE_MIN; poi va a capo tra le parole).
func _fit_title() -> void:
	var font := _name.get_theme_font("font")
	var avail := size.x - 28.0
	var fs := TITLE_MAX
	while fs > TITLE_MIN and font.get_string_size(_name.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > avail:
		fs -= 1
	_name.add_theme_font_size_override("font_size", fs)


func _on_texture_ready(card_name: String, size_name: String) -> void:
	if card != null and card.name == card_name and (size_name == "large" or (size_name == "normal" and _mode == "text")):
		_refresh_texture()
