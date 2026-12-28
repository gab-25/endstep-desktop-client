class_name EventAnimator
extends Node
## Coda di animazioni e suoni alimentata dagli eventi di gioco. Il tavolo resta guidato dallo
## stato: qui ci sono solo effetti passeggeri (carta fantasma, impulsi, frecce, banner del turno),
## disegnati sul livello `overlay_layer()` del tavolo con `mouse_filter` ignorato, quindi non
## bloccano mai l'input né ritardano il rendering dello stato.

signal drained()

const BASE_DURATION := 0.35
## Oltre questo lavoro residuo, una richiesta per il giocatore locale svuota la coda.
const FLUSH_LIMIT := 1.5
const MAX_PENDING := 40
const RED := Color("#ff6a5a")
const BLUE := Color("#5fb4ff")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")

## Iniettabili (test); di default gli autoload.
var sfx: Node = null
var settings: Node = null
## Se false, il tempo avanza solo con `advance()` (test).
var auto_process := true
var table: Table = null
## Quante animazioni (Tween) sono state avviate: serve ai test.
var tweens_created := 0
## Eventi in coda, compreso quello in corso.
var pending: int = 0

var _queue: Array = [] # {event, dur}
var _left := 0.0 # tempo residuo dell'elemento in corso
var _busy := false
var _fx: Array[Node] = []
var _fx_tweens: Array[Tween] = []
var _tinted: Array[Control] = []
var _prop_tweens: Dictionary = {}


func attach_table(t: Table) -> void:
	table = t


func _ready() -> void:
	set_process(auto_process)


func _process(delta: float) -> void:
	advance(delta)


# --- impostazioni -----------------------------------------------------------------------------

func _setting(key: String, def: Variant) -> Variant:
	var s := settings if settings != null else get_node_or_null("/root/Settings")
	if s == null:
		return def
	var v: Variant = s.get_value("visuals", key)
	return def if v == null else v


func _effects() -> String:
	return str(_setting("effects", "full"))


func _speed() -> float:
	return maxf(0.1, float(_setting("animation_speed", 1.0)))


func _play(id: String) -> void:
	var s := sfx if sfx != null else get_node_or_null("/root/Sfx")
	if s != null and id != "":
		s.play(id)


## Durata in secondi di un evento con le impostazioni correnti.
func duration_for(ev: Dictionary) -> float:
	var fx := _effects()
	if fx == "off":
		return 0.0
	var d := BASE_DURATION * _weight(str(ev.get("type", ""))) / _speed()
	return d * 0.5 if fx == "subtle" else d


static func _weight(type: String) -> float:
	match type:
		"SPELL_CAST":
			return 1.4
		"ATTACKERS_DECLARED":
			return 1.4
		"TURN_BEGAN":
			return 2.2
	return 1.0


# --- mappa evento -> suono --------------------------------------------------------------------

func sound_for(ev: Dictionary) -> String:
	match str(ev.get("type", "")):
		"CARD_ZONE_CHANGE":
			return "draw" if _is_draw(ev) else ""
		"LAND_PLAYED":
			return "land"
		"SPELL_CAST":
			return "cast"
		"SPELL_RESOLVED":
			return "resolve"
		"ATTACKERS_DECLARED":
			return "attack" if not _attackers(ev).is_empty() else ""
		"BLOCKERS_DECLARED":
			return "" if ev.has("amount") and Card.to_int(ev["amount"]) == 0 else "block"
		"PLAYER_DAMAGED", "CARD_DAMAGED":
			return "damage"
		"PLAYER_LIFE_CHANGED":
			return "life_gain" if Card.to_int(ev.get("newValue")) > Card.to_int(ev.get("oldValue")) else "life_loss"
		"CARD_COUNTERS":
			return "counter"
		"SHUFFLE":
			return "shuffle"
		"CARD_REVEALED":
			return "reveal"
		"TURN_BEGAN":
			return "turn_start"
		"GAME_OUTCOME":
			# `playerIndex` è il vincitore ("Winner: Player B"). Lo spettatore non sente nulla.
			var local: int = table.feed.local_seat if table != null and table.feed != null else -1
			if local < 0 or not ev.has("playerIndex"):
				return ""
			return "win" if Card.to_int(ev["playerIndex"], -2) == local else "lose"
	return ""


static func _is_draw(ev: Dictionary) -> bool:
	return str(ev.get("fromZone", "")) == "Library" and str(ev.get("toZone", "")) == "Hand"


static func _attackers(ev: Dictionary) -> Array:
	var a: Variant = ev.get("attackerIds")
	return a if a is Array else []


# --- coda -------------------------------------------------------------------------------------

func enqueue(ev: Dictionary) -> void:
	if sound_for(ev) == "" and not _animates(ev):
		return
	_queue.append({"event": ev, "dur": duration_for(ev)})
	if _queue.size() > MAX_PENDING:
		# Come il flush: gli effetti più vecchi si scartano, dei loro suoni resta il più recente.
		var dropped: Array = _queue.slice(0, _queue.size() - MAX_PENDING)
		_queue = _queue.slice(_queue.size() - MAX_PENDING)
		_play(_last_sound(dropped))
	_refresh_pending()
	if not _busy:
		_start_next()


func _animates(ev: Dictionary) -> bool:
	return str(ev.get("type", "")) in ["TURN_BEGAN", "SPELL_CAST", "PLAYER_DAMAGED", "CARD_DAMAGED"]


func _refresh_pending() -> void:
	pending = _queue.size() + (1 if _busy else 0)


## Secondi di lavoro ancora da fare (elemento in corso più la coda).
func remaining_seconds() -> float:
	var t := _left if _busy else 0.0
	for q in _queue:
		t += float(q["dur"])
	return t


func advance(delta: float) -> void:
	var guard := 0
	while delta > 0.0 or (_busy and _left <= 0.0):
		guard += 1
		if guard > 1000:
			break
		if not _busy:
			if _queue.is_empty():
				break
			_start_next()
			continue
		if _left > delta:
			_left -= delta
			break
		delta -= _left
		_left = 0.0
		_busy = false
		_refresh_pending()
		if _queue.is_empty():
			_cleanup_fx()
			drained.emit()
			break
		_start_next()


func _start_next() -> void:
	if _queue.is_empty():
		_busy = false
		_refresh_pending()
		return
	var item: Dictionary = _queue.pop_front()
	_busy = true
	_left = float(item["dur"])
	_refresh_pending()
	var ev: Dictionary = item["event"]
	_play(sound_for(ev))
	if _left > 0.0:
		_run_effect(ev, _left)
	if _left <= 0.0:
		# Durata zero (effetti spenti): passa subito al prossimo.
		_busy = false
		_refresh_pending()
		if _queue.is_empty():
			drained.emit()
		else:
			_start_next()


## Una richiesta per il giocatore locale con troppo lavoro in coda: salta le animazioni rimaste,
## tiene al massimo il suono dell'ultimo evento e mostra subito la decisione.
func on_prompt(prompt: PendingAction, can_act: bool) -> void:
	if prompt == null or not can_act or remaining_seconds() <= FLUSH_LIMIT:
		return
	flush()


func _last_sound(items: Array) -> String:
	for i in range(items.size() - 1, -1, -1):
		var snd := sound_for(items[i]["event"])
		if snd != "":
			return snd
	return ""


func flush() -> void:
	var last := _last_sound(_queue)
	_queue.clear()
	_busy = false
	_left = 0.0
	_cleanup_fx()
	_refresh_pending()
	_play(last)
	drained.emit()


# --- effetti ----------------------------------------------------------------------------------

## Se `owner`/`key` sono dati, ferma il tween precedente sulla stessa proprietà dello stesso nodo.
func _tween(owner: Object = null, key: String = "") -> Tween:
	tweens_created += 1
	if owner != null:
		var k := "%d:%s" % [owner.get_instance_id(), key]
		var old: Tween = _prop_tweens.get(k)
		if old != null and old.is_valid():
			old.kill()
		_prop_tweens[k] = null
	var tw := create_tween()
	if owner != null:
		_prop_tweens["%d:%s" % [owner.get_instance_id(), key]] = tw
	_fx_tweens.append(tw)
	return tw


func _cleanup_fx() -> void:
	for tw in _fx_tweens:
		if tw != null and tw.is_valid():
			tw.kill()
	_fx_tweens.clear()
	_prop_tweens.clear()
	for n in _fx:
		if is_instance_valid(n):
			n.queue_free()
	_fx.clear()
	for c in _tinted:
		if is_instance_valid(c):
			c.modulate = Color.WHITE
	_tinted.clear()
	if table != null:
		# Riporta i nodi toccati dagli impulsi allo stato neutro.
		for seat in table.player_count():
			var l := table.life_label(seat)
			if l != null:
				l.scale = Vector2.ONE
				l.modulate = Color.WHITE


func _layer() -> Node:
	if table == null or not is_instance_valid(table):
		return null
	return table.overlay_layer()


func _add_fx(n: Control) -> Control:
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer().add_child(n)
	_fx.append(n)
	return n


func _run_effect(ev: Dictionary, dur: float) -> void:
	if table == null or not is_instance_valid(table) or not table.is_inside_tree():
		return
	var full := _effects() == "full"
	match str(ev.get("type", "")):
		"CARD_ZONE_CHANGE":
			if _is_draw(ev):
				_fx_draw(Card.to_int(ev.get("zoneOwnerIndex"), -1), dur)
		"LAND_PLAYED":
			_flash_card(Card.to_int(ev.get("cardId"), -1), GOLD_LIGHT, dur)
		"SPELL_CAST":
			_fx_cast(ev, dur)
		"SPELL_RESOLVED", "CARD_COUNTERS", "CARD_REVEALED":
			_flash_card(Card.to_int(ev.get("cardId"), -1), GOLD_LIGHT, dur)
		"ATTACKERS_DECLARED":
			_fx_attack(ev, dur)
		"PLAYER_DAMAGED":
			_fx_player_hit(Card.to_int(ev.get("playerIndex"), -1), Card.to_int(ev.get("amount")), dur, full)
		"CARD_DAMAGED":
			_flash_card(Card.to_int(ev.get("targetCardId"), -1), RED, dur)
		"TURN_BEGAN":
			_fx_banner(ev, dur)


func _flash_card(card_id: int, col: Color, dur: float) -> void:
	var v := table.view_for(card_id)
	if v == null:
		return
	_tinted.append(v)
	v.modulate = col.lerp(Color.WHITE, 0.2) * 1.4
	_tween(v, "modulate").tween_property(v, "modulate", Color.WHITE, dur * 1.5)


func _ghost(text: String, size: Vector2) -> Control:
	var p := Panel.new()
	p.size = size
	p.pivot_offset = size / 2.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1d1712")
	sb.border_color = GOLD
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	p.add_theme_stylebox_override("panel", sb)
	if text != "":
		var l := Label.new()
		l.text = text
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.set_anchors_preset(Control.PRESET_FULL_RECT)
		l.add_theme_font_size_override("font_size", 12)
		l.add_theme_color_override("font_color", INK)
		p.add_child(l)
	return _add_fx(p) as Control


func _fly(g: Control, from: Vector2, to: Vector2, dur: float, end_scale: float) -> void:
	g.position = from - g.size / 2.0
	var tw := _tween()
	tw.set_parallel(true)
	tw.tween_property(g, "position", to - g.size / 2.0, dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(g, "scale", Vector2(end_scale, end_scale), dur)
	tw.tween_property(g, "modulate:a", 0.0, dur * 0.4).set_delay(dur * 0.6)


func _fx_draw(seat: int, dur: float) -> void:
	if seat < 0:
		return
	var g := _ghost("", Vector2(46, 64))
	_fly(g, table.fx_point(seat, "library"), table.fx_point(seat, "hand"), dur, 1.0)


func _fx_cast(ev: Dictionary, dur: float) -> void:
	var seat := Card.to_int(ev.get("playerIndex"), -1)
	var g := _ghost(str(ev.get("cardName", "")), Vector2(84, 118))
	_fly(g, table.fx_point(seat, "hand"), table.fx_point(seat, "stack"), dur, 0.8)


## Punto globale verso cui punta la freccia di un attaccante. Nell'ordine: `defenderIndex`
## dell'evento (oggi il server non lo manda), `attackingDefenderId` della carta nello stato
## (negativo = giocatore al posto -(id+1), altrimenti id del planeswalker o della battaglia,
## come nel sito), infine il difensore più probabile secondo il tavolo.
## Per un giocatore la punta si ferma accanto alla sua vita (Table.arrow_point).
func attack_target(ev: Dictionary, attacker_id: int) -> Vector2:
	var v := table.view_for(attacker_id)
	var from := v.global_center() if v != null else table.get_global_rect().get_center()
	var d := Card.to_int(ev.get("defenderIndex"), -1) if ev.get("defenderIndex") != null else -1
	if d >= 0:
		return table.arrow_point(d, from)
	if v != null and v.card != null and v.card.raw.get("attackingDefenderId") != null:
		var did := Card.to_int(v.card.raw["attackingDefenderId"], 0)
		if did < 0:
			return table.arrow_point(-did - 1, from)
		var target := table.view_for(did)
		if target != null:
			return target.global_center()
	return table.arrow_point(table.default_defender(Card.to_int(ev.get("playerIndex"), -1)), from)


func _fx_attack(ev: Dictionary, dur: float) -> void:
	for id in _attackers(ev):
		var v := table.view_for(Card.to_int(id, -1))
		if v == null:
			continue
		var from := v.global_center()
		var arrow := _arrow(from, attack_target(ev, v.card.id if v.card != null else -1))
		arrow.modulate.a = 0.0
		var tw := _tween()
		tw.tween_property(arrow, "modulate:a", 1.0, dur * 0.3)
		tw.tween_interval(dur * 0.4)
		tw.tween_property(arrow, "modulate:a", 0.0, dur * 0.3)
		_flash_card(v.card.id if v.card != null else -1, RED, dur)


func _arrow(from: Vector2, to: Vector2) -> Control:
	var root := Control.new()
	var dir := (to - from).normalized()
	var tip := to - dir * 28.0
	var line := Line2D.new()
	line.width = 5.0
	line.default_color = RED
	line.points = PackedVector2Array([from, tip])
	root.add_child(line)
	var head := Polygon2D.new()
	var n := Vector2(-dir.y, dir.x)
	head.polygon = PackedVector2Array([tip + dir * 14.0, tip + n * 11.0, tip - n * 11.0])
	head.color = RED
	root.add_child(head)
	return _add_fx(root) as Control


func _fx_player_hit(seat: int, amount: int, dur: float, full: bool) -> void:
	var l := table.life_label(seat)
	if l == null:
		return
	l.pivot_offset = l.size / 2.0
	l.modulate = Color(1.0, 0.5, 0.45)
	var tw := _tween(l, "life")
	tw.set_parallel(true)
	tw.tween_property(l, "scale", Vector2(1.25, 1.25), dur * 0.3)
	tw.tween_property(l, "scale", Vector2.ONE, dur * 0.7).set_delay(dur * 0.3)
	tw.tween_property(l, "modulate", Color.WHITE, dur * 1.5)
	if full and amount > 0:
		var f := Label.new()
		f.text = "-%d" % amount
		f.add_theme_font_size_override("font_size", 26)
		f.add_theme_color_override("font_color", RED)
		f.add_theme_color_override("font_outline_color", Color.BLACK)
		f.add_theme_constant_override("outline_size", 6)
		_add_fx(f)
		var start := table.fx_point(seat, "life") + Vector2(40, -30)
		f.position = start
		tw.tween_property(f, "position:y", start.y - 36.0, dur)
		tw.tween_property(f, "modulate:a", 0.0, dur * 0.4).set_delay(dur * 0.6)


func _fx_banner(ev: Dictionary, dur: float) -> void:
	var l := Label.new()
	l.text = tr("Turn %d · %s") % [Card.to_int(ev.get("turnNumber")), str(ev.get("playerName", ""))]
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 34)
	l.add_theme_color_override("font_color", GOLD_LIGHT)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 8)
	_add_fx(l)
	var center := table.get_global_rect().get_center()
	l.reset_size()
	l.position = center - l.size / 2.0 - Vector2(0, 40)
	l.modulate.a = 0.0
	var tw := _tween()
	tw.tween_property(l, "modulate:a", 1.0, dur * 0.25)
	tw.tween_interval(dur * 0.5)
	tw.tween_property(l, "modulate:a", 0.0, dur * 0.25)
