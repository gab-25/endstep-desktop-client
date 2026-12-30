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
## table, table_guest, table_issues, table_ready (vedi `_open_table`). Decks (Task 16): decks
## ("In folders", griglia, Pauper chiusa con le copertine in anteprima), decks-list (vista a elenco), decks-one-list
## ("One list"), decks-toast ("Deleted <name>." con "Undo"), decks-menu (menu "···" di un deck),
## decks-empty (nessun deck). Editor (Task 17): editor (lo stesso con deck o deck-editor), la lista
## Elves del mockup b7c2 (`tests/fixtures/decks/elves_mockup.json`) con le immagini già in cache;
## editor-gallery, editor-list (le altre viste), editor-error ("Not saved" con "Try again"),
## editor-hover (− e + su una carta). Editor (Task 18): deck-editor (ricerca aperta con i
## risultati e il filtro G, "Legal in Pauper"), editor-printing ("Change printing"),
## editor-issues ("Not legal · 2 issues" con l'elenco aperto e "Back to the table"),
## editor-format (selettore del formato), editor-cover (griglia "Change cover"), editor-menu (menu della carta), import-export (import
## di un testo sporco: righe non lette e nomi non trovati prima di applicare), export (export
## MTGA), decks-legality (elenco con "!" e "Show the issues" nel menu). Ricerca e legalità sono
## finte (`tests/helpers/deck_fakes.gd`): nessuna richiesta. Fix finale: play-tables-paged
## (Tables con 15 tavoli: pagina da 8, "Show 7 more", e con il puntatore sull'elenco "3 new
## tables" con "Show" e un tavolo sparito spento), editor-printing-chosen (Llanowar Elves con una
## stampa scelta nelle pile; l'immagine della "stampa" è quella di Elvish Visionary dalla cache,
## per distinguerla a colpo d'occhio).

const FIX := "res://tests/fixtures/lobby/"
const DeckFakes := preload("res://tests/helpers/deck_fakes.gd")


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
	signal deck_deleted(id: String)
	signal delete_failed(id: String, message: String)
	const UNDO_TOAST_SECS := 8.0
	var decks: Array[Deck] = []
	var folders: Array[Dictionary] = []
	var loaded_at := 1.0
	var _pending: Dictionary = {}
	func list_age() -> float:
		return 0.0
	func load_list() -> bool:
		return true
	func delete_with_undo(id: String) -> void:
		for i in decks.size():
			if decks[i].id == id:
				_pending[id] = [decks[i], i]
				decks.remove_at(i)
				break
		list_changed.emit()
	func undo_delete(id: String) -> bool:
		if not _pending.has(id):
			return false
		decks.insert(_pending[id][1], _pending[id][0])
		_pending.erase(id)
		list_changed.emit()
		return true
	func search_cards(_q: String) -> Variant:
		return {}
	# Editor (Task 17).
	signal deck_saved(id: String)
	signal save_failed(id: String, message: String)
	var full: Dictionary = {}
	var last_error := ""
	func fetch(id: String) -> Deck:
		await get_tree().process_frame
		return Deck.from_dict(full[id]) if full.has(id) else null
	func save(_deck: Deck) -> void:
		pass
	func is_saving(_id: String) -> bool:
		return false
	# Task 18.
	signal formats_changed()
	var server_formats: Array = []
	var legality: Dictionary = {}
	func format_catalog() -> Array:
		await get_tree().process_frame
		return server_formats
	func formats_known() -> Array:
		return server_formats
	func library_legality(_key: String, _force: bool = false) -> Variant:
		await get_tree().process_frame
		return legality
	func set_cover(_id: String, _cover: Variant) -> bool:
		return true
	func create(_deck: Deck) -> String:
		return ""


## Copertine finte: la parte dell'illustrazione di una carta già in cache, scelta dal nome.
## Con `exact` (editor) le carte già in cache si mostrano intere, cercate per nome in
## `cards_info.json`; le altre restano senza immagine. `data`: dati delle carte (`info`).
class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	signal info_ready(card_name: String)
	var _files: Array = []
	var _tex: Dictionary = {}
	var exact := false
	var data: Dictionary = {}
	var _ids: Dictionary = {}
	func _ready() -> void:
		var dir := "user://cache/cards"
		if DirAccess.dir_exists_absolute(dir):
			for f in DirAccess.get_files_at(dir):
				if f.ends_with("-normal.jpg"):
					_files.append(dir.path_join(f))
		_files.sort()
		var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("cards_info.json"))) \
				if FileAccess.file_exists(dir.path_join("cards_info.json")) else null
		if info is Dictionary and info.get("cards") is Dictionary:
			for n in info["cards"]:
				var c: Variant = info["cards"][n]
				if c is Dictionary:
					c = c.get("card", c)
					_ids[n] = str(c.get("scryfallId", ""))
	func placeholder() -> Texture2D:
		return null
	func info(card_name: String) -> Dictionary:
		return data.get(card_name, {})
	func request(_names: Array) -> void:
		pass
	func texture(card_name: String, size: String = "normal") -> Texture2D:
		if exact:
			return _exact(card_name, size)
		if _files.is_empty():
			return null
		if not _tex.has(card_name):
			var img := Image.load_from_file(_files[hash(card_name) % _files.size()])
			var w := img.get_width()
			var h := img.get_height()
			_tex[card_name] = ImageTexture.create_from_image(
				img.get_region(Rect2i(int(w * 0.08), int(h * 0.11), int(w * 0.84), int(h * 0.44))))
		return _tex[card_name]
	func printing_texture(id: String, _url: String, size: String = "normal") -> Texture2D:
		for n in _ids:
			if _ids[n] == id:
				return _exact(n, size)
		return null
	func is_pending(_n: String) -> bool:
		return false
	func _exact(card_name: String, size: String) -> Texture2D:
		var k := card_name + "\n" + size
		if _tex.has(k):
			return _tex[k]
		var path := "user://cache/cards/%s-normal.jpg" % _ids.get(card_name, "-")
		if not FileAccess.file_exists(path):
			return null
		var img := Image.load_from_file(path)
		if size == "artCrop":
			var w := img.get_width()
			var h := img.get_height()
			img = img.get_region(Rect2i(int(w * 0.08), int(h * 0.11), int(w * 0.84), int(h * 0.44)))
		_tex[k] = ImageTexture.create_from_image(img)
		return _tex[k]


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
		"deck", "editor", "deck-editor", "editor-gallery", "editor-list", "editor-error", "editor-hover", \
				"editor-printing", "editor-issues", "editor-format", "editor-menu", "import-export", "export", \
				"editor-cover", "editor-printing-chosen":
			await _open_editor(shell)
		"decks", "decks-list", "decks-one-list", "decks-toast", "decks-menu", "decks-empty", "decks-legality":
			await _open_decks(shell)
		"play", "play_searching", "play_picker", "play_all", "play_gap", "play-open-table", \
				"play-tables", "play-queue", "play-live", "play-yours", "play-tables-paged":
			await _after_play(shell)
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


## Elenco dei deck (Task 16) con le cartelle del mockup m3: Pauper (con Testing dentro), Commander,
## Premodern e due deck senza cartella.
func _open_decks(shell: Shell) -> void:
	var fd: FakeDecks = shell.decks
	if _screen == "decks-legality":
		fd.legality = {"pending": 0, "verdicts": {"d2": {"legal": false, "issues": 2},
			"d6": {"legal": false, "issues": 1}, "d1": {"legal": true, "issues": 0}}}
	if _screen == "decks-empty":
		fd.decks.clear()
	else:
		_fill_decks(fd)
	shell.show_screen("decks")
	var s := shell.current_screen() as DeckListScreen
	if s == null:
		return
	match _screen:
		"decks":
			s.set_view("grid")
			s.set_by_folder(true)
			s.toggle_folder("f-pauper")
		"decks-list":
			s.set_view("list")
			s.set_by_folder(true)
		"decks-one-list":
			s.set_view("grid")
			s.set_by_folder(false)
		"decks-toast":
			s.set_view("grid")
			s.set_by_folder(true)
			s.delete_deck("d9")
		"decks-menu", "decks-legality":
			s.set_view("grid")
			s.set_by_folder(true)
			for i in 6:
				await process_frame
			var t := s.tile("d2")
			if t != null:
				t.dots_button().modulate.a = 1.0
				var r := t.dots_button().get_global_rect()
				s.open_deck_menu("d2", Vector2(r.position.x, r.end.y + 4))


## Editor (Task 17) sulla lista Elves del mockup b7c2.
func _open_editor(shell: Shell) -> void:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
			"res://tests/fixtures/decks/elves_mockup.json"))
	var fd: FakeDecks = shell.decks
	fd.full["d1"] = fix["deck"]
	var cat: FakeCatalog = shell.catalog
	cat.exact = true
	cat.data = fix["info"]
	var back := {"kind": "table", "id": "t1", "issues": true} if _screen == "editor-issues" else {}
	shell.open_deck("d1", back)
	var e := shell.current_screen() as DeckEditor
	for i in 4:
		await process_frame
	if e == null:
		return
	var search: DeckFakes.FakeSearch = e.search
	var legality: DeckFakes.FakeLegality = e.legality
	if _screen != "editor-issues":
		legality.send("Pauper", true, [], {"Pauper": {"legal": true, "issues": []},
			"Modern": {"legal": true, "issues": []}, "Standard": {"legal": false, "issues": [{}, {}, {}, {}]},
			"Pioneer": {"legal": false, "issues": [{}, {}]}, "Legacy": {"legal": true, "issues": []},
			"Vintage": {"legal": true, "issues": []}, "casual": {"legal": true, "issues": []}})
	match _screen:
		"deck-editor":
			var p := e.search_panel()
			p.set_query("elv")
			var names := ["Elvish Visionary", "Elvish Mystic", "Llanowar Elves", "Fyndhorn Elves",
				"Timberwatch Elf", "Priest of Titania", "Eternal Witness", "Baleful Strix"]
			for n in names:
				if not cat.data.has(n):
					cat.data[n] = {"name": n, "colors": ["U", "B"] if n == "Baleful Strix" else ["G"]}
			search.results.emit("elv", names)
			p.set_color("G", true)
		"editor-printing":
			var id := str(cat._ids.get("Llanowar Elves", ""))
			var sets := [["dom", "Dominaria", "168"], ["m19", "Core Set 2019", "314"], ["m20", "Core Set 2020", "180"],
				["a25", "Masters 25", "175"], ["2xm", "Double Masters", "193"], ["m12", "Magic 2012", "182"],
				["lea", "Limited Edition Alpha", "210"], ["9ed", "Ninth Edition", "253"]]
			var prints: Array = []
			for x in sets:
				prints.append({"id": id, "set": x[0], "set_name": x[1], "collector_number": x[2],
					"printing": "%s:%s" % [x[0], x[2]], "image": ""})
			search.prints["Llanowar Elves"] = prints
			e.draft().set_printing("Llanowar Elves", "m19:314")
			e.open_card_menu("Llanowar Elves", "main", Vector2(600, 300))
			e.choose_card_menu(tr("Change printing…"))
			for i in 3:
				await process_frame
		"editor-printing-chosen":
			search.prints["Llanowar Elves"] = [{"id": str(cat._ids.get("Elvish Visionary", "")),
				"set": "m19", "set_name": "Core Set 2019", "collector_number": "314",
				"printing": "m19:314", "image": ""}]
			e.draft().set_printing("Llanowar Elves", "m19:314")
			e.piles().set_layout("gallery")
			for i in 6:
				await process_frame
		"editor-issues":
			e.draft().add("Avenging Hunter")
			legality.send("Pauper", false, [
				{"cardName": "Masked Vandal", "code": "RARITY", "message": "Masked Vandal is not legal in Pauper (uncommon printing only)"},
				{"cardName": "Avenging Hunter", "code": "TOO_MANY_COPIES", "message": "Avenging Hunter: 5 copies, the limit is 4"}])
		"editor-format":
			cast_formats(shell)
			e.format_button().pressed.emit()
			for i in 3:
				await process_frame
		"editor-menu":
			await process_frame
			var col := e.piles().column_with("Priest of Titania")
			col.hover_card("Priest of Titania")
			e.open_card_menu("Priest of Titania", "main", col.get_global_rect().position + Vector2(60, 120))
		"import-export":
			var io := e.io_dialog()
			var imp := DeckFakes.FakeImporter.new()
			imp.unknown = ["Llanowar Elfs", "Quirion Rangr"]
			io.importer = imp
			e.open_import_export("import")
			io.list_field().text = "Deck\n4 Llanowar Elfs\n4 Quirion Rangr\n20 Forest\n4\nxx Priest of Titania\n0 Island\n\nSideboard\n4 Faerie Macabre"
			await io.press_import()
		"editor-cover":
			e.open_cover_picker()
		"export":
			e.open_import_export("export")
			e.io_dialog().set_kind("mtga")
		"editor-gallery":
			e.piles().set_layout("gallery")
		"editor-list":
			e.piles().set_layout("list")
		"editor-error":
			e.draft().add("Forest")
			e.before_leave()
			fd.save_failed.emit("d1", "Couldn't save the deck: the server didn't answer.")
		"editor-hover":
			await process_frame
			var col := e.piles().column_with("Priest of Titania")
			col.hover_card("Priest of Titania")
			e.sideboard().hover_row("Monstrous Emergence")


## Catalogo dei formati del server dalla fixture (per il selettore).
func cast_formats(shell: Shell) -> void:
	var f: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/decks/forge_formats.json"))
	(shell.decks as FakeDecks).server_formats = f if f is Array else []


func _fill_decks(fd: FakeDecks) -> void:
	fd.decks.clear()
	fd.folders = [
		{"id": "f-pauper", "name": "Pauper", "parent_id": ""},
		{"id": "f-test", "name": "Testing", "parent_id": "f-pauper"},
		{"id": "f-cmd", "name": "Commander", "parent_id": ""},
		{"id": "f-prem", "name": "Premodern", "parent_id": ""},
	]
	var now := Time.get_unix_time_from_system()
	var rows := [
		["d1", "Elves", "constructed", "Pauper", "f-pauper", 2, "Llanowar Elves", 60],
		["d2", "Mono-Green Stompy", "constructed", "Pauper", "f-pauper", 5, "Avenging Hunter", 60],
		["d3", "Leonardo, the Balance", "commander", "Commander", "f-cmd", 26, "Leonardo", 100],
		["d4", "Raph Smash", "commander", "duel-commander", "f-cmd", 50, "Raphael", 100],
		["d5", "Strix Control", "constructed", "Pauper", "f-test", 72, "Strix", 60],
		["d6", "Titania's Court", "constructed", "Premodern", "f-prem", 96, "Titania", 60],
		["d7", "Generous Ramp", "constructed", "Premodern", "f-prem", 170, "Generous Ent", 60],
		["d8", "Timberwatch Elves", "constructed", "Pauper", "f-pauper", 340, "Timberwatch Elves", 60],
		["d9", "Stampede Brew", "constructed", "", "", 500, "Stampede", 58],
		["d10", "Forest Pile", "freeplay", "casual", "", 720, "Forest", 40],
		["d11", "Murktide", "constructed", "Modern", "", 8000, "Murktide Regent", 60],
	]
	for r in rows:
		var iso := Time.get_datetime_string_from_unix_time(int(now - float(r[5]) * 3600.0)) + "Z"
		fd.decks.append(Deck.from_dict({"id": r[0], "name": r[1], "format": r[2],
			"formatId": r[3] if r[3] != "" else null, "folderId": r[4] if r[4] != "" else null,
			"updatedAt": iso, "cardCount": r[7], "cover": {"cardName": r[6], "chosen": false}}))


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
	# Editor con ricerca e legalità finte: lo strumento non manda richieste.
	shell.screen_factories["deck"] = func(id: String, back: Dictionary) -> Control:
		var e := DeckEditor.new()
		e.decks = shell.decks
		e.catalog = shell.catalog
		e.settings = shell.settings
		e.shell = shell
		e.search = DeckFakes.FakeSearch.new()
		e.legality = DeckFakes.FakeLegality.new()
		e.open(id, back)
		return e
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
		"play-tables-paged":
			var n := play.now_panel()
			n.pointer_inside = func() -> bool: return false
			n.show_tab("tables")
			var lobby: FakeLobby = shell.lobby
			var who := ["arden", "brisk", "corvo", "dalia", "eskil", "fenna", "gorm", "hesper", "ivo",
				"juno", "kael", "lior"]
			for w in who:
				lobby.tables.append(TableInfo.from_dict({"id": "t-" + w, "name": "%s's Constructed table" % w,
					"status": "waiting", "host_user_id": "h-" + w, "is_private": false, "visibility": "public",
					"gamesPerMatch": 3, "stakes": "casual",
					"config": {"format": "constructed", "formatId": "Pauper", "podSize": 2},
					"seats": [{"seat_number": 0, "user_id": "h-" + w, "username": w}]}))
			lobby.list_updated.emit("lobbies")
			# Puntatore sull'elenco: arrivano tre tavoli, ne sparisce uno.
			n.pointer_inside = func() -> bool: return true
			n._process(0.0)
			for w in ["mora", "nils", "oona"]:
				lobby.tables.push_front(TableInfo.from_dict({"id": "t-" + w, "name": "%s's Constructed table" % w,
					"status": "waiting", "host_user_id": "h-" + w, "is_private": false, "visibility": "public",
					"gamesPerMatch": 1, "stakes": "casual",
					"config": {"format": "constructed", "formatId": "Modern", "podSize": 2},
					"seats": [{"seat_number": 0, "user_id": "h-" + w, "username": w}]}))
			lobby.tables.assign(lobby.tables.filter(func(t: TableInfo) -> bool: return t.id != "t-pauper"))
			lobby.list_updated.emit("lobbies")
			for i in 3:
				await process_frame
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
