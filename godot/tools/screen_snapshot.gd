extends SceneTree
## Uso: bash scripts/godot.sh -s tools/screen_snapshot.gd -- --screen=<id> [--size=1280x720]
## Mostra la `Shell` sulla schermata `id` con servizi finti e dati delle fixture (nessuna rete) e
## salva user://screenshots/screen_<id>_<L>x<A>.png. Serve un display, non --headless.
## id: le voci della barra (play, limited, decks, tournaments, history, metagame, leaderboard),
## social, reports, table, deck, più le viste della Shell: menu (menu dell'account aperto),
## about (finestra About), toast (un toast con azione).
## I Task 13–18 aggiungono le loro schermate in `_prepare()` registrando `screen_factories`.

const FIX := "res://tests/fixtures/lobby/"


class FakeSocket extends Node:
	signal message(type: String, payload: Dictionary)


class FakeSession extends Node:
	var api: ApiClient = null
	var socket: Node = null
	var user: Dictionary = {"id": "u1", "username": "player_a"}
	func logout() -> void:
		pass


class FakeLobby extends Node:
	signal figures_changed()
	signal list_updated(list: String)
	var online := 0
	var matches_in_progress := 0
	func set_interest(_lists: Array, _owner: String = "screen") -> void:
		pass


class FakeMatchmaking extends Node:
	signal match_found(found: Dictionary)


class FakeSettings extends Node:
	signal changed(section: String, key: String)
	func get_value(_section: String, _key: String) -> Variant:
		return true
	func set_value(_section: String, _key: String, _v: Variant) -> void:
		pass


var _screen := "history"
var _size := Vector2i.ZERO


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--screen="):
			_screen = a.substr(9)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			if p.size() == 2:
				_size = Vector2i(p[0].to_int(), p[1].to_int())
	await process_frame # autoload pronti
	if _size != Vector2i.ZERO:
		DisplayServer.window_set_size(_size)
		root.size = _size
		await process_frame
	var services := Node.new()
	root.add_child(services)
	var sock := FakeSocket.new()
	services.add_child(sock)
	var session := FakeSession.new()
	session.socket = sock
	services.add_child(session)
	var lobby := FakeLobby.new()
	var figures: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX + "live_figures.json"))
	lobby.online = int(figures["online"])
	lobby.matches_in_progress = int(figures["games"])
	services.add_child(lobby)
	var mm := FakeMatchmaking.new()
	services.add_child(mm)
	var settings := FakeSettings.new()
	services.add_child(settings)

	var shell: Shell = load("res://scenes/shell/shell.tscn").instantiate()
	shell.session = session
	shell.lobby = lobby
	shell.matchmaking = mm
	shell.settings = settings
	shell.native_dialogs = false
	shell.open_url = func(_u: String) -> void: pass
	_prepare(shell)
	root.add_child(shell)
	await process_frame
	# Segnalazioni: un non letto (U19), per vedere il numero sull'icona.
	shell.top_bar().set_reports(1)
	match _screen:
		"menu":
			shell.top_bar().account_button().pressed.emit()
		"about":
			shell.account_menu().chosen.emit("about")
		"toast":
			shell.show_toast("Deck deleted.", "Undo", Callable(), 60.0)
			shell.show_toast("Opponent found", "Open", Callable(), 0.0)
		"table":
			shell.open_table("00000000-0000-4000-8000-000000000029")
		"deck":
			shell.open_deck("d1")
		"play":
			pass
		_:
			shell.show_screen(_screen)
	for i in 8:
		await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/screen_%s_%dx%d.png" % [_screen, img.get_width(), img.get_height()]
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)


## Le schermate vere dei Task 13–18 si registrano qui (servizi finti, dati delle fixture).
func _prepare(_shell: Shell) -> void:
	pass
