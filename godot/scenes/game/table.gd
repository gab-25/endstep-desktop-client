class_name Table
extends Control
## Tavolo di gioco guidato solo da un GameFeed. Con 2 giocatori disposizione come il mockup
## `mockup-partita-a1f3.html`: avversario in alto, tu in basso, pila e registro a destra, anteprima a
## sinistra, mano a ventaglio in basso. Le fasi sono una sola scala condivisa in basso a destra,
## sopra il bottone principale (`mockup-partita-fasi-arena-h9.html`, PhaseLadder), come in MTG
## Arena. Con 3 o 4 giocatori come `mockup-multigiocatore-7b21.html`:
## tu in basso con il campo completo, gli avversari in riquadri compatti (OpponentPanel) attorno,
## l'ordine dei turni al centro; un clic su un riquadro lo ingrandisce al centro. Le carte sono CardView riusate per id tra uno stato e il
## successivo: si ricollegano ai dati nuovi, si creano solo le nuove e si liberano le sparite.

signal card_clicked(card_id: int, button: int)
## Inizio del trascinamento di una carta (per i bloccanti).
signal card_drag_started(card_id: int)
## Clic sul ritratto di un giocatore (bersagli giocatore).
signal player_clicked(seat: int, button: int)
## Clic su un'icona della scala delle fasi: le chiavi `keys` (KEYS di PhaseLadder) vanno con lo
## stop del tuo turno (phaseStopsMyTurn) se `my_turn` e con quello dei turni avversari
## (phaseStopsOppTurn, una lista per tutti) se `opp_turn`.
signal phase_stops_set(keys: Array, my_turn: bool, opp_turn: bool)

const CARD_VIEW := preload("res://scenes/game/card_view.tscn")
const CARD_PREVIEW := preload("res://scenes/game/card_preview.tscn")
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const OPP_SCALE := 0.85
const OPP_TINT := Color(0.84, 0.82, 0.8)
const HIDDEN_BASE_ID := -1000

## Iniettabile (test); di default l'autoload CardCatalog.
var catalog: Node = null
var feed: GameFeed = null

var _views: Dictionary = {} # id carta -> CardView
var _requested: Dictionary = {} # nomi già chiesti al catalogo
var _player_count := 2
var _bottom := 0
var _top := 1
var _clock_ms: Dictionary = {} # seat -> ms rimasti all'arrivo dello stato
var _clock_running := -1
var _clock_at := 0

var _board: Control
var _areas: Dictionary = {} # "top"/"bottom" -> PlayerArea
var _hands: Dictionary = {} # "top"/"bottom" -> HandFan
var _huds: Dictionary = {} # "top"/"bottom" -> {name, clock, life, library, graveyard, exile}
var _ladder: PhaseLadder
var _auto: AutoPassPanel
var _your_move := false
var _stops_my: Array = []
var _stops_opp: Array = []
var _stops_editable := false
var _step := -1
var _stack: StackPanel
var _log: GameLog
var _preview: CardPreview
var _decision: Control
var _overlay: CanvasLayer
var _overlay_root: Control
var _zone_popup: ZoneList
var _opp_count: Label
var _stack_scroll: ScrollContainer
var _clock_text: Dictionary = {} # Label -> [testo, colore] mostrati
var _animator: EventAnimator
var _decision_hl: Dictionary = {} # id carta -> evidenziazione decisa dal DecisionController
var _player_hl: Dictionary = {} # posto -> evidenziazione del ritratto
var _midline: Control
var _right: VBoxContainer
var _panels: Dictionary = {} # posto avversario -> OpponentPanel (solo a 3 e 4 giocatori)
var _slots: Dictionary = {} # posto avversario -> "left", "top", "right", "top_left", "top_right"
var _focus_seat := -1
var _active_seat := -1
var _cmd_views: Dictionary = {} # posto -> Array[CardView] della zona di comando
var _turn_order: HBoxContainer
var _turn_names: Array = []
var _turn_active := -1
var _preview_side := "left"
var _field_tapped: Dictionary = {} # id carta sul campo -> tappata, nello stato precedente
## Controlli fuori dal tavolo che l'anteprima non deve coprire (la chat di GameScreen).
var preview_obstacles: Array = []

## Rettangoli (in frazioni del tavolo) dei riquadri avversari e di quello ingrandito.
const PANEL_RECTS := {
	"left": [0.01, 0.2, 0.205, 0.63],
	"top": [0.25, 0.015, 0.75, 0.33],
	"right": [0.795, 0.2, 0.99, 0.55],
	"top_left": [0.13, 0.015, 0.495, 0.33],
	"top_right": [0.505, 0.015, 0.87, 0.33],
	"focus": [0.2, 0.05, 0.8, 0.66],
}
## Anteprima: larghezza in frazione del tavolo (circa 320 px a 1600×900), limiti in pixel e
## distanza dagli ostacoli (ritratti, chat, barra delle decisioni) e dai bordi.
const PREVIEW_WIDTH := 0.2
const PREVIEW_MIN_W := 180.0
const PREVIEW_MAX_W := 460.0
const PREVIEW_GAP := 12.0
const PREVIEW_EDGE := 0.02
const ARROW_GAP := 8.0
## Distanza minima tra il ventaglio della mano e la barra delle decisioni.
const HAND_BAR_GAP := 16.0
## Spazio tra il riquadro Auto-pass e la scala delle fasi o i bottoni.
const AUTO_GAP := 10.0
const SLOTS_BY_COUNT := {3: ["top_left", "top_right"], 4: ["left", "top", "right"]}


func _ready() -> void:
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	mouse_filter = Control.MOUSE_FILTER_PASS
	_build()
	if feed != null:
		var f := feed
		feed = null
		set_feed(f)


func set_feed(f: GameFeed) -> void:
	if feed != null:
		for pair in [[feed.state_changed, _on_state], [feed.prompt_changed, _on_prompt],
				[feed.event_received, _on_event]]:
			if (pair[0] as Signal).is_connected(pair[1]):
				(pair[0] as Signal).disconnect(pair[1])
	feed = f
	if not is_node_ready() or f == null:
		return
	f.state_changed.connect(_on_state)
	f.prompt_changed.connect(_on_prompt)
	f.event_received.connect(_on_event)
	# Nel replay sotto il tavolo c'è la barra dei comandi: la mano non scende oltre il bordo.
	(_hands["bottom"] as HandFan).whole_cards = f.is_replay
	_log.clear()
	if f.state != null:
		_apply_state(f.state)


## Disposizione per numero di giocatori: 2 (1 contro 1), 3 o 4 (riquadri degli avversari).
func layout_for(player_count: int) -> void:
	_player_count = player_count
	var mp := player_count > 2
	var top_area: PlayerArea = _areas["top"]
	var bottom_area: PlayerArea = _areas["bottom"]
	top_area.visible = not mp
	_midline.visible = not mp
	(_hands["top"] as Control).visible = not mp
	_opp_count.visible = not mp
	(_huds["top"]["root"] as Control).visible = not mp
	_turn_order.visible = mp
	if mp:
		# Il tuo campo occupa tutta l'area tra i riquadri di sinistra e di destra.
		_set_rect(_board, 0.215, 0.375, 0.715, 0.78)
		_set_rect(bottom_area, 0, 0, 1, 1)
		# Sotto il riquadro di destra (più basso del sinistro per questo) e sopra la barra delle
		# decisioni con la scala delle fasi.
		_set_rect(_right, 0.805, 0.565, 0.99, 0.71)
	else:
		_set_rect(_board, 0.17, 0.075, 0.745, 0.79)
		_set_rect(bottom_area, 0, 0.5, 1, 1)
		_set_rect(_right, 0.85, 0.14, 0.98, 0.71)
	_place_panels()
	for k in _areas:
		(_areas[k] as PlayerArea).queue_layout()


## Ingrandisce al centro il riquadro dell'avversario `seat`, o lo rimette a posto se lo è già.
func toggle_focus(seat: int) -> void:
	_focus_seat = -1 if _focus_seat == seat or not _panels.has(seat) else seat
	_place_panels()


func focused_seat() -> int:
	return _focus_seat


func opponent_panel(seat: int) -> OpponentPanel:
	return _panels.get(seat)


## Posti degli avversari nei riquadri, nell'ordine dei turni a partire da quello dopo di te.
func opponent_seats() -> Array:
	var out: Array = []
	for i in range(1, _player_count):
		var seat := (_bottom + i) % _player_count
		if _panels.has(seat):
			out.append(seat)
	return out


func panel_slot(seat: int) -> String:
	return _slots.get(seat, "")


func top_area_visible() -> bool:
	return (_areas["top"] as Control).visible


func turn_order_visible() -> bool:
	return _turn_order.visible


## Nomi nell'ordine dei turni, dal giocatore di turno; tu sei "You".
func turn_order_names() -> Array:
	return _turn_names.duplicate()


func turn_order_active() -> int:
	return _turn_active


func turn_order_text() -> String:
	var parts: Array = []
	for c in _turn_order.get_children():
		if c is Label:
			parts.append((c as Label).text)
	return " ".join(parts)


## Carte della zona di comando mostrate per un giocatore (comandanti, compagni, vanguard).
func commander_views(seat: int) -> Array:
	return (_cmd_views.get(seat, []) as Array).duplicate()


## Difensore più probabile quando né l'evento né lo stato lo dicono: se attacca un avversario
## sei tu; se attacchi tu, l'avversario ingrandito o, in mancanza, quello in alto.
func default_defender(attacker_seat: int) -> int:
	if attacker_seat >= 0 and attacker_seat != _bottom:
		return _bottom
	return _focus_seat if _focus_seat >= 0 else _top


## Area in basso a destra per la barra delle decisioni.
func decision_anchor() -> Control:
	return _decision


## Livello sopra tutto il tavolo (frecce, finestre, avvisi).
func overlay_layer() -> CanvasLayer:
	return _overlay


## Evidenziazioni imposte dalla decisione in corso (id carta -> "playable", "target", …). Hanno
## la precedenza su quelle di base; valgono anche per gli oggetti della pila.
func set_decision_highlights(d: Dictionary) -> void:
	_decision_hl = d.duplicate()
	_update_highlights()
	_stack.set_highlights(_decision_hl)


## Evidenziazione dei ritratti dei giocatori (posto -> nome come in CardView.COLORS).
func set_player_highlights(d: Dictionary) -> void:
	_player_hl = d.duplicate()
	for pos in _huds:
		var seat := _bottom if pos == "bottom" else _top
		var sb: StyleBoxFlat = _huds[pos]["avatar_sb"]
		var hl: String = _player_hl.get(seat, "")
		var col: Color = CardView.COLORS.get(hl, GOLD)
		sb.border_color = col
		sb.shadow_color = Color(col, 0.45 if hl == "" else 0.8)
		sb.set_border_width_all(2 if hl == "" else 3)
	for seat in _panels:
		var hl: String = _player_hl.get(seat, "")
		(_panels[seat] as OpponentPanel).set_avatar_highlight(CardView.COLORS.get(hl, GOLD), hl != "")


## Id della carta visibile sotto un punto globale, -1 se nessuna (per il rilascio di un trascinamento).
func card_at(global_pos: Vector2) -> int:
	var best := -1
	var best_z := -1
	for id in _views:
		var v: CardView = _views[id]
		if not is_instance_valid(v) or not v.is_visible_in_tree() or v.card == null:
			continue
		if v.contains_global(global_pos) and v.get_index() > best_z:
			best = id
			best_z = v.get_index()
	return best


# --- accesso per test e scene successive ------------------------------------------------------

func bottom_seat() -> int:
	return _bottom


func top_seat() -> int:
	return _top


func player_count() -> int:
	return _player_count


func view_for(card_id: int) -> CardView:
	var v: CardView = _views.get(card_id)
	return v if is_instance_valid(v) else null


## Mano di un giocatore. Nei riquadri a più giocatori c'è solo il numero: lista vuota.
func hand_views(seat: int) -> Array[CardView]:
	if _panels.has(seat):
		return [] as Array[CardView]
	return (_hands[_pos(seat)] as HandFan).views()


func land_views(seat: int) -> Array[CardView]:
	return _area_of(seat).lands()


func front_views(seat: int) -> Array[CardView]:
	return _area_of(seat).front()


func _area_of(seat: int) -> PlayerArea:
	if _panels.has(seat):
		return (_panels[seat] as OpponentPanel).area
	return _areas[_pos(seat)]


func opponent_hand_count_text() -> String:
	return _opp_count.text


func life_text(seat: int) -> String:
	return life_label(seat).text


func stack_panel() -> StackPanel:
	return _stack


## La scala delle fasi condivisa (una per tutto il tavolo).
func phase_ladder() -> PhaseLadder:
	return _ladder


## Riquadro "Auto-pass" con HOLD (lo collega e lo mostra il DecisionController, solo dal vivo).
func auto_pass_panel() -> AutoPassPanel:
	return _auto


## Etichetta "YOUR MOVE" sul ritratto del giocatore locale (in basso) mentre il client aspetta una
## sua decisione. Solo se il ritratto in basso è davvero il suo (mai per gli spettatori).
func set_your_move(on: bool) -> void:
	_your_move = on
	var badge: Control = _huds["bottom"]["your_move"]
	var show := on and feed != null and feed.local_seat >= 0 and feed.local_seat == _bottom \
		and not feed.is_replay
	if badge.visible != show:
		badge.visible = show


func your_move_badge() -> Control:
	return _huds["bottom"]["your_move"]


## Stop di fase da mostrare (puntini) e se i clic sono attivi (giocatore dal vivo).
func set_phase_stops(my_turn: Array, opp_turn: Array, editable: bool) -> void:
	_stops_my = my_turn.duplicate()
	_stops_opp = opp_turn.duplicate()
	_stops_editable = editable
	_update_ladder()


func _update_ladder() -> void:
	_ladder.current = _step
	_ladder.editable = _stops_editable
	_ladder.stops_my = _stops_my if _stops_editable else []
	_ladder.stops_opp = _stops_opp if _stops_editable else []


## Barra delle decisioni nel suo ancoraggio (la crea il DecisionController), null se manca.
func _decision_bar() -> DecisionBar:
	for c in _decision.get_children():
		if c is DecisionBar:
			return c
	return null


## La scala sta sopra i bottoni della barra delle decisioni, allineata a destra: nel posto che la
## barra le riserva tra messaggio e bottoni o, a barra nascosta, nello stesso punto. Nelle finestre
## basse le misure si riducono (fino al 75% a 675 px di altezza).
func _place_ladder() -> void:
	if _ladder == null:
		return
	_ladder.unit_scale = clampf(size.y / 900.0, 0.75, 1.0)
	var sz := _ladder.get_combined_minimum_size()
	var right := _decision.position.x + _decision.size.x
	var bottom := _decision.position.y + _decision.size.y - DecisionBar.FOOTER_HEIGHT - DecisionBar.SEPARATION
	var bar := _decision_bar()
	if bar != null:
		bar.set_ladder_size(_ladder.collapsed_size() if _ladder.visible else Vector2.ZERO)
		var slot := bar.ladder_slot_rect()
		if slot.has_area():
			var origin := get_global_rect().position
			bottom = slot.end.y - origin.y
			right = slot.end.x - origin.x
	var p := Vector2(right - sz.x, bottom - sz.y)
	if not _ladder.position.is_equal_approx(p):
		_ladder.position = p
	if not _ladder.size.is_equal_approx(sz):
		_ladder.size = sz
	_place_auto(bar)


## Il riquadro Auto-pass sta a sinistra della scala chiusa e dei bottoni della barra, con il fondo
## allineato al fondo dei bottoni (sottotitolo compreso): così resta nel gruppo in basso a destra
## senza alzarlo e senza coprire messaggio, pila e registro. La mano si stringe alla sua sinistra.
func _place_auto(bar: DecisionBar) -> void:
	if _auto == null or not _auto.visible:
		return
	_auto.unit_scale = _ladder.unit_scale
	var sz := _auto.get_combined_minimum_size()
	var origin := get_global_rect().position
	var c := _ladder.collapsed_size()
	var left := _ladder.position.x + _ladder.size.x - c.x
	var bottom := _decision.position.y + _decision.size.y
	if bar != null and bar.is_visible_in_tree():
		var foot := bar.footer_rect()
		if foot.has_area():
			left = minf(left, foot.position.x - origin.x)
			bottom = foot.end.y - origin.y
	var p := Vector2(left - AUTO_GAP * _ladder.unit_scale - sz.x, bottom - sz.y).round()
	if not _auto.position.is_equal_approx(p):
		_auto.position = p
	if not _auto.size.is_equal_approx(sz):
		_auto.size = sz


func game_log() -> GameLog:
	return _log


func zone_popup() -> ZoneList:
	return _zone_popup


## Apre l'elenco in sola lettura di una zona ("library", "graveyard", "exile") di un giocatore.
func open_zone(seat: int, zone: String) -> void:
	if feed == null or feed.state == null or seat < 0 or seat >= feed.state.players.size():
		return
	var p: PlayerState = feed.state.players[seat]
	var who := p.name if p.name != "" else tr("Player %d") % (seat + 1)
	match zone:
		"library":
			_zone_popup.open(tr("%s's library") % who, [], tr("%d cards, face down") % p.library_size)
		"graveyard":
			_zone_popup.open(tr("%s's graveyard") % who, p.graveyard, tr("Zone is empty.") if p.graveyard.is_empty() else "")
		"exile":
			_zone_popup.open(tr("%s's exile") % who, p.exile, tr("Zone is empty.") if p.exile.is_empty() else "")


func event_animator() -> EventAnimator:
	return _animator


func life_label(seat: int) -> Label:
	if _panels.has(seat):
		return (_panels[seat] as OpponentPanel).life_label()
	return _huds[_pos(seat)]["life"] as Label


## Fine di una freccia verso il giocatore `seat` che parte da `from`: sul bordo (con un margine)
## del bersaglio, dal lato di `from`, così la punta non copre il numero. In 1 contro 1 il
## bersaglio è il ritratto (sotto la vita ci sono le chip di grimorio, cimitero ed esilio, che la
## punta coprirebbe); a più giocatori resta la vita, come nei riquadri degli avversari.
func arrow_point(seat: int, from: Vector2) -> Vector2:
	var target: Control = life_label(seat) if _player_count > 2 else _huds[_pos(seat)]["avatar"]
	var g := target.get_global_rect().grow(ARROW_GAP)
	var c := g.get_center()
	var d := from - c
	if d.length() < 0.001:
		return Vector2(g.position.x, c.y)
	var tx := INF if is_zero_approx(d.x) else (g.size.x / 2.0) / absf(d.x)
	var ty := INF if is_zero_approx(d.y) else (g.size.y / 2.0) / absf(d.y)
	return c + d * minf(minf(tx, ty), 1.0)


## Lato dell'anteprima: "left" (normale) o "right" (la carta indicata starebbe sotto
## l'anteprima a sinistra).
func preview_side() -> String:
	return _preview_side


## Rettangolo dell'anteprima visibile (immagine o riquadro di testo), in coordinate globali.
func preview_rect() -> Rect2:
	return _preview.shown_rect()


func preview() -> CardPreview:
	return _preview


## Riquadro del ritratto ("top" o "bottom": nome, vita, zone).
func hud_root(pos: String) -> Control:
	return _huds[pos]["root"]


## Rettangoli (globali) che l'anteprima non deve coprire: ritratti, barra delle decisioni, chat.
func _preview_blockers() -> Array[Rect2]:
	var out: Array[Rect2] = []
	var cs: Array = [_huds["top"]["root"], _huds["bottom"]["root"], _ladder, _auto]
	cs.append_array(_decision.get_children())
	cs.append_array(preview_obstacles)
	for c in cs:
		if c is Control and is_instance_valid(c) and (c as Control).is_visible_in_tree():
			var r := (c as Control).get_global_rect()
			if r.has_area():
				out.append(r)
	return out


## Rettangolo (globale) dell'anteprima su un lato: colonna al bordo, larga circa il 20% del
## tavolo, centrata in verticale nella fascia libera tra gli ostacoli che la colonna incrocia.
func _preview_rect_for(side: String) -> Rect2:
	var area := get_global_rect()
	var w := clampf(area.size.x * PREVIEW_WIDTH, PREVIEW_MIN_W, PREVIEW_MAX_W)
	var edge := area.size.x * PREVIEW_EDGE
	var x := area.position.x + edge if side == "left" else area.end.x - edge - w
	var top := area.position.y + PREVIEW_GAP
	var bottom := area.end.y - PREVIEW_GAP
	var mid := (top + bottom) / 2.0
	# Fascia libera più alta tra gli ostacoli che incrociano la colonna.
	var cuts: Array[Rect2] = []
	for r in _preview_blockers():
		if r.position.x < x + w and r.end.x > x:
			cuts.append(r)
	var bands: Array = [[top, bottom]]
	for r in cuts:
		var next: Array = []
		for b in bands:
			var a: float = b[0]
			var z: float = b[1]
			if r.end.y + PREVIEW_GAP <= a or r.position.y - PREVIEW_GAP >= z:
				next.append(b)
				continue
			if r.position.y - PREVIEW_GAP > a:
				next.append([a, r.position.y - PREVIEW_GAP])
			if r.end.y + PREVIEW_GAP < z:
				next.append([r.end.y + PREVIEW_GAP, z])
		bands = next
	var best: Array = [mid, mid]
	for b in bands:
		if b[1] - b[0] > best[1] - best[0]:
			best = b
	# Finestra troppo bassa per stare fuori dagli ostacoli: meglio coprirli che sparire.
	if best[1] - best[0] < PREVIEW_MIN_W / CardPreview.ASPECT * 0.6:
		best = [top, bottom]
	var h := minf(best[1] - best[0], w / CardPreview.ASPECT)
	w = h * CardPreview.ASPECT
	if side == "right":
		x = area.end.x - edge - w
	return Rect2(x, (best[0] + best[1] - h) / 2.0, w, h)


## Mette l'anteprima a sinistra, o a destra se a sinistra coprirebbe la carta indicata.
func _place_preview(v: CardView) -> void:
	var side := "left"
	var r := _preview_rect_for(side)
	if v != null and v.global_bounds().intersects(r):
		side = "right"
		r = _preview_rect_for(side)
	_preview_side = side
	_preview.fit_to(Rect2(r.position - get_global_rect().position, r.size))


## Punto globale per gli effetti: "life", "library", "graveyard", "hand" o "stack".
func fx_point(seat: int, kind: String) -> Vector2:
	var pos := _pos(seat)
	var c: Control = null
	if _panels.has(seat) and kind != "stack":
		var panel: OpponentPanel = _panels[seat]
		match kind:
			"life":
				c = panel.life_label()
			"library", "graveyard":
				c = panel.zone_button(kind)
			"hand":
				c = panel.hand_label()
		return (c if c != null else panel as Control).get_global_rect().get_center()
	match kind:
		"life":
			c = _huds[pos]["life"]
		"library", "graveyard":
			c = _huds[pos][kind]
		"hand":
			c = _hands[pos]
		"stack":
			c = _stack
	return (c if c != null else self).get_global_rect().get_center()


func _pos(seat: int) -> String:
	return "top" if seat == _top and seat != _bottom else "bottom"


# --- costruzione ------------------------------------------------------------------------------

func _build() -> void:
	var bg := TextureRect.new()
	bg.name = "Felt"
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color("#3a2a1a"), Color("#1d1712"), Color("#0a0806")])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.55)
	gt.fill_to = Vector2(1.1, 0.55)
	gt.width = 256
	gt.height = 256
	bg.texture = gt
	add_child(bg)

	_board = Control.new()
	_board.name = "Board"
	_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A destra si ferma prima della colonna della pila e del registro.
	_set_rect(_board, 0.17, 0.075, 0.745, 0.79)
	add_child(_board)
	var top_area := PlayerArea.new()
	top_area.name = "TopArea"
	top_area.top = true
	top_area.row_scale = OPP_SCALE
	top_area.modulate = OPP_TINT
	_set_rect(top_area, 0, 0, 1, 0.5)
	_board.add_child(top_area)
	var mid := TextureRect.new()
	mid.name = "Midline"
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mid.stretch_mode = TextureRect.STRETCH_SCALE
	var mg := Gradient.new()
	mg.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	mg.colors = PackedColorArray([Color(GOLD, 0), Color(GOLD, 0.55), Color(GOLD, 0)])
	var mt := GradientTexture2D.new()
	mt.gradient = mg
	mt.width = 256
	mt.height = 1
	mid.texture = mt
	_set_rect(mid, 0.06, 0.5, 0.94, 0.5)
	mid.offset_bottom = 1
	_board.add_child(mid)
	_midline = mid
	var bottom_area := PlayerArea.new()
	bottom_area.name = "BottomArea"
	_set_rect(bottom_area, 0, 0.5, 1, 1)
	_board.add_child(bottom_area)
	_areas = {"top": top_area, "bottom": bottom_area}

	var opp_hand := HandFan.new()
	opp_hand.name = "OpponentHand"
	opp_hand.flipped = true
	# Dorsi piccoli (circa 38×53 px a 1600×900), quasi del tutto visibili, con il numero accanto.
	opp_hand.card_height = 0.86
	opp_hand.overlap = 0.7
	opp_hand.resized.connect(func() -> void: _place_opp_count.call_deferred())
	_set_rect(opp_hand, 0.4, 0.0, 0.6, 0.068)
	add_child(opp_hand)
	_opp_count = Label.new()
	_opp_count.name = "OpponentHandCount"
	_opp_count.add_theme_font_size_override("font_size", 13)
	_opp_count.add_theme_color_override("font_color", GOLD_LIGHT)
	_opp_count.add_theme_color_override("font_outline_color", Color.BLACK)
	_opp_count.add_theme_constant_override("outline_size", 3)
	_opp_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_set_rect(_opp_count, 0.4, 0.0, 0.4, 0.068)
	_opp_count.offset_right = 60
	add_child(_opp_count)
	var my_hand := HandFan.new()
	my_hand.name = "Hand"
	# Alta 252 px a 1600×900: carte larghe circa 150 px, in parte sotto il bordo (HandFan).
	_set_rect(my_hand, 0.27, 0.72, 0.73, 1.0)
	add_child(my_hand)
	_hands = {"top": opp_hand, "bottom": my_hand}

	_huds["top"] = _make_hud("top")
	_huds["bottom"] = _make_hud("bottom")

	# Colonna destra: la pila (alta quanto il contenuto, al massimo metà colonna) e, subito
	# sotto, il registro.
	var right := VBoxContainer.new()
	_right = right
	right.name = "RightColumn"
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_theme_constant_override("separation", 8)
	# Finisce sopra la barra delle decisioni e la scala delle fasi (anche a 1280×720).
	_set_rect(right, 0.85, 0.14, 0.98, 0.71)
	add_child(right)
	_stack_scroll = ScrollContainer.new()
	_stack_scroll.name = "StackScroll"
	_stack_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_stack_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	right.add_child(_stack_scroll)
	_stack = StackPanel.new()
	_stack.catalog = catalog
	_stack.name = "Stack"
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.minimum_size_changed.connect(_fit_stack)
	_stack.visibility_changed.connect(_fit_stack)
	_stack.item_clicked.connect(func(id: int, button: int) -> void: card_clicked.emit(id, button))
	_stack_scroll.add_child(_stack)
	right.resized.connect(_fit_stack)

	_log = GameLog.new()
	_log.name = "GameLog"
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_log)

	_turn_order = HBoxContainer.new()
	_turn_order.name = "TurnOrder"
	_turn_order.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_order.add_theme_constant_override("separation", 6)
	_turn_order.anchor_left = 0.465
	_turn_order.anchor_right = 0.465
	_turn_order.anchor_top = 0.352
	_turn_order.anchor_bottom = 0.352
	_turn_order.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_turn_order.grow_vertical = Control.GROW_DIRECTION_BOTH
	_turn_order.visible = false
	add_child(_turn_order)

	_preview = CARD_PREVIEW.instantiate()
	_preview.catalog = catalog
	_preview.name = "Preview"
	_preview.z_index = 30
	add_child(_preview)

	_decision = Control.new()
	_decision.name = "DecisionAnchor"
	_decision.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_rect(_decision, 0.70, 0.64, 0.98, 0.98)
	add_child(_decision)

	# Dopo l'ancoraggio della barra: la scala riceve il mouse prima della mano e della barra.
	_ladder = PhaseLadder.new()
	_ladder.name = "PhaseLadder"
	_ladder.z_index = 6
	_ladder.visible = false
	_ladder.stops_set.connect(func(keys: Array, my: bool, opp: bool) -> void:
		phase_stops_set.emit(keys, my, opp))
	_ladder.minimum_size_changed.connect(_place_ladder)
	add_child(_ladder)
	_auto = AutoPassPanel.new()
	_auto.z_index = 6
	_auto.visible = false
	add_child(_auto)

	_overlay = CanvasLayer.new()
	_overlay.name = "Overlay"
	_overlay.layer = 10
	add_child(_overlay)
	_overlay_root = Control.new()
	_overlay_root.name = "OverlayRoot"
	_overlay_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(_overlay_root)
	_zone_popup = ZoneList.new()
	_zone_popup.name = "ZoneList"
	_set_rect(_zone_popup, 0.36, 0.2, 0.64, 0.8)
	_zone_popup.visible = false
	_zone_popup.entry_selected.connect(func(c: Card) -> void:
		_place_preview(null)
		_preview.show_card(c))
	_zone_popup.closed.connect(func() -> void: _preview.show_card(null))
	_overlay_root.add_child(_zone_popup)

	_animator = EventAnimator.new()
	_animator.name = "EventAnimator"
	_animator.attach_table(self)
	add_child(_animator)


## Il numero sta subito a destra dell'ultimo dorso.
func _place_opp_count() -> void:
	var fan: HandFan = _hands["top"]
	_opp_count.offset_left = fan.content_right() + 6.0
	_opp_count.offset_right = _opp_count.offset_left + 60.0


func _fit_stack() -> void:
	var col := _stack_scroll.get_parent() as Control
	var h := _stack.get_combined_minimum_size().y if _stack.visible else 0.0
	_stack_scroll.custom_minimum_size.y = minf(h, col.size.y * 0.55)
	_stack_scroll.visible = _stack.visible


static func _set_rect(c: Control, l: float, t: float, r: float, b: float) -> void:
	c.anchor_left = l
	c.anchor_top = t
	c.anchor_right = r
	c.anchor_bottom = b
	c.offset_left = 0
	c.offset_top = 0
	c.offset_right = 0
	c.offset_bottom = 0


func _make_hud(pos: String) -> Dictionary:
	var box := HBoxContainer.new()
	box.name = "Hud" + pos.capitalize()
	box.add_theme_constant_override("separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.anchor_left = 0.02
	box.anchor_right = 0.02
	if pos == "top":
		box.anchor_top = 0.03
		box.anchor_bottom = 0.03
	else:
		box.anchor_top = 0.96
		box.anchor_bottom = 0.96
		box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(box)

	var avatar := PanelContainer.new()
	avatar.custom_minimum_size = Vector2(56, 56)
	avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var asb := StyleBoxFlat.new()
	asb.bg_color = Color("#9a7442")
	asb.set_corner_radius_all(28)
	asb.border_color = GOLD
	asb.set_border_width_all(2)
	asb.shadow_color = Color(GOLD, 0.45)
	asb.shadow_size = 8
	avatar.add_theme_stylebox_override("panel", asb)
	avatar.mouse_filter = Control.MOUSE_FILTER_STOP
	avatar.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			player_clicked.emit(_bottom if pos == "bottom" else _top, ev.button_index))
	var initial := Label.new()
	initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	initial.add_theme_font_override("font", CINZEL)
	initial.add_theme_font_size_override("font_size", 24)
	initial.add_theme_color_override("font_color", Color("#1a1006"))
	avatar.add_child(initial)
	box.add_child(avatar)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(col)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	col.add_child(row)
	var name_l := Label.new()
	name_l.add_theme_font_size_override("font_size", 15)
	name_l.add_theme_color_override("font_color", INK)
	row.add_child(name_l)
	var clock := Label.new()
	clock.add_theme_font_size_override("font_size", 13)
	clock.add_theme_color_override("font_color", GOLD_LIGHT)
	clock.visible = false
	row.add_child(clock)
	# "YOUR MOVE" (sito: etichetta sulla targa del giocatore che deve decidere), pillola oro.
	var move := Label.new()
	move.name = "YourMove"
	move.text = tr("Your move").to_upper()
	move.visible = false
	move.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	move.add_theme_font_size_override("font_size", 10)
	move.add_theme_color_override("font_color", Color("#1a1006"))
	var msb := StyleBoxFlat.new()
	msb.bg_color = GOLD
	msb.border_color = GOLD_LIGHT
	msb.border_width_top = 1
	msb.set_corner_radius_all(9)
	msb.content_margin_left = 8
	msb.content_margin_right = 8
	msb.content_margin_top = 1
	msb.content_margin_bottom = 1
	msb.shadow_color = Color(GOLD, 0.45)
	msb.shadow_size = 6
	move.add_theme_stylebox_override("normal", msb)
	row.add_child(move)
	var life := Label.new()
	life.text = "—"
	life.add_theme_font_override("font", CINZEL)
	life.add_theme_font_size_override("font_size", 42)
	life.add_theme_color_override("font_color", Color.WHITE)
	life.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	life.add_theme_constant_override("shadow_offset_y", 2)
	life.add_theme_constant_override("shadow_outline_size", 4)
	col.add_child(life)
	var zones := HBoxContainer.new()
	zones.add_theme_constant_override("separation", 6)
	col.add_child(zones)
	var hud := {"root": box, "avatar": avatar, "avatar_sb": asb, "initial": initial, "name": name_l,
		"clock": clock, "life": life, "your_move": move}
	for z in [["library", tr("Library")], ["graveyard", tr("Graveyard")], ["exile", tr("Exile")]]:
		var b := _zone_button()
		b.set_meta("label", z[1])
		b.text = "%s 0" % z[1]
		var zone: String = z[0]
		b.pressed.connect(func() -> void: open_zone(_bottom if pos == "bottom" else _top, zone))
		zones.add_child(b)
		hud[zone] = b
	# Zona di comando (comandante) accanto al ritratto, come nel mockup a più giocatori.
	var cmd := Control.new()
	cmd.name = "CommandZone"
	cmd.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cmd.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cmd.visible = false
	box.add_child(cmd)
	hud["cmd"] = cmd
	return hud


func _zone_button() -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 11)
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.07 if st == "normal" else 0.13)
		sb.border_color = Color(1, 1, 1, 0.1) if st == "normal" else Color(GOLD, 0.6)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		sb.content_margin_left = 7
		sb.content_margin_right = 7
		sb.content_margin_top = 1
		sb.content_margin_bottom = 1
		b.add_theme_stylebox_override(st, sb)
	return b


# --- stato ------------------------------------------------------------------------------------

func _on_state(st: GameState) -> void:
	_apply_state(st)


func _on_prompt(p: PendingAction) -> void:
	_update_highlights()
	_animator.on_prompt(p, feed != null and feed.can_act)


func _on_event(ev: Dictionary) -> void:
	_log.add_event(ev)
	_animator.enqueue(ev)


func _apply_state(st: GameState) -> void:
	if st == null:
		return
	var n := st.players.size()
	var local := feed.local_seat if feed != null else -1
	_bottom = local if local >= 0 and local < n else 0
	# In alto il primo posto diverso da quello locale (a più giocatori serve solo come ripiego).
	_top = _bottom
	for i in n:
		if i != _bottom:
			_top = i
			break
	var panels_changed := _sync_panels(n)
	if n != _player_count or _turn_order.visible != (n > 2):
		layout_for(n)
	elif panels_changed:
		_place_panels()
	_player_count = n
	_active_seat = -1
	for i in n:
		if st.active_player_id != "" and st.players[i].id == st.active_player_id:
			_active_seat = i

	var top_ids := {}
	for p in st.players:
		for c in p.battlefield:
			top_ids[c.id] = true
	var seen := {}
	var fields := {}
	var hands := {"top": [], "bottom": []}
	var cmds := {}
	for seat in n:
		var p: PlayerState = st.players[seat]
		var key := _field_key(seat)
		if key == "":
			continue
		fields[key] = []
		cmds[seat] = []
		if key == "top" or key == "bottom":
			for c in _hand_cards(p, seat):
				_collect(c, seen, hands[key])
		for c in p.battlefield:
			_collect(c, seen, fields[key])
			for nested in _nested_attachments(c, top_ids):
				_collect(nested, seen, fields[key])
		for c in command_cards(p):
			_collect(c, seen, cmds[seat])
	for id in _views.keys():
		if not seen.has(id):
			_free_view(id)
	for key in ["bottom", "top"]:
		(_areas[key] as PlayerArea).set_cards(fields.get(key, []))
		(_hands[key] as HandFan).set_cards(hands[key])
	_cmd_views.clear()
	for seat in cmds:
		_cmd_views[seat] = cmds[seat]
		if _panels.has(seat):
			var panel: OpponentPanel = _panels[seat]
			panel.area.set_cards(fields[_field_key(seat)])
			panel.set_commanders(cmds[seat])
		else:
			OpponentPanel.place_small(cmds[seat], _huds[_pos(seat)]["cmd"], 70.0)
	# Tappare e stappare: rotazione animata delle carte che erano già sul campo.
	var tapped_now := {}
	for key in fields:
		for v: CardView in fields[key]:
			tapped_now[v.card.id] = v.tapped
			if _field_tapped.has(v.card.id) and _field_tapped[v.card.id] != v.tapped:
				_animator.animate_tap(v)
	_field_tapped = tapped_now
	for pos in ["top", "bottom"]:
		var seat := _bottom if pos == "bottom" else _top
		if not cmds.has(seat) or (pos == "top" and (_top == _bottom or not _panels.is_empty())):
			OpponentPanel.place_small([], _huds[pos]["cmd"], 70.0)
	_opp_count.text = "×%d" % hands["top"].size() if not hands["top"].is_empty() else ""
	_place_opp_count()
	_update_highlights()
	_update_huds(st)
	_update_turn_order(st)
	if not _player_hl.is_empty():
		set_player_highlights(_player_hl)
	_step = PhaseLadder.step_index(st.phase, st.step)
	_ladder.turn_text = _turn_text(st)
	_ladder.visible = true
	_update_ladder()
	set_your_move(_your_move)
	_stack.set_stack(st.raw.get("stack") if st.raw.get("stack") is Array else [], _player_names(st))
	_prefetch(st)


## Dove va il campo di un posto: "bottom", "top" (1 contro 1), "p<posto>" (riquadro) o "".
func _field_key(seat: int) -> String:
	if seat == _bottom:
		return "bottom"
	if _panels.has(seat):
		return "p%d" % seat
	if seat == _top:
		return "top"
	return ""


## Carte della zona di comando da mostrare: comandanti, compagni e vanguard (come il sito;
## gli "effetti" come "Commander Effect" restano fuori).
static func command_cards(p: PlayerState) -> Array[Card]:
	var out: Array[Card] = []
	var cz: Variant = p.raw.get("commandZone")
	if cz is Array:
		for e in cz:
			if e is Dictionary and (e.get("isCommander") == true or e.get("isCompanion") == true \
					or e.get("isVanguard") == true):
				out.append(Card.from_dict(e))
	return out


## Crea o libera i riquadri degli avversari per `n` giocatori (nessuno con 2). true se i
## riquadri o i loro posti sono cambiati.
func _sync_panels(n: int) -> bool:
	var want := {}
	if n > 2:
		# Il sito limita i tavoli a podSize 4 (Commander 2–4): oltre, i riquadri in più finirebbero
		# tutti nell'ultimo posto. Non succede con i tavoli del sito.
		var slots: Array = SLOTS_BY_COUNT.get(n, SLOTS_BY_COUNT[4])
		for i in range(1, n):
			var seat := (_bottom + i) % n
			want[seat] = slots[mini(i - 1, slots.size() - 1)]
	for seat in _panels.keys():
		if not want.has(seat):
			var old: OpponentPanel = _panels[seat]
			_panels.erase(seat)
			_clock_text.erase(old.clock_label()) # chiave di un Label che sta per essere liberato
			# Le CardView sono del tavolo: tornano al tavolo prima di liberare il riquadro (subito
			# dopo vengono ridisposte o liberate da _apply_state).
			for v in old.area.lands() + old.area.front() + old.commander_views():
				if is_instance_valid(v):
					v.reparent(self, false)
			old.queue_free()
	for seat in want:
		if not _panels.has(seat):
			var panel := OpponentPanel.new()
			panel.name = "Opponent%d" % seat
			panel.seat = seat
			panel.z_index = 2
			panel.focus_toggled.connect(toggle_focus)
			panel.avatar_clicked.connect(func(s: int, button: int) -> void: player_clicked.emit(s, button))
			panel.zone_requested.connect(open_zone)
			add_child(panel)
			move_child(panel, _board.get_index() + 1)
			_panels[seat] = panel
	var changed := want != _slots
	_slots = want
	if not _panels.has(_focus_seat):
		_focus_seat = -1
	return changed


func _place_panels() -> void:
	# Il riquadro ingrandito va per ultimo tra i fratelli: la scelta del controllo sotto il mouse
	# segue l'ordine dell'albero, non lo z_index.
	if _panels.has(_focus_seat):
		var last := 0
		for seat in _panels:
			last = maxi(last, (_panels[seat] as Node).get_index())
		move_child(_panels[_focus_seat], last)
	for seat in _panels:
		var panel: OpponentPanel = _panels[seat]
		var focused: bool = seat == _focus_seat
		var r: Array = PANEL_RECTS["focus" if focused else _slots.get(seat, "top")]
		_set_rect(panel, r[0], r[1], r[2], r[3])
		panel.focused = focused
		panel.z_index = 20 if focused else 2
		panel.area.queue_layout()


func _update_turn_order(st: GameState) -> void:
	for c in _turn_order.get_children():
		c.queue_free()
		_turn_order.remove_child(c)
	_turn_names.clear()
	_turn_active = -1
	var n := st.players.size()
	if n <= 2:
		return
	var start := _active_seat if _active_seat >= 0 else 0
	for i in n:
		var seat := (start + i) % n
		var p: PlayerState = st.players[seat]
		var nm := tr("You") if seat == _bottom and feed != null and feed.local_seat == seat else p.name
		_turn_names.append(nm)
		if i > 0:
			_turn_order.add_child(_chip_label("→", DIM, null))
		var on := seat == _active_seat
		if on:
			_turn_active = i
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(11)
		sb.content_margin_left = 9
		sb.content_margin_right = 9
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		sb.bg_color = GOLD if on else Color(0, 0, 0, 0.45)
		sb.border_color = Color(1, 1, 1, 0.09)
		sb.set_border_width_all(0 if on else 1)
		var lost: bool = p.raw.get("hasLostGame") == true or p.raw.get("hasConceded") == true
		var col := Color("#1a1006") if on else (Color(DIM, 0.5) if lost else DIM)
		_turn_order.add_child(_chip_label(nm, col, sb))
	_turn_order.add_child(_chip_label(tr("Turn %d") % st.turn_number, DIM, null))


static func _chip_label(text: String, col: Color, sb: StyleBox) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", col)
	if sb != null:
		l.add_theme_stylebox_override("normal", sb)
	return l


func _hand_cards(p: PlayerState, seat: int) -> Array[Card]:
	if not p.hand.is_empty() or p.hand_size <= 0:
		return p.hand
	# Solo il numero: dorsi con id negativi stabili.
	var out: Array[Card] = []
	for i in p.hand_size:
		out.append(Card.from_dict({"id": HIDDEN_BASE_ID * (seat + 1) - i, "name": "Hidden card",
				"faceDown": true, "zone": "Hand"}))
	return out


func _nested_attachments(host: Card, top_ids: Dictionary) -> Array[Card]:
	var out: Array[Card] = []
	var a: Variant = host.raw.get("attachedCards")
	if a is Array:
		for e in a:
			if e is Dictionary and e.has("id") and not top_ids.has(Card.to_int(e["id"])):
				out.append(Card.from_dict(e))
	return out


func _collect(c: Card, seen: Dictionary, into: Array) -> void:
	if seen.has(c.id):
		return
	seen[c.id] = true
	var v: CardView = _views.get(c.id)
	if v == null or not is_instance_valid(v):
		v = CARD_VIEW.instantiate()
		v.catalog = catalog
		v.clicked.connect(func(id: int, button: int) -> void: card_clicked.emit(id, button))
		v.drag_started.connect(func(id: int) -> void: card_drag_started.emit(id))
		v.hovered.connect(_on_card_hovered)
		_views[c.id] = v
		v.bind(c)
	elif v.card == null or v.card.raw != c.raw:
		v.bind(c)
	into.append(v)


func _free_view(id: int) -> void:
	var v: CardView = _views.get(id)
	_views.erase(id)
	if v == null or not is_instance_valid(v):
		return
	if _preview.card != null and _preview.card.id == id:
		_preview.show_card(null)
	# Resta nell'albero fino alla fine del frame, nascosta: niente nodi orfani.
	v.visible = false
	v.queue_free()


func _update_highlights() -> void:
	var playable := {}
	var p := feed.prompt if feed != null else null
	if p != null and p.type == "PRIORITY" and feed.local_seat >= 0 and p.raw.get("cardOptions") is Array:
		for o in p.raw["cardOptions"]:
			if o is Dictionary:
				playable[Card.to_int(o.get("id"), -1)] = true
	var my_hand := (_hands["bottom"] as HandFan).views()
	var regroup := false
	for id in _views:
		var v: CardView = _views[id]
		if not is_instance_valid(v) or v.card == null:
			continue
		var hl := _highlight_for(v, my_hand.has(v), playable)
		if hl != v.highlight and PlayerArea.is_land(v.card):
			regroup = true
		v.highlight = hl
	# Le pile di terre dipendono dall'evidenziazione (una terra scelta esce dalla pila).
	if regroup:
		for a in _all_areas():
			(a as PlayerArea).relayout()


func _all_areas() -> Array:
	var out: Array = [_areas["top"], _areas["bottom"]]
	for seat in _panels:
		out.append((_panels[seat] as OpponentPanel).area)
	return out


func _highlight_for(v: CardView, in_my_hand: bool, playable: Dictionary) -> String:
	if _decision_hl.has(v.card.id):
		return _decision_hl[v.card.id]
	if in_my_hand:
		return "playable" if playable.has(v.card.id) else ""
	if v.card.raw.get("isAttacking") == true:
		return "attacking"
	if v.card.raw.get("isBlocking") == true:
		return "blocking"
	return ""


## Riga sopra la scala: "YOUR TURN · 7" se è il turno del giocatore in basso (dal vivo o nel
## replay), altrimenti "<NOME>'S TURN · 7".
func _turn_text(st: GameState) -> String:
	if _active_seat < 0 or _active_seat >= st.players.size():
		return ""
	if _active_seat == _bottom and feed != null and feed.local_seat >= 0:
		return tr("YOUR TURN · %d") % st.turn_number
	return tr("%s'S TURN · %d") % [st.players[_active_seat].name.to_upper(), st.turn_number]


func _player_names(st: GameState) -> Dictionary:
	var out := {}
	for i in st.players.size():
		var p: PlayerState = st.players[i]
		out[p.id] = tr("you") if feed != null and i == feed.local_seat else p.name
	return out


func _update_huds(st: GameState) -> void:
	var clock: Dictionary = st.raw.get("clock") if st.raw.get("clock") is Dictionary else {}
	_clock_ms.clear()
	_clock_running = -1
	if not clock.is_empty():
		var rem: Variant = clock.get("remainingMs")
		for i in st.players.size():
			var ms: Variant = null
			if rem is Array and i < (rem as Array).size():
				ms = rem[i]
			elif clock.has("player%dRemainingMs" % i):
				ms = clock["player%dRemainingMs" % i]
			if ms != null:
				_clock_ms[i] = Card.to_int(ms)
		var rs := Card.to_int(clock.get("runningSide"), -1)
		if clock.get("runningSide") != null and _clock_ms.has(rs):
			_clock_running = rs
	_clock_at = Time.get_ticks_msec()
	for seat in [_bottom, _top]:
		if seat >= st.players.size():
			continue
		var p: PlayerState = st.players[seat]
		var hud: Dictionary = _huds[_pos(seat)]
		(hud["name"] as Label).text = p.name
		(hud["initial"] as Label).text = p.name.substr(0, 1).to_upper()
		var life_l: Label = hud["life"]
		life_l.text = str(p.life)
		# L'impulso sulla vita è dell'EventAnimator (segue le impostazioni degli effetti).
		_set_zone(hud["library"], p.library_size)
		_set_zone(hud["graveyard"], p.graveyard.size())
		_set_zone(hud["exile"], p.exile.size())
	var cmd_game := is_commander_game(st)
	var me: PlayerState = st.players[_bottom] if _bottom < st.players.size() else null
	for seat in _panels:
		if seat >= st.players.size():
			continue
		var panel: OpponentPanel = _panels[seat]
		panel.set_player(st.players[seat], commander_damage_from(st, me, seat) if cmd_game and me != null \
				else OpponentPanel.CMD_HIDDEN, commander_damage_to_lose(st))
		panel.active = seat == _active_seat
	_refresh_clocks()


static func is_commander_game(st: GameState) -> bool:
	if str(st.raw.get("gameType", "")).contains("Commander"):
		return true
	for p in st.players:
		if not command_cards(p).is_empty():
			return true
	return false


## Danno da comandante che `victim` ha ricevuto dai comandanti del posto `seat`. Il sito lo manda
## in `players[i].commanderDamage: [{fromCommanderCardId, fromCommanderName, amount}]` (assente
## finché è zero). Il proprietario si trova per id nelle zone visibili; se l'id non c'è, per
## nome tra le carte con `isCommander` visibili. Se il nome è di più posti (comandanti omonimi)
## non si attribuisce: OpponentPanel.CMD_UNKNOWN ("—") per i posti candidati.
static func commander_damage_from(st: GameState, victim: PlayerState, seat: int) -> int:
	var list: Variant = victim.raw.get("commanderDamage")
	if not (list is Array) or seat < 0 or seat >= st.players.size():
		return 0
	var total := 0
	var unknown := false
	for e in list:
		if not (e is Dictionary):
			continue
		var cands := _commander_owners(st, Card.to_int(e.get("fromCommanderCardId"), -1),
				Card.to_str(e.get("fromCommanderName")))
		if cands.size() == 1 and cands[0] == seat:
			total += Card.to_int(e.get("amount"))
		elif cands.size() > 1 and cands.has(seat):
			unknown = true
	return OpponentPanel.CMD_UNKNOWN if unknown else total


## Soglia del danno da comandante: `commanderDamageToLose` dello stato, 21 se manca, 0 = nessuna.
static func commander_damage_to_lose(st: GameState) -> int:
	var v: Variant = st.raw.get("commanderDamageToLose")
	return 21 if v == null else maxi(Card.to_int(v, 21), 0)


## Zone visibili di un giocatore dove può stare un comandante.
static func _visible_zones(p: PlayerState) -> Array:
	var cz: Array[Card] = Card.list_from(p.raw.get("commandZone"))
	return [p.battlefield, cz, p.graveyard, p.exile, p.hand]


## Posti a cui può appartenere un comandante: [posto] se l'id si trova, altrimenti i posti con
## una carta `isCommander` visibile con quel nome (più di uno = ambiguo).
static func _commander_owners(st: GameState, card_id: int, name: String) -> Array:
	if card_id >= 0:
		for i in st.players.size():
			for zone in _visible_zones(st.players[i]):
				for c: Card in zone:
					if c.id == card_id:
						return [_owner_seat(st, c, i)]
	var out: Array = []
	if name == "":
		return out
	for i in st.players.size():
		for zone in _visible_zones(st.players[i]):
			for c: Card in zone:
				if c.name == name and c.raw.get("isCommander") == true:
					var o := _owner_seat(st, c, i)
					if not out.has(o):
						out.append(o)
	return out


static func _owner_seat(st: GameState, c: Card, fallback: int) -> int:
	var owner := Card.to_str(c.raw.get("ownerId"))
	for j in st.players.size():
		if owner != "" and st.players[j].id == owner:
			return j
	return fallback


static func _set_zone(b: Button, n: int) -> void:
	b.text = "%s %d" % [b.get_meta("label"), n]


func _process(_delta: float) -> void:
	if _clock_running >= 0 and feed != null and not feed.is_replay:
		_refresh_clocks()
	_place_ladder()
	_fit_hand()


## Il ventaglio della mano resta sempre a sinistra della barra delle decisioni e della scala delle
## fasi (chiusa): se entrano nello spazio della mano, il ventaglio si stringe (meno apertura e più
## sovrapposizione). La scala aperta passa sopra la mano senza spostarla.
func _fit_hand() -> void:
	var fan: HandFan = _hands["bottom"]
	var hr := fan.get_global_rect()
	var cx := hr.get_center().x
	var half := INF
	var rects: Array = []
	for c in _decision.get_children():
		if not (c is Control) or not (c as Control).is_visible_in_tree():
			continue
		rects.append_array(c.content_rects() if c.has_method("content_rects") else [(c as Control).get_global_rect()])
	if _ladder.is_visible_in_tree():
		rects.append(_ladder.collapsed_global_rect())
	if _auto.is_visible_in_tree():
		rects.append(_auto.get_global_rect())
	for r: Rect2 in rects:
		if r.has_area() and r.end.y > hr.position.y and r.position.y < hr.end.y \
				and r.position.x - HAND_BAR_GAP < hr.end.x:
			half = minf(half, maxf(r.position.x - HAND_BAR_GAP - cx, 0.0))
	if half < INF:
		half /= maxf(fan.get_global_transform().get_scale().x, 0.001)
	if absf(half - fan.max_half) > 1.0 or (half == INF) != (fan.max_half == INF):
		fan.max_half = half


func hand_fan() -> HandFan:
	return _hands["bottom"]


func _refresh_clocks() -> void:
	var elapsed := Time.get_ticks_msec() - _clock_at
	var seats: Array = [_bottom, _top] if _panels.is_empty() else [_bottom] + _panels.keys()
	for seat in seats:
		var l: Label = (_panels[seat] as OpponentPanel).clock_label() if _panels.has(seat) \
				else _huds[_pos(seat)]["clock"]
		if not _clock_ms.has(seat):
			l.visible = false
			continue
		var ms: int = _clock_ms[seat]
		if seat == _clock_running and feed != null and not feed.is_replay:
			ms = maxi(ms - elapsed, 0)
		l.visible = true
		var text := "· " + format_clock(ms)
		var col := GOLD_LIGHT if seat == _clock_running else DIM
		var shown: Array = _clock_text.get(l, [])
		if shown.size() == 2 and shown[0] == text and shown[1] == col:
			continue
		_clock_text[l] = [text, col]
		l.text = text
		l.add_theme_color_override("font_color", col)


static func format_clock(ms: int) -> String:
	var s := int(ceil(maxi(ms, 0) / 1000.0))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]


func _prefetch(st: GameState) -> void:
	if catalog == null or not catalog.has_method("request"):
		return
	var names: Array = []
	var add := func(c: Card) -> void:
		if c.name != "" and not c.is_hidden() and not _requested.has(c.name):
			_requested[c.name] = true
			names.append(c.name)
	for p in st.players:
		for zone in [p.hand, p.battlefield, p.graveyard, p.exile]:
			for c in zone:
				add.call(c)
	var stack: Variant = st.raw.get("stack")
	if stack is Array:
		for e in stack:
			if e is Dictionary and e.get("sourceCard") is Dictionary:
				add.call(Card.from_dict(e["sourceCard"]))
	if not names.is_empty():
		catalog.request(names)


func _on_card_hovered(card_id: int, inside: bool) -> void:
	if _preview == null:
		return
	var v := view_for(card_id)
	# Le carte della tua mano si sollevano e si ingrandiscono da sole (HandFan): niente seconda
	# immagine di lato.
	if inside and v != null and (_hands["bottom"] as HandFan).views().has(v):
		return
	if inside and v != null:
		_place_preview(v)
		_preview.show_card(v.card)
	elif not inside and _preview.card != null and _preview.card.id == card_id:
		_preview.show_card(null)


## Elenco in sola lettura di una zona, nel livello sopra il tavolo.
class ZoneList:
	extends PanelContainer

	signal entry_selected(card: Card)
	signal closed

	var _title: Label
	var _note: Label
	var _list: ItemList
	var _cards: Array[Card] = []

	func _init() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.06, 0.045, 0.03, 0.96)
		sb.border_color = Color("#e0a84a")
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(10)
		sb.set_content_margin_all(14)
		add_theme_stylebox_override("panel", sb)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 8)
		add_child(col)
		var head := HBoxContainer.new()
		col.add_child(head)
		_title = Label.new()
		_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_title.add_theme_font_override("font", load("res://assets/fonts/Cinzel.ttf"))
		_title.add_theme_font_size_override("font_size", 18)
		_title.add_theme_color_override("font_color", Color("#ffd88a"))
		head.add_child(_title)
		var close := Button.new()
		close.text = tr("Close")
		close.pressed.connect(close_list)
		head.add_child(close)
		_note = Label.new()
		_note.add_theme_color_override("font_color", Color("#a99a82"))
		col.add_child(_note)
		_list = ItemList.new()
		_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_list.item_selected.connect(func(i: int) -> void: entry_selected.emit(_cards[i]))
		col.add_child(_list)

	func open(title: String, cards: Array[Card], note: String) -> void:
		_title.text = title
		_note.text = note
		_note.visible = note != ""
		_cards = cards.duplicate()
		_list.clear()
		for c in _cards:
			_list.add_item(c.name if not c.is_hidden() else tr("Hidden card"))
		_list.visible = not _cards.is_empty()
		visible = true

	func close_list() -> void:
		visible = false
		closed.emit()

	func entries() -> Array:
		var out := []
		for i in _list.item_count:
			out.append(_list.get_item_text(i))
		return out

	func _gui_input(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			accept_event()

	func _unhandled_input(ev: InputEvent) -> void:
		if visible and ev.is_action_pressed("ui_cancel"):
			close_list()
			get_viewport().set_input_as_handled()
