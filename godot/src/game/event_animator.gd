class_name EventAnimator
extends Node
## Coda di animazioni e suoni alimentata dagli eventi di gioco. Il tavolo resta guidato dallo
## stato: qui ci sono solo effetti passeggeri (carta fantasma, impulsi, frecce, banner del turno),
## disegnati sul livello `overlay_layer()` del tavolo con `mouse_filter` ignorato, quindi non
## bloccano mai l'input né ritardano il rendering dello stato.
## Animazioni del mockup `mockup-carte-mano-anim-a7.html`: lanciare (la carta cresce al centro con
## un bagliore dorato e si posa sulla pila), attaccare (slancio, bordo rosso, freccia), danno
## (scossa, lampo rosso, "−N" che sale), pescare (dal grimorio, si gira, vola in mano), morire
## (grigia e inclinata, scivola nel cimitero e svanisce). Tappare e stappare non hanno un evento:
## le avvia il tavolo quando lo stato cambia (`animate_tap`), fuori dalla coda.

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
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
## Tappare: durata della rotazione di 90° (con un piccolo rimbalzo) e intervallo minimo tra due
## suoni (lo stappare di tutte le terre a inizio turno fa un suono solo).
const TAP_TIME := 0.26
const TAP_SOUND_GAP_MS := 150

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
var _shaken: Array[CardView] = []
var _last_tap_sound := -100000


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
	var w := _weight(str(ev.get("type", "")))
	if _is_draw(ev):
		w = 1.4
	elif _is_death(ev):
		w = 1.8
	var d := BASE_DURATION * w / _speed()
	return d * 0.5 if fx == "subtle" else d


static func _weight(type: String) -> float:
	match type:
		"SPELL_CAST":
			return 2.0
		"ATTACKERS_DECLARED":
			return 1.4
		"PLAYER_DAMAGED", "CARD_DAMAGED":
			return 1.6
		"TURN_BEGAN":
			return 2.2
	return 1.0


# --- mappa evento -> suono --------------------------------------------------------------------

func sound_for(ev: Dictionary) -> String:
	match str(ev.get("type", "")):
		"CARD_ZONE_CHANGE":
			if _is_draw(ev):
				return "draw"
			return "die" if _is_death(ev) else ""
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
	return str(ev.get("type", "")) == "CARD_ZONE_CHANGE" and str(ev.get("fromZone", "")) == "Library" \
			and str(ev.get("toZone", "")) == "Hand"


## Un permanente che va dal campo al cimitero (muore, è distrutto o sacrificato).
static func _is_death(ev: Dictionary) -> bool:
	return str(ev.get("type", "")) == "CARD_ZONE_CHANGE" and str(ev.get("fromZone", "")) == "Battlefield" \
			and str(ev.get("toZone", "")) == "Graveyard"


static func _attackers(ev: Dictionary) -> Array:
	var a: Variant = ev.get("attackerIds")
	return a if a is Array else []


# --- coda -------------------------------------------------------------------------------------

func enqueue(ev: Dictionary) -> void:
	if sound_for(ev) == "" and not _animates(ev):
		return
	_queue.append(_snapshot({"event": ev, "dur": duration_for(ev)}))
	if _queue.size() > MAX_PENDING:
		# Come il flush: gli effetti più vecchi si scartano, dei loro suoni resta il più recente.
		var dropped: Array = _queue.slice(0, _queue.size() - MAX_PENDING)
		_queue = _queue.slice(_queue.size() - MAX_PENDING)
		_play(_last_sound(dropped))
	_refresh_pending()
	if not _busy:
		_start_next()


func _animates(ev: Dictionary) -> bool:
	return str(ev.get("type", "")) in ["TURN_BEGAN", "SPELL_CAST", "PLAYER_DAMAGED", "CARD_DAMAGED"] \
			or _is_draw(ev) or _is_death(ev)


## Quello che serve all'effetto e che lo stato successivo può cancellare, preso all'arrivo
## dell'evento (gli eventi arrivano prima dello stato): dove si vedeva la carta che muore o che si
## lancia dalla mano, e quali carte c'erano in mano prima di pescare.
func _snapshot(item: Dictionary) -> Dictionary:
	if table == null or not is_instance_valid(table):
		return item
	var ev: Dictionary = item["event"]
	var id := -1
	if _is_death(ev) or str(ev.get("type", "")) == "SPELL_CAST":
		id = Card.to_int(ev.get("cardId"), -1)
	var v := table.view_for(id) if id >= 0 else null
	if v != null and v.is_visible_in_tree():
		item["center"] = v.global_center()
		item["width"] = v.size.x * v.get_global_transform().get_scale().x
		item["rot"] = v.get_global_transform().get_rotation()
		item["view_id"] = v.get_instance_id()
	if _is_draw(ev):
		var ids := {}
		for hv in table.hand_views(Card.to_int(ev.get("zoneOwnerIndex"), -1)):
			if hv.card != null:
				ids[hv.card.id] = true
		item["hand_before"] = ids
	return item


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
		_run_effect(item, _left)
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
	for v in _shaken:
		if is_instance_valid(v):
			v.fx_offset = Vector2.ZERO
			v.fx_rotation = 0.0
	_shaken.clear()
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


func _run_effect(item: Dictionary, dur: float) -> void:
	if table == null or not is_instance_valid(table) or not table.is_inside_tree():
		return
	var ev: Dictionary = item["event"]
	var full := _effects() == "full"
	match str(ev.get("type", "")):
		"CARD_ZONE_CHANGE":
			if _is_draw(ev):
				_fx_draw(item, dur)
			elif _is_death(ev):
				_fx_death(item, dur)
		"LAND_PLAYED":
			_flash_card(Card.to_int(ev.get("cardId"), -1), GOLD_LIGHT, dur)
		"SPELL_CAST":
			_fx_cast(item, dur)
		"SPELL_RESOLVED", "CARD_COUNTERS", "CARD_REVEALED":
			_flash_card(Card.to_int(ev.get("cardId"), -1), GOLD_LIGHT, dur)
		"ATTACKERS_DECLARED":
			_fx_attack(ev, dur)
		"PLAYER_DAMAGED":
			_fx_player_hit(Card.to_int(ev.get("playerIndex"), -1), Card.to_int(ev.get("amount")), dur, full)
		"CARD_DAMAGED":
			_fx_card_hit(Card.to_int(ev.get("targetCardId"), -1), Card.to_int(ev.get("amount")), dur, full)
		"TURN_BEGAN":
			_fx_banner(ev, dur)


## Tappare o stappare una carta già sul campo: rotazione di 90° con un piccolo rimbalzo (circa
## 97° e poi 90°). Fuori dalla coda: lo stato è già applicato, qui si anima solo il passaggio. Il
## suono parte anche con gli effetti spenti, come per gli eventi.
func animate_tap(v: CardView) -> void:
	if v == null or not is_instance_valid(v):
		return
	var now := Time.get_ticks_msec()
	if now - _last_tap_sound >= TAP_SOUND_GAP_MS:
		_last_tap_sound = now
		_play("tap")
	var fx := _effects()
	if fx == "off" or not v.is_inside_tree():
		return
	var to := 90.0 if v.tapped else 0.0
	var from := 0.0 if v.tapped else 90.0
	var d := TAP_TIME / _speed() * (0.5 if fx == "subtle" else 1.0)
	tweens_created += 1
	v.rotation_degrees = from
	var tw := v.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(v, "rotation_degrees", to, d)


func _flash_card(card_id: int, col: Color, dur: float) -> void:
	var v := table.view_for(card_id)
	if v == null:
		return
	_tinted.append(v)
	v.modulate = col.lerp(Color.WHITE, 0.2) * 1.4
	_tween(v, "modulate").tween_property(v, "modulate", Color.WHITE, dur * 1.5)


## Carta fantasma con l'immagine (o il dorso), angoli arrotondati e ombra, grande come una
## carta del tavolo (126×176) e centrata in `center`. Il materiale è suo (per la scala di grigi).
func _card_ghost(tex: Texture2D, center: Vector2) -> Control:
	var root := Control.new()
	root.size = CardView.DEFAULT_SIZE
	root.pivot_offset = CardView.DEFAULT_SIZE / 2.0
	root.position = center - CardView.DEFAULT_SIZE / 2.0
	var shadow := Panel.new()
	shadow.name = "Shadow"
	shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.set_corner_radius_all(int(CardView.DEFAULT_SIZE.x * CardView.CORNER))
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 5)
	shadow.add_theme_stylebox_override("panel", sb)
	root.add_child(shadow)
	var art := TextureRect.new()
	art.name = "Art"
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_SCALE
	art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	art.material = CardView.rounded_material().duplicate()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.texture = tex
	root.add_child(art)
	return _add_fx(root)


func _catalog() -> Node:
	return table.catalog if table != null and table.catalog != null else get_node_or_null("/root/CardCatalog")


func _card_texture(card_name: String) -> Texture2D:
	var cat := _catalog()
	if cat == null:
		return null
	return cat.texture(card_name, "normal") if card_name != "" else cat.card_back()


## Pescare: il dorso parte piccolo dal grimorio, si gira a metà strada e vola in mano. Se pesca il
## giocatore locale e lo stato è già arrivato, si gira sulla carta nuova della sua mano (il server
## non dice quale carta nell'evento); altrimenti resta il dorso.
func _fx_draw(item: Dictionary, dur: float) -> void:
	var ev: Dictionary = item["event"]
	var seat := Card.to_int(ev.get("zoneOwnerIndex"), -1)
	if seat < 0:
		return
	var cat := _catalog()
	var g := _card_ghost(cat.card_back() if cat != null else null, table.fx_point(seat, "library"))
	var art: TextureRect = g.get_node("Art")
	var to := table.fx_point(seat, "hand")
	g.scale = Vector2(0.45, 0.45)
	var tw := _tween()
	tw.set_parallel(true)
	tw.tween_property(g, "position", to - g.size / 2.0, dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(g, "scale:y", 1.1, dur * 0.55)
	tw.tween_property(g, "scale:x", 0.0, dur * 0.25)
	var before: Dictionary = item.get("hand_before", {})
	tw.tween_callback(func() -> void:
		var drawn := _drawn_card(seat, before)
		if drawn != null and cat != null:
			art.texture = cat.texture(drawn.name, "normal")).set_delay(dur * 0.25)
	tw.tween_property(g, "scale:x", 1.1, dur * 0.3).set_delay(dur * 0.25)
	tw.tween_property(g, "scale", Vector2.ONE, dur * 0.2).set_delay(dur * 0.55)
	tw.tween_property(g, "modulate:a", 0.0, dur * 0.2).set_delay(dur * 0.8)


## La carta comparsa nella mano di `seat` dopo l'evento (solo carte scoperte), o null.
func _drawn_card(seat: int, before: Dictionary) -> Card:
	if table == null or not is_instance_valid(table):
		return null
	for hv in table.hand_views(seat):
		if hv.card != null and not hv.card.is_hidden() and not before.has(hv.card.id):
			return hv.card
	return null


## Lanciare: la carta parte dalla mano (dalla sua posizione, se era nella tua), si ingrandisce
## al centro (×1,5) con un bagliore dorato, resta un attimo e si posa sulla pila.
func _fx_cast(item: Dictionary, dur: float) -> void:
	var ev: Dictionary = item["event"]
	var seat := Card.to_int(ev.get("playerIndex"), -1)
	var from: Vector2 = item.get("center", table.fx_point(seat, "hand"))
	var g := _card_ghost(_card_texture(str(ev.get("cardName", ""))), from)
	var glow := Panel.new()
	glow.name = "Glow"
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(GOLD_LIGHT, 0.0)
	sb.set_corner_radius_all(int(CardView.DEFAULT_SIZE.x * CardView.CORNER))
	sb.shadow_color = Color(GOLD_LIGHT, 0.6)
	sb.shadow_size = 30
	glow.add_theme_stylebox_override("panel", sb)
	glow.modulate.a = 0.0
	g.add_child(glow)
	g.move_child(glow, 0)
	var s0 := float(item.get("width", CardView.DEFAULT_SIZE.x * 0.8)) / CardView.DEFAULT_SIZE.x
	g.scale = Vector2(s0, s0)
	g.rotation_degrees = -8.0
	var mid := table.get_global_rect().get_center() - Vector2(0, 40)
	var stack := table.stack_panel()
	var to := table.fx_point(seat, "stack") if stack.is_visible_in_tree() else mid
	var tw := _tween()
	tw.set_parallel(true)
	var grow := dur * 0.4
	tw.tween_property(g, "position", mid - g.size / 2.0, grow).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(g, "scale", Vector2(1.5, 1.5), grow).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(g, "rotation_degrees", 0.0, grow)
	tw.tween_property(glow, "modulate:a", 1.0, grow)
	var settle := dur * 0.65
	tw.tween_property(glow, "modulate:a", 0.0, dur * 0.3).set_delay(settle)
	tw.tween_property(g, "position", to - g.size / 2.0, dur * 0.3).set_delay(settle) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(g, "scale", Vector2(0.4, 0.4), dur * 0.3).set_delay(settle)
	tw.tween_property(g, "modulate:a", 0.0, dur * 0.15).set_delay(dur * 0.85)


## Morire: la carta diventa grigia e si inclina, poi scivola rimpicciolendo verso il cimitero e
## svanisce. Parte da dove si vedeva la carta all'arrivo dell'evento.
func _fx_death(item: Dictionary, dur: float) -> void:
	if not item.has("center"):
		return
	var ev: Dictionary = item["event"]
	var seat := Card.to_int(ev.get("zoneOwnerIndex"), -1)
	# La carta può essere già stata liberata dallo stato arrivato nel frattempo.
	var v := instance_from_id(int(item.get("view_id", 0))) as CardView
	var tex: Texture2D = _card_texture(str(ev.get("cardName", "")))
	if v != null and v.card != null and not v.is_queued_for_deletion():
		tex = _card_texture(v.card.name)
		_tinted.append(v)
		v.modulate.a = 0.0
	var g := _card_ghost(tex, item["center"])
	var s0 := float(item["width"]) / CardView.DEFAULT_SIZE.x
	g.scale = Vector2(s0, s0)
	g.rotation = float(item.get("rot", 0.0))
	var mat := (g.get_node("Art") as TextureRect).material as ShaderMaterial
	var to: Vector2 = table.fx_point(seat, "graveyard") if seat >= 0 else item["center"] + Vector2(110, 40)
	var tw := _tween()
	tw.set_parallel(true)
	var tilt := dur * 0.4
	tw.tween_method(func(x: float) -> void: mat.set_shader_parameter("gray", x), 0.0, 1.0, tilt)
	tw.tween_property(g, "scale", Vector2(s0 * 0.9, s0 * 0.9), tilt)
	tw.tween_property(g, "rotation_degrees", g.rotation_degrees + 4.0, tilt)
	tw.tween_property(g, "position", to - g.size / 2.0, dur * 0.5).set_delay(tilt) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(g, "scale", Vector2(s0 * 0.45, s0 * 0.45), dur * 0.5).set_delay(tilt)
	tw.tween_property(g, "rotation_degrees", g.rotation_degrees + 10.0, dur * 0.5).set_delay(tilt)
	tw.tween_property(g, "modulate:a", 0.0, dur * 0.35).set_delay(dur * 0.6)


## Numero del danno ("−5") che sale e svanisce sopra `at`.
func _damage_number(amount: int, at: Vector2, dur: float, tw: Tween) -> void:
	var f := Label.new()
	f.text = "\u2212%d" % amount
	f.add_theme_font_override("font", CINZEL)
	f.add_theme_font_size_override("font_size", 30)
	f.add_theme_color_override("font_color", RED)
	f.add_theme_color_override("font_outline_color", Color.BLACK)
	f.add_theme_constant_override("outline_size", 6)
	f.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	f.add_theme_constant_override("shadow_offset_y", 2)
	_add_fx(f)
	f.reset_size()
	f.pivot_offset = f.size / 2.0
	f.position = at - f.size / 2.0
	f.scale = Vector2(0.6, 0.6)
	tw.tween_property(f, "scale", Vector2(1.25, 1.25), dur * 0.15)
	tw.tween_property(f, "scale", Vector2.ONE, dur * 0.4).set_delay(dur * 0.15)
	tw.tween_property(f, "position:y", f.position.y - 44.0, dur)
	tw.tween_property(f, "modulate:a", 0.0, dur * 0.3).set_delay(dur * 0.7)


## Danno a una carta: scossa, lampo rosso e il numero che sale.
func _fx_card_hit(card_id: int, amount: int, dur: float, full: bool) -> void:
	var v := table.view_for(card_id)
	if v == null:
		return
	_flash_card(card_id, RED, dur)
	_shaken.append(v)
	var tw := _tween(v, "shake")
	var k := dur * 0.1
	tw.tween_property(v, "fx_offset", Vector2(-7, 0), k)
	tw.parallel().tween_property(v, "fx_rotation", -2.0, k)
	tw.tween_property(v, "fx_offset", Vector2(6, 0), k)
	tw.parallel().tween_property(v, "fx_rotation", 2.0, k)
	tw.tween_property(v, "fx_offset", Vector2(-4, 0), k)
	tw.parallel().tween_property(v, "fx_rotation", 0.0, k)
	tw.tween_property(v, "fx_offset", Vector2.ZERO, k)
	if full and amount > 0:
		var b := v.global_bounds()
		var tn := _tween()
		tn.set_parallel(true)
		_damage_number(amount, Vector2(b.get_center().x + b.size.x * 0.2, b.position.y + b.size.y * 0.3), dur, tn)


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
		# Slancio verso l'avversario (l'avanzata vera la fa il campo quando arriva lo stato).
		_shaken.append(v)
		var lean := _tween(v, "lean")
		lean.tween_property(v, "fx_rotation", -3.0, dur * 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		lean.tween_interval(dur * 0.4)
		lean.tween_property(v, "fx_rotation", 0.0, dur * 0.3)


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
		_damage_number(amount, table.fx_point(seat, "life") + Vector2(60, -20), dur, tw)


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
