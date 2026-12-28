class_name StackPanel
extends VBoxContainer
## La pila: un riquadro per oggetto, in cima ciò che risolve per primo (indice 0 di `stack`).
## Ogni riquadro ha la miniatura della carta (46 px, angoli arrotondati, ombra), il nome e la riga
## "tipo · controllore" (mockup `mockup-carte-mano-anim-a7.html`).

const THUMB_W := 46.0

## Clic su un oggetto della pila (id della carta sorgente), per i bersagli sulla pila.
signal item_clicked(card_id: int, button: int)

var _title: Label
var _list: VBoxContainer
var _items: Array = []
var _highlights: Dictionary = {} # id carta -> nome evidenziazione (colori di CardView)
var _thumbs: Array = [] # [TextureRect, nome carta]
## Iniettabile (test); di default l'autoload CardCatalog.
var catalog: Node = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 6)
	_title = Label.new()
	_title.text = tr("STACK")
	_title.add_theme_font_override("font", load("res://assets/fonts/Cinzel.ttf"))
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", Color("#ffd88a"))
	add_child(_title)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 5)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_list)
	visible = false


func _ready() -> void:
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	if not _items.is_empty():
		_rebuild()


## `stack` come arriva nello stato (`state.raw["stack"]`); `names` mappa id giocatore → nome da
## mostrare ("you" per il giocatore locale).
func set_stack(stack: Array, names: Dictionary) -> void:
	var old := _items
	_items = []
	for e in stack:
		if not (e is Dictionary):
			continue
		var src: Dictionary = e.get("sourceCard") if e.get("sourceCard") is Dictionary else {}
		var nm := Card.to_str(src.get("name", e.get("name", "")))
		var ctrl := Card.to_str(e.get("controllerId", src.get("controllerId", "")))
		_items.append({
			"id": Card.to_int(src.get("id", e.get("id")), -1),
			"name": nm,
			"detail": Card.to_str(e.get("abilityDescription", "")),
			"type": type_line(src),
			"controller": str(names.get(ctrl, ctrl)),
			"is_ability": e.get("isAbility") == true or e.get("isTrigger") == true,
		})
	if _items != old or row_count() != _items.size():
		_rebuild()


## id carta -> evidenziazione ("target", "selected", …), come le CardView.
func set_highlights(d: Dictionary) -> void:
	if d == _highlights:
		return
	_highlights = d.duplicate()
	_rebuild()


func items() -> Array:
	return _items.duplicate(true)


## Riga del tipo come nel mockup: "Sorcery", "Creature 1/1", "Artifact Creature 2/2".
static func type_line(src: Dictionary) -> String:
	var types: Array = src.get("types") if src.get("types") is Array else []
	var out := " ".join(types.map(func(t: Variant) -> String: return str(t)))
	if types.has("Creature") and src.get("power") != null and src.get("toughness") != null:
		out += " %d/%d" % [Card.to_int(src["power"]), Card.to_int(src["toughness"])]
	return out


## Seconda riga di un oggetto: "tipo · controllore" per le magie, "descrizione · controllore" per
## le abilità.
static func detail_line(it: Dictionary) -> String:
	var first: String = it["detail"] if it.get("is_ability", false) or it.get("type", "") == "" \
			else it["type"]
	return (first + " · " if first != "" else "") + str(it["controller"])


## Miniature mostrate: [TextureRect] nell'ordine delle righe.
func thumbnails() -> Array:
	var out: Array = []
	for t in _thumbs:
		if is_instance_valid(t[0]):
			out.append(t[0])
	return out


func _on_texture_ready(card_name: String, size_name: String) -> void:
	if size_name != "normal":
		return
	for t in _thumbs:
		if t[1] == card_name and is_instance_valid(t[0]):
			(t[0] as TextureRect).texture = catalog.texture(card_name, "normal")


func row_count() -> int:
	var n := 0
	for ch in _list.get_children():
		if not ch.is_queued_for_deletion():
			n += 1
	return n


func _rebuild() -> void:
	for ch in _list.get_children():
		ch.visible = false
		ch.queue_free()
	_thumbs.clear()
	for i in _items.size():
		_list.add_child(_row(_items[i], i == 0))
	visible = not _items.is_empty()


func _row(it: Dictionary, top: bool) -> Control:
	var p := PanelContainer.new()
	var id: int = it.get("id", -1)
	var hl: String = _highlights.get(id, "")
	p.mouse_filter = Control.MOUSE_FILTER_STOP if hl != "" else Control.MOUSE_FILTER_IGNORE
	if id >= 0:
		p.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed:
				item_clicked.emit(id, ev.button_index))
	# Come il mockup: fondo scuro, bordo oro; gli oggetti sotto la cima un po' attenuati.
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(20 / 255.0, 14 / 255.0, 9 / 255.0, 0.9)
	sb.border_color = Color("#e0a84a") if top else Color(Color("#e0a84a"), 0.55)
	sb.set_border_width_all(1)
	if CardView.COLORS.has(hl):
		sb.border_color = CardView.COLORS[hl]
		sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(6)
	if top:
		sb.shadow_color = Color(0.88, 0.66, 0.29, 0.45)
		sb.shadow_size = 6
	p.add_theme_stylebox_override("panel", sb)
	if not top and hl == "":
		p.modulate = Color(1, 1, 1, 0.8)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(row)
	row.add_child(_thumb(it["name"]))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(v)
	var n := Label.new()
	n.text = it["name"]
	n.add_theme_font_size_override("font_size", 13)
	n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(n)
	var d := Label.new()
	d.text = detail_line(it)
	d.add_theme_font_size_override("font_size", 11)
	d.add_theme_color_override("font_color", Color("#a99a82"))
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(d)
	# Per le magie con bersagli il server descrive cosa fanno ("… - Return X from …"): resta in
	# piccolo sotto, se dice qualcosa in più del nome.
	var extra: String = it["detail"]
	if not it.get("is_ability", false) and it.get("type", "") != "" and extra != "" and extra != it["name"]:
		var x := Label.new()
		x.text = extra
		x.add_theme_font_size_override("font_size", 10)
		x.add_theme_color_override("font_color", Color("#a99a82"))
		x.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		x.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(x)
	return p


## Miniatura della carta: 46 px, angoli arrotondati (lo shader delle carte) e ombra.
func _thumb(card_name: String) -> Control:
	var sz := Vector2(THUMB_W, THUMB_W * CardView.DEFAULT_SIZE.y / CardView.DEFAULT_SIZE.x)
	var box := Control.new()
	box.custom_minimum_size = sz
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shadow := Panel.new()
	shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.set_corner_radius_all(3)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 2)
	shadow.add_theme_stylebox_override("panel", sb)
	box.add_child(shadow)
	var t := TextureRect.new()
	t.name = "Thumb"
	t.set_anchors_preset(Control.PRESET_FULL_RECT)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_SCALE
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.material = CardView.rounded_material()
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if catalog != null:
		t.texture = catalog.texture(card_name, "normal")
	box.add_child(t)
	_thumbs.append([t, card_name])
	return box
