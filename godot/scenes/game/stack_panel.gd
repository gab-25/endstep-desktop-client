class_name StackPanel
extends VBoxContainer
## La pila: un riquadro per oggetto, in cima ciò che risolve per primo (indice 0 di `stack`).

## Clic su un oggetto della pila (id della carta sorgente), per i bersagli sulla pila.
signal item_clicked(card_id: int, button: int)

var _title: Label
var _list: VBoxContainer
var _items: Array = []
var _highlights: Dictionary = {} # id carta -> nome evidenziazione (colori di CardView)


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
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.2, 0.18, 0.25, 0.92)
	sb.border_color = Color("#e0a84a") if top else Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	if CardView.COLORS.has(hl):
		sb.border_color = CardView.COLORS[hl]
		sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(6)
	if top:
		sb.shadow_color = Color(0.88, 0.66, 0.29, 0.45)
		sb.shadow_size = 6
	p.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var n := Label.new()
	n.text = it["name"]
	n.add_theme_font_size_override("font_size", 13)
	n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(n)
	var d := Label.new()
	var detail: String = it["detail"]
	d.text = (detail + " · " if detail != "" else "") + it["controller"]
	d.add_theme_font_size_override("font_size", 11)
	d.add_theme_color_override("font_color", Color("#a99a82"))
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(d)
	return p
