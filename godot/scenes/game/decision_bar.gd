class_name DecisionBar
extends Control
## Barra delle decisioni in basso a destra (mockup "Sul tavolo: bloccanti" e riquadro azioni di
## `mockup-partita-a1f3.html`): un riquadro col messaggio, sotto i bottoni allineati a destra. Il
## bottone principale (oro) è sempre l'ultimo, quindi resta nello stesso punto.
## Il DecisionController la usa con show_message/set_buttons per le decisioni sul tavolo; le
## decisioni proprie della barra (Task 13) passano da show_prompt.

const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const MAX_TEXT_WIDTH := 430.0
## Tipi di richiesta gestiti da show_prompt. TODO(Task 13): YES_NO, CHOOSE_NUMBER, CHOOSE_ABILITY,
## CHOOSE_TYPE, CHOOSE_COLOR, CHOOSE_MANA, CHOOSE_PILE, CHOOSE_CARD_NAME, CHOOSE_MODE.
const BAR_TYPES: Array[String] = []

var _box: VBoxContainer
var _panel: PanelContainer
var _msg: Label
var _sub: Label
var _note: Label
var _row: HBoxContainer
var _specs: Array = [] # [{label, primary, action, disabled}]
var _btns: Array[Button] = [] # stesso ordine di _specs
var _enabled := true


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_box = VBoxContainer.new()
	_box.name = "Box"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.alignment = BoxContainer.ALIGNMENT_END
	_box.add_theme_constant_override("separation", 8)
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_box)

	_panel = PanelContainer.new()
	_panel.name = "Prompt"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.6)
	sb.border_color = Color(GOLD, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 13
	sb.content_margin_right = 13
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	_panel.add_theme_stylebox_override("panel", sb)
	_box.add_child(_panel)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 3)
	_panel.add_child(col)
	_msg = _label(15, INK)
	_msg.name = "Message"
	col.add_child(_msg)
	_sub = _label(12, DIM)
	_sub.name = "Sub"
	col.add_child(_sub)
	_note = _label(12, RED)
	_note.name = "Note"
	col.add_child(_note)

	_row = HBoxContainer.new()
	_row.name = "Buttons"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.alignment = BoxContainer.ALIGNMENT_END
	_row.add_theme_constant_override("separation", 8)
	_row.size_flags_horizontal = Control.SIZE_SHRINK_END
	_box.add_child(_row)
	visible = false


static func _label(font_size: int, col: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	return l


## Messaggio principale e riga secondaria (vuota = nascosta). Mostra la barra e toglie la nota.
func show_message(text: String, sub: String) -> void:
	_set_text(_msg, text, 15)
	_set_text(_sub, sub, 12)
	show_note("")
	_panel.visible = text != "" or sub != ""
	visible = true


## Nota in rosso sotto il messaggio (azione respinta); vuota = nascosta.
func show_note(text: String) -> void:
	_set_text(_note, text, 12)


## `buttons`: [{label, primary: bool, action: Callable, disabled?: bool}]. I principali vanno in
## fondo. Se etichette e tipi non cambiano, i bottoni esistenti si aggiornano senza ricrearli.
func set_buttons(buttons: Array) -> void:
	var specs: Array = []
	for b in buttons:
		if b is Dictionary and not b.get("primary", false):
			specs.append(b)
	for b in buttons:
		if b is Dictionary and b.get("primary", false):
			specs.append(b)
	var same := specs.size() == _specs.size() and _btns.size() == specs.size()
	if same:
		for i in specs.size():
			if str(specs[i].get("label", "")) != str(_specs[i].get("label", "")) \
					or specs[i].get("primary", false) != _specs[i].get("primary", false):
				same = false
				break
	_specs = specs
	if not same:
		# Restano nell'albero, nascosti, fino alla fine del frame: niente nodi orfani.
		for b in _btns:
			b.visible = false
			b.queue_free()
		_btns.clear()
		for i in _specs.size():
			var btn := _make_button(str(_specs[i].get("label", "")), _specs[i].get("primary", false))
			btn.pressed.connect(_on_pressed.bind(i))
			_row.add_child(btn)
			_btns.append(btn)
	set_enabled(_enabled)
	_row.visible = not _specs.is_empty()


func _on_pressed(i: int) -> void:
	if i >= _specs.size():
		return
	var act: Variant = _specs[i].get("action")
	if act is Callable and (act as Callable).is_valid():
		(act as Callable).call()


## Attiva o disattiva tutti i bottoni (dopo un invio, finché non arriva risposta).
func set_enabled(on: bool) -> void:
	_enabled = on
	for i in _btns.size():
		var spec: Dictionary = _specs[i] if i < _specs.size() else {}
		_btns[i].disabled = spec.get("disabled", false) or not on


## false se il tipo non è della barra. TODO(Task 13): gestire i tipi di BAR_TYPES.
func show_prompt(prompt: PendingAction) -> bool:
	if prompt == null or not accepts(prompt):
		return false
	return false


func accepts(prompt: PendingAction) -> bool:
	return prompt != null and BAR_TYPES.has(prompt.type)


func clear() -> void:
	set_buttons([])
	show_message("", "")
	visible = false


# --- accesso per test e tasti -----------------------------------------------------------------

func button(label: String) -> Button:
	for b in _btns:
		if b.text == label:
			return b
	return null


func primary_button() -> Button:
	for i in range(_btns.size() - 1, -1, -1):
		if _specs[i].get("primary", false):
			return _btns[i]
	return null


## Preme il bottone principale se è attivo. true se è partito.
func press_primary() -> bool:
	var b := primary_button()
	if b == null or b.disabled or not visible:
		return false
	b.pressed.emit()
	return true


func message_text() -> String:
	return _msg.text


func sub_text() -> String:
	return _sub.text


func note_text() -> String:
	return _note.text


# --- grafica ------------------------------------------------------------------------------------

## Testo su una riga se ci sta, altrimenti a capo dentro MAX_TEXT_WIDTH.
func _set_text(l: Label, text: String, font_size: int) -> void:
	l.text = text
	l.visible = text != ""
	var font := l.get_theme_font("font")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x if font != null else 0.0
	if w > MAX_TEXT_WIDTH:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = MAX_TEXT_WIDTH
	else:
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.custom_minimum_size.x = 0


func _make_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE # lo Spazio è del DecisionController, non del bottone a fuoco
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		b.add_theme_font_override("font", CINZEL)
		b.add_theme_font_size_override("font_size", 17)
		for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(k, Color("#1a1006"))
		b.add_theme_color_override("font_disabled_color", Color(0.1, 0.06, 0.02, 0.55))
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = GOLD_LIGHT if st == "hover" else GOLD
			if st == "disabled":
				sb.bg_color = Color(GOLD, 0.35)
			sb.border_color = GOLD_LIGHT
			sb.border_width_top = 2 if st != "disabled" else 0
			sb.set_corner_radius_all(22)
			sb.content_margin_left = 26
			sb.content_margin_right = 26
			sb.content_margin_top = 7
			sb.content_margin_bottom = 7
			if st != "disabled":
				sb.shadow_color = Color(GOLD, 0.5)
				sb.shadow_size = 10
			if st == "focus":
				sb.draw_center = false
				sb.shadow_size = 0
				sb.set_border_width_all(0)
			b.add_theme_stylebox_override(st, sb)
	else:
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", INK)
		b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(1, 1, 1, 0.07 if st != "hover" else 0.12)
			sb.border_color = Color(GOLD, 0.8) if st == "hover" else Color(1, 1, 1, 0.16)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(16)
			sb.content_margin_left = 16
			sb.content_margin_right = 16
			sb.content_margin_top = 5
			sb.content_margin_bottom = 5
			if st == "focus":
				sb.draw_center = false
				sb.set_border_width_all(0)
			b.add_theme_stylebox_override(st, sb)
	return b
