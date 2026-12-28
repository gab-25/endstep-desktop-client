class_name PlayerArea
extends Control
## Campo di battaglia di un giocatore, in 2D: fila delle terre dietro e fila delle altre carte
## davanti. Le carte attaccate (`attachedCards`) stanno sotto l'ospite, sfalsate, se l'ospite è
## in quest'area; altrimenti nella fila davanti. I nodi CardView arrivano dal tavolo, che li
## possiede e li riusa: qui si spostano e si dispongono soltanto.
## Come su Arena, le terre uguali e stappate stanno in una pila con il numero (×4); quelle
## tappate formano una pila a parte, ruotata, accanto. Ogni carta resta una CardView a sé:
## bersagli, clic per il mana, passaggio del mouse ed evidenziazioni funzionano carta per carta, e
## il clic sulla pila arriva alla carta in cima.

## Altezza massima delle carte rispetto all'altezza dell'area (con poche carte); con le file
## piene la carta si riduce finché la fila sta nella larghezza. Le terre impilate occupano poco:
## le creature davanti sono più grandi.
const LAND_HEIGHT := 0.38
const FRONT_HEIGHT := 0.56
## Centri delle due file (dietro e davanti) in frazione dell'altezza, dal lato lontano dal centro.
const BACK_ROW := 0.20
const FRONT_ROW := 0.69
## Pila di terre: sfalsamento tra due carte (6 px su 84, come il mockup) e carte sfalsate al
## massimo (le altre stanno sotto la prima).
const PILE_OFFSET := 0.071
const PILE_MAX_STEPS := 4
## Durata dello spostamento di una creatura che inizia o smette di attaccare.
const MOVE_TIME := 0.28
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
var _groups: Array = [] # Array[Array[CardView]]: pile di terre, la cima per ultima
var _badges: Control
var _layout_queued := false
var _moves: Dictionary = {} # CardView -> Tween dello spostamento d'attacco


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
	_badges = _make_row("Badges")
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


## Pile di terre come si vedono: per ognuna nome, id (la cima per ultima), tappate, quante.
func land_groups() -> Array:
	var out: Array = []
	for g: Array in _groups:
		var ids: Array = []
		for v: CardView in g:
			ids.append(v.card.id)
		var top: CardView = g[-1]
		out.append({"name": top.card.name, "ids": ids, "tapped": top.tapped, "count": g.size()})
	return out


## Testi dei numeri sulle pile ("×4"), nell'ordine delle pile.
func badge_texts() -> Array:
	var out: Array = []
	for b in _badges.get_children():
		if b is Label and b.visible:
			out.append((b as Label).text)
	return out


## Carta in cima alla pila di `card_id` (sé stessa se non è in una pila).
func pile_top(card_id: int) -> CardView:
	for g: Array in _groups:
		for v: CardView in g:
			if v.card.id == card_id:
				return g[-1]
	return null


## Chiave della pila di una terra: terre con lo stesso nome, stesso stato (tappata o no) e la stessa
## evidenziazione. Le terre con segnalini, attaccamenti, in combattimento o coperte restano sole.
func _pile_key(v: CardView) -> String:
	var c := v.card
	if c.is_hidden() or _attached.has(c.id) or c.raw.get("isAttacking") == true \
			or c.raw.get("isBlocking") == true:
		return "#%d" % c.id
	var cs: Variant = c.counters
	if (cs is Dictionary and not (cs as Dictionary).is_empty()) or (cs is Array and not (cs as Array).is_empty()):
		return "#%d" % c.id
	return "%s|%s|%s" % [c.name, v.tapped, v.highlight]


## Pile nell'ordine di arrivo del nome; per ogni nome prima le stappate, poi le tappate.
func _make_groups() -> Array:
	var by_key := {}
	var keys: Array = []
	var name_order := {}
	for v in _lands:
		var k := _pile_key(v)
		if not by_key.has(k):
			by_key[k] = []
			keys.append(k)
		(by_key[k] as Array).append(v)
		if not name_order.has(v.card.name):
			name_order[v.card.name] = name_order.size()
	var sorted_keys := keys.duplicate()
	sorted_keys.sort_custom(func(a: String, b: String) -> bool:
		var va: CardView = by_key[a][0]
		var vb: CardView = by_key[b][0]
		var na: int = name_order[va.card.name]
		var nb: int = name_order[vb.card.name]
		if na != nb:
			return na < nb
		if va.tapped != vb.tapped:
			return not va.tapped
		return keys.find(a) < keys.find(b))
	var out: Array = []
	for k in sorted_keys:
		out.append(by_key[k])
	return out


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


## Ridispone subito (per esempio dopo un cambio di evidenziazione, che cambia le pile di terre).
func relayout() -> void:
	_layout()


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
	var back_y := h * BACK_ROW
	var front_y := h * FRONT_ROW
	if not top:
		back_y = h - back_y
		front_y = h - front_y
	_groups = _make_groups()
	_layout_piles(back_y, h * LAND_HEIGHT * row_scale)
	_layout_row(_front, front_y, h * FRONT_HEIGHT * row_scale)


## Larghezza in carte di una pila: la carta più gli sfalsamenti.
static func _pile_steps(n: int) -> int:
	return mini(n - 1, PILE_MAX_STEPS)


func _layout_piles(center_y: float, card_h: float) -> void:
	var badges := _badges.get_children()
	for b in badges:
		(b as Control).visible = false
	if _groups.is_empty():
		return
	var s := card_h / CardView.DEFAULT_SIZE.y
	var avail := size.x * (1.0 - MARGIN * 2.0)
	var gap := size.x * GAP
	var total := 0.0
	for g: Array in _groups:
		var ls: Vector2 = (g[0] as CardView).layout_size()
		var atts := (_attached.get((g[0] as CardView).card.id, []) as Array).size()
		total += (ls.x * (1.0 + atts * ATTACH_SHIFT_X) + _pile_steps(g.size()) * PILE_OFFSET * CardView.DEFAULT_SIZE.x) * s
	total += gap * maxf(_groups.size() - 1, 0)
	if total > avail and total > 0.0:
		s *= avail / total
		gap *= avail / total
		total = avail
	var x := (size.x - total) / 2.0
	var order := 0
	var bi := 0
	for g: Array in _groups:
		var n := g.size()
		var ls: Vector2 = (g[0] as CardView).layout_size()
		var w := ls.x * s
		var off := PILE_OFFSET * CardView.DEFAULT_SIZE.x * s
		var steps := _pile_steps(n)
		var cy0 := center_y - steps * off / 2.0
		# Terra sola con carte attaccate: le attaccate sotto, sfalsate, come nella fila davanti.
		var atts: Array = _attached.get((g[0] as CardView).card.id, []) if n == 1 else []
		for k in atts.size():
			var a: CardView = atts[atts.size() - 1 - k]
			var na := atts.size() - k
			_lands_row.move_child(a, mini(order, _lands_row.get_child_count() - 1))
			order += 1
			_put(a, Vector2(x + w / 2.0 + na * ATTACH_SHIFT_X * w,
					center_y - na * ATTACH_OFFSET * CardView.DEFAULT_SIZE.y * s), s)
		for k in n:
			var v: CardView = g[k]
			# Le carte oltre lo sfalsamento massimo stanno sotto la prima.
			var step := maxi(0, k - (n - 1 - steps))
			_lands_row.move_child(v, mini(order, _lands_row.get_child_count() - 1))
			order += 1
			_put(v, Vector2(x + w / 2.0 + step * off, cy0 + step * off), s)
		if n > 1:
			var badge: Label = badges[bi] if bi < badges.size() else _new_badge()
			bi += 1
			badge.text = "×%d" % n
			badge.visible = true
			badge.reset_size()
			var c := Vector2(x + w / 2.0 + steps * off, cy0 + steps * off)
			var half := ls * s / 2.0
			badge.position = c + half - badge.size + Vector2(10, 8)
		x += w + steps * off + gap + atts.size() * ATTACH_SHIFT_X * w


func _new_badge() -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", Color("#ffd88a"))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.border_color = Color("#e0a84a")
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(99)
	sb.content_margin_left = 7
	sb.content_margin_right = 7
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	l.add_theme_stylebox_override("normal", sb)
	_badges.add_child(l)
	return l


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
		var attacking: bool = v.card.raw.get("isAttacking") == true
		if attacking:
			cy += dir * ATTACK_SHIFT * card_h
		var atts: Array = _attached.get(v.card.id, [])
		for k in atts.size():
			var a: CardView = atts[atts.size() - 1 - k]
			var n := atts.size() - k
			var off := n * ATTACH_OFFSET * CardView.DEFAULT_SIZE.y * s
			_put(a, Vector2(cx + n * ATTACH_SHIFT_X * w, cy - off), s)
		_put_moving(v, Vector2(cx, cy), s, attacking)
		x += w + gap + atts.size() * ATTACH_SHIFT_X * w


## Come `_put`, ma una creatura che inizia (o smette) di attaccare avanza (o torna) con un
## leggero rimbalzo invece di saltare al posto nuovo.
func _put_moving(v: CardView, center: Vector2, s: float, attacking: bool) -> void:
	var was: Variant = v.get_meta("area_attacking") if v.has_meta("area_attacking") else null
	var from := v.position
	var old: Tween = _moves.get(v)
	if old != null and old.is_valid():
		old.kill()
	_moves.erase(v)
	_put(v, center, s)
	v.set_meta("area_attacking", attacking)
	if was == null or bool(was) == attacking or not v.is_visible_in_tree() \
			or not CardView.breathing_enabled() or from.distance_to(v.position) < 1.0:
		return
	var to := v.position
	v.position = from
	var t := v.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(v, "position", to, MOVE_TIME)
	_moves[v] = t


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
