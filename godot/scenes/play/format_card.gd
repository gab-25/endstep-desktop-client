class_name FormatCard
extends Control
## Carta di un formato nella scheda "Find a match" (mockup lobby-deck-b7c2): illustrazione di
## copertina del deck scelto (artCrop), nome del formato, deck ("No {format} deck", nome del deck,
## oppure "No deck needed"), "Choose"/"Change", riga del rating e spunta. In alto a sinistra la
## puntina "Pin to Play" (U12). Solo vista: emette segnali, il pannello decide.

signal toggle_requested()
signal choose_requested()
signal pin_requested(pinned: bool)
signal terms_requested()

const RADIUS := 10.0
const MASK_SHADER := """
shader_type canvas_item;
uniform vec2 rect_size;
uniform float radius = 10.0;
varying vec2 local;
void vertex() { local = VERTEX; }
void fragment() {
	vec2 h = rect_size * 0.5;
	vec2 q = abs(local - h) - (h - vec2(radius));
	float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
	COLOR.a *= clamp(0.5 - d, 0.0, 1.0);
}
"""

static var _shader: Shader = null

## `{id, displayName, bucket, formatId, ranked}` di `formatOptions`.
var option: Dictionary = {}
var ticked := false
var pinned := false
## true durante la ricerca: niente clic.
var locked := false
var cover: Texture2D = null

var _name: Label
var _deck: Label
var _choose: Button = null
var _terms: Button
var _rating: Label
var _pin: PinButton
var _hover := false


## Puntina disegnata (Inter non ha la stella): piena se fissato.
class PinButton extends Button:
	var on: bool = false

	func _init() -> void:
		custom_minimum_size = Vector2(24, 24)
		focus_mode = Control.FOCUS_NONE
		for s in ["normal", "hover", "pressed", "focus", "disabled"]:
			add_theme_stylebox_override(s, StyleBoxEmpty.new())

	func _draw() -> void:
		var c := size / 2.0
		draw_circle(c, 11.0, Color(0, 0, 0, 0.55))
		var pts := PackedVector2Array()
		for i in 10:
			var r := 7.0 if i % 2 == 0 else 3.0
			var a := -PI / 2.0 + i * PI / 5.0
			pts.append(c + Vector2(cos(a), sin(a)) * r)
		var col := PlayScreen.GOLD2 if on or is_hovered() else Color(1, 1, 1, 0.55)
		if on:
			draw_colored_polygon(pts, col)
		else:
			pts.append(pts[0])
			draw_polyline(pts, col, 1.3, true)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_ENTER or what == NOTIFICATION_MOUSE_EXIT:
			queue_redraw()


func _init(opt: Dictionary = {}) -> void:
	option = opt
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_contents = false
	if _shader == null:
		_shader = Shader.new()
		_shader.code = MASK_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.set_shader_parameter("radius", RADIUS)
	material = mat

	_pin = PinButton.new()
	_pin.position = Vector2(6, 6)
	_pin.size = Vector2(24, 24)
	_pin.pressed.connect(func() -> void: pin_requested.emit(not pinned))
	add_child(_pin)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.offset_left = 9
	box.offset_right = -9
	box.offset_bottom = -8
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	_name = Label.new()
	_name.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_name.add_theme_font_size_override("font_size", 15)
	_name.add_theme_color_override("font_color", PlayScreen.INK)
	_name.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_name.add_theme_constant_override("shadow_offset_y", 1)
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD # mai una parola spezzata: si riduce il corpo
	_name.max_lines_visible = 2
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_name)
	_deck = Label.new()
	_deck.add_theme_font_size_override("font_size", 12)
	_deck.add_theme_color_override("font_color", PlayScreen.INK)
	_deck.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_deck.clip_text = true
	_deck.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_deck)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	_rating = Label.new()
	_rating.add_theme_font_size_override("font_size", 11)
	_rating.add_theme_color_override("font_color", PlayScreen.GOLD2)
	_rating.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rating.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_rating.clip_text = true
	_rating.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_rating)
	if not no_deck_needed():
		_choose = Button.new()
		_choose.flat = true
		_choose.focus_mode = Control.FOCUS_NONE
		_choose.add_theme_font_size_override("font_size", 12)
		_choose.add_theme_font_override("font", PlayScreen.inter(600))
		_choose.add_theme_color_override("font_color", PlayScreen.GOLD2)
		_choose.add_theme_color_override("font_hover_color", PlayScreen.INK)
		_choose.add_theme_color_override("font_pressed_color", PlayScreen.INK)
		_choose.add_theme_color_override("font_disabled_color", PlayScreen.DIM)
		for s in ["normal", "hover", "pressed", "focus", "disabled"]:
			var e := StyleBoxFlat.new()
			e.bg_color = Color(0, 0, 0, 0.55) if s != "hover" else Color(PlayScreen.GOLD, 0.25)
			e.border_color = Color(PlayScreen.GOLD, 0.45)
			e.set_border_width_all(1)
			e.set_corner_radius_all(999)
			e.content_margin_left = 8
			e.content_margin_right = 8
			e.content_margin_top = 1
			e.content_margin_bottom = 2
			_choose.add_theme_stylebox_override(s, e)
		_choose.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_choose.pressed.connect(func() -> void: choose_requested.emit())
		row.add_child(_choose)
	# Termini della carta spuntata ("Any clock · Either stakes"): apre "Length and stakes for this format".
	_terms = Button.new()
	_terms.flat = true
	_terms.focus_mode = Control.FOCUS_NONE
	_terms.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_terms.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_terms.clip_text = true
	_terms.add_theme_font_size_override("font_size", 11)
	_terms.add_theme_color_override("font_color", PlayScreen.DIM)
	_terms.add_theme_color_override("font_hover_color", PlayScreen.GOLD2)
	_terms.add_theme_color_override("font_disabled_color", PlayScreen.DIM)
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		var e := StyleBoxFlat.new()
		e.bg_color = Color(0, 0, 0, 0.5) if s != "hover" else Color(PlayScreen.GOLD, 0.2)
		e.set_corner_radius_all(6)
		e.content_margin_left = 6
		e.content_margin_right = 6
		e.content_margin_top = 1
		e.content_margin_bottom = 2
		_terms.add_theme_stylebox_override(s, e)
	_terms.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_terms.pressed.connect(func() -> void: terms_requested.emit())
	box.add_child(_terms)
	resized.connect(_on_resized)


func id() -> String:
	return str(option.get("id", ""))


func display_name() -> String:
	return str(option.get("displayName", id()))


## Momir Basic: il motore dà le carte (`li` del sito, `Formats.NO_DECK_FORMAT_IDS`).
func no_deck_needed() -> bool:
	return str(option.get("formatId", option.get("id", ""))) in Formats.NO_DECK_FORMAT_IDS


## Aggiorna la carta. `deck_name` "" = nessun deck; `rating` < 0 = sconosciuto.
func set_state(is_ticked: bool, is_pinned: bool, deck_name: String, rating: int, is_locked: bool,
		art: Texture2D) -> void:
	ticked = is_ticked
	pinned = is_pinned
	locked = is_locked
	cover = art
	var fmt := display_name()
	if _name.text != fmt:
		_name.text = fmt
		_fit_name()
	if no_deck_needed():
		_deck.text = tr("No deck needed")
	elif deck_name != "":
		_deck.text = deck_name
	else:
		_deck.text = tr("No %s deck") % fmt
	_deck.add_theme_color_override("font_color", PlayScreen.INK if deck_name != "" else PlayScreen.DIM)
	if _choose != null:
		_choose.text = tr("Change") if deck_name != "" else tr("Choose")
		_choose.tooltip_text = (tr("Change your %s deck") if deck_name != "" else tr("Choose a %s deck")) % fmt
		_choose.disabled = locked
	# Come il sito: il rating (solo il numero) sulle carte spuntate dei formati con ladder.
	if option.get("ranked") == true and rating >= 0 and ticked:
		_rating.text = PlayScreen.thousands(rating)
		_rating.tooltip_text = tr("Your %s rating") % fmt
	elif option.get("ranked") == true:
		_rating.text = tr("Ranked")
		_rating.tooltip_text = ""
	else:
		_rating.text = tr("Casual")
		_rating.tooltip_text = ""
	_pin.on = pinned
	_pin.disabled = locked
	_pin.tooltip_text = tr("Pinned to Play. Press to unpin.") if pinned else tr("Pin to Play")
	_pin.queue_redraw()
	mouse_default_cursor_shape = Control.CURSOR_ARROW if locked else Control.CURSOR_POINTING_HAND
	queue_redraw()


## Riepilogo dei termini; `own` se il formato ha termini propri (`◆` del sito: qui in oro).
func set_terms(text: String, own: bool, shown: bool) -> void:
	_terms.text = text
	_terms.visible = shown
	_terms.disabled = locked
	_terms.add_theme_color_override("font_color", PlayScreen.GOLD2 if own else PlayScreen.DIM)
	_terms.tooltip_text = text + (", " + tr("set for this format") if own else "") + ". " + tr("Change")


func terms_button() -> Button:
	return _terms


func title_text() -> String:
	return _name.text


func deck_text() -> String:
	return _deck.text


func rating_text() -> String:
	return _rating.text


## "Choose"/"Change", null per i formati senza deck.
func choose_button() -> Button:
	return _choose


func pin_button() -> Button:
	return _pin


func _on_resized() -> void:
	(material as ShaderMaterial).set_shader_parameter("rect_size", size)
	_fit_name()
	queue_redraw()


## Corpo del nome del formato: il più grande (15–12 px) con cui ogni parola sta nella carta.
func _fit_name() -> void:
	var avail := size.x - 18.0
	if avail <= 0.0:
		return
	var font: Font = _name.get_theme_font("font")
	var fs := 15
	while fs > 12:
		var fits := true
		for w in _name.text.split(" ", false):
			if font.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > avail:
				fits = false
				break
		if fits:
			break
		fs -= 1
	_name.add_theme_font_size_override("font_size", fs)


func _gui_input(e: InputEvent) -> void:
	if locked:
		return
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
		accept_event()
		toggle_requested.emit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_ENTER or what == NOTIFICATION_MOUSE_EXIT:
		_hover = what == NOTIFICATION_MOUSE_ENTER
		queue_redraw()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	# Fondo: l'illustrazione del deck tagliata al centro, oppure un gradiente del formato.
	if cover != null and cover.get_width() > 0:
		var ts := Vector2(cover.get_width(), cover.get_height())
		var scale := maxf(r.size.x / ts.x, r.size.y / ts.y)
		var src := Rect2((ts - r.size / scale) / 2.0, r.size / scale)
		draw_texture_rect_region(cover, r, src)
	else:
		var base := _tint()
		var top := base.lightened(0.15)
		var bottom := base.darkened(0.75)
		draw_polygon(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end,
			Vector2(r.position.x, r.end.y)]), PackedColorArray([top, base, bottom, base.darkened(0.4)]))
	# Velo scuro in basso per il testo (mockup: trasparente fino al 35 %, poi nero 85 %).
	var y0 := r.size.y * 0.35
	draw_polygon(PackedVector2Array([Vector2(0, y0), Vector2(r.size.x, y0), r.size, Vector2(0, r.size.y)]),
		PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.88), Color(0, 0, 0, 0.88)]))
	# Bordo: oro se spuntata, chiaro al passaggio.
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.set_corner_radius_all(int(RADIUS))
	if ticked:
		sb.border_color = PlayScreen.GOLD
		sb.set_border_width_all(3)
	else:
		sb.border_color = Color(PlayScreen.GOLD, 0.55) if _hover and not locked else Color(1, 1, 1, 0.12)
		sb.set_border_width_all(2 if _hover and not locked else 1)
	draw_style_box(sb, r)
	# Spunta in alto a destra.
	var c := Vector2(r.size.x - 18.0, 18.0)
	if ticked:
		draw_circle(c, 11.0, PlayScreen.GOLD)
		draw_polyline(PackedVector2Array([c + Vector2(-5, 0), c + Vector2(-1.5, 4), c + Vector2(5.5, -4)]),
			PlayScreen.DARK, 2.2, true)
	else:
		draw_circle(c, 11.0, Color(0, 0, 0, 0.35))
		draw_arc(c, 10.0, 0.0, TAU, 32, Color(1, 1, 1, 0.6), 2.0, true)


## Colore di fondo stabile per formato, quando il deck non ha una copertina.
func _tint() -> Color:
	var h := float(hash(id()) & 0xffff) / 65535.0
	return Color.from_hsv(h, 0.45, 0.42)
