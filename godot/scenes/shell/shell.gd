class_name Shell
extends Control
## Contenitore dell'interfaccia dopo l'accesso: barra superiore, schermata corrente, toast, menu
## dell'account e GameScreen a tutto schermo. Le schermate dei Task 13–18 si registrano in
## `screen_factories`; finché manca una scena, al suo posto c'è un `PlaceholderScreen`. Gioca
## (`PlayScreen`), il tavolo, Decks (`DeckListScreen`) e l'editor (`DeckEditor`) sono registrati di
## loro (`default_screens`), con i servizi della Shell.
##
## Contratto delle schermate (facoltativo):
## - `before_leave()`: chiamata prima di sostituirle, prima di aprire un tavolo e prima di aprire
##   una partita (l'editor dei deck la usa per mandare i salvataggi in sospeso);
## - `interest_lists() -> Array`: elenchi di `Lobby` mostrati (per esempio Gioca). La Shell li
##   dichiara (proprietario "screen") quando la schermata diventa visibile, anche dopo un nuovo
##   accesso, e li toglie quando esce o quando la copre una partita;
## - segnale `interest_changed()`: gli elenchi mostrati sono cambiati (per esempio un'altra scheda
##   di Gioca); la Shell li ridichiara.
##
## Partita trovata dalla coda (`Matchmaking.match_found`): si apre il **tavolo** abbinato
## (`open_table(found.lobby_id)`, dove si preme "Begin" prima di `readyDeadlineAt`) da qualunque
## schermata, chiudendo i popup e chiamando `before_leave`. Formato, ranked e scadenza li legge il
## tavolo (`GET /lobbies/{id}`), non il payload. Con un replay aperto il replay si chiude; con una
## partita vera aperta si avvisa con un toast "Opponent found" che resta finché l'utente non lo
## apre o lo chiude (il sito non lascia /game/; Matchmaking annuncia ogni tavolo una volta sola).
## Un file scelto in "Open a replay…" dopo una partita trovata si ignora: il replay coprirebbe il
## tavolo durante il ready check.
## `MATCH_STATUS` sul socket principale non apre la partita da solo: come il sito (`lk` di main)
## diventa l'avviso "Your game is starting", con "Open" solo per freeplay, constructed, commander o
## formato assente. L'apertura automatica la fa la vista del tavolo (Task 15); aprendo quella
## partita l'avviso si chiude.

const GAME_SCREEN := preload("res://scenes/game/game_screen.tscn")
const REPORTS_PATH := "/api/me/reports"
## U19: il sito rilegge le segnalazioni ogni 5 min, solo se ce ne sono.
const REPORTS_POLL_SECS := 300.0
## Formati per cui "Your game is starting" porta alla partita (`lk` del sito; null compreso).
const GAME_LINK_FORMATS := ["freeplay", "constructed", "commander"]
const BG_CENTER := Color("#2e2217")
const BG_MID := Color("#17110c")
const BG := Color("#0a0806")

## Titoli dei segnaposto (testi del sito).
const TITLES := {
	"play": "Play", "limited": "Limited", "decks": "Decks", "tournaments": "Tournaments",
	"history": "History", "metagame": "Metagame", "leaderboard": "Leaderboard",
	"social": "Social", "reports": "Reports", "profile": "Profile", "settings": "Settings",
	"devlog": "Dev log", "report": "Report a problem", "table": "Table", "deck": "Deck",
	"draft": "Draft", "build": "Build your deck", "cube": "Cube",
}
## Voce della barra accesa per le schermate che non sono voci.
const NAV_OF := {"table": "play", "deck": "decks", "draft": "play", "build": "play", "cube": "decks"}

## Iniettabili (test, strumenti); se null, gli autoload.
var session: Node = null
var lobby: Node = null
var matchmaking: Node = null
var settings: Node = null
var decks: Node = null
var catalog: Node = null
## Sessione del draft (autoload `Draft`): i suoi avvisi diventano toast fuori dalla schermata del
## draft (il draft continua in background).
var draft: Node = null
## Draft classificato (autoload `RankedDraft`): conferme come toast ovunque, passaggi alla run.
var ranked: Node = null
## Suoni (autoload `Sfx`): "your_priority" all'arrivo di una conferma.
var sfx: Node = null
## true se la finestra non ha il fuoco o è ridotta a icona (conferma: richiesta di attenzione).
var window_unfocused: Callable = func() -> bool:
	return not DisplayServer.window_is_focused() or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED
var request_attention: Callable = func() -> void: DisplayServer.window_request_attention()
var _check_toast: ShellToast = null
## Conferma aperta (pod o partita) ricevuta da `RankedDraft`: {} se nessuna.
var _open_check: Dictionary = {}
## Partite della run aperte (al termine si torna a Limited).
var _run_matches: Dictionary = {}
## Sorgente del pool della costruzione aperta ("run" accende Limited).
var _build_source := ""
## Servizio del tavolo per "Open a draft" da un cube (iniettabile nei test).
var make_table_service: Callable = func() -> Node: return TableService.new()
var _cube_draft_busy := false
## Registra da sé le schermate pronte (Gioca); false nei test della Shell, che usano le proprie.
var default_screens := true
## Dialoghi di sistema per "Open a replay…" (false nei test).
var native_dialogs := true
var open_url: Callable = func(u: String) -> void: OS.shell_open(u)
## Callable() -> Control con il segnale `closed` e `open_match`/`open_spectate`/`open_replay_file`.
var make_game: Callable = func() -> Control: return GAME_SCREEN.instantiate()
## id -> Callable che crea la schermata: senza argomenti per le voci della barra, con l'id per
## "table" (tavolo) e "deck" (editor). Senza voce: segnaposto.
var screen_factories: Dictionary = {}
## Intervallo del polling delle segnalazioni (test).
var reports_poll_secs := REPORTS_POLL_SECS
## true se la finestra non si vede (stesso criterio di `Lobby`): niente polling delle segnalazioni.
var window_hidden: Callable = func() -> bool:
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED

var current_id := ""
var current_table_id := ""
var current_deck_id := ""
var _table_service: WeakRef = null

var _bar: ShellTopBar
var _main: VBoxContainer
var _content: Control
var _screen: Control = null
var _game: Control = null
var _game_kind := ""
var _game_arg := ""
var _menu: AccountMenu
var _about: AccountMenu.AboutDialog = null
var _picker: FileDialog = null
var _toasts: VBoxContainer
var _reports: Dictionary = {} # id -> unreadCount
var _reports_total := 0
var _reports_timer: Timer
var _socket: Node = null
var _reports_pending := false # un polling saltato a finestra nascosta, da fare al ritorno
var _picker_stale := false # una partita trovata è arrivata con la scelta del file aperta
var _game_notices: Dictionary = {} # matchId -> ShellToast, "Your game is starting" già mostrato


func _ready() -> void:
	set_process(false)
	session = _autoload(session, "Session")
	lobby = _autoload(lobby, "Lobby")
	matchmaking = _autoload(matchmaking, "Matchmaking")
	settings = _autoload(settings, "Settings")
	decks = _autoload(decks, "Decks")
	catalog = _autoload(catalog, "CardCatalog")
	draft = _autoload(draft, "Draft")
	ranked = _autoload(ranked, "RankedDraft")
	sfx = _autoload(sfx, "Sfx")
	if default_screens and not screen_factories.has("play"):
		screen_factories["play"] = _make_play
	if default_screens and not screen_factories.has("table"):
		screen_factories["table"] = _make_table
	if default_screens and not screen_factories.has("decks"):
		screen_factories["decks"] = _make_decks
	if default_screens and not screen_factories.has("deck"):
		screen_factories["deck"] = _make_deck
	if default_screens and not screen_factories.has("cube"):
		screen_factories["cube"] = _make_cube
	if default_screens and not screen_factories.has("limited"):
		screen_factories["limited"] = _make_limited
	_build()
	_bind_draft()
	_bind_ranked()
	if lobby != null and lobby.has_signal("figures_changed"):
		lobby.figures_changed.connect(_on_figures)
		_on_figures()
	if matchmaking != null and matchmaking.has_signal("match_found"):
		matchmaking.match_found.connect(_on_match_found)
	_socket = session.get("socket") if session != null else null
	if _socket != null and _socket.has_signal("message"):
		_socket.message.connect(_on_socket_message)
	_bar.set_username(_username())
	show_screen("play")
	_load_reports()


func _exit_tree() -> void:
	# La Shell esce (uscita dall'account, client da aggiornare): nessun elenco resta dichiarato.
	if lobby != null and is_instance_valid(lobby):
		lobby.set_interest([])
	# Pin e attività della coda appartengono all'utente che esce.
	FindMatchPanel.clear_caches()


func _autoload(v: Node, name: String) -> Node:
	if v != null:
		return v
	var n := get_node_or_null("/root/" + name)
	return n if n != self else null


func _username() -> String:
	if session == null:
		return ""
	var u: Variant = session.get("user")
	return str((u as Dictionary).get("username", "")) if u is Dictionary else ""


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := TextureRect.new()
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	grad.colors = PackedColorArray([BG_CENTER, BG_MID, BG])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.4)
	tex.fill_to = Vector2(1.05, 1.0)
	tex.width = 256
	tex.height = 144
	bg.texture = tex
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	_main = VBoxContainer.new()
	_main.set_anchors_preset(Control.PRESET_FULL_RECT)
	_main.add_theme_constant_override("separation", 0)
	add_child(_main)
	_bar = ShellTopBar.new()
	_main.add_child(_bar)
	_content = Control.new()
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.clip_contents = true
	_main.add_child(_content)
	_bar.navigate.connect(show_screen)
	_bar.social_pressed.connect(show_screen.bind("social"))
	_bar.reports_pressed.connect(show_screen.bind("reports"))
	_bar.account_pressed.connect(_toggle_menu)

	_toasts = VBoxContainer.new()
	_toasts.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toasts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toasts.offset_bottom = -28
	_toasts.add_theme_constant_override("separation", 8)
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toasts)

	_menu = AccountMenu.new()
	_menu.chosen.connect(_on_menu)
	_menu.sound_toggled.connect(_set_sound)
	_menu.visibility_changed.connect(func() -> void: _bar.set_account_open(_menu.visible))
	add_child(_menu)

	_reports_timer = Timer.new()
	_reports_timer.wait_time = reports_poll_secs
	_reports_timer.timeout.connect(_on_reports_timer)
	add_child(_reports_timer)


# --- schermate -----------------------------------------------------------------------------------

## Mostra la schermata `id`: una voce della barra (`ShellTopBar.NAV_IDS`) oppure "social",
## "reports", "profile", "settings", "devlog", "report".
func show_screen(id: String) -> void:
	if not TITLES.has(id) or id in ["table", "deck", "draft", "build", "cube"]:
		push_warning("Shell: schermata sconosciuta " + id)
		return
	var node: Control
	if screen_factories.has(id):
		node = screen_factories[id].call()
	else:
		node = _placeholder(id)
	_set_screen(id, node)


## Tavolo `table_id`: `screen_factories["table"].call(table_id, service)` (`TableLobbyScreen`,
## Task 15; senza voce un segnaposto). `service` è il `TableService` già dentro il tavolo (creato
## o raggiunto da Gioca, Task 14), fuori dall'albero; null se la vista deve aprirlo lei
## (`TableService.open`), per esempio da "Return" o dalla partita trovata. Il servizio vive con la
## schermata del tavolo: se la vista non lo adotta, la Shell lo mette sotto di lei; uscendo si
## libera (il tavolo resta sul server, come lasciare /lobby/ sul sito).
func open_table(table_id: String, service: Node = null) -> void:
	if table_id == "":
		return
	if _game != null:
		_close_game(false)
	if service != null and service.get_parent() != null:
		service.get_parent().remove_child(service)
	var node: Control
	if screen_factories.has("table"):
		node = screen_factories["table"].call(table_id, service)
	else:
		node = _placeholder("table")
		(node as PlaceholderScreen).action_pressed.connect(show_screen.bind("play"))
	if service != null and service.get_parent() == null:
		node.add_child(service)
	_set_screen("table", node)
	current_table_id = table_id
	if service == null and node.get("service") is Node:
		service = node.get("service")
	_table_service = weakref(service) if service != null else null


## `TableService` del tavolo aperto, se l'ha passato chi l'ha aperto (null altrimenti, o fuori dal
## tavolo).
func table_service() -> Node:
	if _table_service == null or current_id != "table":
		return null
	return _table_service.get_ref() as Node


## Editor del deck `deck_id`: `screen_factories["deck"].call(deck_id, return_to)` (`DeckEditor`;
## senza voce un segnaposto). `return_to` è la destinazione del ritorno, per esempio
## `{"kind": "table", "id": …}` da "Fix it in the editor" (la usa il Task 18).
func open_deck(deck_id: String, return_to: Dictionary = {}) -> void:
	if deck_id == "":
		return
	var node: Control
	if screen_factories.has("deck"):
		node = screen_factories["deck"].call(deck_id, return_to)
	else:
		node = _placeholder("deck")
	_set_screen("deck", node)
	current_deck_id = deck_id


# --- draft in background (fase 4) ---------------------------------------------------------------

## Schermata del draft in corso (sessione dell'autoload `Draft`).
func open_draft() -> void:
	var node: Control
	if screen_factories.has("draft"):
		node = screen_factories["draft"].call()
	else:
		var d := DraftScreen.new()
		d.draft = draft
		d.catalog = catalog
		d.shell = self
		node = d
	_set_screen("draft", node)


## Costruzione del deck limited del pool `{source: "draft"|"sealed", id}`.
func open_build(pool_ref: Dictionary) -> void:
	_build_source = str(pool_ref.get("source", ""))
	var node: Control
	if screen_factories.has("build"):
		node = screen_factories["build"].call(pool_ref)
	else:
		var b := LimitedBuildScreen.new()
		b.session = session
		b.draft_service = draft
		b.catalog = catalog
		b.settings = settings
		b.shell = self
		node = b
	_set_screen("build", node)
	if node.has_method("open"):
		node.open(pool_ref)


## "Open a draft" da un cube (solo client): tavolo Draft privato con la config ricordata e quel
## cube come fonte dei pacchetti, poi la schermata del tavolo. Con un draft in corso non crea
## nulla; una seconda chiamata mentre la prima è in corso non fa nulla.
func open_cube_draft(cube_id: String, cube_name: String) -> void:
	if _cube_draft_busy or cube_id == "":
		return
	if draft != null and draft.has_method("is_active") and draft.is_active():
		show_toast(tr("Finish or leave your current draft first."), tr("Rejoin"), open_draft)
		return
	_cube_draft_busy = true
	var svc: Node = make_table_service.call()
	add_child(svc)
	var cfg: Dictionary = TableMemory.config_for("draft", TableMemory.read(settings, "draft"))
	var ok: bool = await svc.create("draft", tr("%s draft") % cube_name, true, cfg)
	if not ok:
		_cube_draft_busy = false
		show_toast(str(svc.get("last_error")) if str(svc.get("last_error")) != "" else tr("Failed to open table"))
		svc.queue_free()
		return
	var src_ok: bool = await svc.update(LimitedCore.pack_source_body("cube", [], 3, false, cube_id))
	_cube_draft_busy = false
	var table_id := str(svc.table.id) if svc.get("table") != null else ""
	open_table(table_id, svc)
	if not src_ok:
		show_toast(str(svc.get("last_error")))


func _bind_draft() -> void:
	if draft == null:
		return
	for pair in [["pack_ready", _on_draft_pack], ["idle_warning", _on_draft_idle], ["completed", _on_draft_completed],
			["ended", _on_draft_message], ["seat_released", _on_draft_message]]:
		if draft.has_signal(pair[0]):
			draft.connect(pair[0], pair[1])


func _in_draft() -> bool:
	return current_id == "draft" and _game == null


func _on_draft_pack() -> void:
	if not _in_draft():
		show_toast(tr("Your next pack is ready"), tr("Rejoin"), open_draft)


func _on_draft_idle(seconds: int) -> void:
	if not _in_draft():
		show_toast(tr("Your pick is due in %d seconds") % seconds, tr("Rejoin"), open_draft)


func _on_draft_completed(ref: Dictionary) -> void:
	if str(ref.get("source", "")) == "run":
		_on_run_draft_completed()
		return
	if _in_draft() or current_id == "build":
		return
	# Sealed avviato dal tavolo aperto: la lobby apre da sé la costruzione.
	if str(ref.get("source", "")) == "sealed" and current_id == "table":
		return
	show_toast(tr("Draft complete"), tr("Build"), open_build.bind(ref), 10.0)


func _on_draft_message(message: String) -> void:
	if message != "" and not _in_draft():
		show_toast(message)


## Editor del cube `cube_id` (deck editor in modalità cube): `screen_factories["cube"]`.
func open_cube(cube_id: String) -> void:
	if cube_id == "":
		return
	var node: Control
	if screen_factories.has("cube"):
		node = screen_factories["cube"].call(cube_id)
	else:
		node = _placeholder("cube")
	_set_screen("cube", node)
	current_deck_id = cube_id


func current_screen() -> Control:
	return _screen


func top_bar() -> ShellTopBar:
	return _bar


func _make_play() -> Control:
	var p := PlayScreen.new()
	p.session = session
	p.lobby = lobby
	p.matchmaking = matchmaking
	p.settings = settings
	p.decks = decks
	p.catalog = catalog
	p.shell = self
	return p


func _make_limited() -> Control:
	var l := LimitedScreen.new()
	l.ranked = ranked
	l.lobby = lobby
	l.catalog = catalog
	l.settings = settings
	l.session = session
	l.shell = self
	l.make_table_service = make_table_service
	return l


func _make_decks() -> Control:
	var d := DeckListScreen.new()
	d.decks = decks
	d.cubes = _autoload(null, "Cubes")
	d.catalog = catalog
	d.settings = settings
	d.shell = self
	return d


func _make_deck(deck_id: String, return_to: Dictionary) -> Control:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.settings = settings
	e.shell = self
	e.open(deck_id, return_to)
	return e


## Editor del cube: il deck editor in modalità cube sul servizio `Cubes`.
func _make_cube(cube_id: String) -> Control:
	var e := DeckEditor.new()
	e.decks = _autoload(null, "Cubes")
	e.is_cube = true
	e.catalog = catalog
	e.settings = settings
	e.shell = self
	e.open(cube_id)
	return e


func _make_table(table_id: String, service: Node) -> Control:
	return TableLobbyScreen.create(table_id, service, self)


func _placeholder(id: String) -> PlaceholderScreen:
	var action := ""
	if id == "history":
		action = tr("Open a replay…")
	elif id == "table":
		action = tr("Back to tables")
	var p := PlaceholderScreen.new(tr(TITLES[id]), tr("Coming in a later update"), action)
	if id == "history":
		p.action_pressed.connect(_pick_replay)
	return p


func _set_screen(id: String, node: Control) -> void:
	# Prima il salvataggio (l'editor può leggere lo stato dei suoi popup), poi i popup.
	_call_before_leave()
	_close_popups()
	if _game != null:
		_close_game(false)
	_leave_screen()
	_screen = node
	current_id = id
	current_table_id = ""
	current_deck_id = ""
	node.set_anchors_preset(Control.PRESET_FULL_RECT)
	_content.add_child(node)
	_bar.set_active(nav_of(id))
	if node.has_signal("interest_changed"):
		node.interest_changed.connect(_on_screen_interest.bind(node))
	_declare_interest()
	_show_check_toast()


## Voce della barra accesa per la schermata `id`: draft e costruzione della run accendono
## "Limited", quelli casual "Play".
func nav_of(id: String) -> String:
	if id == "draft" and ranked != null and draft != null and ranked.has_method("is_run_draft") \
			and ranked.is_run_draft(str(draft.get("lobby_id"))):
		return "limited"
	if id == "build" and _build_source == "run":
		return "limited"
	return NAV_OF.get(id, id)


func _leave_screen() -> void:
	if _screen == null:
		return
	var old := _screen
	_screen = null
	if is_instance_valid(old):
		if old.get_parent() == _content:
			_content.remove_child(old)
		old.queue_free()


func _call_before_leave() -> void:
	if _screen != null and is_instance_valid(_screen) and _screen.has_method("before_leave"):
		_screen.before_leave()


func _on_screen_interest(node: Control) -> void:
	if node == _screen:
		_declare_interest()


func _declare_interest() -> void:
	if lobby == null:
		return
	var lists: Array = []
	if _game == null and _screen != null and _screen.has_method("interest_lists"):
		lists = _screen.interest_lists()
	lobby.set_interest(lists)


## Chiude ogni popup aperto nella Shell (menu dell'account, About, scelta del file, popup delle
## schermate): niente deve restare sopra un tavolo o una partita aperti all'improvviso.
func _close_popups() -> void:
	_bar.more_button().get_popup().hide()
	for w in find_children("*", "Window", true, false):
		if (w as Window).visible:
			(w as Window).hide()


# --- partita a tutto schermo ---------------------------------------------------------------------

func open_game(match_id: String) -> void:
	_open_game("match", match_id)


func open_spectate(match_id: String) -> void:
	_open_game("spectate", match_id)


func open_replay_file(path: String) -> void:
	_open_game("replay", path)


func game_open() -> bool:
	return _game != null


func game_screen() -> Control:
	return _game


func _open_game(kind: String, arg: String) -> void:
	if arg == "":
		return
	if _game != null:
		if kind == _game_kind and arg == _game_arg:
			return
		_close_game(false)
	# Come `_set_screen`: prima il salvataggio (l'editor può leggere lo stato dei suoi popup), poi
	# i popup.
	_call_before_leave()
	_close_popups()
	# L'avviso "Your game is starting" di questa partita non serve più sopra la partita.
	var notice: Variant = _game_notices.get(arg)
	if kind == "match" and is_instance_valid(notice) and notice is ShellToast:
		(notice as ShellToast).dismiss()
	var g: Control = make_game.call()
	if kind == "match" and "ranked_run" in g and (_run_matches.has(arg) or (ranked != null and ranked.has_method("is_run_match") and ranked.is_run_match(arg))):
		_run_matches[arg] = true
		g.ranked_run = true
	_game = g
	_game_kind = kind
	_game_arg = arg
	g.closed.connect(_on_game_closed.bind(g))
	g.set_anchors_preset(Control.PRESET_FULL_RECT)
	_main.visible = false
	add_child(g)
	move_child(g, _toasts.get_index())
	_declare_interest()
	_show_check_toast()
	match kind:
		"match":
			g.open_match(arg)
		"spectate":
			g.open_spectate(arg)
		"replay":
			if not g.open_replay_file(arg):
				_close_game(true)
				show_toast(tr("The replay file is damaged."))


func _on_game_closed(g: Control) -> void:
	if g == _game:
		_close_game(true)


## Toglie la GameScreen. Con `restore` si torna alla schermata di prima; solo dopo la partita del
## tavolo (`match` sopra "table", la partita di quel tavolo) si va a Gioca, perché a partita finita
## il tavolo non esiste più. Dopo un replay, uno spettatore o un'altra partita il tavolo resta.
func _close_game(restore: bool) -> void:
	var g := _game
	if g == null:
		return
	var kind := _game_kind
	var arg := _game_arg
	_game = null
	_game_kind = ""
	_game_arg = ""
	if g.get_parent() == self:
		remove_child(g)
	g.queue_free()
	_main.visible = true
	if not restore:
		return
	if kind == "match" and _run_matches.has(arg):
		show_screen("limited")
	elif current_id == "table" and kind == "match" and _is_table_match(arg):
		show_screen("play")
	else:
		_declare_interest()


## true se `match_id` è la partita del tavolo aperto. Un tavolo che non sa dirlo (segnaposto) vale
## come la sua partita; uno senza partita avviata resta dov'è.
func _is_table_match(match_id: String) -> bool:
	if _screen == null or not is_instance_valid(_screen) or not _screen.has_method("match_id"):
		return true
	return str(_screen.match_id()) == match_id


func _on_match_found(found: Dictionary) -> void:
	var id := str(found.get("lobby_id", ""))
	if id == "":
		return
	_picker_stale = true
	if _game != null and _game_kind != "replay":
		# Senza scadenza: Matchmaking non lo annuncia di nuovo.
		show_toast(tr("Opponent found"), tr("Open"), open_table.bind(id), 0.0)
		return
	open_table(id)


func _on_socket_message(type: String, payload: Dictionary) -> void:
	match type:
		"MATCH_STATUS":
			_on_match_status(payload)
		"CASE_THREAD_MESSAGE":
			_apply_case(payload.get("case"))


## "Your game is starting" (`lk` del sito): ogni `matchId` una volta, mai con `deck_submit`, non
## per la partita già aperta. "Open" solo per i formati con il link del sito.
func _on_match_status(p: Dictionary) -> void:
	var id := str(p.get("matchId", ""))
	if id == "" or str(p.get("status", "")) == "deck_submit" or _game_notices.has(id):
		return
	if _game != null and _game_kind == "match" and _game_arg == id:
		return
	var fmt: Variant = p.get("format")
	if fmt == null or str(fmt) in GAME_LINK_FORMATS:
		_game_notices[id] = show_toast(tr("Your game is starting"), tr("Open"), open_game.bind(id), 15.0)
	else:
		_game_notices[id] = show_toast(tr("Your game is starting"), "", Callable(), 15.0)


# --- draft classificato (progetto D) -------------------------------------------------------------

func _bind_ranked() -> void:
	if ranked == null:
		return
	for pair in [["ready_check", _on_ready_check], ["ready_check_ended", _on_ready_check_ended],
			["open_requested", _on_run_open_requested], ["notice", _on_ranked_notice], ["failed", _on_ranked_failed]]:
		if ranked.has_signal(pair[0]):
			ranked.connect(pair[0], pair[1])


## Conferma del pod o della partita (60 s): suono, attenzione del sistema a finestra senza fuoco,
## toast con "I’m ready" fuori dalla schermata Limited (o con una partita aperta sopra).
func _on_ready_check(check: Dictionary) -> void:
	if sfx != null and sfx.has_method("play"):
		sfx.play("your_priority")
	if window_unfocused.call():
		request_attention.call()
	_dismiss_check_toast()
	_open_check = check
	_show_check_toast()


func _on_ready_check_ended() -> void:
	_open_check = {}
	_dismiss_check_toast()


func _dismiss_check_toast() -> void:
	if _check_toast != null and is_instance_valid(_check_toast) and not _check_toast.is_dismissed():
		_check_toast.dismiss()
	_check_toast = null


## Secondi rimasti della conferma aperta (0 se nessuna o scaduta o già data).
func _check_left() -> float:
	if _open_check.is_empty() or _open_check.get("confirmed", false) == true:
		return 0.0
	var left: Variant = RankedCore.ms_until(str(_open_check.get("expiresAt", "")), int(Time.get_unix_time_from_system() * 1000.0))
	return float(left) / 1000.0 if left != null else 0.0


## Toast della conferma aperta, se serve e non c'è già: fuori da Limited o con una partita sopra.
## Si richiama uscendo da Limited, aprendo una partita, dopo un clic non andato a buon fine.
func _show_check_toast() -> void:
	if current_id == "limited" and _game == null:
		return
	if _check_toast != null and is_instance_valid(_check_toast) and not _check_toast.is_dismissed():
		return
	var secs := _check_left()
	if secs <= 0.0:
		return
	var text := tr("Your pod is ready") if str(_open_check.get("kind", "")) == "pod" else tr("Opponent found")
	_check_toast = show_toast(text, tr("I’m ready"), _on_check_toast_ready, maxf(1.0, secs))


func _on_check_toast_ready() -> void:
	_dismiss_check_toast()
	if ranked == null or not ranked.confirm():
		_show_check_toast()


## true se il client può portare l'utente al draft o alla partita della run senza chiudere nulla
## di suo (la via di mezzo scelta dall'utente): no con una partita o uno spettatore aperti, con un
## draft casual attivo, con una schermata che ha modifiche in sospeso (`blocks_takeover`).
func can_take_over() -> bool:
	if _game != null and _game_kind in ["match", "spectate"]:
		return false
	if draft != null and draft.has_method("is_active") and draft.is_active():
		var lid := str(draft.get("lobby_id"))
		if ranked == null or not ranked.has_method("is_run_draft") or not ranked.is_run_draft(lid):
			return false
	if _screen != null and is_instance_valid(_screen) and _screen.has_method("blocks_takeover") and _screen.blocks_takeover():
		return false
	return true


func _on_run_open_requested(what: String, id: String) -> void:
	match what:
		"draft":
			if can_take_over():
				open_run_draft(id)
			else:
				# La sessione parte comunque in background (avvisi dei pacchetti e dell'inattività),
				# se non c'è un draft casual attivo.
				if draft != null and draft.has_method("is_active") and not draft.is_active():
					draft.resume_from_lobby(id, true)
				show_toast(tr("Drafting now"), tr("Back to the draft"), open_run_draft.bind(id), 0.0)
		"match":
			if can_take_over():
				open_game(id)
			else:
				show_toast(tr("Your game is starting"), tr("Return to the match"), open_game.bind(id), 0.0)


## Draft della run: riprende la sessione sul tavolo del pod (se non è già quella) e la apre.
func open_run_draft(lobby_id: String) -> void:
	if draft == null or lobby_id == "":
		return
	if not (draft.has_method("is_active") and draft.is_active() and str(draft.get("lobby_id")) == lobby_id):
		var ok: bool = await draft.resume_from_lobby(lobby_id, true)
		if not ok:
			var e: Variant = draft.get("last_error")
			show_toast(str(e) if e is String and e != "" else tr("Failed to load draft"))
			return
	open_draft()


## Fine del draft della run: la costruzione (sorgente "run", con il banner) se si può, altrimenti
## un toast che resta.
func _on_run_draft_completed() -> void:
	var ref := {"source": "run", "banner": true}
	if _in_draft() or can_take_over():
		open_build(ref)
	else:
		show_toast(tr("Draft complete"), tr("Build"), open_build.bind(ref), 0.0)


func _on_ranked_notice(text: String) -> void:
	if text != "":
		show_toast(text)


func _on_ranked_failed(message: String) -> void:
	if message != "" and (current_id != "limited" or _game != null):
		show_toast(message)
	# Una conferma ancora aperta (per esempio "I’m ready" non riuscito): il toast torna.
	_show_check_toast()


# --- replay, menu dell'account, About ------------------------------------------------------------

func _pick_replay() -> void:
	if _picker == null:
		_picker = FileDialog.new()
		_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_picker.access = FileDialog.ACCESS_FILESYSTEM
		_picker.filters = PackedStringArray(["*.esreplay ; " + tr("Endstep replay")])
		_picker.title = tr("Open a replay")
		_picker.ok_button_text = tr("Open")
		_picker.cancel_button_text = tr("Cancel")
		_picker.file_selected.connect(_on_replay_picked)
		add_child(_picker)
	_picker_stale = false
	_picker.use_native_dialog = native_dialogs
	_picker.popup_centered_ratio(0.6)


## Il dialogo nativo può restare aperto dopo `hide()`: un file scelto dopo una partita trovata
## non apre il replay sopra il tavolo.
func _on_replay_picked(path: String) -> void:
	if _picker_stale:
		Log.info("shell: replay scelto dopo una partita trovata, ignorato")
		return
	open_replay_file(path)


func replay_picker() -> FileDialog:
	return _picker


func account_menu() -> AccountMenu:
	return _menu


func about_dialog() -> Window:
	return _about


func _toggle_menu() -> void:
	if _menu.visible:
		_menu.hide()
		return
	var on := true
	if settings != null:
		on = bool(settings.get_value("sound", "enabled"))
	_menu.open_below(_bar.account_button().get_global_rect(), _username(), on)


func _on_menu(id: String) -> void:
	match id:
		"profile", "settings", "devlog", "report":
			show_screen(id)
		"replay":
			_pick_replay()
		"about":
			_show_about()
		"signout":
			if session != null and session.has_method("logout"):
				session.logout()


func _show_about() -> void:
	if _about == null:
		_about = AccountMenu.AboutDialog.new()
		_about.open_url_requested.connect(func(u: String) -> void: open_url.call(u))
		add_child(_about)
	_about.reset_size()
	_about.popup_centered()


## Interruttore "Sound" (tutto il suono), con i toast del sito.
func _set_sound(on: bool) -> void:
	if settings != null:
		settings.set_value("sound", "enabled", on)
	show_toast(tr("Sound on.") if on else tr("Sound off. Levels are in Settings."))


# --- toast ---------------------------------------------------------------------------------------

func show_toast(text: String, action_label: String = "", action: Callable = Callable(), secs: float = 5.0) -> ShellToast:
	var t := ShellToast.new(text, action_label, action, secs)
	_toasts.add_child(t)
	# Oltre 4 si toglie il più vecchio che scade da solo; quelli senza scadenza restano.
	var live := toasts().filter(func(x: ShellToast) -> bool: return not x.is_persistent())
	var extra := toasts().size() - 4
	while extra > 0 and not live.is_empty():
		live.pop_front().dismiss()
		extra -= 1
	return t


## Toast visibili, dal più vecchio.
func toasts() -> Array[ShellToast]:
	var out: Array[ShellToast] = []
	for c in _toasts.get_children():
		if c is ShellToast and not c.is_dismissed():
			out.append(c)
	return out


# --- contatore e segnalazioni --------------------------------------------------------------------

func _on_figures() -> void:
	_bar.set_figures(int(lobby.get("online")), int(lobby.get("matches_in_progress")))


func _on_reports_timer() -> void:
	if window_hidden.call():
		_reports_pending = true # il sito non rilegge in background: si rilegge al ritorno
		set_process(true)
		return
	_load_reports()


func _process(_dt: float) -> void:
	if not _reports_pending:
		set_process(false)
		return
	if not window_hidden.call():
		_reports_pending = false
		set_process(false)
		_load_reports()


## U19: `GET /api/me/reports` all'apertura; poi ogni 5 min solo se ci sono segnalazioni, mai a
## finestra nascosta (il polling saltato si fa al ritorno).
func _load_reports() -> void:
	var a: ApiClient = session.get("api") if session != null else null
	if a == null:
		return
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, REPORTS_PATH)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if not r.ok or not (r.data is Dictionary):
		Log.warn("shell: segnalazioni non lette (HTTP %d, %s)" % [r.status, r.error])
		return
	_reports.clear()
	var list: Variant = r.data.get("reports")
	if list is Array:
		for e in list:
			if e is Dictionary and str(e.get("id", "")) != "":
				_reports[str(e["id"])] = Card.to_int(e.get("unreadCount"))
	_reports_total = maxi(0, Card.to_int(r.data.get("unreadTotal")))
	_bar.set_reports(_reports_total)
	if _reports.is_empty():
		_reports_timer.stop()
	elif _reports_timer.is_stopped():
		_reports_timer.start()


## `CASE_THREAD_MESSAGE`: aggiorna la voce come il sito (`ba` di main); senza voce si rilegge.
func _apply_case(c: Variant) -> void:
	if not (c is Dictionary) or str(c.get("id", "")) == "":
		_load_reports()
		return
	var id := str(c["id"])
	var unread := Card.to_int(c.get("unreadCount"))
	_reports_total = maxi(0, _reports_total - int(_reports.get(id, 0)) + unread)
	_reports[id] = unread
	_bar.set_reports(_reports_total)
	if _reports_timer.is_stopped():
		_reports_timer.start()
