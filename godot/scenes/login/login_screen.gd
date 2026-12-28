extends Control
## Schermata di accesso (mockup "Accesso"): hero a sinistra, modulo a destra.

const SITE_URL := "https://endstep.cc"
const SETTINGS_URL := "https://endstep.cc/settings"
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const DIM := Color("#a99a82")

## Apertura di un URL nel browser; sostituibile nei test.
var open_url: Callable = OS.shell_open

var _user: LineEdit
var _pass: LineEdit
var _remember: CheckBox
var _login_btn: Button
var _guest_btn: Button
var _error: Label
var _busy := false
var _status: Label


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = Color("#0a0806")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var split := HBoxContainer.new()
	split.set_anchors_preset(Control.PRESET_FULL_RECT)
	split.add_theme_constant_override("separation", 0)
	add_child(split)
	split.add_child(_build_hero())
	split.add_child(_build_form())
	_user.grab_focus()


func _build_hero() -> Control:
	var hero := Control.new()
	hero.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero.size_flags_stretch_ratio = 1.2
	var g := Gradient.new()
	g.colors = PackedColorArray([Color("#6a4a22"), Color("#2e2217"), Color("#0a0806")])
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.4, 0.35)
	tex.fill_to = Vector2(1.0, 0.9)
	var glow := TextureRect.new()
	glow.texture = tex
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	hero.add_child(glow)
	var fade := TextureRect.new()
	var fg := Gradient.new()
	fg.colors = PackedColorArray([Color(0.039, 0.031, 0.024, 0.1), Color(0.039, 0.031, 0.024, 0.95)])
	fg.offsets = PackedFloat32Array([0.4, 1.0])
	var ft := GradientTexture2D.new()
	ft.gradient = fg
	ft.fill_from = Vector2(0, 0)
	ft.fill_to = Vector2(0, 1)
	fade.texture = ft
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	hero.add_child(fade)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 48)
	hero.add_child(margin)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)
	var logo := Label.new()
	logo.text = "ENDSTEP"
	logo.theme_type_variation = &"TitleLabel"
	logo.add_theme_font_size_override("font_size", 64)
	box.add_child(logo)
	var tag := Label.new()
	tag.text = tr("Constructed, cube draft, sealed and multiplayer pods.")
	tag.theme_type_variation = &"DimLabel"
	tag.add_theme_font_size_override("font_size", 18)
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(tag)
	var disc := Label.new()
	disc.text = tr("Unofficial client · Endstep and its logo belong to their respective owners")
	disc.theme_type_variation = &"DimLabel"
	disc.add_theme_font_size_override("font_size", 13)
	disc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(disc)
	return hero


func _build_form() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_stretch_ratio = 1.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.039, 0.031, 0.024, 0.85)
	sb.border_width_left = 1
	sb.border_color = Color(1, 1, 1, 0.1)
	sb.content_margin_left = 56
	sb.content_margin_right = 56
	panel.add_theme_stylebox_override("panel", sb)
	var center := CenterContainer.new()
	panel.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(340, 0)
	box.add_theme_constant_override("separation", 14)
	center.add_child(box)

	var title := Label.new()
	title.text = tr("Sign in")
	title.theme_type_variation = &"TitleLabel"
	title.add_theme_font_size_override("font_size", 30)
	box.add_child(title)

	_user = LineEdit.new()
	_user.placeholder_text = tr("Username")
	_user.text_submitted.connect(func(_t): _on_login())
	box.add_child(_user)
	_pass = LineEdit.new()
	_pass.placeholder_text = tr("Password")
	_pass.secret = true
	_pass.text_submitted.connect(func(_t): _on_login())
	box.add_child(_pass)

	_remember = CheckBox.new()
	_remember.text = tr("Stay signed in")
	_remember.button_pressed = true
	box.add_child(_remember)

	_status = Label.new()
	_status.text = tr("Signing in…")
	_status.theme_type_variation = &"DimLabel"
	_status.visible = false
	box.add_child(_status)

	_error = Label.new()
	_error.theme_type_variation = &"ErrorLabel"
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error.visible = false
	box.add_child(_error)

	_login_btn = Button.new()
	_login_btn.text = tr("SIGN IN")
	_login_btn.theme_type_variation = &"GoldButton"
	_login_btn.pressed.connect(_on_login)
	box.add_child(_login_btn)

	var or_row := HBoxContainer.new()
	or_row.add_theme_constant_override("separation", 12)
	or_row.add_child(_rule())
	var or_label := Label.new()
	or_label.text = tr("or")
	or_label.theme_type_variation = &"DimLabel"
	or_row.add_child(or_label)
	or_row.add_child(_rule())
	box.add_child(or_row)

	var help := Label.new()
	help.text = tr("Use Discord? Set a password on endstep.cc and sign in here.")
	help.add_theme_color_override("font_color", DIM)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(help)
	var settings := LinkButton.new()
	settings.text = tr("Open account settings")
	settings.add_theme_color_override("font_color", GOLD)
	settings.add_theme_color_override("font_hover_color", GOLD_LIGHT)
	settings.pressed.connect(func(): open_url.call(SETTINGS_URL))
	box.add_child(settings)

	_guest_btn = Button.new()
	_guest_btn.text = tr("Play as a guest")
	_guest_btn.pressed.connect(_on_guest)
	box.add_child(_guest_btn)

	var links := HBoxContainer.new()
	var forgot := LinkButton.new()
	forgot.text = tr("Forgot your password?")
	forgot.pressed.connect(_open_site)
	links.add_child(forgot)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	links.add_child(sp)
	var create := LinkButton.new()
	create.text = tr("Create account")
	create.pressed.connect(_open_site)
	links.add_child(create)
	box.add_child(links)
	return panel


func _rule() -> Control:
	var r := ColorRect.new()
	r.color = Color(1, 1, 1, 0.1)
	r.custom_minimum_size = Vector2(0, 1)
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return r


func _open_site() -> void:
	open_url.call(SITE_URL)


## Usato da main mentre `Session.restore()` lavora.
func set_checking(b: bool) -> void:
	_status.visible = b
	_set_busy(b)


func _set_busy(b: bool) -> void:
	_busy = b
	for c in [_login_btn, _guest_btn, _user, _pass, _remember]:
		if c is LineEdit:
			c.editable = not b
		else:
			c.disabled = b


func _on_login() -> void:
	if _busy:
		return
	if _user.text.strip_edges() == "" or _pass.text == "":
		_show_error(tr("Enter your username and password."))
		return
	_set_busy(true)
	_error.visible = false
	var r: LoginResult = await Session.login(_user.text.strip_edges(), _pass.text, _remember.button_pressed)
	_finish(r)


func _on_guest() -> void:
	if _busy:
		return
	_set_busy(true)
	_error.visible = false
	var r: LoginResult = await Session.login_guest()
	_finish(r)


func _finish(r: LoginResult) -> void:
	if not is_inside_tree():
		return # la scena è già stata sostituita da signed_in
	_set_busy(false)
	if not r.ok:
		_show_error(r.message)
		_pass.grab_focus()


## Messaggio dall'esterno (es. sessione revocata).
func show_message(msg: String) -> void:
	_show_error(msg)


func _show_error(msg: String) -> void:
	_error.text = msg
	_error.visible = true
