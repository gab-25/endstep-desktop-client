class_name PlayerArea
extends Control
## Campo di battaglia di un giocatore, in 2D: fila delle terre dietro e fila delle altre carte
## davanti. Le carte attaccate (`attachedCards`) stanno sotto l'ospite, sfalsate, se l'ospite è
## in quest'area; altrimenti nella fila davanti. I nodi CardView arrivano dal tavolo, che li
## possiede e li riusa: qui si spostano e si dispongono soltanto.

## Altezza massima della carta rispetto all'altezza dell'area (con poche carte); con le file
## piene la carta si riduce finché la fila sta nella larghezza.
const CARD_HEIGHT := 0.48
## Centri delle due file (dietro e davanti) in frazione dell'altezza.
const BACK_ROW := 0.255
const FRONT_ROW := 0.745
const GAP := 0.014
const MARGIN := 0.04
const ATTACH_OFFSET := 0.2
const ATTACK_SHIFT := 0.25
const ATTACH_SHIFT_X := 0.12

## true per l'avversario in alto: terre in alto (dietro), carte davanti verso il centro.
var top: bool = false:
	set(v):
		top = v
		queue_layout()
## Scala delle carte di quest'area (0.85 per l'avversario).
var row_scale: float = 1.0:
	set(v):
		row_scale = v
		queue_layout()

var _lands_row: Control
var _front_row: Control
var _lands: Array[CardView] = []
var _front: Array[CardView] = []
var _attached: Dictionary = {} # id ospite -> Array[CardView]
var _layout_queued := false


static func is_land(c: Card) -> bool:
	for t in c.types:
		if str(t).contains("Land"):
			return true
	return false


static func attached_ids(c: Card) -> Array[int]:
	var out: Array[int] = []
	var a: Variant = c.raw.get("attachedCards")
	if a is Array:
		for e in a:
			if e is Dictionary:
				out.append(Card.to_int(e.get("id"), -1))
			else:
				out.append(Card.to_int(e, -1))
	return out


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lands_row = _make_row("Lands")
	_front_row = _make_row("Front")
	resized.connect(queue_layout)


func _make_row(n: String) -> Control:
	var r := Control.new()
	r.name = n
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(r)
	return r


## Dispone le carte del campo. Le CardView devono avere già la carta (`bind`).
func set_cards(views: Array) -> void:
	_lands.clear()
	_front.clear()
	_attached.clear()
	var by_id := {}
	for v: CardView in views:
		by_id[v.card.id] = v
	var host_of := {}
	for v: CardView in views:
		for aid in attached_ids(v.card):
			if by_id.has(aid) and aid != v.card.id and not host_of.has(aid):
				host_of[aid] = v.card.id
	# Solo un livello: un ospite a sua volta attaccato resta nella fila davanti.
	for aid in host_of.keys():
		if host_of.has(host_of[aid]):
			host_of.erase(aid)
	for v: CardView in views:
		var id := v.card.id
		if host_of.has(id):
			var h: int = host_of[id]
			if not _attached.has(h):
				_attached[h] = []
			_attached[h].append(v)
		elif is_land(v.card):
			_lands.append(v)
		else:
			_front.append(v)
	_place_in(_lands, _lands_row)
	_place_in(_front, _front_row)
	_layout()


func lands() -> Array[CardView]:
	return _lands.duplicate()


func front() -> Array[CardView]:
	var out := _front.duplicate()
	for h in _attached:
		out.append_array(_attached[h])
	return out


func attachments_of(host_id: int) -> Array:
	return _attached.get(host_id, []).duplicate()


func _place_in(row_views: Array[CardView], row: Control) -> void:
	var order := 0
	for v in row_views:
		for a: CardView in _attached.get(v.card.id, []):
			_adopt(a, row, order)
			order += 1
		_adopt(v, row, order)
		order += 1


func _adopt(v: CardView, row: Control, index: int) -> void:
	if v.get_parent() != row:
		if v.get_parent() != null:
			v.reparent(row, false)
		else:
			row.add_child(v)
	row.move_child(v, mini(index, row.get_child_count() - 1))
	v.hover_zoom = true


func queue_layout() -> void:
	if _layout_queued or not is_inside_tree():
		return
	_layout_queued = true
	_deferred_layout.call_deferred()


func _deferred_layout() -> void:
	_layout_queued = false
	_layout()


func _layout() -> void:
	var h := size.y
	var card_h := h * CARD_HEIGHT * row_scale
	var back_y := h * BACK_ROW
	var front_y := h * FRONT_ROW
	if not top:
		var t := back_y
		back_y = front_y
		front_y = t
	_layout_row(_lands, back_y, card_h)
	_layout_row(_front, front_y, card_h)


func _layout_row(row_views: Array[CardView], center_y: float, card_h: float) -> void:
	if row_views.is_empty():
		return
	var s := card_h / CardView.DEFAULT_SIZE.y
	var avail := size.x * (1.0 - MARGIN * 2.0)
	var gap := size.x * GAP
	var total := _row_width(row_views, s, gap)
	if total > avail and total > 0.0:
		s *= avail / total
		gap *= avail / total
		total = avail
	var x := (size.x - total) / 2.0
	var dir := 1.0 if top else -1.0
	for v in row_views:
		var w := v.layout_size().x * s
		var cx := x + w / 2.0
		var cy := center_y
		if v.card.raw.get("isAttacking") == true:
			cy += dir * ATTACK_SHIFT * card_h
		var atts: Array = _attached.get(v.card.id, [])
		for k in atts.size():
			var a: CardView = atts[atts.size() - 1 - k]
			var n := atts.size() - k
			var off := n * ATTACH_OFFSET * CardView.DEFAULT_SIZE.y * s
			_put(a, Vector2(cx + n * ATTACH_SHIFT_X * w, cy - off), s)
		_put(v, Vector2(cx, cy), s)
		x += w + gap + atts.size() * ATTACH_SHIFT_X * w


func _row_width(row_views: Array[CardView], s: float, gap: float) -> float:
	var total := 0.0
	for v in row_views:
		total += v.layout_size().x * s
		total += _attached.get(v.card.id, []).size() * ATTACH_SHIFT_X * v.layout_size().x * s
	return total + gap * maxf(row_views.size() - 1, 0)


static func _put(v: CardView, center: Vector2, s: float) -> void:
	var base := v.custom_minimum_size if v.custom_minimum_size != Vector2.ZERO else CardView.DEFAULT_SIZE
	v.size = base
	v.pivot_offset = base / 2.0
	v.scale = Vector2(s, s)
	v.rotation_degrees = 90.0 if v.tapped else 0.0
	v.z_index = 0
	v.position = center - base / 2.0
