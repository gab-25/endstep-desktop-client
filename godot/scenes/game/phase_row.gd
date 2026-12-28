class_name PhaseRow
extends Control
## Fila delle 12 fasi del turno accanto al ritratto di un giocatore
## (`mockup-partita-fasi-f7.html`, dettaglio in `mockup-fasi-ritratti-e6.html`): icone in una
## pillola scura, divise in gruppi (inizio | principale 1 | combattimento | principale 2 | fine).
## Nella fila del giocatore di turno (`lit`) la fase corrente si allarga in una pillola d'oro con
## il nome; le altre file sono attenuate. Un puntino d'oro sotto un'icona è uno stop di fase; se
## la fila è `editable` un clic emette `stop_toggled` (l'invio è di DecisionController).
## Le icone sono disegnate qui (vettoriali): i font inclusi non hanno quei simboli.

signal stop_toggled(key: String)

## Nomi delle fasi come sul sito (modello delle fasi del bundle di endstep.cc).
const LABELS := ["Untap", "Upkeep", "Draw", "Main 1", "Begin Combat", "Attackers", "Blockers",
		"Damage", "End Combat", "Main 2", "End Step", "Cleanup"]
## Chiavi degli stop di fase di SET_PHASE_STOPS, nello stesso ordine (modello del sito: UNTAP
## non si può fermare).
const KEYS := ["UNTAP", "UPKEEP", "DRAW", "MAIN1", "BEGIN_COMBAT", "DECLARE_ATTACKERS",
		"DECLARE_BLOCKERS", "COMBAT_DAMAGE", "END_COMBAT", "MAIN2", "END_STEP", "CLEANUP"]
## Un separatore dopo questi indici: inizio | principale 1 | combattimento | principale 2 | fine.
const GROUP_ENDS := [2, 3, 8, 9]
const GOLD := Color("#e0a84a")
const DARK := Color("#1b140c")
const ICON := Color("#7d705c")
const ICON_STOP := Color("#d9ccb4")
const HOVER := Color(1, 1, 1, 0.08)
const DIM_ALPHA := 0.75
const FONT := preload("res://assets/fonts/Inter.ttf")
## Misure del mockup a 1600×900 (pixel): icona, spazio, margini, separatore, testo della pillola.
const CELL := 24.0
const GAP := 3.0
const PAD_X := 7.0
const PAD_Y := 4.0
const SEP_MARGIN := 2.0
const PILL_PAD := 11.0
const PILL_FONT := 11.0
## Fila piccola dei riquadri avversari (3–4 giocatori).
const COMPACT_SCALE := 0.75

## Fila piccola (riquadri avversari) che si restringe alla larghezza del contenitore.
var compact := false:
	set(v):
		compact = v
		_changed()
## Moltiplicatore delle misure (il tavolo lo abbassa nelle finestre piccole).
var unit_scale := 1.0:
	set(v):
		if not is_equal_approx(v, unit_scale):
			unit_scale = v
			_changed()
## Fila del giocatore di turno: accesa e con la fase corrente.
var lit := false:
	set(v):
		lit = v
		modulate.a = 1.0 if v else DIM_ALPHA
		_changed()
## Indice in LABELS della fase corrente (si vede solo se `lit`), -1 se nessuna.
var current := -1:
	set(v):
		current = v
		_changed()
## Clic sulle icone attivi (giocatore dal vivo); altrimenti solo lettura.
var editable := false:
	set(v):
		editable = v
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if v else Control.CURSOR_ARROW
		_changed()
## Riga in più nel suggerimento (file degli avversari a più giocatori).
var note := ""
## Chiavi (KEYS) con uno stop di fase.
var stops: Array = []:
	set(v):
		stops = v.duplicate()
		queue_redraw()

var _hover := -1
var _bg: StyleBoxFlat
var _pill: StyleBoxFlat


## Indice della fase per `phase`/`step` del server, -1 se non riconosciuta.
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
		return 9
	if s.contains("COMBAT_END") or s.contains("END_COMBAT"):
		return 8
	if s.contains("ATTACK"):
		return 5
	if s.contains("BLOCK"):
		return 6
	if s.contains("DAMAGE"):
		return 7
	if s.contains("COMBAT"):
		return 4
	if s.contains("CLEANUP"):
		return 11
	if s.contains("END"):
		return 10
	return -1


static func stoppable(i: int) -> bool:
	return i > 0 and i < KEYS.size()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Serve un testo non vuoto perché il viewport chieda _get_tooltip.
	tooltip_text = " "
	modulate.a = DIM_ALPHA
	_bg = StyleBoxFlat.new()
	_bg.bg_color = Color(10 / 255.0, 8 / 255.0, 6 / 255.0, 0.85)
	_bg.border_color = Color(GOLD, 0.3)
	_bg.set_border_width_all(1)
	_bg.shadow_color = Color(0, 0, 0, 0.55)
	_pill = StyleBoxFlat.new()
	_pill.bg_color = GOLD
	_pill.shadow_color = Color(GOLD, 0.6)
	mouse_exited.connect(func() -> void:
		_hover = -1
		queue_redraw())


func _changed() -> void:
	update_minimum_size()
	queue_redraw()


# --- misure -----------------------------------------------------------------------------------

## Scala delle misure: unit_scale, la riduzione delle file piccole e, se compatta, quanto serve
## per stare nella larghezza del controllo.
func metric_scale() -> float:
	var s := unit_scale * (COMPACT_SCALE if compact else 1.0)
	if compact and size.x > 0.0:
		var w := _natural_width(s)
		if w > size.x:
			s *= size.x / w
	return s


func _font_size(s: float) -> int:
	return maxi(int(round(PILL_FONT * s)), 7)


func _pill_text() -> String:
	return tr(String(LABELS[current])).to_upper() if lit and current >= 0 and current < LABELS.size() else ""


func _cell_width(i: int, s: float) -> float:
	if lit and i == current:
		var t := _pill_text()
		var tw := FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size(s)).x
		return maxf(CELL * s, tw + 2.0 * PILL_PAD * s)
	return CELL * s


func _natural_width(s: float) -> float:
	var w := 2.0 * PAD_X * s + 2.0
	for i in KEYS.size():
		w += _cell_width(i, s)
		if i > 0:
			w += GAP * s
		if GROUP_ENDS.has(i):
			w += 1.0 + 2.0 * SEP_MARGIN * s + GAP * s
	return w


func _height(s: float) -> float:
	return CELL * s + 2.0 * PAD_Y * s + 2.0


func _get_minimum_size() -> Vector2:
	var s := metric_scale()
	return Vector2(0.0 if compact else _natural_width(s), _height(s))


## Rettangoli delle icone (coordinate locali) e dei separatori.
func _layout() -> Dictionary:
	var s := metric_scale()
	var cells: Array[Rect2] = []
	var seps: Array[float] = []
	var x := PAD_X * s + 1.0
	var y := PAD_Y * s + 1.0
	for i in KEYS.size():
		if i > 0:
			x += GAP * s
		var w := _cell_width(i, s)
		cells.append(Rect2(x, y, w, CELL * s))
		x += w
		if GROUP_ENDS.has(i):
			x += GAP * s + SEP_MARGIN * s
			seps.append(x)
			x += 1.0 + SEP_MARGIN * s
	return {"cells": cells, "seps": seps, "width": x + PAD_X * s + 1.0, "s": s}


## Rettangolo (locale) dell'icona `i`.
func cell_rect(i: int) -> Rect2:
	return (_layout()["cells"] as Array)[i]


## Rettangolo (locale) della pillola scura che contiene la fila.
func row_rect() -> Rect2:
	var l := _layout()
	return Rect2(0, 0, l["width"], _height(l["s"]))


## Rettangolo globale della pillola scura.
func global_row_rect() -> Rect2:
	var r := row_rect()
	var t := get_global_transform()
	return Rect2(t * r.position, r.size * t.get_scale())


## Indice dell'icona sotto `pos` (locale), -1 se nessuna.
func index_at(pos: Vector2) -> int:
	var cells: Array = _layout()["cells"]
	for i in cells.size():
		var r: Rect2 = cells[i]
		if pos.x >= r.position.x - 1.5 and pos.x <= r.end.x + 1.5 and pos.y >= 0.0 and pos.y <= size.y:
			return i
	return -1


## Testo del suggerimento per l'icona `i`.
func tooltip_for(i: int) -> String:
	if i < 0 or i >= LABELS.size():
		return ""
	var lines: Array[String] = [tr(String(LABELS[i]))]
	if editable:
		if not stoppable(i):
			lines.append(tr("No stop in this step"))
		elif stops.has(KEYS[i]):
			lines.append(tr("Click to remove stop"))
		else:
			lines.append(tr("Click to stop here"))
		if note != "":
			lines.append(note)
	return "\n".join(lines)


func _get_tooltip(at_position: Vector2) -> String:
	return tooltip_for(index_at(at_position))


func _gui_input(ev: InputEvent) -> void:
	if ev is InputEventMouseMotion:
		var h := index_at((ev as InputEventMouseMotion).position) if editable else -1
		if h != _hover:
			_hover = h
			queue_redraw()
	elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		click(index_at((ev as InputEventMouseButton).position))


## Clic sull'icona `i`: emette stop_toggled se la fila è modificabile e la fase si può fermare.
func click(i: int) -> void:
	if editable and stoppable(i):
		stop_toggled.emit(KEYS[i])


# --- disegno ----------------------------------------------------------------------------------

func _draw() -> void:
	var l := _layout()
	var s: float = l["s"]
	var h := _height(s)
	_bg.set_corner_radius_all(int(h / 2.0))
	_bg.shadow_size = int(round(12.0 * s))
	_bg.shadow_offset = Vector2(0, 4.0 * s)
	draw_style_box(_bg, Rect2(0, 0, l["width"], h))
	for x: float in l["seps"]:
		draw_rect(Rect2(x, (h - 14.0 * s) / 2.0, 1.0, 14.0 * s), Color(GOLD, 0.22))
	var cells: Array = l["cells"]
	for i in cells.size():
		var r: Rect2 = cells[i]
		var stop := stops.has(KEYS[i])
		var dot := Vector2(r.get_center().x, r.end.y + 1.5 * s)
		if lit and i == current:
			_pill.set_corner_radius_all(int(r.size.y / 2.0))
			_pill.shadow_size = int(round(12.0 * s))
			draw_style_box(_pill, r)
			var fs := _font_size(s)
			var t := _pill_text()
			var tw := FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var base := r.position.y + (r.size.y + FONT.get_ascent(fs) - FONT.get_descent(fs)) / 2.0
			draw_string(FONT, Vector2(r.get_center().x - tw / 2.0, base), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, DARK)
			if stop:
				draw_circle(dot, 2.5 * s, DARK)
			continue
		if i == _hover:
			draw_circle(r.get_center(), r.size.y / 2.0, HOVER)
		_draw_icon(i, r.get_center(), 6.0 * s, ICON_STOP if stop else ICON)
		if stop:
			draw_circle(dot, 4.5 * s, Color(GOLD, 0.25))
			draw_circle(dot, 2.5 * s, GOLD)


## Icona della fase `i` centrata in `c`, metà lato `h`.
func _draw_icon(i: int, c: Vector2, h: float, col: Color) -> void:
	var w := maxf(1.2, h * 0.22)
	match i:
		0: # stappa: freccia circolare
			draw_arc(c, h * 0.8, deg_to_rad(-60), deg_to_rad(230), 20, col, w, true)
			var p := c + Vector2.from_angle(deg_to_rad(-60)) * h * 0.8
			draw_colored_polygon(PackedVector2Array([p + Vector2(-h * 0.45, -h * 0.05),
				p + Vector2(h * 0.35, -h * 0.25), p + Vector2(h * 0.05, h * 0.5)]), col)
		1: # mantenimento: sole
			draw_circle(c, h * 0.38, col)
			for k in 8:
				var d := Vector2.from_angle(k * PI / 4.0)
				draw_line(c + d * h * 0.62, c + d * h * 0.95, col, w, true)
		2: # pescata: carta con righe
			var r := Rect2(c - Vector2(h * 0.62, h * 0.85), Vector2(h * 1.24, h * 1.7))
			draw_rect(r, col, false, w)
			for k in 3:
				var y := r.position.y + h * (0.5 + 0.35 * k)
				draw_line(Vector2(r.position.x + h * 0.3, y), Vector2(r.end.x - h * 0.3, y), col, w * 0.8)
		3, 9: # fasi principali: rombo
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, -h * 0.85), c + Vector2(h * 0.7, 0),
				c + Vector2(0, h * 0.85), c + Vector2(-h * 0.7, 0)]), col)
		4, 8: # inizio e fine del combattimento: bandiera piena / vuota
			var top := c + Vector2(-h * 0.55, -h * 0.85)
			draw_line(top, c + Vector2(-h * 0.55, h * 0.9), col, w, true)
			var flag := PackedVector2Array([top, c + Vector2(h * 0.75, -h * 0.5),
				c + Vector2(-h * 0.55, -h * 0.1)])
			if i == 4:
				draw_colored_polygon(flag, col)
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
				c + Vector2(h * 0.75, -h * 0.05), c + Vector2(0, h * 0.9), c + Vector2(-h * 0.75, -h * 0.05),
				c + Vector2(-h * 0.75, -h * 0.8)])
			draw_polyline(sh, col, w, true)
			draw_line(c + Vector2(0, -h * 0.8), c + Vector2(0, h * 0.85), col, w * 0.8, true)
		7: # danno: stella a sei punte
			var pts := PackedVector2Array()
			for k in 12:
				var rad := h * (0.95 if k % 2 == 0 else 0.42)
				pts.append(c + Vector2.from_angle(-PI / 2.0 + k * PI / 6.0) * rad)
			draw_colored_polygon(pts, col)
		10: # sottofase finale: luna
			var pts := PackedVector2Array()
			var r := h * 0.85
			for k in 13:
				pts.append(c + Vector2.from_angle(deg_to_rad(60.0 + k * 20.0)) * r)
			# Arco interno: cerchio spostato a destra che passa per i due estremi dell'esterno,
			# percorso all'indietro dal lato sinistro.
			var ic := c + Vector2(r * 0.45, 0)
			var ir := r * 0.8675
			var a0 := atan2(-0.866, 0.05)
			var span := TAU - 2.0 * atan2(0.866, 0.05)
			for k in range(1, 12): # senza gli estremi, già nell'arco esterno
				pts.append(ic + Vector2.from_angle(a0 - k * span / 12.0) * ir)
			draw_colored_polygon(pts, col)
		11: # pulizia: croce
			draw_line(c + Vector2(-h * 0.65, -h * 0.65), c + Vector2(h * 0.65, h * 0.65), col, w, true)
			draw_line(c + Vector2(h * 0.65, -h * 0.65), c + Vector2(-h * 0.65, h * 0.65), col, w, true)
