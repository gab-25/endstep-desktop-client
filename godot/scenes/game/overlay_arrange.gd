extends VBoxContainer
## ARRANGE_CARDS (scry, surveil e simili) e ORDER_BLOCKERS/ORDER_ATTACKERS/ORDER_ABILITIES.
## Con scry e surveil due corsie, "Top" e "Bottom" (o "Graveyard"): un clic sposta la carta
## nell'altra corsia, il trascinamento la mette in un punto preciso, ◀ ▶ la spostano di un posto.
## Negli altri casi una sola corsia da riordinare.
##
## Formato (codice del sito, componenti `WE`/`pE` di GameView): `orderedCards` contiene solo gli
## id delle carte in cima, nell'ordine (la prima è la prossima pescata); le altre si omettono.
## Con una sola corsia si mandano tutti gli id nell'ordine. Senza `cardOptions` le carte sono le
## `stringOptions` con id = indice.

const CARD_SIZE := Vector2(120, 168)
## Etichette e titoli come sul sito (GameView); si traducono con tr() quando si usano.
const SINGLE_LABELS := {"library_top": "Top of Library", "library_bottom": "Bottom of Library",
	"graveyard": "Graveyard", "exile": "Exile", "battlefield": "Battlefield"}
const TITLES := {"ORDER_BLOCKERS": "Order blockers", "ORDER_ATTACKERS": "Order attackers",
	"ORDER_ABILITIES": "Order abilities"}

var host: DecisionOverlays
var _p: PendingAction
var _two := false
var _labels: Array = []
var _top: Array = []
var _bottom: Array = []
var _cards := {} # id -> Card
var _views := {} # id -> tile (VBoxContainer con la CardView)
var _lanes: Array[Control] = [] # pannelli delle corsie (per il rilascio)
var _rows: Array[HFlowContainer] = []
var _press_id := -1
var _dragging := -1


func setup(p: PendingAction, _st: GameState) -> bool:
	_p = p
	var ctx := str(p.raw.get("contextType", ""))
	var raw_opts: Variant = p.raw.get("cardOptions")
	if raw_opts is Array and not (raw_opts as Array).is_empty():
		for o in raw_opts:
			if not (o is Dictionary) or not o.has("id") or Card.to_int(o["id"], -9999) == -9999:
				return false
			var c := Card.from_dict(o)
			if _cards.has(c.id):
				return false
			_cards[c.id] = c
			_top.append(c.id)
	elif p.type == "ARRANGE_CARDS":
		for i in p.string_options.size():
			var c := Card.from_dict({"id": i, "name": str(p.string_options[i])})
			_cards[i] = c
			_top.append(i)
	else:
		return false
	if p.type == "ARRANGE_CARDS" and ctx in ["scry", "surveil"]:
		_two = true
		_labels = [tr("Top"), tr("Graveyard") if ctx == "surveil" else tr("Bottom")]
	elif p.type == "ARRANGE_CARDS":
		_labels = [tr(SINGLE_LABELS.get(ctx, "Order"))]
	else:
		_labels = [tr("Order")]
	add_theme_constant_override("separation", 10)
	var lanes: BoxContainer = HBoxContainer.new() if _two else VBoxContainer.new()
	lanes.add_theme_constant_override("separation", 14)
	add_child(lanes)
	for i in _labels.size():
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.custom_minimum_size.y = CARD_SIZE.y + 70.0
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.03)
		sb.border_color = Color(1, 1, 1, 0.18)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		sb.set_content_margin_all(10)
		panel.add_theme_stylebox_override("panel", sb)
		lanes.add_child(panel)
		var col := VBoxContainer.new()
		panel.add_child(col)
		var lbl := DecisionOverlays._label(12, DecisionOverlays.DIM)
		lbl.text = str(_labels[i]).to_upper()
		col.add_child(lbl)
		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", 10)
		row.add_theme_constant_override("v_separation", 10)
		col.add_child(row)
		_lanes.append(panel)
		_rows.append(row)
	var names: Array = []
	for id in _top:
		_views[id] = _make_tile(id)
		names.append((_cards[id] as Card).name)
	host.request_images(names)
	_layout()
	return true


func _make_tile(id: int) -> Control:
	var tile := VBoxContainer.new()
	tile.alignment = BoxContainer.ALIGNMENT_CENTER
	var num := DecisionOverlays._label(12, DecisionOverlays.DIM)
	num.name = "Num"
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tile.add_child(num)
	var v := host.card_view(_cards[id], CARD_SIZE)
	v.clicked.connect(func(_cid: int, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			_press_id = id)
	v.drag_started.connect(func(_cid: int) -> void:
		_dragging = id
		_press_id = -1
		tile.modulate.a = 0.5)
	tile.add_child(v)
	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	var left := DecisionBar._round_button("◀")
	left.name = "Earlier"
	left.pressed.connect(func() -> void: _step(id, -1))
	var right := DecisionBar._round_button("▶")
	right.name = "Later"
	right.pressed.connect(func() -> void: _step(id, 1))
	btns.add_child(left)
	btns.add_child(right)
	tile.add_child(btns)
	return tile


func lane_labels() -> Array:
	return _labels.duplicate()


func top() -> Array:
	return _top.duplicate()


func bottom() -> Array:
	return _bottom.duplicate()


## Con due corsie sposta la carta in fondo all'altra; con una sola non fa nulla.
func toggle(id: int) -> void:
	if not _two or not _cards.has(id):
		return
	if _top.has(id):
		move(id, "bottom", _bottom.size())
	else:
		move(id, "top", _top.size())


## Mette la carta nella corsia ("top" o "bottom") alla posizione `index`.
func move(id: int, lane: String, index: int) -> void:
	if not _cards.has(id) or (lane == "bottom" and not _two):
		return
	_top.erase(id)
	_bottom.erase(id)
	var dest: Array = _bottom if lane == "bottom" else _top
	dest.insert(clampi(index, 0, dest.size()), id)
	_layout()
	host.refresh()


func _step(id: int, d: int) -> void:
	var lane := "top" if _top.has(id) else "bottom"
	var arr: Array = _top if lane == "top" else _bottom
	var i := arr.find(id)
	if i + d < 0 or i + d >= arr.size():
		return
	move(id, lane, i + d)


func _layout() -> void:
	for li in _rows.size():
		var arr: Array = _top if li == 0 else _bottom
		for i in arr.size():
			var tile: Control = _views[arr[i]]
			if tile.get_parent() != _rows[li]:
				if tile.get_parent() != null:
					tile.get_parent().remove_child(tile)
				_rows[li].add_child(tile)
			_rows[li].move_child(tile, i)
			(tile.get_node("Num") as Label).text = _num_label(li, i)
			var steps := tile.get_child(2)
			(steps.get_node("Earlier") as Button).disabled = i == 0
			(steps.get_node("Later") as Button).disabled = i == arr.size() - 1


func _num_label(lane: int, i: int) -> String:
	if lane == 0 and i == 0 and _p.type == "ARRANGE_CARDS" and _two:
		return tr("Next")
	return ordinal(i + 1)


## 1st, 2nd, 3rd, 4th… (11th, 12th, 13th).
static func ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1:
				suffix = "st"
			2:
				suffix = "nd"
			3:
				suffix = "rd"
	return "%d%s" % [n, suffix]


func _input(ev: InputEvent) -> void:
	if not (ev is InputEventMouseButton) or ev.button_index != MOUSE_BUTTON_LEFT or ev.pressed:
		return
	if _dragging >= 0:
		var id := _dragging
		_dragging = -1
		if _views.has(id):
			(_views[id] as Control).modulate.a = 1.0
		drop_at(id, ev.global_position)
	elif _press_id >= 0:
		var id := _press_id
		_press_id = -1
		toggle(id)


## Rilascio di una carta trascinata nel punto globale `pos`: corsia sotto il punto e posizione
## secondo i centri delle altre carte. Fuori dalle corsie non cambia nulla.
func drop_at(id: int, pos: Vector2) -> bool:
	for li in _lanes.size():
		if not _lanes[li].get_global_rect().has_point(pos):
			continue
		var arr: Array = _top if li == 0 else _bottom
		var index := 0
		for other in arr:
			if other == id:
				continue
			var r := (_views[other] as Control).get_global_rect()
			var before := pos.x > r.get_center().x if absf(pos.y - r.get_center().y) < r.size.y / 2.0 \
				else pos.y > r.get_center().y
			if before:
				index += 1
		move(id, "top" if li == 0 else "bottom", index)
		return true
	return false


func title() -> String:
	if TITLES.has(_p.type):
		return tr(TITLES[_p.type])
	match str(_p.raw.get("contextType", "")):
		"scry":
			return tr("Scry %d") % _cards.size()
		"surveil":
			return tr("Surveil %d") % _cards.size()
	return tr("Arrange Cards")


## Larghezza utile: le carte su una riga per corsia (al massimo 6), due corsie affiancate per
## scry e surveil.
func preferred_width() -> float:
	var n := clampi(_cards.size(), 1, 6)
	var lane := n * (CARD_SIZE.x + 10.0) - 10.0 + 22.0
	return lane * 2.0 + 14.0 if _two else lane


func subtitle() -> String:
	return DecisionOverlays.with_source(_p.message, _p)


func info() -> String:
	if _cards.is_empty():
		return tr("Nothing to arrange")
	if _two:
		return tr("Click a card to move it, drag it to change the order. The first card on top is the next you draw.")
	return tr("Drag the cards or use ◀ ▶ to change the order: the first one is 1st.")


func buttons() -> Array:
	var ids := _top.duplicate()
	var act := GameActions.ordered_cards(_p.type, ids)
	return [{"label": tr("CONFIRM"), "primary": true, "action": func() -> void: host.submit(self, act)}]
