class_name ShellToast
extends PanelContainer
## Avviso breve in basso al centro: testo, un'azione facoltativa (per esempio "Undo") e scadenza.
## L'azione esegue il Callable e chiude il toast; alla scadenza il toast si chiude da solo. Con
## `secs <= 0` non scade: resta con "Close" finché l'utente non lo apre o lo chiude.

signal dismissed()

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")

var _label: Label
var _action: Button = null
var _close: Button = null
var _timer: Timer
var _done := false


func _init(text: String = "", action_label: String = "", action: Callable = Callable(), secs: float = 5.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1c150e")
	sb.border_color = Color(GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = 12
	sb.content_margin_left = 18
	sb.content_margin_right = 12 if action_label != "" or secs <= 0.0 else 18
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	add_theme_stylebox_override("panel", sb)
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	add_child(row)
	_label = Label.new()
	_label.text = text
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", INK)
	_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_label)
	if action_label != "":
		_action = Button.new()
		_action.text = action_label
		_action.focus_mode = Control.FOCUS_NONE
		_action.add_theme_color_override("font_color", GOLD2)
		_action.pressed.connect(func() -> void:
			if action.is_valid():
				action.call()
			dismiss())
		row.add_child(_action)
	if secs <= 0.0:
		_close = Button.new()
		_close.text = tr("Close")
		_close.focus_mode = Control.FOCUS_NONE
		_close.pressed.connect(dismiss)
		row.add_child(_close)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = maxf(0.05, secs)
	_timer.autostart = secs > 0.0
	_timer.timeout.connect(dismiss)
	add_child(_timer)


func text() -> String:
	return _label.text


## Il bottone dell'azione, o null.
func action_button() -> Button:
	return _action


## Il bottone "Close" dei toast senza scadenza, o null.
func close_button() -> Button:
	return _close


## true se non scade da solo.
func is_persistent() -> bool:
	return _close != null


func is_dismissed() -> bool:
	return _done


func dismiss() -> void:
	if _done:
		return
	_done = true
	_timer.stop()
	dismissed.emit()
	queue_free()
