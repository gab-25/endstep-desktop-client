extends Control
## Scena principale: ripristina la sessione e mostra accesso o segnaposto.

const LOGIN_SCENE := preload("res://scenes/login/login_screen.tscn")
const BG := Color("#0a0806")

var _current: Control


func _ready() -> void:
	get_window().min_size = Vector2i(1280, 720)
	RenderingServer.set_default_clear_color(BG)
	Session.signed_in.connect(func(_u): _show_home())
	Session.signed_out.connect(_show_login)
	_show_login()
	_current.set_checking(true)
	var login := _current
	# Se restore() riesce, signed_in ha già mostrato la home (unico punto: _show_home).
	if not await Session.restore() and _current == login:
		login.set_checking(false)


func _swap(node: Control) -> void:
	if _current != null:
		_current.queue_free()
	_current = node
	node.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(node)


func _show_login() -> void:
	_swap(LOGIN_SCENE.instantiate())


func _show_home() -> void:
	var root := Control.new()
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 16)
	root.add_child(box)
	var label := Label.new()
	label.text = "Accesso eseguito come %s" % str(Session.user.get("username", ""))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 22)
	box.add_child(label)
	var out := Button.new()
	out.text = "Esci"
	out.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	out.pressed.connect(func(): Session.logout())
	box.add_child(out)
	_swap(root)
