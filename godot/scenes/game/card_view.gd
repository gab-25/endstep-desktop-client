class_name CardView
extends Control
## Carta di gioco: immagine (o segnaposto con nome e costo), forza/costituzione, segnalini,
## evidenziazione, mal di evocazione, tappata e ingrandimento al passaggio del mouse.

signal clicked(card_id: int, button: int)
signal hovered(card_id: int, inside: bool)
signal drag_started(card_id: int)

const DEFAULT_SIZE := Vector2(126, 176)
const COLORS := {
	"playable": Color("#7ee06a"),
	"attacking": Color("#ff6a5a"),
	"blocking": Color("#5fb4ff"),
	"target": Color("#5fb4ff"),
	"selected": Color("#e0a84a"),
}
const DRAG_THRESHOLD := 8.0
## Raggio degli angoli in frazione della larghezza (come le carte vere).
const CORNER := 0.045
const ROUNDED_SHADER := preload("res://assets/shaders/rounded_card.gdshader")
const HOVER_SCALE := 1.08
const HOVER_RAISE := 0.10
## Bordo verde delle carte giocabili che "respira" (mockup a7: 1,8 s, alone da 8 a 20 px).
const BREATH_PERIOD := 1.8
## Luminosità della carta scurita (le altre carte della mano mentre una è sollevata).
const DIM_BRIGHTNESS := 0.7

## Se false il passaggio del mouse non ingrandisce né solleva la carta (lo fa chi la dispone,
## come HandFan); i segnali `hovered` partono comunque.
var hover_zoom: bool = true

## Iniettabile (test); di default l'autoload CardCatalog.
var catalog: Node = null
var card: Card = null
var highlight: String = "":
	set(v):
		if v == highlight:
			return
		highlight = v
		_breath_t = 0.0
		set_process(highlight == "playable" and breathing_enabled())
		_update_glow()
		if _frame != null:
			_frame.queue_redraw()
## Scurita (brightness 0.7) mentre un'altra carta della mano è sollevata.
var dimmed: bool = false:
	set(v):
		if v == dimmed:
			return
		dimmed = v
		if _visual != null:
			var col := Color(DIM_BRIGHTNESS, DIM_BRIGHTNESS, DIM_BRIGHTNESS) if dimmed else Color.WHITE
			if is_inside_tree() and is_visible_in_tree():
				create_tween().tween_property(_visual, "modulate", col, 0.15)
			else:
				_visual.modulate = col
## Zona in più (coordinate locali, senza scala) che conta come "sopra la carta" per il mouse: la
## carta sollevata della mano copre anche il posto che ha lasciato libero.
var hit_extra: Rect2 = Rect2()
## Spostamento e rotazione passeggeri della grafica (scossa del danno, slancio dell'attacco).
## Si sommano al sollevamento del passaggio del mouse; il nodo resta dov'è.
var fx_offset: Vector2 = Vector2.ZERO:
	set(v):
		fx_offset = v
		_apply_visual()
var fx_rotation: float = 0.0:
	set(v):
		fx_rotation = v
		_apply_visual()
## 0..1: quanto è applicato l'ingrandimento del passaggio del mouse (animato).
var hover_amount: float = 0.0:
	set(v):
		hover_amount = v
		_apply_visual()
## Ruota la carta solo quando il valore cambia: chi la dispone (ventaglio della mano) può
## impostare una rotazione propria senza che un nuovo `bind` o un'immagine arrivata la azzerino.
var tapped: bool = false:
	set(v):
		if v == tapped:
			return
		tapped = v
		rotation_degrees = 90.0 if tapped else 0.0
## Override opzionale del mal di evocazione; si azzera a ogni `bind`. Di base vale `Card.summoning_sick`.
var summoning_sick: bool = false:
	set(v):
		summoning_sick = v
		if _frame != null:
			_frame.queue_redraw()

static var _rounded: ShaderMaterial

var _visual: Control
var _shadow: Panel
var _glow: Panel
var _glow_box: StyleBoxFlat
var _art: TextureRect
var _counters_text := ""
var _sick_override := false
var _frame: Control
var _name_label: Label
var _cost_label: Label
var _pt_panel: PanelContainer
var _pt_label: Label
var _counters: VBoxContainer
var _is_placeholder := false
var _hover_tween: Tween
var _hovering := false
var _press_pos := Vector2.ZERO
var _pressing := false
var _drag_sent := false
var _breath_t := 0.0


func _ready() -> void:
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = DEFAULT_SIZE
	if size == Vector2.ZERO:
		size = custom_minimum_size
	pivot_offset = size / 2.0
	resized.connect(func() -> void: pivot_offset = size / 2.0)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_end_hover())
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	gui_input.connect(_on_gui_input)
	if card != null:
		_refresh()
	set_process(highlight == "playable" and breathing_enabled())


## Effetti attivi nelle impostazioni (visuals/effects diverso da "off").
static func breathing_enabled() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var s: Node = tree.root.get_node_or_null("Settings") if tree != null else null
	if s == null or not s.has_method("get_value"):
		return true
	return str(s.get_value("visuals", "effects")) != "off"


func _process(delta: float) -> void:
	if highlight != "playable":
		set_process(false)
		return
	_breath_t = fmod(_breath_t + delta, BREATH_PERIOD)
	_update_glow()


## 0..1: fase del respiro del bordo verde (0 a riposo, 1 al massimo).
func breath() -> float:
	return 0.5 - 0.5 * cos(TAU * _breath_t / BREATH_PERIOD)


func _has_point(point: Vector2) -> bool:
	if Rect2(Vector2.ZERO, size).has_point(point):
		return true
	return hit_extra.has_area() and hit_extra.has_point(point)


## Nodo della grafica (ombra, immagine, cornice), per gli effetti.
func visual() -> Control:
	return _visual


func _apply_visual() -> void:
	if _visual == null:
		return
	var amt := hover_amount if hover_zoom else 0.0
	_visual.scale = Vector2.ONE * lerpf(1.0, HOVER_SCALE, amt)
	_visual.position = Vector2(0, -size.y * HOVER_RAISE * amt) + fx_offset
	_visual.rotation_degrees = fx_rotation


func _build() -> void:
	_visual = Control.new()
	_visual.set_anchors_preset(Control.PRESET_FULL_RECT)
	_visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_visual)
	resized.connect(func() -> void: _visual.pivot_offset = size / 2.0)
	_visual.pivot_offset = size / 2.0
	# Ombra morbida sotto la carta: stesso rettangolo arrotondato dell'immagine.
	_shadow = Panel.new()
	_shadow.name = "Shadow"
	_shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shadow.add_theme_stylebox_override("panel", _shadow_box())
	_visual.add_child(_shadow)
	resized.connect(func() -> void: _shadow.add_theme_stylebox_override("panel", _shadow_box()))
	# Alone dell'evidenziazione: bagliore morbido e continuo (ombra sfumata di uno StyleBoxFlat
	# arrotondato) sopra l'ombra e sotto l'immagine, come il box-shadow del mockup.
	_glow = Panel.new()
	_glow.name = "Glow"
	_glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow_box = StyleBoxFlat.new()
	_glow_box.bg_color = Color(0, 0, 0, 0)
	_glow_box.anti_aliasing = true
	_glow.add_theme_stylebox_override("panel", _glow_box)
	_glow.visible = false
	_visual.add_child(_glow)
	resized.connect(_update_glow)
	_art = TextureRect.new()
	_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_SCALE
	# Le immagini (488×680) si disegnano molto più piccole: mipmap contro lo sfarfallio.
	_art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_art.material = rounded_material()
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_visual.add_child(_art)

	_name_label = Label.new()
	_name_label.anchor_left = 0.07
	_name_label.anchor_right = 0.93
	_name_label.anchor_top = 0.04
	_name_label.anchor_bottom = 0.04
	_name_label.offset_bottom = 18
	_name_label.add_theme_font_size_override("font_size", 11)
	_name_label.add_theme_color_override("font_color", Color("#1b140c"))
	var nb := StyleBoxFlat.new()
	nb.bg_color = Color(1, 0.965, 0.88, 0.85)
	nb.set_corner_radius_all(3)
	nb.content_margin_left = 3
	nb.content_margin_right = 3
	nb.content_margin_top = 0
	nb.content_margin_bottom = 0
	_name_label.add_theme_stylebox_override("normal", nb)
	_name_label.clip_text = true
	_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_visual.add_child(_name_label)

	_cost_label = Label.new()
	_cost_label.anchor_left = 0.07
	_cost_label.anchor_right = 0.93
	_cost_label.anchor_top = 0.04
	_cost_label.anchor_bottom = 0.04
	_cost_label.offset_top = 21
	_cost_label.offset_bottom = 37
	_cost_label.add_theme_font_size_override("font_size", 10)
	_cost_label.add_theme_color_override("font_color", Color("#f3e9d6"))
	_cost_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_cost_label.add_theme_constant_override("outline_size", 3)
	_cost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cost_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_visual.add_child(_cost_label)

	_counters = VBoxContainer.new()
	_counters.position = Vector2(4, 42)
	_counters.add_theme_constant_override("separation", 2)
	_counters.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_visual.add_child(_counters)

	_pt_panel = PanelContainer.new()
	_pt_panel.anchor_left = 1.0
	_pt_panel.anchor_right = 1.0
	_pt_panel.anchor_top = 1.0
	_pt_panel.anchor_bottom = 1.0
	_pt_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_pt_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_pt_panel.offset_right = -6
	_pt_panel.offset_bottom = -6
	var pb := StyleBoxFlat.new()
	pb.bg_color = Color("#f6ecd5")
	pb.set_corner_radius_all(3)
	pb.content_margin_left = 4
	pb.content_margin_right = 4
	pb.content_margin_top = 0
	pb.content_margin_bottom = 0
	_pt_panel.add_theme_stylebox_override("panel", pb)
	_pt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pt_label = Label.new()
	_pt_label.add_theme_font_size_override("font_size", 13)
	_pt_label.add_theme_color_override("font_color", Color("#1b140c"))
	_pt_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pt_panel.add_child(_pt_label)
	_visual.add_child(_pt_panel)

	_frame = Control.new()
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.draw.connect(_draw_frame)
	_visual.add_child(_frame)
	_update_glow()


## Materiale condiviso degli angoli arrotondati (shader, niente lavoro sulla CPU).
static func rounded_material() -> ShaderMaterial:
	if _rounded == null:
		_rounded = ShaderMaterial.new()
		_rounded.shader = ROUNDED_SHADER
		_rounded.set_shader_parameter("radius", CORNER)
		_rounded.set_shader_parameter("aspect", DEFAULT_SIZE.x / DEFAULT_SIZE.y)
	return _rounded


## Raggio degli angoli in pixel per la larghezza attuale.
func corner_radius() -> float:
	var w := size.x if size.x > 0.0 else DEFAULT_SIZE.x
	return w * CORNER


func _shadow_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.set_corner_radius_all(int(round(corner_radius())))
	sb.anti_aliasing = true
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 9
	sb.shadow_offset = Vector2(0, 4)
	return sb


func bind(c: Card) -> void:
	if card != null and (c == null or c.id != card.id or c.is_hidden()):
		_end_hover()
	card = c
	summoning_sick = false
	if _art != null:
		_refresh()


## Dimensione da riservare nel layout del tavolo: la carta tappata è ruotata di 90°, quindi
## occupa 176×126 invece di 126×176 (scambia larghezza e altezza di `custom_minimum_size`).
func layout_size() -> Vector2:
	var base := custom_minimum_size if custom_minimum_size != Vector2.ZERO else DEFAULT_SIZE
	return Vector2(base.y, base.x) if tapped else base


## Centro della carta sullo schermo, anche se ruotata (tappata, ventaglio) o scalata.
## `get_global_rect()` non tiene conto della rotazione.
func global_center() -> Vector2:
	return get_global_transform() * (size / 2.0)


## Rettangolo allineato agli assi che contiene la carta come si vede (rotazione inclusa).
func global_bounds() -> Rect2:
	var t := get_global_transform()
	var r := Rect2(t * Vector2.ZERO, Vector2.ZERO)
	for p in [Vector2(size.x, 0), size, Vector2(0, size.y)]:
		r = r.expand(t * p)
	return r


## true se il punto globale cade sulla carta come si vede (rotazione inclusa).
func contains_global(global_pos: Vector2) -> bool:
	return Rect2(Vector2.ZERO, size).has_point(get_global_transform().affine_inverse() * global_pos)


func _is_sick() -> bool:
	return summoning_sick or (card != null and card.summoning_sick and not _is_hidden() and card.types.has("Creature"))


## P/T solo per le creature con forza e costituzione nei dati: il server manda power/toughness
## 0 anche per terre e stregonerie, quindi lo 0/0 da solo non basta. Stessa regola sul tavolo e
## nelle finestre (mulligan, scelte, scry).
static func shows_pt(c: Card) -> bool:
	return c != null and not c.is_hidden() and c.types.has("Creature") \
		and c.raw.get("power") != null and c.raw.get("toughness") != null


func _is_hidden() -> bool:
	return card != null and card.is_hidden()


func _refresh() -> void:
	if card == null:
		return
	var hidden := _is_hidden()
	tapped = card.tapped
	_apply_texture(hidden)
	_name_label.visible = _is_placeholder and not hidden
	_cost_label.visible = _is_placeholder and not hidden and card.mana_cost != ""
	_name_label.text = card.name
	_cost_label.text = card.mana_cost
	var has_pt := shows_pt(card)
	_pt_panel.visible = has_pt
	if has_pt:
		_pt_label.text = "%d/%d" % [card.power, card.toughness]
		if card.damage > 0:
			_pt_label.text += " -%d" % card.damage
			_pt_label.add_theme_color_override("font_color", Color("#c0281a"))
		else:
			_pt_label.add_theme_color_override("font_color", Color("#1b140c"))
	_rebuild_counters(hidden)
	_frame.queue_redraw()


func _apply_texture(hidden: bool) -> void:
	if catalog == null:
		_art.texture = null
		_is_placeholder = true
		return
	if hidden:
		_art.texture = catalog.card_back()
		_is_placeholder = false
		return
	var t: Texture2D = catalog.texture(card.name, "normal")
	_art.texture = t
	_is_placeholder = t == catalog.placeholder()


func _counter_texts() -> Array[String]:
	var out: Array[String] = []
	var cs: Variant = card.counters
	if cs is Dictionary:
		for k in cs:
			var n := Card.to_int(cs[k])
			if n > 0:
				out.append("%s ×%d" % [str(k), n])
	elif cs is Array:
		for e in cs:
			if e is Dictionary:
				var kind := str(e.get("type", e.get("name", "")))
				var n := Card.to_int(e.get("count", e.get("amount", 1)), 1)
				if kind != "":
					out.append("%s ×%d" % [kind, n])
			elif e != null:
				out.append(str(e))
	return out


func _rebuild_counters(hidden: bool) -> void:
	var texts: Array[String] = []
	if not hidden:
		texts = _counter_texts()
	var joined := "\n".join(texts)
	if joined == _counters_text and _counters.get_child_count() == texts.size():
		return
	_counters_text = joined
	for ch in _counters.get_children():
		_counters.remove_child(ch)
		ch.queue_free()
	for t in texts:
		var chip := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0.75)
		sb.set_corner_radius_all(8)
		sb.border_color = Color("#e0a84a")
		sb.set_border_width_all(1)
		sb.content_margin_left = 5
		sb.content_margin_right = 5
		sb.content_margin_top = 0
		sb.content_margin_bottom = 0
		chip.add_theme_stylebox_override("panel", sb)
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		l.text = t
		l.add_theme_font_size_override("font_size", 10)
		l.add_theme_color_override("font_color", Color("#ffd88a"))
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(l)
		_counters.add_child(chip)


func highlight_color() -> Color:
	return COLORS.get(highlight, Color(0, 0, 0, 0))


func _draw_frame() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if highlight != "" and COLORS.has(highlight):
		# Bordo netto di 2 px attorno alla carta; il bagliore è `_glow`, sotto l'immagine.
		_frame.draw_style_box(_ring(COLORS[highlight], 2.0, 2), r)
	if _is_sick():
		_dashed_rect(r.grow(2.0), Color(1, 1, 1, 0.6))


## Alone sfumato dell'evidenziazione (mockup a7: `0 0 14px 3px`, opacità 0,55). Il verde delle
## giocabili respira: sfumatura da 8 a 20 px, opacità da 0,35 a 0,7.
func glow_params() -> Dictionary:
	if highlight == "" or not COLORS.has(highlight):
		return {}
	var col: Color = COLORS[highlight]
	if highlight == "playable" and is_processing():
		var b := breath()
		return {"color": Color(col, lerpf(0.35, 0.7, b)), "size": lerpf(8.0, 20.0, b), "spread": 2.0}
	return {"color": Color(col, 0.55), "size": 14.0, "spread": 3.0}


func _update_glow() -> void:
	if _glow == null:
		return
	var g := glow_params()
	_glow.visible = not g.is_empty()
	if g.is_empty():
		return
	var spread: float = g["spread"]
	_glow_box.set_expand_margin_all(spread)
	_glow_box.set_corner_radius_all(int(round(corner_radius() + spread)))
	_glow_box.shadow_color = g["color"]
	_glow_box.shadow_size = int(round(float(g["size"])))
	_glow.queue_redraw()


## Bordo arrotondato (senza riempimento) allargato di `grow` pixel attorno alla carta.
func _ring(col: Color, grow: float, width: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_color = col
	sb.set_border_width_all(width)
	sb.set_expand_margin_all(grow)
	sb.set_corner_radius_all(int(round(corner_radius() + grow)))
	sb.anti_aliasing = true
	return sb


func _dashed_rect(r: Rect2, col: Color) -> void:
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y), r.position]
	for i in 4:
		_frame.draw_dashed_line(pts[i], pts[i + 1], col, 1.5, 4.0)


func _on_texture_ready(card_name: String, size_name: String) -> void:
	if card != null and card.name == card_name and size_name == "normal" and not _is_hidden():
		_refresh()


# --- mouse --------------------------------------------------------------------------------------

func _on_mouse_entered() -> void:
	if card == null or _is_hidden():
		return
	_hovering = true
	_tween_hover(true)
	hovered.emit(card.id, true)


func _on_mouse_exited() -> void:
	_end_hover()


func _end_hover() -> void:
	if not _hovering:
		return
	_hovering = false
	if _visual != null:
		if _hover_tween != null and _hover_tween.is_valid():
			_hover_tween.kill()
		if is_inside_tree() and is_visible_in_tree():
			_tween_hover(false)
		else:
			hover_amount = 0.0
	if card != null:
		hovered.emit(card.id, false)


func _exit_tree() -> void:
	_end_hover()


func _tween_hover(on: bool) -> void:
	if not hover_zoom:
		on = false
	if _hover_tween != null and _hover_tween.is_valid():
		_hover_tween.kill()
	_hover_tween = create_tween()
	_hover_tween.tween_property(self, "hover_amount", 1.0 if on else 0.0, 0.12)


func _on_gui_input(ev: InputEvent) -> void:
	if card == null:
		return
	if ev is InputEventMouseButton:
		if ev.pressed:
			clicked.emit(card.id, ev.button_index)
			if ev.button_index == MOUSE_BUTTON_LEFT:
				_pressing = true
				_drag_sent = false
				_press_pos = ev.position
		elif ev.button_index == MOUSE_BUTTON_LEFT:
			_pressing = false
	elif ev is InputEventMouseMotion and _pressing and not _drag_sent:
		if ev.position.distance_to(_press_pos) > DRAG_THRESHOLD:
			_drag_sent = true
			drag_started.emit(card.id)
