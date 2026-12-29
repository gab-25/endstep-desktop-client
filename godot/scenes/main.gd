extends Control
## Scena principale: ripristina la sessione e mostra l'accesso oppure, dopo l'accesso, la `Shell`
## (barra superiore e schermate). Qui restano lo schermo "Endstep was updated" e `fatal_close`.

const LOGIN_SCENE := preload("res://scenes/login/login_screen.tscn")
const SHELL_SCENE := preload("res://scenes/shell/shell.tscn")
const RELEASES_URL := "https://github.com/gab-25/endstep-desktop-client/releases"
const BG := Color("#0a0806")

var _current: Control


func _ready() -> void:
	get_window().min_size = Vector2i(1280, 720)
	RenderingServer.set_default_clear_color(BG)
	Session.signed_in.connect(func(_u): _show_shell())
	Session.signed_out.connect(_show_login)
	Session.fatal_close.connect(_on_fatal_close)
	_show_login()
	_current.set_checking(true)
	var login := _current
	# Se restore() riesce, signed_in ha già mostrato la Shell (unico punto: _show_shell).
	if not await Session.restore() and _current == login:
		login.set_checking(false)


func _on_fatal_close(code: int, _reason: String) -> void:
	if code == 4426:
		_show_outdated()
	elif code == 4403:
		# Session ha già chiuso la sessione: signed_out ha mostrato il login.
		if not _current.has_method("show_message"):
			_show_login()
		_current.show_message(tr("Your session was revoked. Sign in again."))


func _show_outdated() -> void:
	var root := Control.new()
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 16)
	root.add_child(box)
	var label := Label.new()
	label.text = tr("Endstep was updated: update the client.")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 22)
	box.add_child(label)
	var link := LinkButton.new()
	link.text = tr("Releases page")
	link.uri = RELEASES_URL
	link.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(link)
	_swap(root)


func _swap(node: Control) -> void:
	if _current != null:
		# Fuori dall'albero subito: la Shell che esce toglie i suoi elenchi prima che la nuova li
		# dichiari (stesso proprietario "screen" della Lobby).
		remove_child(_current)
		_current.queue_free()
	_current = node
	node.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(node)


func _show_login() -> void:
	_swap(LOGIN_SCENE.instantiate())


func _show_shell() -> void:
	_swap(SHELL_SCENE.instantiate())
