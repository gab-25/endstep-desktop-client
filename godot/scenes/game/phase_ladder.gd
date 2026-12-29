class_name PhaseLadder
extends Control
## Scala delle fasi condivisa (`mockup-partita-fasi-arena-h9.html`), come in MTG Arena: una sola
## per tutto il tavolo, in basso a destra sopra il bottone principale. Sopra la scala la riga del
## turno ("YOUR TURN · 7"). Chiusa ha 10 icone con il combattimento sempre esploso (scelta
## dell'utente dopo il mockup): inizio (◆, upkeep e draw) | principale 1, inizio combattimento,
## attaccanti, bloccanti, danno da attacco improvviso (1st Strike, come il sito), danno, fine
## combattimento, principale 2 | fine (◆, end step e cleanup), in tre blocchi separati. L'icona
## corrente brilla di bianco caldo e oro e ha sotto il nome del passaggio in maiuscolo, sempre
## visibile. Con il mouse sopra, o con il tasto L (fissa), si apre sui 13 passaggi per gli stop
## precisi su upkeep, draw, end step e cleanup.
##
## Stop di fase: ogni passaggio ha due stop, phaseStopsMyTurn e phaseStopsOppTurn. Un puntino
## arancione è lo stop nel tuo turno, uno blu quello nel turno dell'avversario, entrambi i puntini
## se ci sono tutti e due. Il clic (se `editable`) fa avanzare lo stato: nessuno → tuo turno →
## turno avversario → entrambi → nessuno, ed emette `stops_set` con le chiavi toccate e il nuovo
## stato (l'invio è di DecisionController). Un'icona di gruppo mostra l'unione degli stop dei suoi
## passaggi e il clic applica lo stato successivo a tutti i passaggi fermabili del gruppo; le
## icone del combattimento e delle fasi principali sono un passaggio solo. Untap non si ferma
## (modello del sito).
## Le icone sono disegnate qui (vettoriali, con antialiasing: i poligoni pieni hanno un bordo
## sfumato, l'alone è una texture radiale): i font inclusi non hanno quei simboli.

## `keys`: chiavi KEYS da impostare; `my_turn`/`opp_turn`: nuovo stato dello stop per ognuna.
signal stops_set(keys: Array, my_turn: bool, opp_turn: bool)

## Nomi dei passaggi come sul sito (modello delle fasi del bundle di endstep.cc).
const LABELS := ["Untap", "Upkeep", "Draw", "Main 1", "Begin Combat", "Attackers", "Blockers",
		"1st Strike", "Damage", "End Combat", "Main 2", "End Step", "Cleanup"]
## Chiavi degli stop di SET_PHASE_STOPS, nello stesso ordine (UNTAP non si può fermare). Come il
## modello delle fasi del bundle del sito (`model-*.js`): FIRST_STRIKE_DAMAGE tra i bloccanti e il
## danno.
const KEYS := ["UNTAP", "UPKEEP", "DRAW", "MAIN1", "BEGIN_COMBAT", "DECLARE_ATTACKERS",
		"DECLARE_BLOCKERS", "FIRST_STRIKE_DAMAGE", "COMBAT_DAMAGE", "END_COMBAT", "MAIN2", "END_STEP",
		"CLEANUP"]
## Fasi del turno (indici in KEYS): inizio, principale 1, combattimento, principale 2, fine.
const GROUPS := [[0, 1, 2], [3], [4, 5, 6, 7, 8, 9], [10], [11, 12]]
const GROUP_LABELS := ["Beginning", "Main 1", "Combat", "Main 2", "End"]
## Icone della scala chiusa (indici in KEYS): combattimento sempre esploso.
const MINI := [[0, 1, 2], [3], [4], [5], [6], [7], [8], [9], [10], [11, 12]]
const MINI_LABELS := ["Beginning", "Main 1", "Begin Combat", "Attackers", "Blockers", "1st Strike",
		"Damage", "End Combat", "Main 2", "End"]
## Un separatore dopo queste icone della scala chiusa: inizio | principale e combattimento | fine.
const MINI_ENDS := [0, 8]
## Un separatore dopo questi passaggi nella scala aperta (fine di ogni gruppo).
const GROUP_ENDS := [2, 3, 9, 10]
## Stati di uno stop: bit 1 = tuo turno, bit 2 = turno avversario.
const NONE := 0
const MINE := 1
const THEIRS := 2
const BOTH := 3

const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const ICON := Color("#7d705c")
const ICON_HOVER := Color("#d9ccb4")
const CURRENT := Color("#fff8e6")
const ORANGE := Color("#ff9a3c")
const BLUE := Color("#5fb4ff")
const HOVER := Color(1, 1, 1, 0.08)
const FONT := preload("res://assets/fonts/Inter.ttf")
## Misure del mockup a 1600×900 (pixel).
## Icone più grandi del mockup (richiesta dell'utente): 29 px a 1600×900.
const MINI_W := 29.0
const MINI_H := 30.0
const MINI_GAP := 5.0
const MINI_SEP := 13.0
const STEP_W := 27.0
const STEP_GAP := 4.0
const SEP_W := 7.0
const PAD := 8.0
const LABEL_FONT := 11.0
const LABEL_H := 15.0
const LABEL_GAP := 3.0
const DOT_SPACE := 9.0
const DOT_R := 3.0
const NAME_H := 14.0

## Moltiplicatore delle misure (il tavolo lo abbassa nelle finestre piccole).
var unit_scale := 1.0:
	set(v):
		if not is_equal_approx(v, unit_scale):
			unit_scale = v
			_changed()
## Indice in KEYS del passaggio corrente, -1 se nessuno.
var current := -1:
	set(v):
		if v != current:
			current = v
			queue_redraw()
## Clic attivi e puntini visibili (giocatore dal vivo); altrimenti solo lettura.
var editable := false:
	set(v):
		editable = v
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if v else Control.CURSOR_ARROW
		queue_redraw()
## Riga sopra la scala ("YOUR TURN · 7").
var turn_text := "":
	set(v):
		if v != turn_text:
			turn_text = v
			_changed()
## Scala aperta fissata con il tasto L.
var pinned := false:
	set(v):
		if v != pinned:
			pinned = v
			_hover = -1
			_changed()
var stops_my: Array = []:
	set(v):
		stops_my = v.duplicate()
		queue_redraw()
var stops_opp: Array = []:
	set(v):
		stops_opp = v.duplicate()
		queue_redraw()

var _inside := false
var _hover := -1
var _bg: StyleBoxFlat


## Indice del passaggio per `phase`/`step` del server, -1 se non riconosciuto.
static func step_index(phase: String, step: String) -> int:
	for s in [step.to_upper(), phase.to_upper()]:
		var i := _match(s)
		if i >= 0:
			return i
	return -1


static func _match(s: String) -> int:
	if s == "" or s == "UNKNOWN":
		return -1
	if s.contains("UNTAP"):
		return 0
	if s.contains("UPKEEP"):
		return 1
	if s.contains("DRAW"):
		return 2
	if s.contains("MAIN1") or s.contains("PRECOMBAT"):
		return 3
	if s.contains("MAIN2") or s.contains("POSTCOMBAT"):
		return 10
	if s.contains("COMBAT_END") or s.contains("END_COMBAT"):
		return 9
	if s.contains("ATTACK"):
		return 5
	if s.contains("BLOCK"):
		return 6
	# Il server manda COMBAT_FIRST_STRIKE_DAMAGE (replay), il sito FIRST_STRIKE_DAMAGE.
	if s.contains("FIRST_STRIKE"):
		return 7
	if s.contains("DAMAGE"):
		return 8
	if s.contains("COMBAT"):
		return 4
	if s.contains("CLEANUP"):
		return 12
	if s.contains("END"):
		return 11
	return -1


static func stoppable(i: int) -> bool:
	return i > 0 and i < KEYS.size()


## Fase del turno (indice in GROUPS) del passaggio `i`, -1 se nessuna.
static func group_of(i: int) -> int:
	for g in GROUPS.size():
		if (GROUPS[g] as Array).has(i):
			return g
	return -1


## Icona della scala chiusa (indice in MINI) del passaggio `i`, -1 se nessuna.
static func mini_of(i: int) -> int:
	for m in MINI.size():
		if (MINI[m] as Array).has(i):
			return m
	return -1


## Chiavi fermabili dell'icona `m` della scala chiusa, in ordine di turno.
static func group_keys(m: int) -> Array:
	var out: Array = []
	if m < 0 or m >= MINI.size():
		return out
	for i: int in MINI[m]:
		if stoppable(i):
			out.append(KEYS[i])
	return out


## Stato successivo nel giro dei clic: nessuno → tuo turno → turno avversario → entrambi.
static func next_state(s: int) -> int:
	return (s + 1) % 4


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Serve un testo non vuoto perché il viewport chieda _get_tooltip.
	tooltip_text = " "
	_bg = StyleBoxFlat.new()
	_bg.bg_color = Color(10 / 255.0, 8 / 255.0, 6 / 255.0, 0.9)
	_bg.border_color = Color(GOLD, 0.3)
	_bg.set_border_width_all(1)
	_bg.shadow_color = Color(0, 0, 0, 0.55)
	mouse_entered.connect(func() -> void:
		_inside = true
		_changed())
	mouse_exited.connect(func() -> void:
		_inside = false
		_hover = -1
		_changed())


func _changed() -> void:
	update_minimum_size()
	queue_redraw()


## Scala aperta sui 13 passaggi (mouse sopra o tasto L).
func expanded() -> bool:
	return pinned or _inside


## Come se il mouse entrasse o uscisse (per i test).
func set_hovered(on: bool) -> void:
	_inside = on
	if not on:
		_hover = -1
	_changed()


# --- stato degli stop ---------------------------------------------------------------------------

func step_state(i: int) -> int:
	if not stoppable(i):
		return NONE
	var k: String = KEYS[i]
	return (MINE if stops_my.has(k) else NONE) | (THEIRS if stops_opp.has(k) else NONE)


## Unione degli stop dei passaggi dell'icona `m` della scala chiusa.
func group_state(m: int) -> int:
	var s := NONE
	if m < 0 or m >= MINI.size():
		return s
	for i: int in MINI[m]:
		s |= step_state(i)
	return s


# --- misure -----------------------------------------------------------------------------------

func _label_size() -> int:
	return maxi(int(round(LABEL_FONT * unit_scale)), 8)


func label_text() -> String:
	if expanded() and _hover >= 0 and _hover < LABELS.size():
		return tr(String(LABELS[_hover])).to_upper()
	return turn_text


func _content_width(open: bool) -> float:
	var s := unit_scale
	if open:
		return (KEYS.size() * STEP_W + (KEYS.size() - 1) * STEP_GAP + GROUP_ENDS.size() * SEP_W + 2.0 * PAD) * s
	return (MINI.size() * MINI_W + (MINI.size() - 1) * MINI_GAP + MINI_ENDS.size() * MINI_SEP
		+ 2.0 * PAD) * s


func _height() -> float:
	return (LABEL_H + LABEL_GAP + MINI_H + DOT_SPACE + NAME_H) * unit_scale


## Nome del passaggio corrente scritto sotto la sua icona ("MAIN 1"), "" se nessuno.
func current_name() -> String:
	return tr(String(LABELS[current])).to_upper() if current >= 0 and current < LABELS.size() else ""


func _label_width() -> float:
	return FONT.get_string_size(turn_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _label_size()).x


## Misura della scala chiusa (il posto che le riservano la barra delle decisioni e la mano).
func collapsed_size() -> Vector2:
	return Vector2(maxf(_content_width(false), _label_width()), _height())


func _get_minimum_size() -> Vector2:
	return Vector2(maxf(_content_width(expanded()), _label_width()), _height())


## Rettangolo globale della scala chiusa, allineata a destra come quella disegnata.
func collapsed_global_rect() -> Rect2:
	var r := get_global_rect()
	var c := collapsed_size()
	return Rect2(r.end.x - c.x, r.position.y, c.x, c.y)


## Rettangoli (locali) delle icone: 10 da chiusa, 13 passaggi da aperta.
func cell_rects() -> Array[Rect2]:
	var s := unit_scale
	var out: Array[Rect2] = []
	var open := expanded()
	var x := size.x - _content_width(open) + PAD * s
	var y := (LABEL_H + LABEL_GAP) * s
	if open:
		for i in KEYS.size():
			out.append(Rect2(x, y, STEP_W * s, MINI_H * s))
			x += (STEP_W + STEP_GAP) * s
			if GROUP_ENDS.has(i):
				x += SEP_W * s
	else:
		for m in MINI.size():
			out.append(Rect2(x, y, MINI_W * s, MINI_H * s))
			x += (MINI_W + MINI_GAP) * s
			if MINI_ENDS.has(m):
				x += MINI_SEP * s
	return out


func cell_rect(i: int) -> Rect2:
	var cells := cell_rects()
	return cells[i] if i >= 0 and i < cells.size() else Rect2()


## Indice dell'icona sotto `pos` (locale): gruppo da chiusa, passaggio da aperta; -1 se nessuna.
func index_at(pos: Vector2) -> int:
	var cells := cell_rects()
	var slack := (STEP_GAP if expanded() else MINI_GAP) * unit_scale / 2.0
	for i in cells.size():
		var r: Rect2 = cells[i]
		if pos.x >= r.position.x - slack and pos.x <= r.end.x + slack \
				and pos.y >= r.position.y - 2.0 and pos.y <= r.end.y + DOT_SPACE * unit_scale:
			return i
	return -1


# --- suggerimenti e clic ------------------------------------------------------------------------

func _state_text(s: int) -> String:
	match s:
		MINE:
			return tr("Stops on your turn")
		THEIRS:
			return tr("Stops on opponents' turns")
		BOTH:
			return tr("Stops on both turns")
	return tr("No stop")


## Testo del suggerimento per l'icona `i` (gruppo da chiusa, passaggio da aperta).
func tooltip_for(i: int) -> String:
	var open := expanded()
	var names: Array = LABELS if open else MINI_LABELS
	if i < 0 or i >= names.size():
		return ""
	var lines: Array[String] = [tr(String(names[i]))]
	if editable:
		if open and not stoppable(i):
			lines.append(tr("No stop in this step"))
		else:
			lines.append(_state_text(step_state(i) if open else group_state(i)))
			lines.append(tr("Click to change"))
			if not open and group_keys(i).size() > 1:
				lines.append(tr("Hover or press L for single steps"))
	return "\n".join(lines)


func _get_tooltip(at_position: Vector2) -> String:
	return tooltip_for(index_at(at_position))


func _gui_input(ev: InputEvent) -> void:
	if ev is InputEventMouseMotion:
		if not _inside:
			_inside = true
			_changed()
		var h := index_at((ev as InputEventMouseMotion).position)
		if h != _hover:
			_hover = h
			queue_redraw()
	elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		click(index_at((ev as InputEventMouseButton).position))


## Clic sull'icona `i` della scala com'è ora (icona MINI da chiusa, passaggio da aperta).
func click(i: int) -> void:
	if expanded():
		click_step(i)
	else:
		click_group(i)


## Clic su un'icona della scala chiusa: lo stato successivo a quello mostrato va a tutti i suoi
## passaggi fermabili (due per inizio e fine, uno per le altre).
func click_group(m: int) -> void:
	var keys := group_keys(m)
	if not editable or keys.is_empty():
		return
	var n := next_state(group_state(m))
	stops_set.emit(keys, (n & MINE) != 0, (n & THEIRS) != 0)


## Clic su un passaggio della scala aperta.
func click_step(i: int) -> void:
	if not editable or not stoppable(i):
		return
	var n := next_state(step_state(i))
	stops_set.emit([KEYS[i]], (n & MINE) != 0, (n & THEIRS) != 0)


# --- tasto L ----------------------------------------------------------------------------------

func _unhandled_key_input(ev: InputEvent) -> void:
	if handle_key(ev):
		get_viewport().set_input_as_handled()


## L apre o chiude la scala (fissa). Non mentre si scrive (chat o altri campi di testo).
func handle_key(ev: InputEvent) -> bool:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo or not is_visible_in_tree():
		return false
	var k := ev as InputEventKey
	var code := k.keycode if k.keycode != KEY_NONE else k.physical_keycode
	if code != KEY_L or k.ctrl_pressed or k.alt_pressed or k.shift_pressed or k.meta_pressed:
		return false
	var focus := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus is LineEdit or focus is TextEdit:
		return false
	pinned = not pinned
	return true


# --- disegno ----------------------------------------------------------------------------------
# Tutto con antialiasing: i poligoni pieni (draw_colored_polygon non ne ha) prendono un bordo AA
# largo 1 px dello stesso colore, linee, archi e cerchi hanno `antialiased`, i centri delle icone
# stanno su pixel interi e i separatori sono rettangoli da 1 px su x intera.

## Alone dietro l'icona corrente: texture radiale morbida (al posto dei cerchi concentrici).
static var _glow: GradientTexture2D = null


static func _glow_texture() -> GradientTexture2D:
	if _glow == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.35, 0.7, 1.0])
		g.colors = PackedColorArray([Color(GOLD, 0.42), Color(GOLD, 0.26), Color(GOLD, 0.08), Color(GOLD, 0.0)])
		_glow = GradientTexture2D.new()
		_glow.gradient = g
		_glow.fill = GradientTexture2D.FILL_RADIAL
		_glow.fill_from = Vector2(0.5, 0.5)
		_glow.fill_to = Vector2(1.0, 0.5)
		_glow.width = 128
		_glow.height = 128
	return _glow


func _draw() -> void:
	var s := unit_scale
	var open := expanded()
	var fs := _label_size()
	var t := label_text()
	if t != "":
		var tw := FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var base := roundf((LABEL_H * s + FONT.get_ascent(fs) - FONT.get_descent(fs)) / 2.0)
		draw_string(FONT, Vector2(roundf(size.x - tw), base), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, GOLD_LIGHT)
	var cells := cell_rects()
	if cells.is_empty():
		return
	if open:
		var x0 := size.x - _content_width(true)
		var top := cells[0].position.y - 3.0 * s
		var r := Rect2(x0, top, size.x - x0, cells[0].size.y + 6.0 * s + DOT_SPACE * s * 0.6)
		_bg.set_corner_radius_all(int(r.size.y / 2.0))
		_bg.corner_detail = 16
		_bg.anti_aliasing = true
		_bg.shadow_size = int(round(10.0 * s))
		_bg.shadow_offset = Vector2(0, 4.0 * s)
		draw_style_box(_bg, r)
		for i in GROUP_ENDS.size():
			var after: Rect2 = cells[GROUP_ENDS[i]]
			_separator(after.end.x + (STEP_GAP + SEP_W) * s / 2.0, after.get_center().y, 14.0 * s, Color(GOLD, 0.22))
	else:
		for m: int in MINI_ENDS:
			var after: Rect2 = cells[m]
			_separator(after.end.x + (MINI_GAP + MINI_SEP) * s / 2.0, after.get_center().y, 18.0 * s, Color(GOLD, 0.3))
	var cur := current if open else mini_of(current)
	for i in cells.size():
		var c: Rect2 = cells[i]
		var ctr := c.get_center().round()
		var h := (9.5 if open else 11.0) * s
		var col := ICON
		if i == cur:
			var gr := h * 2.2
			draw_texture_rect(_glow_texture(), Rect2(ctr - Vector2(gr, gr), Vector2(gr, gr) * 2.0), false)
			col = CURRENT
		elif i == _hover:
			draw_circle(ctr, c.size.x / 2.0 + 1.0 * s, HOVER, true, -1.0, true)
			col = ICON_HOVER
		if open:
			_draw_step_icon(i, ctr, h * 0.9, col)
		else:
			_draw_group_icon(i, ctr, h, col)
		if editable:
			_draw_dots(step_state(i) if open else group_state(i), Vector2(ctr.x, roundf(c.end.y + 3.5 * s)))
	# Nome del passaggio corrente sotto la sua icona, sempre visibile.
	var nm := current_name()
	if cur >= 0 and cur < cells.size() and nm != "":
		var nw := FONT.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var nx := roundf(clampf(cells[cur].get_center().x - nw / 2.0, 0.0, size.x - nw))
		var ny := roundf(cells[cur].end.y + DOT_SPACE * s + (NAME_H * s + FONT.get_ascent(fs) - FONT.get_descent(fs)) / 2.0)
		draw_string(FONT, Vector2(nx, ny), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, CURRENT)


## Separatore verticale nitido: 1 px su una colonna di pixel intera.
func _separator(x: float, cy: float, h: float, col: Color) -> void:
	draw_rect(Rect2(floorf(x), roundf(cy - h / 2.0), 1.0, roundf(h)), col)


func _draw_dots(st: int, at: Vector2) -> void:
	var s := unit_scale
	var cols: Array[Color] = []
	if st & MINE:
		cols.append(ORANGE)
	if st & THEIRS:
		cols.append(BLUE)
	for k in cols.size():
		var p := at + Vector2((k - (cols.size() - 1) / 2.0) * DOT_R * 3.3 * s, 0)
		draw_circle(p, DOT_R * 1.9 * s, Color(cols[k], 0.25), true, -1.0, true)
		draw_circle(p, DOT_R * s, cols[k], true, -1.0, true)


## Poligono pieno con il bordo sfumato (draw_colored_polygon da solo non ha antialiasing).
func _fill(pts: PackedVector2Array, col: Color) -> void:
	draw_colored_polygon(pts, col)
	var ring := pts.duplicate()
	ring.append(pts[0])
	draw_polyline(ring, col, 1.0, true)


## Rettangolo pieno con antialiasing.
func _fill_rect(r: Rect2, col: Color) -> void:
	_fill(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
		Vector2(r.position.x, r.end.y)]), col)


## Contorno chiuso con antialiasing.
func _outline(pts: PackedVector2Array, col: Color, w: float) -> void:
	var ring := pts.duplicate()
	ring.append(pts[0])
	draw_polyline(ring, col, w, true)


## Icona `m` della scala chiusa: rombo per inizio e fine, l'icona del passaggio per le altre.
func _draw_group_icon(m: int, c: Vector2, h: float, col: Color) -> void:
	var steps: Array = MINI[m]
	if steps.size() > 1:
		_fill(PackedVector2Array([c + Vector2(0, -h * 0.8), c + Vector2(h * 0.62, 0),
			c + Vector2(0, h * 0.8), c + Vector2(-h * 0.62, 0)]), col)
	else:
		_draw_step_icon(steps[0], c, h * 0.9, col)


## Icona del passaggio `i` centrata in `c`, metà lato `h`.
func _draw_step_icon(i: int, c: Vector2, h: float, col: Color) -> void:
	var w := maxf(1.2, h * 0.22)
	match i:
		0: # stappa: freccia circolare
			draw_arc(c, h * 0.8, deg_to_rad(-60), deg_to_rad(230), 24, col, w, true)
			var p := c + Vector2.from_angle(deg_to_rad(-60)) * h * 0.8
			_fill(PackedVector2Array([p + Vector2(-h * 0.45, -h * 0.05),
				p + Vector2(h * 0.35, -h * 0.25), p + Vector2(h * 0.05, h * 0.5)]), col)
		1: # mantenimento: sole
			draw_circle(c, h * 0.38, col, true, -1.0, true)
			for k in 8:
				var d := Vector2.from_angle(k * PI / 4.0)
				draw_line(c + d * h * 0.62, c + d * h * 0.95, col, w, true)
		2: # pescata: carta con righe
			var r := Rect2(c - Vector2(h * 0.62, h * 0.85), Vector2(h * 1.24, h * 1.7))
			_outline(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
				Vector2(r.position.x, r.end.y)]), col, w)
			for k in 3:
				var y := r.position.y + h * (0.5 + 0.35 * k)
				draw_line(Vector2(r.position.x + h * 0.3, y), Vector2(r.end.x - h * 0.3, y), col, w * 0.8, true)
		3, 10: # fasi principali: carta piena, come nella scala chiusa
			_fill_rect(Rect2(c - Vector2(h * 0.5, h * 0.85), Vector2(h * 1.0, h * 1.7)), col)
		4, 9: # inizio e fine del combattimento: bandiera piena / vuota
			var top := c + Vector2(-h * 0.55, -h * 0.85)
			draw_line(top, c + Vector2(-h * 0.55, h * 0.9), col, w, true)
			var flag := PackedVector2Array([top, c + Vector2(h * 0.75, -h * 0.5),
				c + Vector2(-h * 0.55, -h * 0.1)])
			if i == 4:
				_fill(flag, col)
			else:
				flag.append(top)
				draw_polyline(flag, col, w, true)
		5: # attaccanti: spade incrociate (lama sottile, elsa larga, impugnatura spessa)
			for sx in [-1.0, 1.0]:
				var tip := c + Vector2(-sx * h * 0.95, -h * 0.95)
				var g := c + Vector2(sx * h * 0.4, h * 0.4)
				draw_line(tip, g, col, w * 0.8, true)
				var n := Vector2(h * 0.38, -sx * h * 0.38)
				draw_line(g - n, g + n, col, w * 1.3, true)
				draw_line(g, c + Vector2(sx * h * 0.9, h * 0.9), col, w * 1.8, true)
		6: # bloccanti: scudo
			var sh := PackedVector2Array([c + Vector2(-h * 0.75, -h * 0.8), c + Vector2(h * 0.75, -h * 0.8),
				c + Vector2(h * 0.75, -h * 0.05), c + Vector2(0, h * 0.9), c + Vector2(-h * 0.75, -h * 0.05)])
			_outline(sh, col, w)
			draw_line(c + Vector2(0, -h * 0.8), c + Vector2(0, h * 0.85), col, w * 0.8, true)
		7: # danno da attacco improvviso: fulmine (disegno nostro)
			_fill(PackedVector2Array([c + Vector2(h * 0.2, -h * 1.0), c + Vector2(-h * 0.62, h * 0.12),
				c + Vector2(-h * 0.05, h * 0.12), c + Vector2(-h * 0.25, h * 1.0), c + Vector2(h * 0.62, -h * 0.18),
				c + Vector2(h * 0.05, -h * 0.18)]), col)
		8: # danno: stella a sei punte
			var pts := PackedVector2Array()
			for k in 12:
				var rad := h * (0.95 if k % 2 == 0 else 0.42)
				pts.append(c + Vector2.from_angle(-PI / 2.0 + k * PI / 6.0) * rad)
			_fill(pts, col)
		11: # sottofase finale: rombo, come il gruppo della fine
			_fill(PackedVector2Array([c + Vector2(0, -h * 0.85), c + Vector2(h * 0.66, 0),
				c + Vector2(0, h * 0.85), c + Vector2(-h * 0.66, 0)]), col)
		12: # pulizia: croce
			draw_line(c + Vector2(-h * 0.65, -h * 0.65), c + Vector2(h * 0.65, h * 0.65), col, w, true)
			draw_line(c + Vector2(h * 0.65, -h * 0.65), c + Vector2(-h * 0.65, h * 0.65), col, w, true)
