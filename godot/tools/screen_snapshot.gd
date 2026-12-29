extends SceneTree
## Uso: bash scripts/godot.sh -s tools/screen_snapshot.gd -- --screen=<id> [--size=1280x720]
## Mostra la `Shell` sulla schermata `id` con servizi finti e dati delle fixture (nessuna rete) e
## salva user://screenshots/screen_<id>_<L>x<A>.png. Serve un display, non --headless.
## id: le voci della barra (play, limited, decks, tournaments, history, metagame, leaderboard),
## social, reports, table, deck, più le viste della Shell: menu (menu dell'account aperto),
## about (finestra About), toast (un toast con azione).
## I Task 13–18 aggiungono le loro schermate in `_prepare()` registrando `screen_factories`.
## Gioca (Task 13): play (due formati spuntati, uno con il deck), play_searching (ricerca in corso),
## play_picker (scelta del deck), play_all (elenco "All formats"), play_gap (gap personalizzato
## ±300 e termini propri per Pauper). Gioca (Task 14): play-open-table (scheda "Open a table" con
## Tables a destra, come il mockup m1), play-tables, play-queue, play-live, play-yours (le schede di
## "What's happening now"; `play` apre Yours, come il sito con qualcosa di proprio). Copertine
## ritagliate dalle
## immagini già in cache (user://cache/cards/*-normal.jpg), nessun download. Tavolo (Task 15):
## table, table_guest, table_issues, table_ready (vedi `_open_table`).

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
	var queue_info: Dictionary = {}
	var queue_entries: Array = []
	var tables: Array[TableInfo] = []
	var my_tables: Array[TableInfo] = []
	var live_matches: Array[MatchListing] = []
	var my_matches: Array[MatchListing] = []
	func set_interest(_lists: Array, _owner: String = "screen") -> void:
		pass


class FakeMatchmaking extends Node:
	signal match_found(found: Dictionary)
	signal status_changed(status: String)
	var status := "idle"
	var searching_since := 0.0
	var last_error := ""
	var cooldown_until := 0.0
	var busy_until := 0.0
	func join(_sel: Array, _stakes: String, _length: String, _gap: int, _ladder: bool = true) -> bool:
		return false
	func cancel() -> bool:
		return false


class FakeDecks extends Node:
	signal list_changed()
	var decks: Array[Deck] = []
	func list_age() -> float:
		return 0.0
	func load_list() -> bool:
		return true


## Copertine finte: la parte dell'illustrazione di una carta già in cache, scelta dal nome.
class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	var _files: Array = []
	var _tex: Dictionary = {}
	func _ready() -> void:
		var dir := "user://cache/cards"
		if DirAccess.dir_exists_absolute(dir):
			for f in DirAccess.get_files_at(dir):
				if f.ends_with("-normal.jpg"):
					_files.append(dir.path_join(f))
		_files.sort()
	func placeholder() -> Texture2D:
		return null
	func texture(card_name: String, _size: String = "normal") -> Texture2D:
		if _files.is_empty():
			return null
		if not _tex.has(card_name):
			var img := Image.load_from_file(_files[hash(card_name) % _files.size()])
			var w := img.get_width()
			var h := img.get_height()
			_tex[card_name] = ImageTexture.create_from_image(
				img.get_region(Rect2i(int(w * 0.08), int(h * 0.11), int(w * 0.84), int(h * 0.44))))
		return _tex[card_name]


class FakeSettings extends Node:
	signal changed(section: String, key: String)
	func get_value(section: String, key: String) -> Variant:
		if section == "play" and has_meta("play"):
			return get_meta("play").get(key)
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
		"table", "table_guest", "table_issues", "table_ready":
			_open_table(shell)
		"deck":
			shell.open_deck("d1")
		"play", "play_searching", "play_picker", "play_all", "play_gap", "play-open-table", \
				"play-tables", "play-queue", "play-live", "play-yours":
			_after_play(shell)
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


## Lobby del tavolo (Task 15) con un `TableService` già dentro il tavolo (nessuna rete):
## table (host contro il bot, Forge AI), table_guest (ospite a un tavolo Pauper al meglio delle 3,
## l'host è pronto), table_issues (host, avvio rifiutato con i problemi del deck), table_ready
## (tavolo abbinato dalla coda con il ready check in corso).
func _open_table(shell: Shell) -> void:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX + "lobby_detail.json"))
	var me := "u1"
	var other := "u2"
	d["host_user_id"] = me
	d["name"] = "player_a's Constructed table"
	d["seats"] = [{"seat_number": 0, "user_id": me, "username": "player_a"},
		{"seat_number": 1, "user_id": other, "username": "jolu"}]
	d["config"]["formatId"] = "Pauper"
	d["config"]["gamesPerMatch"] = 3
	d["config"]["timeBankSeconds"] = 1500
	d["config"]["seatDecks"] = {me: "d1", other: "x"}
	d["invite_code"] = "K7QF2M"
	for e in d["chatLog"]:
		e["userId"] = other
		e["username"] = "jolu"
	d["chatLog"].resize(2)
	d["chatLog"][0]["message"] = "hello! Bo3 ok?"
	d["chatLog"][1]["message"] = "ready when you are"
	match _screen:
		"table":
			d = JSON.parse_string(FileAccess.get_file_as_string(FIX + "lobby_create_vsbot.json"))
			d["host_user_id"] = me
			d["name"] = "player_a's practice table"
			d["seats"][0]["user_id"] = me
			d["config"]["seatDecks"] = {me: "d1"}
			d["config"]["formatId"] = "Pauper"
			d["config"]["aiProfile"] = "Default"
		"table_guest":
			d["host_user_id"] = other
			d["seats"] = [{"seat_number": 0, "user_id": other, "username": "jolu"},
				{"seat_number": 1, "user_id": me, "username": "player_a"}]
			d["config"]["seatDecks"] = {other: "x"}
			d["ready"] = [other]
			d["name"] = "jolu's Constructed table"
		"table_issues":
			d["ready"] = [other]
		"table_ready":
			d["host_user_id"] = other
			d["name"] = "Ranked Pauper"
			d["config"]["ranked"] = true
			d["blindPairing"] = true
			d["config"]["seatDecks"] = {me: "d1", other: "x"}
			d["readyDeadlineAt"] = (Time.get_unix_time_from_system() + 37.0) * 1000.0
			d["ready"] = [other]
			d["seats"][1]["identityHidden"] = true
	var svc_session := FakeSession.new() # senza socket: nessun legame con il socket finto
	shell.add_child(svc_session)
	var svc := TableService.new()
	svc.session = svc_session
	svc.table = TableInfo.from_dict(d)
	svc._load_chat(d)
	shell.open_table(str(d["id"]), svc)
	if _screen == "table_issues":
		svc.last_issues = ["Lys Alana Huntmaster not legal in Pauper (rare)",
			"Avenging Hunter 5 copies, the limit is 4"]
		svc.issues_title = "Your deck illegal:"
		var screen := shell.current_screen() as TableLobbyScreen
		screen.set("_illegal_deck", "d1")
		screen.call("_render")


## Le schermate vere dei Task 13–18 si registrano qui (servizi finti, dati delle fixture).
func _prepare(shell: Shell) -> void:
	shell.lobby.queue_info = JSON.parse_string(FileAccess.get_file_as_string(FIX + "queue_get.json"))
	_fill_lists(shell.lobby)
	var decks := FakeDecks.new()
	for d in [
		{"id": "d1", "name": "Elves", "format": "constructed", "formatId": "Pauper", "cardCount": 60,
			"cover": {"cardName": "Llanowar Elves"}},
		{"id": "d2", "name": "Mono-Red Burn", "format": "constructed", "formatId": "Pauper", "cardCount": 60,
			"cover": {"cardName": "Lightning Bolt"}},
		{"id": "d3", "name": "Slimefoot & Squee", "format": "commander", "formatId": "Commander",
			"cardCount": 99, "cover": {"cardName": "Slimefoot and Squee"},
			"commanders": [{"name": "Slimefoot and Squee", "quantity": 1}]},
		{"id": "d4", "name": "Murktide", "format": "constructed", "formatId": "Modern", "cardCount": 60,
			"cover": {"cardName": "Murktide Regent"}},
	]:
		decks.decks.append(Deck.from_dict(d))
	shell.add_child(decks)
	var catalog := FakeCatalog.new()
	shell.add_child(catalog)
	shell.decks = decks
	shell.catalog = catalog
	var vals := {"formats": ["Pauper", "Commander"], "decks": {"Pauper": "d1", "Modern": "d4"},
		"length": "any", "stakes": "either", "rating_range": 0, "terms": {}}
	if _screen == "play_gap":
		vals["rating_range"] = 300
		vals["terms"] = {"Pauper": {"stakes": "ranked", "length": "any"}}
	shell.settings.set_meta("play", vals)


func _after_play(shell: Shell) -> void:
	var play := shell.current_screen() as PlayScreen
	if play == null:
		return
	var f := play.find_panel()
	f.apply_activity({"games": 1074, "ratings": {"Pauper": 1334}, "windowHours": 2})
	match _screen:
		"play-open-table":
			play.show_tab("open")
			play.now_panel().show_tab("tables")
		"play-tables", "play-queue", "play-live", "play-yours":
			play.now_panel().show_tab(_screen.substr(5))
		"play_searching":
			var mm: FakeMatchmaking = shell.matchmaking
			mm.status = "searching"
			mm.searching_since = Time.get_unix_time_from_system() - 47.0
			mm.status_changed.emit("searching")
		"play_picker":
			f.format_card("Pauper").choose_button().pressed.emit()
		"play_all":
			f.all_formats_button().pressed.emit()


## Elenchi di "What's happening now" dalle fixture, più qualche tavolo e partita come nel mockup.
func _fill_lists(lobby: FakeLobby) -> void:
	lobby.queue_entries = lobby.queue_info["rows"]
	var now := Time.get_unix_time_from_system()
	for r in lobby.queue_entries:
		r["createdAt"] = (now - 30.0 - 25.0 * lobby.queue_entries.find(r)) * 1000.0
	var open: Array = JSON.parse_string(FileAccess.get_file_as_string(FIX + "lobbies_get.json"))
	open.append({"id": "t-pauper", "name": "masciu's Constructed table", "status": "waiting",
		"host_user_id": "h2", "is_private": false, "visibility": "public", "gamesPerMatch": 3,
		"stakes": "casual", "config": {"format": "constructed", "formatId": "Pauper", "podSize": 2},
		"seats": [{"seat_number": 0, "user_id": "h2", "username": "masciu"}]})
	open.append({"id": "t-cmd", "name": "Sansyla's Commander table", "status": "waiting",
		"host_user_id": "h5", "is_private": false, "visibility": "public", "gamesPerMatch": 1,
		"stakes": "casual", "config": {"format": "commander", "formatId": "Commander", "podSize": 4},
		"seats": [{"seat_number": 0, "user_id": "h5", "username": "Sansyla"},
			{"seat_number": 1, "user_id": "h6", "username": "shoozer"}]})
	open.append({"id": "t-full", "name": "jolu's Constructed table", "status": "waiting",
		"host_user_id": "h3", "is_private": false, "visibility": "public", "gamesPerMatch": 3,
		"stakes": "casual", "config": {"format": "constructed", "formatId": "Premodern", "podSize": 2},
		"seats": [{"seat_number": 0, "user_id": "h3", "username": "jolu"},
			{"seat_number": 1, "user_id": "h4", "username": "kev"}]})
	for d in open:
		lobby.tables.append(TableInfo.from_dict(d))
	var mine: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX + "lobby_create_vsbot.json"))
	mine["name"] = "player_a's practice table"
	mine["host_user_id"] = "u1"
	mine["seats"][0]["user_id"] = "u1"
	lobby.my_tables.append(TableInfo.from_dict(mine))
	for d in JSON.parse_string(FileAccess.get_file_as_string(FIX + "matches_active.json")):
		lobby.my_matches.append(MatchListing.from_dict(d))
	var live: Array = JSON.parse_string(FileAccess.get_file_as_string(FIX + "matches_live.json"))["games"]
	live[2]["watchable"] = false
	for d in live:
		lobby.live_matches.append(MatchListing.from_dict(d))
