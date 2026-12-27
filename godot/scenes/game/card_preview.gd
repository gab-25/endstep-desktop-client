class_name CardPreview
extends Control
## Anteprima grande di una carta: immagine "large", nome, tipo e testo oracolo.

const ASPECT := 63.0 / 88.0

## Iniettabile (test); di default l'autoload CardCatalog.
var catalog: Node = null
var card: Card = null

var _box: VBoxContainer
var _art: TextureRect
var _name: Label
var _type: Label
var _text: Label
var _text_panel: PanelContainer


func _ready() -> void:
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	visible = false
	if card != null:
		show_card(card)


func _build() -> void:
	_box = VBoxContainer.new()
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_box.add_theme_constant_override("separation", 6)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	_art = TextureRect.new()
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_art.custom_minimum_size = Vector2(200, 200 / ASPECT)
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_art)
	_text_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.03, 0.02, 0.92)
	sb.set_corner_radius_all(8)
	sb.border_color = Color("#e0a84a")
	sb.set_border_width_all(2)
	sb.set_content_margin_all(8)
	_text_panel.add_theme_stylebox_override("panel", sb)
	_text_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_text_panel)
	var inner := VBoxContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text_panel.add_child(inner)
	_name = Label.new()
	_name.theme_type_variation = &"TitleLabel"
	_name.add_theme_color_override("font_color", Color("#ffd88a"))
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(_name)
	_type = Label.new()
	_type.add_theme_color_override("font_color", Color("#a99a82"))
	_type.add_theme_font_size_override("font_size", 12)
	_type.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_type.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(_type)
	_text = Label.new()
	_text.add_theme_color_override("font_color", Color("#f3e9d6"))
	_text.add_theme_font_size_override("font_size", 13)
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(_text)


func show_card(c: Card) -> void:
	card = c
	if _box == null:
		return
	if c == null or c.is_hidden():
		card = null
		visible = false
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
	_text_panel.visible = true
	_refresh_texture()
	visible = true


func _refresh_texture() -> void:
	if catalog != null and card != null:
		_art.texture = catalog.texture(card.name, "large")


func _on_texture_ready(card_name: String, size_name: String) -> void:
	if card != null and card.name == card_name and size_name == "large":
		_refresh_texture()
