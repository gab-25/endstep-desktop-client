class_name HandFan
extends Control
## Mano a ventaglio. Le carte poggiano sul bordo inferiore (in alto se `flipped`, per la mano
## dell'avversario) e ruotano attorno al centro. Al passaggio del mouse la carta si raddrizza, sale
## e si ingrandisce. I nodi CardView arrivano dal tavolo: qui si spostano e si dispongono.

const ARC_RADIUS := 3.2
const MAX_SPREAD_DEG := 36.0
const OVERLAP := 0.78
const HOVER_SCALE := 1.35
const HOVER_RAISE := 0.38

## Mano dell'avversario: ventaglio capovolto in alto, niente sollevamento.
var flipped: bool = false
## Altezza della carta rispetto all'altezza del controllo.
var card_height: float = 0.78
## Apertura massima del ventaglio in gradi (0: carte dritte in fila).
var max_spread_deg: float = MAX_SPREAD_DEG
## Sovrapposizione tra carte vicine (frazione della larghezza visibile per carta).
var overlap: float = OVERLAP

var _views: Array[CardView] = []
var _base: Dictionary = {} # CardView -> {pos, rot, scale}
var _hovered: CardView = null
var _tweens: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_layout)


func set_cards(views: Array) -> void:
	for old in _tweens.keys():
		if not is_instance_valid(old) or not views.has(old):
			_kill(old)
			if is_instance_valid(old):
				old.z_index = 0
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
	_layout()


func views() -> Array[CardView]:
	return _views.duplicate()


func _layout() -> void:
	_base.clear()
	var n := _views.size()
	if n == 0:
		return
	var s := size.y * card_height / CardView.DEFAULT_SIZE.y
	var cw := CardView.DEFAULT_SIZE.x * s
	var ch := CardView.DEFAULT_SIZE.y * s
	var spacing := minf(cw * overlap, (size.x - cw) / maxf(n - 1, 1))
	spacing = maxf(spacing, cw * 0.15)
	# Le carte ruotano attorno a un punto sotto la mano (sopra, se capovolta), come un ventaglio.
	var radius := ch * ARC_RADIUS
	var step := rad_to_deg(asin(clampf(spacing / radius, -1.0, 1.0)))
	step = minf(step, max_spread_deg / maxf(n - 1, 1))
	var mid := (n - 1) / 2.0
	var dir := -1.0 if flipped else 1.0
	var pivot := Vector2(size.x / 2.0, (ch / 2.0 - radius) if flipped else (size.y - ch / 2.0 + radius))
	for i in n:
		var v := _views[i]
		var ang := (i - mid) * step * dir
		var c := pivot + Vector2(0, -radius * dir).rotated(deg_to_rad(ang))
		if max_spread_deg <= 0.0:
			# Fila dritta: stesso passo, nessuna rotazione.
			c = Vector2(size.x / 2.0 + (i - mid) * spacing, pivot.y - radius * dir)
		var b := {"pos": c - CardView.DEFAULT_SIZE / 2.0, "rot": ang, "scale": s}
		_base[v] = b
		if v == _hovered:
			_apply_hover(v, false)
		else:
			_apply(v, b)


## Ascissa (nelle coordinate del controllo) del bordo destro dell'ultima carta, senza rotazioni.
func content_right() -> float:
	var r := 0.0
	for v in _views:
		if _base.has(v):
			var b: Dictionary = _base[v]
			var center: Vector2 = b["pos"] + CardView.DEFAULT_SIZE / 2.0
			r = maxf(r, center.x + CardView.DEFAULT_SIZE.x * float(b["scale"]) / 2.0)
	return r


func _apply(v: CardView, b: Dictionary) -> void:
	_kill(v)
	v.size = CardView.DEFAULT_SIZE
	v.pivot_offset = CardView.DEFAULT_SIZE / 2.0
	v.position = b["pos"]
	v.rotation_degrees = b["rot"]
	v.scale = Vector2.ONE * float(b["scale"])
	v.z_index = 0


func _on_hovered(_id: int, inside: bool, v: CardView) -> void:
	if flipped or v.get_parent() != self or not _base.has(v):
		return
	if inside:
		_hovered = v
		_apply_hover(v, true)
	else:
		if _hovered == v:
			_hovered = null
		_kill(v)
		v.z_index = 0
		var b: Dictionary = _base[v]
		var t := create_tween().set_parallel(true)
		t.tween_property(v, "position", b["pos"], 0.12)
		t.tween_property(v, "rotation_degrees", b["rot"], 0.12)
		t.tween_property(v, "scale", Vector2.ONE * float(b["scale"]), 0.12)
		_tweens[v] = t


func _apply_hover(v: CardView, animate: bool) -> void:
	var b: Dictionary = _base[v]
	var s := float(b["scale"]) * HOVER_SCALE
	var pos: Vector2 = b["pos"] - Vector2(0, CardView.DEFAULT_SIZE.y * float(b["scale"]) * HOVER_RAISE)
	v.z_index = 20
	_kill(v)
	if not animate:
		v.position = pos
		v.rotation_degrees = 0.0
		v.scale = Vector2.ONE * s
		return
	var t := create_tween().set_parallel(true)
	t.tween_property(v, "position", pos, 0.12)
	t.tween_property(v, "rotation_degrees", 0.0, 0.12)
	t.tween_property(v, "scale", Vector2.ONE * s, 0.12)
	_tweens[v] = t


func _kill(v: CardView) -> void:
	var t: Tween = _tweens.get(v)
	if t != null and t.is_valid():
		t.kill()
	_tweens.erase(v)
