class_name Table
extends Control
## Tavolo di gioco 1 contro 1, guidato solo da un GameFeed. Disposizione come il mockup
## `mockup-partita-a1f3.html`: avversario in alto, tu in basso, pila e fasi a destra, anteprima a
## sinistra, mano a ventaglio in basso. Le carte sono CardView riusate per id tra uno stato e il
## successivo: si ricollegano ai dati nuovi, si creano solo le nuove e si liberano le sparite.

signal card_clicked(card_id: int, button: int)
## Inizio del trascinamento di una carta (per i bloccanti).
signal card_drag_started(card_id: int)
## Clic sul ritratto di un giocatore (bersagli giocatore).
signal player_clicked(seat: int, button: int)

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
var _phases: PhaseStrip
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
	_log.clear()
	if f.state != null:
		_apply_state(f.state)


## Disposizione per numero di giocatori. Per ora solo 2 (il tavolo multigiocatore è a parte).
func layout_for(player_count: int) -> void:
	_player_count = player_count
	for k in _areas:
		(_areas[k] as PlayerArea).queue_layout()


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


func player_highlight(seat: int) -> String:
	return _player_hl.get(seat, "")


## Id della carta visibile sotto un punto globale, -1 se nessuna (per il rilascio di un trascinamento).
func card_at(global_pos: Vector2) -> int:
	var best := -1
	var best_z := -1
	for id in _views:
		var v: CardView = _views[id]
		if not is_instance_valid(v) or not v.is_visible_in_tree() or v.card == null:
			continue
		if v.get_global_rect().has_point(global_pos) and v.get_index() > best_z:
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


func hand_views(seat: int) -> Array[CardView]:
	return (_hands[_pos(seat)] as HandFan).views()


func land_views(seat: int) -> Array[CardView]:
	return (_areas[_pos(seat)] as PlayerArea).lands()


func front_views(seat: int) -> Array[CardView]:
	return (_areas[_pos(seat)] as PlayerArea).front()


func opponent_hand_count_text() -> String:
	return _opp_count.text


func life_text(seat: int) -> String:
	return (_huds[_pos(seat)]["life"] as Label).text


func stack_panel() -> StackPanel:
	return _stack


func phase_strip() -> PhaseStrip:
	return _phases


func game_log() -> GameLog:
	return _log


func zone_popup() -> ZoneList:
	return _zone_popup


## Apre l'elenco in sola lettura di una zona ("library", "graveyard", "exile") di un giocatore.
func open_zone(seat: int, zone: String) -> void:
	if feed == null or feed.state == null or seat < 0 or seat >= feed.state.players.size():
		return
	var p: PlayerState = feed.state.players[seat]
	var who := p.name if p.name != "" else "Giocatore %d" % (seat + 1)
	match zone:
		"library":
			_zone_popup.open("Grimorio di %s" % who, [], "%d carte, coperte" % p.library_size)
		"graveyard":
			_zone_popup.open("Cimitero di %s" % who, p.graveyard, "Vuoto" if p.graveyard.is_empty() else "")
		"exile":
			_zone_popup.open("Esilio di %s" % who, p.exile, "Vuoto" if p.exile.is_empty() else "")


func event_animator() -> EventAnimator:
	return _animator


func life_label(seat: int) -> Label:
	return _huds[_pos(seat)]["life"] as Label


## Punto globale per gli effetti: "life", "library", "hand" o "stack".
func fx_point(seat: int, kind: String) -> Vector2:
	var pos := _pos(seat)
	var c: Control = null
	match kind:
		"life":
			c = _huds[pos]["life"]
		"library":
			c = _huds[pos]["library"]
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
	# A destra si ferma prima della PhaseStrip (bordo destro 83,5%, larga circa 8%).
	_set_rect(_board, 0.17, 0.09, 0.745, 0.78)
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
	opp_hand.max_spread_deg = 0.0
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
	my_hand.card_height = 0.74
	_set_rect(my_hand, 0.27, 0.78, 0.73, 1.045)
	add_child(my_hand)
	_hands = {"top": opp_hand, "bottom": my_hand}

	_huds["top"] = _make_hud("top")
	_huds["bottom"] = _make_hud("bottom")

	_phases = PhaseStrip.new()
	_phases.name = "Phases"
	_phases.anchor_left = 0.835
	_phases.anchor_right = 0.835
	_phases.anchor_top = 0.5
	_phases.anchor_bottom = 0.5
	_phases.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_phases.grow_vertical = Control.GROW_DIRECTION_BOTH
	_phases.z_index = 5
	add_child(_phases)

	# Colonna destra: la pila (alta quanto il contenuto, al massimo metà colonna) e, subito
	# sotto, il registro.
	var right := VBoxContainer.new()
	right.name = "RightColumn"
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_theme_constant_override("separation", 8)
	_set_rect(right, 0.85, 0.14, 0.98, 0.77)
	add_child(right)
	_stack_scroll = ScrollContainer.new()
	_stack_scroll.name = "StackScroll"
	_stack_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_stack_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	right.add_child(_stack_scroll)
	_stack = StackPanel.new()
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

	_preview = CARD_PREVIEW.instantiate()
	_preview.catalog = catalog
	_preview.name = "Preview"
	_set_rect(_preview, 0.02, 0.21, 0.155, 0.80)
	_preview.z_index = 30
	add_child(_preview)

	_decision = Control.new()
	_decision.name = "DecisionAnchor"
	_decision.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_rect(_decision, 0.70, 0.80, 0.98, 0.96)
	add_child(_decision)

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
	_zone_popup.entry_selected.connect(func(c: Card) -> void: _preview.show_card(c))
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
	var hud := {"root": box, "avatar": avatar, "avatar_sb": asb, "initial": initial, "name": name_l, "clock": clock, "life": life}
	for z in [["library", "Grimorio"], ["graveyard", "Cimitero"], ["exile", "Esilio"]]:
		var b := _zone_button()
		b.set_meta("label", z[1])
		b.text = "%s 0" % z[1]
		var zone: String = z[0]
		b.pressed.connect(func() -> void: open_zone(_bottom if pos == "bottom" else _top, zone))
		zones.add_child(b)
		hud[zone] = b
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
	_player_count = st.players.size()
	var local := feed.local_seat if feed != null else -1
	_bottom = local if local >= 0 and local < st.players.size() else 0
	# In alto il primo posto diverso da quello locale (il tavolo a più giocatori è a parte).
	_top = _bottom
	for i in st.players.size():
		if i != _bottom:
			_top = i
			break

	var top_ids := {}
	for p in st.players:
		for c in p.battlefield:
			top_ids[c.id] = true
	var seen := {}
	var fields := {"top": [], "bottom": []}
	var hands := {"top": [], "bottom": []}
	for seat in [_bottom, _top]:
		if seat >= st.players.size() or (seat == _top and _top == _bottom):
			continue
		var p: PlayerState = st.players[seat]
		var pos := "bottom" if seat == _bottom else "top"
		for c in _hand_cards(p, seat):
			_collect(c, seen, hands[pos])
		for c in p.battlefield:
			_collect(c, seen, fields[pos])
			for nested in _nested_attachments(c, top_ids):
				_collect(nested, seen, fields[pos])
	for id in _views.keys():
		if not seen.has(id):
			_free_view(id)
	(_areas["bottom"] as PlayerArea).set_cards(fields["bottom"])
	(_areas["top"] as PlayerArea).set_cards(fields["top"])
	(_hands["bottom"] as HandFan).set_cards(hands["bottom"])
	(_hands["top"] as HandFan).set_cards(hands["top"])
	_opp_count.text = "×%d" % hands["top"].size() if not hands["top"].is_empty() else ""
	_place_opp_count()
	_update_highlights()
	_update_huds(st)
	if not _player_hl.is_empty():
		set_player_highlights(_player_hl)
	_phases.set_step(st.phase, st.step)
	_stack.set_stack(st.raw.get("stack") if st.raw.get("stack") is Array else [], _player_names(st))
	_prefetch(st)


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
	for id in _views:
		var v: CardView = _views[id]
		if not is_instance_valid(v) or v.card == null:
			continue
		v.highlight = _highlight_for(v, my_hand.has(v), playable)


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


func _player_names(st: GameState) -> Dictionary:
	var out := {}
	for i in st.players.size():
		var p: PlayerState = st.players[i]
		out[p.id] = "tu" if feed != null and i == feed.local_seat else p.name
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
	_refresh_clocks()


static func _set_zone(b: Button, n: int) -> void:
	b.text = "%s %d" % [b.get_meta("label"), n]


func _process(_delta: float) -> void:
	if _clock_running >= 0 and feed != null and not feed.is_replay:
		_refresh_clocks()


func _refresh_clocks() -> void:
	var elapsed := Time.get_ticks_msec() - _clock_at
	for seat in [_bottom, _top]:
		var l: Label = _huds[_pos(seat)]["clock"]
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
	if inside and v != null:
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
		close.text = "Chiudi"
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
			_list.add_item(c.name if not c.is_hidden() else "Carta coperta")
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
