class_name HandFan
extends Control
## Mano a ventaglio. La tua mano (in basso) è come su Arena, secondo il mockup
## `mockup-carte-mano-anim-a7.html`: carte di circa 150 px a 1600×900, su un arco da -12° a +12°,
## in parte sotto il bordo inferiore. Al passaggio del mouse la carta si raddrizza, sale e si
## ingrandisce (×1,42), le vicine si scostano e le altre si scuriscono. La mano dell'avversario
## (`flipped`) è una fila di dorsi in alto. I nodi CardView arrivano dal tavolo: qui si spostano e
## si dispongono.

# --- mano in basso (misure del mockup, in larghezze della carta: 150 px a 1600×900) -------------
## Larghezza della carta rispetto all'altezza del controllo (150 px su 252).
const CARD_W := 0.595
## Distanza tra i centri di due carte vicine (70 px).
const SPACING := 70.0 / 150.0
## Inclinazione massima delle carte ai lati e passo tra due carte.
const MAX_ANGLE := 12.0
const ANGLE_STEP := 4.0
## Raggio dell'arco su cui le carte ai lati si abbassano (14 px a 12°).
const ARC := 640.0 / 150.0
## Parte della carta sotto il bordo inferiore del controllo (70 px).
const HIDDEN := 70.0 / 150.0
## Con `whole_cards` le carte, tutte dentro il controllo, sono un po' più piccole: salgono meno
## sopra le terre del campo di battaglia.
const WHOLE_SCALE := 0.85
## Origine della rotazione e dell'ingrandimento: 140% dell'altezza dall'alto, cioè 0,9 altezze
## sotto il centro della carta (transform-origin: 50% 140%).
const PIVOT_BELOW := 0.9
## Al passaggio del mouse: sollevamento (118 px), ingrandimento, scostamento delle vicine
## (26 px) e luminosità delle altre.
const LIFT := 118.0 / 150.0
const HOVER_SCALE := 1.42
const NEIGHBOUR_SHIFT := 26.0 / 150.0
const DIM := 0.7
const TWEEN_TIME := 0.22

# --- dorsi dell'avversario ----------------------------------------------------------------------
const OVERLAP := 0.78

## Mano dell'avversario: fila di dorsi in alto, niente sollevamento.
var flipped: bool = false
## Solo `flipped`: altezza della carta rispetto all'altezza del controllo.
var card_height: float = 0.78
## Solo `flipped`: sovrapposizione tra carte vicine (frazione della larghezza visibile per carta).
var overlap: float = OVERLAP
## Mano in basso tutta dentro il controllo, niente sotto il bordo inferiore (replay: sotto c'è
## la barra dei comandi).
var whole_cards: bool = false:
	set(v):
		if v == whole_cards:
			return
		whole_cards = v
		_layout(false)

var _views: Array[CardView] = []
var _base: Dictionary = {} # CardView -> {pos, rot, scale}
var _hovered: CardView = null
var _tweens: Dictionary = {}
var _hover_serial := 0
## Metà larghezza massima del ventaglio attorno al centro (pixel del controllo): il tavolo la
## riduce quando la barra delle decisioni entra nello spazio della mano. INF = tutto il controllo.
var max_half: float = INF:
	set(v):
		if is_equal_approx(v, max_half):
			return
		max_half = v
		_layout(false)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_layout)


func set_cards(views: Array) -> void:
	for old in _tweens.keys():
		if not is_instance_valid(old) or not views.has(old):
			_kill(old)
	for old in _views:
		if is_instance_valid(old) and not views.has(old):
			_reset_card(old)
	_views.clear()
	var i := 0
	for v: CardView in views:
		_views.append(v)
		if v.get_parent() != self:
			if v.get_parent() != null:
				v.reparent(self, false)
			else:
				add_child(v)
		move_child(v, i)
		v.hover_zoom = false
		if not v.hovered.is_connected(_on_hovered):
			v.hovered.connect(_on_hovered.bind(v))
		i += 1
	if _hovered != null and not _views.has(_hovered):
		_hovered = null
	_layout(false)


func views() -> Array[CardView]:
	return _views.duplicate()


func hovered_card() -> CardView:
	return _hovered


## Posizioni delle carte della mano in basso (funzione pura, per il layout e i test). `n` carte in
## un controllo `area`; `hovered` è l'indice della carta sotto il mouse (-1 nessuna). Per ogni
## carta: `center` (coordinate del controllo), `rot` in gradi, `width` in pixel (già ingrandita),
## `dim` (true se va scurita). `whole`: niente sotto il bordo inferiore, nemmeno le carte ruotate.
static func fan_slots(n: int, area: Vector2, hovered := -1, half_limit := INF, whole := false) -> Array:
	var out: Array = []
	if n <= 0:
		return out
	var w := area.y * CARD_W * (WHOLE_SCALE if whole else 1.0)
	var h := w * CardView.DEFAULT_SIZE.y / CardView.DEFAULT_SIZE.x
	var step := minf(ANGLE_STEP, 2.0 * MAX_ANGLE / maxf(n - 1, 1))
	var mid := (n - 1) / 2.0
	var spacing := w * SPACING
	if n > 1:
		# Le carte ai lati, ruotate, restano dentro il controllo (a destra c'è la barra delle
		# decisioni): spostamento della rotazione più mezza carta ruotata.
		var edge := deg_to_rad(step * mid)
		var extra := PIVOT_BELOW * h * sin(edge) + w / 2.0 * cos(edge) + h / 2.0 * sin(edge)
		var half := area.x / 2.0
		if half_limit < half:
			# Spazio ridotto (barra delle decisioni): anche le vicine scostate restano fuori.
			half = half_limit
			extra += NEIGHBOUR_SHIFT * w
		spacing = minf(spacing, (half - extra) / mid)
	spacing = maxf(spacing, w * 0.15)
	var y0 := area.y + HIDDEN * w - h / 2.0
	if whole:
		# La carta più bassa è quella più ruotata: il suo angolo inferiore tocca il bordo.
		var re := deg_to_rad(step * mid)
		var drop := (PIVOT_BELOW * h + ARC * w) * (1.0 - cos(re))
		y0 = area.y - drop - (w / 2.0 * sin(re) + h / 2.0 * cos(re))
	var shift := NEIGHBOUR_SHIFT * w
	for i in n:
		var d := i - mid
		var x := area.x / 2.0 + d * spacing
		if hovered >= 0 and i != hovered:
			x += -shift if i < hovered else shift
		if i == hovered:
			out.append({"center": Vector2(x, y0 - LIFT * w - PIVOT_BELOW * h * (HOVER_SCALE - 1.0)),
				"rot": 0.0, "width": w * HOVER_SCALE, "dim": false})
			continue
		var ang := d * step
		var r := deg_to_rad(ang)
		# Rotazione attorno all'origine sotto la carta, poi l'abbassamento sull'arco.
		var c := Vector2(x + PIVOT_BELOW * h * sin(r), y0 + PIVOT_BELOW * h * (1.0 - cos(r)) \
				+ ARC * w * (1.0 - cos(r)))
		out.append({"center": c, "rot": ang, "width": w, "dim": hovered >= 0})
	return out


func _layout(animate := false) -> void:
	_base.clear()
	var n := _views.size()
	if n == 0:
		return
	if flipped:
		_layout_backs()
		return
	var rest := fan_slots(n, size, -1, max_half, whole_cards)
	var hi := _views.find(_hovered) if _hovered != null else -1
	var now := fan_slots(n, size, hi, max_half, whole_cards) if hi >= 0 else rest
	for i in n:
		var v := _views[i]
		var b: Dictionary = rest[i]
		_base[v] = {"pos": (b["center"] as Vector2) - CardView.DEFAULT_SIZE / 2.0, "rot": b["rot"],
			"scale": float(b["width"]) / CardView.DEFAULT_SIZE.x}
		_place(v, now[i], animate)
	_update_hit_area()
	# Ordine dei figli = ordine del ventaglio; la carta sollevata per ultima, così vince il mouse
	# dove copre le vicine (la scelta del controllo sotto il mouse segue l'albero, non lo z_index).
	for i in n:
		move_child(_views[i], i)
	if hi >= 0:
		move_child(_hovered, get_child_count() - 1)


## Dorsi dell'avversario: fila dritta che poggia sul bordo superiore.
func _layout_backs() -> void:
	var n := _views.size()
	var s := size.y * card_height / CardView.DEFAULT_SIZE.y
	var cw := CardView.DEFAULT_SIZE.x * s
	var ch := CardView.DEFAULT_SIZE.y * s
	var spacing := minf(cw * overlap, (size.x - cw) / maxf(n - 1, 1))
	spacing = maxf(spacing, cw * 0.15)
	var mid := (n - 1) / 2.0
	for i in n:
		var v := _views[i]
		var c := Vector2(size.x / 2.0 + (i - mid) * spacing, ch / 2.0)
		var b := {"pos": c - CardView.DEFAULT_SIZE / 2.0, "rot": 0.0, "scale": s}
		_base[v] = b
		_kill(v)
		v.size = CardView.DEFAULT_SIZE
		v.pivot_offset = CardView.DEFAULT_SIZE / 2.0
		v.position = b["pos"]
		v.rotation_degrees = 0.0
		v.scale = Vector2.ONE * s
		v.z_index = 0


## Ascissa (nelle coordinate del controllo) del bordo destro dell'ultima carta, senza rotazioni.
func content_right() -> float:
	var r := 0.0
	for v in _views:
		if _base.has(v):
			var b: Dictionary = _base[v]
			var center: Vector2 = b["pos"] + CardView.DEFAULT_SIZE / 2.0
			r = maxf(r, center.x + CardView.DEFAULT_SIZE.x * float(b["scale"]) / 2.0)
	return r


func _place(v: CardView, slot: Dictionary, animate: bool) -> void:
	_kill(v)
	v.size = CardView.DEFAULT_SIZE
	v.pivot_offset = CardView.DEFAULT_SIZE / 2.0
	var pos: Vector2 = (slot["center"] as Vector2) - CardView.DEFAULT_SIZE / 2.0
	var sc := Vector2.ONE * float(slot["width"]) / CardView.DEFAULT_SIZE.x
	var rot: float = slot["rot"]
	v.z_index = 20 if v == _hovered else 0
	v.dimmed = bool(slot["dim"])
	if not animate or not is_visible_in_tree():
		v.position = pos
		v.rotation_degrees = rot
		v.scale = sc
		return
	# Come il mockup: 0,22 s con un leggero rimbalzo (cubic-bezier(.2,.8,.2,1.2)).
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(v, "position", pos, TWEEN_TIME)
	t.tween_property(v, "rotation_degrees", rot, TWEEN_TIME)
	t.tween_property(v, "scale", sc, TWEEN_TIME)
	_tweens[v] = t


## La carta sollevata resta "sotto il mouse" anche nello spazio che ha lasciato in basso: senza,
## il mouse sulla parte bassa della carta la farebbe ricadere e risalire di continuo.
func _update_hit_area() -> void:
	for v in _views:
		v.hit_extra = Rect2()
	if _hovered == null or not _base.has(_hovered):
		return
	var i := _views.find(_hovered)
	var slot: Dictionary = fan_slots(_views.size(), size, i, max_half, whole_cards)[i]
	var s := float(slot["width"]) / CardView.DEFAULT_SIZE.x
	var center: Vector2 = slot["center"]
	var w := float(_base[_hovered]["scale"]) * CardView.DEFAULT_SIZE.x
	var bottom := center.y + CardView.DEFAULT_SIZE.y * s / 2.0
	# Rettangolo del posto lasciato libero (largo quanto la carta a riposo), fino in fondo.
	var r := Rect2(center.x - w / 2.0, bottom - 2.0, w, size.y + (0.0 if whole_cards else HIDDEN * w) - bottom + 2.0)
	if r.size.y <= 0.0:
		return
	# In coordinate locali della carta (scala `s`, rotazione 0, perno al centro).
	var local := Rect2((r.position - center) / s + CardView.DEFAULT_SIZE / 2.0, r.size / s)
	_hovered.hit_extra = local


func _on_hovered(_id: int, inside: bool, v: CardView) -> void:
	if flipped or v.get_parent() != self or not _base.has(v):
		return
	if inside:
		_hover_serial += 1
		if _hovered == v:
			return
		_hovered = v
		_layout(true)
	elif _hovered == v:
		# Rimandato: l'uscita arriva anche mentre il tavolo si libera (non si possono spostare figli).
		_unhover.call_deferred(v, _hover_serial)


func _unhover(v: CardView, serial: int) -> void:
	if _hovered != v or serial != _hover_serial or not is_instance_valid(v) or v.get_parent() != self:
		return
	_hovered = null
	_layout(true)


func _reset_card(v: CardView) -> void:
	_kill(v)
	v.z_index = 0
	v.dimmed = false
	v.hit_extra = Rect2()
	if v == _hovered:
		_hovered = null


func _kill(v: CardView) -> void:
	var t: Tween = _tweens.get(v)
	if t != null and t.is_valid():
		t.kill()
	_tweens.erase(v)
