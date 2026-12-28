extends Control
## Scena principale: ripristina la sessione e mostra l'accesso o la home provvisoria (partita di
## prova contro il bot, apertura di un replay, uscita).

const LOGIN_SCENE := preload("res://scenes/login/login_screen.tscn")
const GAME_SCREEN := preload("res://scenes/game/game_screen.tscn")
const RELEASES_URL := "https://github.com/gab-25/endstep-desktop-client/releases"
const BG := Color("#0a0806")
const MUTED := Color("#a99a82")

var _current: Control


func _ready() -> void:
	get_window().min_size = Vector2i(1280, 720)
	RenderingServer.set_default_clear_color(BG)
	Session.signed_in.connect(func(_u): _show_home())
	Session.signed_out.connect(_show_login)
	Session.fatal_close.connect(_on_fatal_close)
	_show_login()
	_current.set_checking(true)
	var login := _current
	# Se restore() riesce, signed_in ha già mostrato la home (unico punto: _show_home).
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
		_current.queue_free()
	_current = node
	node.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(node)


func _show_login() -> void:
	_swap(LOGIN_SCENE.instantiate())


func _show_home(notice: String = "") -> void:
	var root := Control.new()
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 16)
	root.add_child(box)
	var label := Label.new()
	label.text = tr("Signed in as %s") % str(Session.user.get("username", ""))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 22)
	box.add_child(label)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	var decks := OptionButton.new()
	decks.custom_minimum_size = Vector2(280, 0)
	decks.disabled = true
	decks.add_item(tr("Loading decks…"))
	row.add_child(decks)
	var play := Button.new()
	play.text = tr("Play vs bot")
	play.disabled = true
	row.add_child(play)

	var replay := Button.new()
	replay.text = tr("Open a replay…")
	replay.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(replay)

	var status := Label.new()
	status.text = notice
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART # i messaggi del server sono lunghi
	status.add_theme_color_override("font_color", MUTED)
	box.add_child(status)

	var out := Button.new()
	out.text = tr("Sign out")
	out.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	out.pressed.connect(func(): Session.logout())
	box.add_child(out)

	play.pressed.connect(func() -> void: _start_bot_match(root, decks, play, status))
	replay.pressed.connect(func() -> void: _pick_replay(root))
	_swap(root)
	_load_decks(root, decks, play, status)


## Deck dell'utente (GET /api/decks); un ospite senza deck riceve quello di prova (60 Forest).
func _load_decks(home: Control, decks: OptionButton, play: Button, status: Label) -> void:
	var list: Array = await BotMatch.playable_decks(Session.api, BotMatch.is_guest(Session.user))
	if not is_instance_valid(home) or _current != home:
		return
	decks.clear()
	for d in list:
		var fmt := str(d["format"])
		decks.add_item(str(d["name"]) + (" (%s)" % fmt if fmt != "" else ""))
		decks.set_item_metadata(decks.item_count - 1, d)
	if list.is_empty():
		decks.add_item(tr("No decks yet."))
		if status.text == "":
			status.text = BotMatch.last_error if BotMatch.last_error != "" \
				else tr("Build a deck on endstep.cc to play vs bot.")
		return
	decks.disabled = false
	play.disabled = false


func _start_bot_match(home: Control, decks: OptionButton, play: Button, status: Label) -> void:
	var deck: Variant = decks.get_item_metadata(decks.selected)
	play.disabled = true
	decks.disabled = true
	status.text = tr("Creating the table vs bot…")
	var id: String = await BotMatch.start(deck if deck is Dictionary else {})
	if not is_instance_valid(home) or _current != home:
		return
	if id == "":
		status.text = BotMatch.last_error
		play.disabled = false
		decks.disabled = false
		return
	if BotMatch.resumed:
		status.text = tr("Resuming your open game")
		await get_tree().create_timer(1.2).timeout
		if not is_instance_valid(home) or _current != home:
			return
	var screen: GameScreen = GAME_SCREEN.instantiate()
	screen.closed.connect(func() -> void: _show_home())
	_swap(screen)
	screen.open_match(id)


func _pick_replay(home: Control) -> void:
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.filters = PackedStringArray(["*.esreplay ; " + tr("Endstep replay")])
	dlg.title = tr("Open a replay")
	dlg.ok_button_text = tr("Open")
	dlg.cancel_button_text = tr("Cancel")
	dlg.use_native_dialog = true
	dlg.file_selected.connect(func(path: String) -> void: _open_replay(path))
	dlg.canceled.connect(dlg.queue_free)
	home.add_child(dlg)
	dlg.popup_centered_ratio(0.6)


func _open_replay(path: String) -> void:
	var screen: GameScreen = GAME_SCREEN.instantiate()
	screen.closed.connect(func() -> void: _show_home())
	_swap(screen)
	if not screen.open_replay_file(path):
		_show_home(tr("The replay file is damaged."))
