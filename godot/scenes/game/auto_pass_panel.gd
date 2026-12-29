class_name AutoPassPanel
extends VBoxContainer
## Controlli visibili dei passaggi automatici e di HOLD, come il riquadro "Auto-pass" del sito
## (`GameView-*.js`): tre bottoni con il loro tasto, "End of turn" [E], "Before my turn" [B],
## "Action / end step" [R] (etichette del sito, in maiuscolo come lì), e sotto il bottone HOLD
## con la spia e il tasto ⌃⇧. Il modo attivo è evidenziato in oro; un nuovo clic lo spegne (lo
## decide il DecisionController, che riceve `mode_pressed`/`hold_pressed` e rimanda lo stato con
## `set_state`). Il tavolo lo mette in basso a destra, a sinistra della scala delle fasi e dei
## bottoni. Solo per il giocatore dal vivo: niente per spettatori e replay.

signal mode_pressed(mode: String)
signal hold_pressed

## [modo di DecisionController.AUTO_LABELS, etichetta del sito, tasto in Settings `keys`].
const MODES := [
	["end_turn", "End of turn", "pass_until_end_turn"],
	["before_my_turn", "Before my turn", "pass_until_before_my_turn"],
	["action", "Action / end step", "pass_until_action"],
]
const HOLD_KEY := "⌃⇧"
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const FONT_SIZE := 10.0
const ROW_SEP := 3.0
const LAMP_R := 3.0

## Moltiplicatore delle misure (lo stesso della scala delle fasi).
var unit_scale := 1.0:
	set(v):
		if not is_equal_approx(v, unit_scale):
			unit_scale = v
			_apply_scale()

var _header: Label
var _gap: Control
var _btns: Dictionary = {} # modo -> Button
var _hold: Button
var _styles: Dictionary = {} # Button -> {stato: StyleBoxFlat}
var _active := ""
var _holding := false
var _keys: Dictionary = {} # nome del tasto in Settings -> testo ("E")


func _init() -> void:
	name = "AutoPassPanel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header = Label.new()
	_header.name = "Header"
	_header.text = tr("Auto-pass").to_upper()
	_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_theme_color_override("font_color", DIM)
	add_child(_header)
	for m in MODES:
		var mode: String = m[0]
		var b := _make(tr(String(m[1])).to_upper())
		b.name = "AutoPass_" + mode
		b.pressed.connect(func() -> void: mode_pressed.emit(mode))
		add_child(b)
		_btns[mode] = b
	# HOLD è separato dai tre modi, come sul sito.
	_gap = Control.new()
	_gap.name = "HoldGap"
	_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_gap)
	_hold = _make(tr("Hold").to_upper())
	_hold.name = "Hold"
	_hold.pressed.connect(func() -> void: hold_pressed.emit())
	_hold.draw.connect(_draw_lamp)
	add_child(_hold)
	_apply_scale()
	_refresh()


func _make(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = false
	var st := {}
	for k in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		if k == "focus":
			sb.draw_center = false
			sb.set_border_width_all(0)
		b.add_theme_stylebox_override(k, sb)
		st[k] = sb
	_styles[b] = st
	return b


## Tasti mostrati: `keys` come la sezione `keys` di Settings (es. {"pass_until_end_turn": "E"}).
func set_keys(keys: Dictionary) -> void:
	var changed := false
	for m in MODES:
		var k := str(keys.get(m[2], ""))
		if str(_keys.get(m[2], "")) != k:
			changed = true
		_keys[m[2]] = k
		(_btns[m[0]] as Button).tooltip_text = _tooltip(String(m[1]), k)
	_hold.tooltip_text = _hold_tooltip()
	if changed:
		_apply_scale()


## Tasto mostrato sul bottone del modo `mode` ("" se nessuno).
func key_for(mode: String) -> String:
	return KeyBadge.key_of(_btns.get(mode))


static func _tooltip(label: String, key: String) -> String:
	var t := TranslationServer.translate(label)
	return "%s (%s)" % [t, key] if key != "" else t


func _hold_tooltip() -> String:
	if _holding:
		return tr("Holding priority, auto-yields paused — click or press Ctrl+Shift to release")
	return tr("Hold priority — click or press Ctrl+Shift to keep priority after you cast, pause auto-yields and order every graveyard batch")


## Modo attivo ("" = nessuno) e HOLD acceso.
func set_state(mode: String, holding: bool) -> void:
	if mode == _active and holding == _holding:
		return
	_active = mode
	_holding = holding
	_refresh()


func active_mode() -> String:
	return _active


func holding() -> bool:
	return _holding


func button_for(mode: String) -> Button:
	return _btns.get(mode)


func hold_button() -> Button:
	return _hold


func _apply_scale() -> void:
	var s := unit_scale
	var fs := maxi(int(round(FONT_SIZE * s)), 8)
	add_theme_constant_override("separation", int(round(ROW_SEP * s)))
	_gap.custom_minimum_size.y = round(2.0 * s)
	_header.add_theme_font_size_override("font_size", fs)
	for b: Button in _styles:
		b.add_theme_font_size_override("font_size", fs)
		var badge := b.get_node_or_null("KeyBadge") as KeyBadge
		if badge != null:
			badge.queue_free()
			b.remove_child(badge)
		for k in _styles[b]:
			var sb: StyleBoxFlat = _styles[b][k]
			sb.content_margin_left = round((7.0 + (LAMP_R * 2.0 + 5.0 if b == _hold else 0.0)) * s)
			sb.content_margin_right = round(5.0 * s)
			sb.content_margin_top = round(3.0 * s)
			sb.content_margin_bottom = round(3.0 * s)
	for m in MODES:
		var k := str(_keys.get(m[2], ""))
		if k != "":
			KeyBadge.attach(_btns[m[0]], k, false, maxi(fs - 1, 8))
	KeyBadge.attach(_hold, HOLD_KEY, false, maxi(fs - 1, 8))
	update_minimum_size()


## Colori dei bottoni secondo lo stato (stessi StyleBox, cambiano solo i colori).
func _refresh() -> void:
	for b: Button in _styles:
		var on: bool = (b == _hold and _holding) or (b != _hold and _btns.get(_active) == b)
		for k in _styles[b]:
			var sb: StyleBoxFlat = _styles[b][k]
			if on:
				sb.bg_color = Color(GOLD, 0.24 if k == "hover" else 0.18)
				sb.border_color = GOLD
			else:
				sb.bg_color = Color(1, 1, 1, 0.09 if k == "hover" else 0.04)
				sb.border_color = Color(GOLD, 0.7) if k == "hover" else Color(1, 1, 1, 0.14)
		var fc := GOLD_LIGHT if on else INK
		for k in ["font_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(k, fc)
		b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
		b.queue_redraw()
	_hold.tooltip_text = _hold_tooltip()


## Spia di HOLD a sinistra del testo: anello spento, oro pieno con alone se acceso.
func _draw_lamp() -> void:
	var s := unit_scale
	var c := Vector2(round(7.0 * s + LAMP_R * s), round(_hold.size.y / 2.0))
	if _holding:
		_hold.draw_circle(c, LAMP_R * s * 2.0, Color(GOLD, 0.25), true, -1.0, true)
		_hold.draw_circle(c, LAMP_R * s, GOLD_LIGHT, true, -1.0, true)
	else:
		_hold.draw_circle(c, LAMP_R * s, Color(1, 1, 1, 0.35), false, 1.0, true)
