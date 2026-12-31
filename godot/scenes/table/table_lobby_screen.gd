class_name TableLobbyScreen
extends Control
## Lobby del tavolo (sito: TableView). Tutte le operazioni passano dal
## `TableService` del tavolo, che la schermata adotta come figlio (vive e muore con lei: il tavolo
## resta sul server, come lasciare /lobby/ sul sito).
##
## - **Intestazione**: "‹ Back to tables", nome (l'host lo rinomina; "Practice" contro il bot,
##   come il sito), riga con gioco, formato, partite e lo stato dei "pronti"; "Who can find this
##   table" (Private/Friends/Public, l'host la cambia); codice e "Copy invite link" (non contro il
##   bot), "Link copied" per 2 s.
## - **Posti** (`TableSeatRow`): giocatori con Host/You, stato (Ready, Not ready, Choosing a deck);
##   nel proprio posto il deck con la scelta fra i soli deck adatti al tavolo
##   (`Formats.deck_fits_table`) e, se non è legale, "Not legal in … · N issues" con
##   "Fix it in the editor" (`Shell.open_deck`). Il bot del tavolo vsBot non è un posto: riga
##   propria (Forge AI con profilo e deck, oppure Auto-pilot che "Mirrors your deck"). Per l'host
##   "Add a bot", "Remove the bot" e "Remove from table".
## - **Opzioni** (`TableOptions`) e **chat** "Table talk" (`TableChat`).
## - **Barra**: elenco dei problemi del deck (Review Focus 5), "Leave seat" (chi non è host) o
##   "Close table" (host, con conferma se ci sono altri giocatori), e l'azione del sito (`mn`):
##   "Begin the duel"/"Begin the pod", oppure "Choose your deck", "Choose a legal deck", oppure lo
##   stato ("Waiting for an opponent", "You're in", …). Ogni giocatore seduto preme Begin (il
##   server avvia quando tutti sono pronti, `launch` 202); con `readyDeadlineAt` (tavoli abbinati
##   dalla coda) il conto alla rovescia "Press Begin within m:ss".
##
## Uscite (Review Focus 5, mai una schermata vuota né un'attesa infinita):
## - `closed(reason)`: si torna a Gioca con il motivo in un toast (nessun toast se vuoto, per
##   esempio dopo "Leave seat"); con una partita aperta sopra non si fa nulla (la Shell torna a
##   Gioca a partita finita);
## - `open` fallito (tavolo aperto per id): Gioca con il messaggio del server;
## - `readyDeadlineAt` passata: Begin si spegne a 0:00; il server chiude il tavolo (`LOBBY_CLOSED`),
##   e il polling di riserva del servizio resta;
## - `match_started`: la partita si apre (`Shell.open_game`) solo per freeplay, constructed,
##   commander o formato assente, come il sito; draft e sealed (fase 4) danno un toast.
## La config del tavolo si ricorda per il tipo (`TableMemory`) quando il `launch` dell'host
## restituisce la partita (`Fe` del sito).
##
## Legalità (`nn` del sito): appena il deck è scelto, per il formato del tavolo (non draft, sealed,
## casual, Momir Basic, Forgetful Fish) si carica il deck completo (`Decks.fetch`) e lo si
## controlla con `DeckLegality`; un verdetto negativo dà "Not legal in {format} · N issues" e
## "Choose a legal deck" prima di Begin. Tavoli abbinati dalla coda (`blindPairing`): niente
## visibilità, codice né invito, e l'host non cambia nulla (come il sito).
##
## `before_leave()` non tocca il tavolo (la Shell la chiama anche due volte): uscire dal tavolo è
## solo "Leave seat" o "Close table".

const BLUE := Color("#5fb4ff")
const COPIED_SECS := 2.0
const DECKS_STALE_SECS := 30.0
## Formati che aprono la partita (TableView: `/game/`); gli altri vanno a draft o sealed (fase 4).
const GAME_FORMATS := ["constructed", "commander", "freeplay"]
const VISIBILITY := [["private", "Private", "Only people with the invite link"],
	["friends", "Friends", "Your friends see it in the tables list"],
	["public", "Public", "Everyone sees it in the tables list"]]
## Profili di Forge AI (`An` del sito): valore, nome, descrizione.
## Partita avviata da questo tavolo (`match_started`).
var _match_id := ""

const AI_PROFILES := [["Default", "Balanced", "Balanced play"],
	["Cautious", "Cautious", "Prefers defence and card advantage"],
	["Reckless", "Reckless", "Aggressive; attacks often"],
	["Experimental", "Experimental", "Unpredictable"]]

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `show_screen`, `show_toast`,
## `open_game`, `open_deck`, `game_open`, `current_screen`.
var session: Node = null
var decks: Node = null
var settings: Node = null
var catalog: Node = null
var shell: Node = null
## Orologio in secondi epoch (scadenze).
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()
var clipboard_set: Callable = func(t: String) -> void: DisplayServer.clipboard_set(t)
## Tavolo da aprire con `TableService.open` all'ingresso (la Shell senza servizio).
var open_id := ""

var service: TableService = null
## Sessione del draft (autoload `Draft`); iniettabile.
var draft: Node = null
var _limited_starting := false
var _limited_data := false
## Legalità del deck per il formato del tavolo (`DeckLegality`, cache di 60 s); iniettabile.
var legality: Node = null

var _built := false
var _loading: Label
var _body: Control
var _back: Button
var _title: Label
var _rename: Button
var _name_edit: LineEdit
var _sub: RichTextLabel
var _vis_box: VBoxContainer
var _vis: Dictionary = {} # valore -> Button
var _vis_note: Label
var _invite_box: VBoxContainer
var _code: Label
var _copy: Button
var _seats_meta: Label
var _add_bot: Button
var _seat_list: VBoxContainer
var _opts_meta: Label
var _options: TableOptions
var _chat: TableChat
var _issues: PanelContainer
var _issues_title: Label
var _issues_list: GridContainer
var _fix: Button
var _error: Label
var _bar_spacer: Control
var _leave: Button
var _close: Button
var _begin: Button
var _status: Label
var _countdown: Label
var _picker: DeckPicker
var _ai_menu: PopupMenu
var _confirm: ConfirmationDialog
var _ticker: Timer

var _pick_target := "" # "yours" | "shared" | "ai" | "bot:<id>"
var _confirm_action: Callable = Callable()
var _launching := false
var _leaving := false
var _copied_until := 0.0
var _copy_error := ""
## Verdetto di validate-deck del proprio deck per il formato del tavolo (`nn` del sito):
## `{key, legal (true|false|null), issues}`; `key` = deck|formatId|updatedAt.
var _legality: Dictionary = {}
## Deck proprio segnato non legale dall'ultimo `launch` rifiutato (finché non cambia).
var _illegal_deck := ""
var _issues_hidden := false
var _seat_rows: Array[TableSeatRow] = []
var _game_notices: Dictionary = {}
var _bound_service: TableService = null


## La schermata per la Shell (`screen_factories["table"]`): con `service` null crea un
## `TableService` che apre `table_id` all'ingresso.
static func create(table_id: String, service: Node, sh: Node) -> TableLobbyScreen:
	var s := TableLobbyScreen.new()
	s.shell = sh
	if sh != null:
		s.session = sh.get("session")
		s.decks = sh.get("decks")
		s.settings = sh.get("settings")
		s.catalog = sh.get("catalog")
	var svc := service as TableService
	if svc == null:
		svc = TableService.new()
		svc.session = s.session
		s.open_id = table_id
	s.bind(svc)
	return s


## Lega la schermata al servizio del tavolo e lo adotta come figlio.
func bind(svc: TableService) -> void:
	if _bound_service != null or svc == null:
		return
	service = svc
	_bound_service = svc
	if svc.get_parent() == null:
		add_child(svc)
	svc.table_changed.connect(func(_t: TableInfo) -> void: _render())
	svc.closed.connect(_on_closed)
	svc.match_started.connect(_on_match_started)
	svc.launch_waiting.connect(func(_w: Array) -> void: _render())
	svc.draft_started.connect(_on_draft_started)
	svc.sealed_started.connect(_on_sealed_started)
	if _built:
		_chat.bind(svc)
		_render()


func _ready() -> void:
	session = _autoload(session, "Session")
	decks = _autoload(decks, "Decks")
	settings = _autoload(settings, "Settings")
	catalog = _autoload(catalog, "CardCatalog")
	draft = _autoload(draft, "Draft")
	_build()
	if service != null:
		_chat.bind(service)
	if decks != null and decks.has_signal("list_changed"):
		decks.list_changed.connect(_render)
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(func(_n: String, sz: String) -> void:
			if sz == "artCrop":
				_render())
	if decks != null and decks.has_method("load_list"):
		var age: float = decks.list_age() if decks.has_method("list_age") else INF
		if age > DECKS_STALE_SECS:
			decks.load_list()
	_render()
	if service == null:
		return
	if open_id != "" and service.table == null:
		_open()
	elif service.table != null and service.table.status == "playing" and service.table.match_id != "":
		# Partita già avviata prima di arrivare qui: il segnale è partito senza di noi.
		_on_match_started.call_deferred(service.table.match_id)


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


func _open() -> void:
	var ok: bool = await service.open(open_id)
	if not is_inside_tree() or service.is_closed:
		return
	if not ok:
		var err := service.last_error if service.last_error != "" else tr("Couldn't load the table")
		_back_to_play(err)


## Contratto della Shell: niente da salvare e nessuna uscita dal tavolo. Idempotente.
func before_leave() -> void:
	for w in [_picker, _ai_menu, _confirm]:
		if w != null and w.visible:
			w.hide()


# --- costruzione --------------------------------------------------------------------------------

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading = Label.new()
	_loading.text = tr("Loading the table…")
	_loading.set_anchors_preset(Control.PRESET_CENTER)
	_loading.add_theme_font_size_override("font_size", 15)
	_loading.add_theme_color_override("font_color", PlayScreen.DIM)
	add_child(_loading)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)
	_body = margin
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	margin.add_child(col)
	col.add_child(_build_head())
	var mid := HBoxContainer.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 18)
	col.add_child(mid)
	var seats := _build_seats()
	seats.size_flags_stretch_ratio = 1.35
	mid.add_child(seats)
	var opts := _build_options()
	opts.size_flags_stretch_ratio = 1.0
	mid.add_child(opts)
	col.add_child(_build_bar())

	_picker = DeckPicker.new()
	_picker.catalog = catalog
	_picker.picked.connect(_on_deck_picked)
	add_child(_picker)
	_ai_menu = PopupMenu.new()
	_ai_menu.add_theme_font_size_override("font_size", 13)
	_ai_menu.id_pressed.connect(_on_ai_menu)
	add_child(_ai_menu)
	_confirm = ConfirmationDialog.new()
	_confirm.confirmed.connect(func() -> void:
		var a := _confirm_action
		_confirm_action = Callable()
		if a.is_valid():
			a.call())
	_confirm.get_label().add_theme_font_size_override("font_size", 14)
	add_child(_confirm)
	_ticker = Timer.new()
	_ticker.wait_time = 1.0
	_ticker.timeout.connect(tick)
	add_child(_ticker)
	_ticker.start()
	_built = true


func _panel(radius: int = 12) -> StyleBoxFlat:
	var sb := PlayScreen.panel_style()
	sb.set_corner_radius_all(radius)
	return sb


func _build_head() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.03, 0.024, 0.92)
	sb.border_color = PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	p.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	p.add_child(row)
	_back = Button.new()
	_back.text = "‹ " + tr("Back to tables")
	_back.flat = true
	_back.focus_mode = Control.FOCUS_NONE
	_back.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_back.add_theme_font_override("font", PlayScreen.inter(600))
	_back.add_theme_font_size_override("font_size", 13)
	_back.add_theme_color_override("font_color", PlayScreen.DIM)
	_back.add_theme_color_override("font_hover_color", PlayScreen.INK)
	_back.pressed.connect(func() -> void:
		if shell != null:
			shell.show_screen("play"))
	row.add_child(_back)

	var name_col := VBoxContainer.new()
	name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_col.add_theme_constant_override("separation", 2)
	name_col.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(name_col)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	name_col.add_child(name_row)
	_title = Label.new()
	_title.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_title.add_theme_font_size_override("font_size", 21)
	_title.add_theme_color_override("font_color", PlayScreen.INK)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.clip_text = true
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(_title)
	_name_edit = LineEdit.new()
	_name_edit.max_length = 64
	_name_edit.visible = false
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 16)
	_name_edit.text_submitted.connect(func(_t: String) -> void: submit_rename())
	_name_edit.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and (e as InputEventKey).keycode == KEY_ESCAPE:
			_end_rename())
	_name_edit.focus_exited.connect(func() -> void:
		if _name_edit.visible:
			submit_rename())
	name_row.add_child(_name_edit)
	_rename = PlayScreen.ghost_button("✎ " + tr("Rename"), 12, Vector2(9, 2))
	_rename.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_rename.pressed.connect(start_rename)
	name_row.add_child(_rename)
	_sub = RichTextLabel.new()
	_sub.bbcode_enabled = true
	_sub.fit_content = true
	_sub.scroll_active = false
	_sub.autowrap_mode = TextServer.AUTOWRAP_OFF
	_sub.add_theme_font_size_override("normal_font_size", 13)
	_sub.add_theme_color_override("default_color", PlayScreen.DIM)
	name_col.add_child(_sub)

	_vis_box = VBoxContainer.new()
	_vis_box.add_theme_constant_override("separation", 4)
	_vis_box.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(_vis_box)
	_vis_box.add_child(_caps(tr("Who can find this table")))
	var seg := HBoxContainer.new()
	seg.add_theme_constant_override("separation", 0)
	_vis_box.add_child(seg)
	for i in VISIBILITY.size():
		var v: Array = VISIBILITY[i]
		var b := _seg_button(tr(v[1]), i, VISIBILITY.size())
		b.pressed.connect(_on_visibility.bind(v[0]))
		seg.add_child(b)
		_vis[v[0]] = b
	_vis_note = Label.new()
	_vis_note.add_theme_font_size_override("font_size", 12)
	_vis_note.add_theme_color_override("font_color", PlayScreen.DIM)
	_vis_box.add_child(_vis_note)

	_invite_box = VBoxContainer.new()
	_invite_box.add_theme_constant_override("separation", 4)
	_invite_box.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(_invite_box)
	_invite_box.add_child(_caps(tr("Invite")))
	var pill := PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(0, 0, 0, 0.45)
	psb.border_color = PlayScreen.LINE
	psb.set_border_width_all(1)
	psb.set_corner_radius_all(999)
	psb.content_margin_left = 12
	psb.content_margin_right = 4
	psb.content_margin_top = 3
	psb.content_margin_bottom = 3
	pill.add_theme_stylebox_override("panel", psb)
	_invite_box.add_child(pill)
	var irow := HBoxContainer.new()
	irow.add_theme_constant_override("separation", 10)
	pill.add_child(irow)
	_code = Label.new()
	_code.add_theme_font_override("font", SystemFont.new())
	(_code.get_theme_font("font") as SystemFont).font_names = PackedStringArray(["monospace"])
	_code.add_theme_font_size_override("font_size", 13)
	_code.add_theme_color_override("font_color", PlayScreen.INK)
	_code.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	irow.add_child(_code)
	_copy = PlayScreen.ghost_button(tr("Copy invite link"), 12, Vector2(12, 4))
	_copy.pressed.connect(copy_invite)
	irow.add_child(_copy)
	return p


func _caps(t: String) -> Label:
	var l := Label.new()
	l.text = t.to_upper()
	l.add_theme_font_override("font", PlayScreen.inter(600))
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", PlayScreen.DIM)
	return l


func _seg_button(text: String, i: int, n: int) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 12)
	b.add_theme_color_override("font_color", PlayScreen.DIM)
	b.add_theme_color_override("font_hover_color", PlayScreen.INK)
	b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD2)
	b.add_theme_color_override("font_hover_pressed_color", PlayScreen.GOLD2)
	b.add_theme_color_override("font_disabled_color", PlayScreen.DIM)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(PlayScreen.GOLD, 0.2) if st in ["pressed", "hover_pressed"] else Color(0, 0, 0, 0.3)
		sb.border_color = PlayScreen.LINE
		sb.set_border_width_all(1)
		sb.corner_radius_top_left = 999 if i == 0 else 0
		sb.corner_radius_bottom_left = 999 if i == 0 else 0
		sb.corner_radius_top_right = 999 if i == n - 1 else 0
		sb.corner_radius_bottom_right = 999 if i == n - 1 else 0
		sb.content_margin_left = 13
		sb.content_margin_right = 13
		sb.content_margin_top = 4
		sb.content_margin_bottom = 4
		b.add_theme_stylebox_override(st, sb)
		if st == "pressed":
			b.set_meta("on_style", sb)
		elif st == "disabled":
			b.set_meta("off_style", sb)
	return b


## In sola lettura la scelta attuale resta evidenziata (lo stile "disabled" non ha lo stato premuto).
static func _seg_readonly(b: Button) -> void:
	var on := b.button_pressed
	b.add_theme_stylebox_override("disabled", b.get_meta("on_style") if on else b.get_meta("off_style"))
	b.add_theme_color_override("font_disabled_color", PlayScreen.GOLD2 if on else PlayScreen.DIM)


func _phead(title: String) -> Array:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	var t := Label.new()
	t.text = title.to_upper()
	t.add_theme_font_override("font", PlayScreen.cinzel(700, 2))
	t.add_theme_font_size_override("font_size", 15)
	t.add_theme_color_override("font_color", PlayScreen.INK)
	head.add_child(t)
	var meta := Label.new()
	meta.add_theme_font_size_override("font_size", 12)
	meta.add_theme_color_override("font_color", PlayScreen.DIM)
	meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(meta)
	return [head, meta]


func _build_seats() -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := _panel()
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	p.add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	p.add_child(col)
	var h := _phead(tr("Seats"))
	col.add_child(h[0])
	_seats_meta = h[1]
	_add_bot = PlayScreen.ghost_button(tr("Add a bot"), 12, Vector2(12, 4))
	_add_bot.pressed.connect(_on_add_bot)
	(h[0] as HBoxContainer).add_child(_add_bot)
	var line := HSeparator.new()
	line.add_theme_stylebox_override("separator", _line_style())
	col.add_child(line)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(scroll)
	_seat_list = VBoxContainer.new()
	_seat_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seat_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_seat_list)
	return p


func _line_style() -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = PlayScreen.LINE
	l.thickness = 1
	return l


func _build_options() -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := _panel()
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	p.add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	p.add_child(col)
	var h := _phead(tr("Table"))
	col.add_child(h[0])
	_opts_meta = h[1]
	_opts_meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var line := HSeparator.new()
	line.add_theme_stylebox_override("separator", _line_style())
	col.add_child(line)
	_options = TableOptions.new()
	_options.change_requested.connect(_on_option)
	_options.cubes_requested.connect(_on_cubes_requested)
	_options.game_requested.connect(_on_game_requested)
	col.add_child(_options)
	_chat = TableChat.new()
	_chat.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_chat)
	return p


func _build_bar() -> HBoxContainer:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 14)
	_issues = PanelContainer.new()
	_issues.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.35, 0.08, 0.055, 0.35)
	sb.border_color = Color(PlayScreen.RED, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 14
	sb.content_margin_right = 10
	sb.content_margin_top = 7
	sb.content_margin_bottom = 8
	_issues.add_theme_stylebox_override("panel", sb)
	bar.add_child(_issues)
	var irow := HBoxContainer.new()
	irow.add_theme_constant_override("separation", 12)
	_issues.add_child(irow)
	var icol := VBoxContainer.new()
	icol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	icol.add_theme_constant_override("separation", 3)
	irow.add_child(icol)
	_issues_title = Label.new()
	_issues_title.add_theme_font_override("font", PlayScreen.inter(700))
	_issues_title.add_theme_font_size_override("font_size", 13)
	_issues_title.add_theme_color_override("font_color", Color("#ffb3a8"))
	icol.add_child(_issues_title)
	_issues_list = GridContainer.new()
	_issues_list.columns = 2
	_issues_list.add_theme_constant_override("h_separation", 24)
	_issues_list.add_theme_constant_override("v_separation", 1)
	icol.add_child(_issues_list)
	_fix = PlayScreen.ghost_button(tr("Fix it in the editor"), 12, Vector2(12, 5))
	_fix.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_fix.pressed.connect(fix_deck)
	irow.add_child(_fix)

	_error = Label.new()
	_error.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error.max_lines_visible = 3
	_error.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_error.add_theme_font_size_override("font_size", 13)
	_error.add_theme_color_override("font_color", PlayScreen.RED)
	bar.add_child(_error)
	_bar_spacer = Control.new()
	_bar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_bar_spacer)

	_leave = PlayScreen.ghost_button(tr("Leave seat"), 14, Vector2(18, 8))
	_leave.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_leave.pressed.connect(leave_seat)
	bar.add_child(_leave)
	_close = PlayScreen.ghost_button(tr("Close table"), 14, Vector2(18, 8))
	_close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close.pressed.connect(close_table)
	bar.add_child(_close)

	var go := VBoxContainer.new()
	go.add_theme_constant_override("separation", 3)
	go.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_child(go)
	_begin = PlayScreen.gold_button("", 17, Vector2(30, 10))
	_begin.pressed.connect(_on_begin)
	go.add_child(_begin)
	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status.add_theme_font_override("font", PlayScreen.inter(600))
	_status.add_theme_font_size_override("font_size", 14)
	_status.add_theme_color_override("font_color", PlayScreen.DIM)
	go.add_child(_status)
	_countdown = Label.new()
	_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_countdown.add_theme_font_size_override("font_size", 12)
	_countdown.add_theme_color_override("font_color", PlayScreen.DIM)
	go.add_child(_countdown)
	return bar


# --- stato del tavolo (come TableView) ----------------------------------------------------------

func _me() -> String:
	var u: Variant = session.get("user") if session != null else null
	return str((u as Dictionary).get("id", "")) if u is Dictionary else ""


func _table() -> TableInfo:
	return service.table if service != null else null


func is_host() -> bool:
	var t := _table()
	return t != null and t.is_host(_me())


func _humans() -> Array[SeatInfo]:
	var out: Array[SeatInfo] = []
	var t := _table()
	if t == null:
		return out
	for s in t.seats:
		if not s.is_bot:
			out.append(s)
	out.sort_custom(func(a: SeatInfo, b: SeatInfo) -> bool: return a.index < b.index)
	return out


## Fatti del tavolo (`un` di TableView), solo tavoli non draft (fase 3).
func facts() -> Dictionary:
	var t := _table()
	var c := t.config
	var vs_bot: bool = c.get("vsBot") == true
	var pod := int(c["podSize"]) if (c.get("podSize") is int or c.get("podSize") is float) else 2
	var max_players := 2 if vs_bot else pod
	var ffa: bool = not vs_bot and max_players > 2
	var bots: Array = []
	if ffa and c.get("botSeats") is Array:
		bots = c["botSeats"].filter(func(b: Variant) -> bool: return b is Dictionary)
	var seated := _humans().size() + bots.size()
	var game := TableOptions.game_of(t)
	return {"bucket": TableMemory.bucket_of(str(c.get("format", "")) if c.get("format") is String else ""),
		"format_id": str(c["formatId"]) if c.get("formatId") is String else Formats.CASUAL,
		"game": game, "vs_bot": vs_bot, "ffa": ffa, "max": max_players, "bots": bots,
		"seated": seated, "open": 0 if vs_bot else maxi(0, max_players - seated),
		"deck_free": game == "momir", "shared": game == "fish", "locked": t.status != "waiting",
		"ranked": c.get("ranked") == true, "blind": t.raw.get("blindPairing") == true}


func my_deck_id() -> String:
	var t := _table()
	if t == null:
		return ""
	for s in t.seats:
		if not s.is_bot and s.user_id == _me():
			return s.deck_id
	return ""


func _deck(id: String) -> Deck:
	if id == "" or decks == null:
		return null
	var list: Variant = decks.get("decks")
	if list is Array:
		for d in list:
			if d is Deck and d.id == id:
				return d
	return null


func _deck_name(id: String) -> String:
	var d := _deck(id)
	return d.name if d != null else ""


func _my_deck_legal() -> bool:
	var id := my_deck_id()
	if id == "":
		return true
	if id == _illegal_deck:
		return false
	return not (_legality.get("key") == _legality_key() and _legality.get("legal") == false)


## Formato del tavolo controllato prima di Begin (`en` del sito): non draft, sealed, casual,
## Momir Basic, Forgetful Fish.
static func checks_legality(bucket: String, format_id: String) -> bool:
	return not bucket in ["draft", "sealed"] and not format_id in [Formats.CASUAL, "momir-basic",
		"forgetful-fish", ""]


func _legality_key() -> String:
	var t := _table()
	var id := my_deck_id()
	if t == null or id == "":
		return ""
	var f := facts()
	if not checks_legality(f["bucket"], f["format_id"]):
		return ""
	var d := _deck(id)
	return "%s|%s|%s" % [id, f["format_id"], d.updated_at if d != null else ""]


## Fa partire il controllo del deck scelto per il formato del tavolo quando cambia deck, formato
## o versione del deck (come la chiave della query `deckLegality` del sito).
func _check_legality() -> void:
	var key := _legality_key()
	if key == "" or _legality.get("key") == key or decks == null or not decks.has_method("fetch"):
		if key == "":
			_legality = {}
		return
	_legality = {"key": key, "legal": null, "issues": []}
	var fid: String = facts()["format_id"]
	var deck: Deck = await decks.fetch(my_deck_id())
	if not is_inside_tree() or _legality.get("key") != key or deck == null:
		return
	if legality == null:
		legality = DeckLegality.new()
		add_child(legality)
	if not legality.verdict.is_connected(_on_verdict):
		legality.verdict.connect(_on_verdict)
	legality.check(deck, fid)


func _on_verdict(r: Dictionary) -> void:
	var key := _legality_key()
	if _legality.get("key") != key or key == "" or str(r.get("format", "")) != str(facts()["format_id"]):
		return
	_legality["legal"] = r.get("legal")
	_legality["issues"] = r.get("issues") if r.get("issues") is Array else []
	_render()


## Problemi del proprio deck: quelli del `launch` rifiutato, altrimenti quelli del controllo.
func _deck_issue_count() -> int:
	var id := my_deck_id()
	if id != "" and id == _illegal_deck and not _shown_issues().is_empty():
		return _shown_issues().size()
	if _legality.get("key") == _legality_key() and _legality.get("legal") == false:
		return maxi(1, (_legality.get("issues", []) as Array).size())
	return 0


## Azione principale (`mn` di TableView): `{kind: "begin"|"pick"|"status", label, target}`.
func action() -> Dictionary:
	var t := _table()
	if t == null:
		return {"kind": "status", "label": ""}
	var f := facts()
	var me := _me()
	if not t.has_seat(me):
		return {"kind": "status", "label": tr("Watching this table")}
	if not f["vs_bot"] and f["seated"] > f["max"]:
		return {"kind": "status", "label": tr("Too many seated · %d of %d") % [f["seated"], f["max"]]}
	var humans := _humans()
	var not_ready := humans.filter(func(s: SeatInfo) -> bool: return not t.is_ready(s.user_id))
	if t.is_ready(me) and not not_ready.is_empty():
		return {"kind": "status", "label": tr("You're in")}
	if is_limited():
		return _limited_action()
	var mine := my_deck_id()
	if f["vs_bot"]:
		if not f["deck_free"] and mine == "":
			return {"kind": "pick", "target": "yours", "label": tr("Choose your deck")}
		if not f["deck_free"] and not _my_deck_legal():
			return {"kind": "pick", "target": "yours", "label": tr("Choose a legal deck")}
		return {"kind": "begin", "label": _begin_label(tr("Begin the duel"), f)}
	if f["ffa"]:
		if mine == "":
			return {"kind": "pick", "target": "yours", "label": tr("Choose your deck")}
		if not _my_deck_legal():
			return {"kind": "pick", "target": "yours", "label": tr("Choose a legal deck")}
		if f["seated"] < f["max"]:
			return {"kind": "status", "label": tr("Waiting for players · %d of %d") % [f["seated"], f["max"]]}
		for b in f["bots"]:
			if str(b.get("deckId", "")) == "" or b.get("deckId") == null:
				if is_host():
					return {"kind": "pick", "target": "bot:" + str(b.get("id", "")), "label": tr("Choose the bots' decks")}
				return {"kind": "status", "label": tr("Waiting for the host to choose the bots' decks")}
		return {"kind": "begin", "label": _begin_label(tr("Begin the pod"), f)}
	if f["shared"] and str(t.config.get("sharedDeckId", "")) in ["", "<null>"]:
		if is_host():
			return {"kind": "pick", "target": "shared", "label": tr("Choose the shared deck")}
		return {"kind": "status", "label": tr("Waiting for the host to choose the shared deck")}
	if not f["deck_free"] and not f["shared"] and mine == "":
		return {"kind": "pick", "target": "yours", "label": tr("Choose your deck")}
	if not f["deck_free"] and not f["shared"] and not _my_deck_legal():
		return {"kind": "pick", "target": "yours", "label": tr("Choose a legal deck")}
	if humans.size() < 2:
		return {"kind": "status", "label": tr("Waiting for an opponent")}
	return {"kind": "begin", "label": _begin_label(tr("Begin the duel"), f)}


## "Begin with {deck}" con il deck scelto e noto (`p` di `mn`).
func _begin_label(fallback: String, f: Dictionary) -> String:
	var name := _deck_name(my_deck_id())
	if f["deck_free"] or f["shared"] or name == "":
		return fallback
	return tr("Begin with %s") % name


## Stato dei "pronti" (`pn` di TableView, testo breve); "" se non si mostra.
func ready_tally() -> String:
	var t := _table()
	if t == null:
		return ""
	var f := facts()
	var humans := _humans()
	if f["vs_bot"] or humans.size() + f["open"] < 2 or humans.is_empty() \
			or (humans.size() < 2 and f["open"] == 0):
		return ""
	var me := _me()
	var names: Array[String] = []
	var waiting := humans.filter(func(s: SeatInfo) -> bool: return not t.is_ready(s.user_id))
	waiting.sort_custom(func(a: SeatInfo, _b: SeatInfo) -> bool: return a.user_id == me)
	for s in waiting:
		names.append(_who(s))
	if names.is_empty():
		if f["open"] > 0:
			return tr("Waiting for 1 more player") if f["open"] == 1 \
				else tr("Waiting for %d more players") % f["open"]
		return tr("Everyone's ready")
	if names.size() == 1:
		return tr("Waiting on %s") % names[0]
	return tr("Waiting on %s and %d more") % [names[0], names.size() - 1]


func _who(s: SeatInfo) -> String:
	if s.user_id == _me():
		return tr("you")
	if s.raw.get("identityHidden") == true:
		return tr("your opponent")
	return s.username


# --- disegno ------------------------------------------------------------------------------------

func _render() -> void:
	if not _built:
		return
	var t := _table()
	_loading.visible = t == null
	_body.visible = t != null
	if t == null:
		return
	var f := facts()
	var host: bool = is_host()
	var editable: bool = host and not f["locked"] and not f["blind"]
	_check_legality()
	# Intestazione.
	if not _name_edit.visible:
		_title.text = tr("Practice") if f["vs_bot"] else t.name
	_rename.visible = editable and not f["vs_bot"] and not _name_edit.visible
	var parts: Array[String] = [tr(TableOptions.GAME_LABELS.get(f["game"], f["game"]))]
	if f["vs_bot"]:
		parts[0] = tr("vs Bot")
	if f["game"] == "constructed" and f["format_id"] != Formats.CASUAL:
		parts.append(Formats.label("constructed", f["format_id"]))
	var games := int(t.config.get("gamesPerMatch", 1)) if (t.config.get("gamesPerMatch") is int or t.config.get("gamesPerMatch") is float) else 1
	parts.append(tr("Best of %d") % games)
	var sub := " · ".join(parts)
	var tally := ready_tally()
	if tally != "":
		var col := PlayScreen.GREEN if tally == tr("Everyone's ready") else PlayScreen.GOLD2
		sub += " · [color=#%s]%s[/color]" % [col.to_html(false), tally.replace("[", "[lb]")]
	_sub.text = sub
	var vis := t.visibility if t.visibility != "" else "private"
	# Come il sito (`!vsBot && !blindPairing`): i tavoli abbinati dalla coda non si mostrano né invitano.
	_vis_box.visible = not f["vs_bot"] and not f["blind"]
	for v in _vis:
		var b: Button = _vis[v]
		b.set_pressed_no_signal(v == vis)
		b.disabled = not editable
		_seg_readonly(b)
	for v in VISIBILITY:
		if v[0] == vis:
			_vis_note.text = tr(v[2])
	var link := service.invite_link()
	_invite_box.visible = not f["vs_bot"] and not f["blind"] and t.invite_code != ""
	_code.text = t.invite_code
	_copy.text = tr("Link copied") if float(clock.call()) < _copied_until else tr("Copy invite link")
	# Posti.
	_seats_meta.text = tr("%d of %d seated") % [f["seated"] + (1 if f["vs_bot"] else 0), f["max"]]
	_add_bot.visible = editable and not f["vs_bot"] and f["open"] > 0
	_render_seats(f, editable)
	var hidden: Array = []
	for s in t.seats:
		if s.raw.get("identityHidden") == true:
			hidden.append(s.user_id)
	_chat.set_hidden(hidden)
	# Opzioni.
	_opts_meta.text = _set_by(f, host)
	_options.set_table(t, host and not f["blind"])
	_load_limited_data()
	# Barra.
	_render_bar(f, host, link)


## "Set by the {ladder} ladder" (ranked), "Set by {host}" o "Set by the host" per chi non è host.
func _set_by(f: Dictionary, host: bool) -> String:
	if f["ranked"]:
		return tr("Set by the %s ladder") % _format_words(f)
	if host:
		return ""
	for s in _table().seats:
		if s.is_host and not s.is_bot:
			return tr("Set by the host") if s.raw.get("identityHidden") == true else tr("Set by %s") % s.username
	return ""


## `can_edit`: host di un tavolo che si può cambiare (non avviato, non abbinato dalla coda).
func _render_seats(f: Dictionary, can_edit: bool) -> void:
	for r in _seat_rows:
		_seat_list.remove_child(r)
		r.queue_free()
	_seat_rows.clear()
	var t := _table()
	var me := _me()
	var humans := _humans()
	# Il proprio posto per primo (`dn` di TableView).
	humans.sort_custom(func(a: SeatInfo, b: SeatInfo) -> bool:
		return (a.user_id == me and b.user_id != me) or ((a.user_id == me) == (b.user_id == me) and a.index < b.index))
	var show_state: bool = humans.size() + (1 if f["vs_bot"] else 0) > 1
	for s in humans:
		var mine: bool = s.user_id == me
		if mine:
			s.deck_name = _deck_name(s.deck_id)
		var hidden: bool = s.raw.get("identityHidden") == true
		var name := tr("Opponent") if hidden else s.username
		var tags := []
		if s.is_host:
			tags.append([tr("Host"), "host"])
		if mine:
			tags.append([tr("You"), ""])
		var info := {"kind": "player", "name": name, "tags": tags, "mine": mine,
			"avatar": name.left(1).to_upper(), "actions": []}
		if show_state:
			if t.is_ready(s.user_id):
				info["state"] = tr("Ready")
				info["ready"] = true
			elif not f["deck_free"] and not f["shared"] and s.deck_id == "":
				info["state"] = tr("Not ready") if mine else tr("Choosing a deck")
			else:
				info["state"] = tr("Not ready")
		if mine:
			info["deck"] = _my_deck_box(s, f)
		if can_edit and not mine and not f["locked"]:
			info["actions"] = [["kick:" + s.user_id, tr("Remove from table")]]
		_add_row(info)
	if f["vs_bot"]:
		_add_row(_vs_bot_info(f, can_edit))
	var n := 0
	for b in f["bots"]:
		n += 1
		var id := str(b.get("id", ""))
		var did := str(b["deckId"]) if b.get("deckId") is String else ""
		var info := {"kind": "bot", "name": tr("Bot %d") % n, "tags": [[tr("Bot"), "bot"]],
			"avatar": "AI", "state": tr("Ready"), "ready": true, "actions": []}
		var dn := _deck_name(did)
		info["deck"] = {"title": dn if dn != "" else (tr("Choose its deck") if did == "" else tr("Deck")),
			"sub": tr("The bot plays it"), "cover": _cover(did),
			"button": (tr("Change") + " ▾" if did != "" else tr("Choose") + " ▾") if can_edit and not f["locked"] else "",
			"button_id": "bot:" + id}
		if can_edit and not f["locked"]:
			var seat_index := -1
			for s in t.seats:
				if s.is_bot and s.user_id == id:
					seat_index = s.index
			info["actions"] = [["remove_bot:%d" % seat_index, "✕ " + tr("Remove the bot")]]
		_add_row(info)
	if f["open"] > 0:
		var info := {"kind": "open", "name": tr("Open seat") if f["open"] == 1 else tr("%d open seats") % f["open"],
			"actions": []}
		if t.invite_code != "" and not f["vs_bot"] and not f["blind"]:
			info["actions"] = [["copy", tr("Copy invite link")]]
		_add_row(info)


func _my_deck_box(s: SeatInfo, f: Dictionary) -> Dictionary:
	var can: bool = not f["locked"]
	if f["deck_free"]:
		return {"title": tr("No deck: the engine deals one"), "sub": "", "cover": null}
	if f["shared"]:
		var sid := str(_table().config["sharedDeckId"]) if _table().config.get("sharedDeckId") is String else ""
		var sn := _deck_name(sid)
		return {"title": sn if sn != "" else (tr("Shared deck") if sid != "" else tr("Choose the shared deck")),
			"sub": tr("Chosen by the host") if not is_host() else tr("Shared deck"), "cover": _cover(sid),
			"button": (tr("Change") + " ▾" if sid != "" else tr("Choose") + " ▾") if is_host() and can else "",
			"button_id": "shared"}
	var d := _deck(s.deck_id)
	var box := {"cover": _cover(s.deck_id), "button_id": "deck",
		"button": (tr("Change") + " ▾" if s.deck_id != "" else tr("Choose") + " ▾") if can else ""}
	if s.deck_id == "":
		box["title"] = tr("Choose your deck")
		box["sub"] = ""
	else:
		box["title"] = s.deck_name if s.deck_name != "" else tr("Your deck")
		var n := _deck_issue_count()
		if n > 0:
			box["bad"] = true
			box["sub"] = tr("Not legal in %s · %s") % [_format_words(f),
				tr("1 issue") if n == 1 else tr("%d issues") % n]
			box["fix"] = true
		else:
			box["sub"] = tr("%d cards") % d.card_count if d != null and d.card_count > 0 else ""
	return box


func _format_words(f: Dictionary) -> String:
	if f["game"] == "constructed":
		return tr("Casual") if f["format_id"] == Formats.CASUAL else Formats.label("constructed", f["format_id"])
	return tr(TableOptions.GAME_LABELS.get(f["game"], f["game"]))


func _vs_bot_info(f: Dictionary, host: bool) -> Dictionary:
	var c := _table().config
	var ai: bool = c.get("aiOpponent") == true
	var profile := str(c["aiProfile"]) if c.get("aiProfile") is String else "Default"
	var plabel := profile
	for p in AI_PROFILES:
		if p[0] == profile:
			plabel = tr(p[1])
	var can: bool = host and not f["locked"]
	var info := {"kind": "vsbot", "name": tr("Forge AI") if ai else tr("Auto-pilot"),
		"tags": [[tr("Bot"), "bot"]], "avatar": "AI", "state": tr("Ready"), "ready": true,
		"actions": []}
	if not f["deck_free"]:
		if ai:
			var did := str(c["botDeckId"]) if c.get("botDeckId") is String else ""
			var dn := _deck_name(did)
			info["deck"] = {"title": dn if dn != "" else tr("Mirrors your deck"),
				"sub": tr("The AI's deck") + " · " + tr("Forge AI") + " · " + plabel,
				"cover": _cover(did if did != "" else my_deck_id()),
				"button": tr("Choose its deck") + " ▾" if can else "", "button_id": "ai_deck"}
		else:
			info["deck"] = {"title": tr("Mirrors your deck"), "sub": tr("The bot plays it"),
				"cover": _cover(my_deck_id())}
	if can:
		info["actions"] = [["opponent", (plabel if ai else tr("Auto-pilot")) + " ▾"],
			["remove_vsbot", "✕ " + tr("Remove the bot")]]
	return info


func _cover(deck_id: String) -> Texture2D:
	var d := _deck(deck_id)
	if d == null or d.cover == "" or catalog == null or not catalog.has_method("texture"):
		return null
	return catalog.texture(d.cover, "artCrop")


func _add_row(info: Dictionary) -> void:
	var r := TableSeatRow.new()
	r.setup(info)
	r.action.connect(_on_seat_action)
	_seat_list.add_child(r)
	_seat_rows.append(r)


## Problemi del deck dell'ultimo avvio rifiutato da mostrare (nascosti dopo un cambio di deck).
func _shown_issues() -> Array[String]:
	var out: Array[String] = []
	if service == null or _issues_hidden:
		return out
	return service.last_issues


func _render_bar(f: Dictionary, host: bool, _link: String) -> void:
	var issues := _shown_issues()
	_issues.visible = not issues.is_empty()
	if not issues.is_empty():
		_issues_title.text = service.issues_title
		for c in _issues_list.get_children():
			_issues_list.remove_child(c)
			c.queue_free()
		for i in issues:
			var l := Label.new()
			l.text = "• " + i
			l.add_theme_font_size_override("font_size", 12)
			l.add_theme_color_override("font_color", PlayScreen.INK)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size = Vector2(180, 0)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_issues_list.add_child(l)
		_issues_list.columns = 2 if issues.size() > 1 else 1
		_fix.visible = service.issues_title.begins_with(tr("Your deck")) and my_deck_id() != ""
	var err := _copy_error
	if service.last_error != "" and issues.is_empty():
		err = service.last_error
	_error.text = err
	_error.visible = err != "" and issues.is_empty()
	_bar_spacer.visible = not _error.visible and not _issues.visible
	var seated := _table().has_seat(_me())
	_leave.visible = seated and not host
	_close.visible = host
	_leave.disabled = _leaving
	_close.disabled = _leaving
	var a := action()
	if _launching and (f["vs_bot"] or _others_ready()):
		a = {"kind": "status", "label": tr("Starting…")} # `ot` del sito: la partita sta partendo
	_begin.visible = a["kind"] != "status" and not f["locked"]
	_begin.disabled = _launching or _deadline_passed()
	_begin.text = str(a["label"])
	_begin.add_theme_font_size_override("font_size", 17 if a["kind"] == "begin" else 15)
	_status.visible = not _begin.visible
	_status.text = str(a["label"])
	_render_countdown()


## true se il ready check del tavolo è scaduto (il server chiude il tavolo con `LOBBY_CLOSED`).
func _deadline_passed() -> bool:
	var t := _table()
	var dl: Variant = t.raw.get("readyDeadlineAt") if t != null else null
	return (dl is int or dl is float) and float(clock.call()) >= float(dl) / 1000.0


## true se tutti gli altri giocatori seduti sono pronti (`it` di TableView).
func _others_ready() -> bool:
	var t := _table()
	var me := _me()
	return _humans().all(func(s: SeatInfo) -> bool: return s.user_id == me or t.is_ready(s.user_id))


func _render_countdown() -> void:
	var t := _table()
	var dl: Variant = t.raw.get("readyDeadlineAt") if t != null else null
	if not (dl is int or dl is float) or t.status != "waiting":
		_countdown.visible = false
		return
	var left := maxf(0.0, float(dl) / 1000.0 - float(clock.call()))
	var secs := int(ceilf(left))
	var mmss := "%d:%02d" % [secs / 60, secs % 60]
	_countdown.visible = true
	_countdown.text = (tr("Waiting for your opponent · %s") if t.is_ready(_me()) else tr("Press Begin within %s")) % mmss


## Ogni secondo: conto alla rovescia (a 0:00 Begin si spegne) e "Link copied".
func tick() -> void:
	if not _built or service == null:
		return
	var t := _table()
	if t == null:
		return
	if _copy.text == tr("Link copied") and float(clock.call()) >= _copied_until:
		_copy.text = tr("Copy invite link")
		_render()
	_render_countdown()
	_begin.disabled = _launching or _deadline_passed()


# --- azioni -------------------------------------------------------------------------------------

func start_rename() -> void:
	if not is_host():
		return
	_name_edit.text = _table().name
	_name_edit.visible = true
	_title.visible = false
	_rename.visible = false
	_name_edit.grab_focus()
	_name_edit.select_all()


func submit_rename() -> void:
	var n := _name_edit.text.strip_edges()
	var old := _table().name if _table() != null else ""
	_end_rename()
	if n.length() < 2 or n == old:
		return
	await service.update({"name": n})
	_render()


func _end_rename() -> void:
	_name_edit.visible = false
	_title.visible = true
	_render()


func name_edit() -> LineEdit:
	return _name_edit


func copy_invite() -> void:
	var link := service.invite_link() if service != null else ""
	if link == "":
		_copy_error = tr("Couldn't copy the invite link — copy it manually.")
	else:
		clipboard_set.call(link)
		_copy_error = ""
		_copied_until = float(clock.call()) + COPIED_SECS
	_render()


func _on_visibility(v: String) -> void:
	if not is_host() or _table() == null or _table().visibility == v or facts()["blind"]:
		_render()
		return
	await service.update({"visibility": v})
	_render()


func _on_add_bot() -> void:
	if not is_host():
		return
	await service.add_bot()
	_render()


func _on_option(changes: Dictionary) -> void:
	if not is_host():
		return
	var prev: Variant = _table().config.get("formatId")
	var ok: bool = await service.update(changes)
	if not is_inside_tree():
		return
	if ok and changes.has("formatId") and shell != null:
		var fid := str(changes["formatId"])
		var label := tr("Casual") if fid == Formats.CASUAL else Formats.label("constructed", fid)
		shell.show_toast(tr("Format: %s.") % label, tr("Undo"),
			func() -> void: service.update({"formatId": prev if prev is String else Formats.CASUAL}))
	_render()


func _on_game_requested(game: String) -> void:
	var t := _table()
	if not is_host() or t == null or game == TableOptions.game_of(t):
		_render()
		return
	var chosen: bool = t.config.get("seatDecks") is Dictionary and not (t.config["seatDecks"] as Dictionary).is_empty()
	if chosen:
		_ask(tr("Change the game to %s?") % tr(TableOptions.GAME_LABELS[game]),
			tr("The decks chosen at this table are cleared, and everyone chooses again."),
			tr("Change"), _change_game.bind(game, true))
		_render() # il menu torna al gioco attuale finché non si conferma
	else:
		_change_game(game, false)


func _change_game(game: String, cleared: bool) -> void:
	var ok: bool = await service.update(TableOptions.game_change(game, _table().config))
	if not is_inside_tree():
		return
	if ok and shell != null:
		var label := tr(TableOptions.GAME_LABELS[game])
		shell.show_toast(tr("Now %s. Deck choices were cleared.") % label if cleared else tr("Now %s.") % label)
	_render()


func _ask(title: String, text: String, ok_text: String, then: Callable) -> void:
	_confirm.title = title
	_confirm.dialog_text = text
	_confirm.ok_button_text = ok_text
	_confirm.cancel_button_text = tr("Cancel")
	_confirm_action = then
	_confirm.reset_size()
	_confirm.popup_centered()


func confirm_dialog() -> ConfirmationDialog:
	return _confirm


func _on_seat_action(id: String) -> void:
	if id == "deck":
		open_picker("yours")
	elif id == "fix":
		fix_deck()
	elif id == "shared":
		open_picker("shared")
	elif id == "ai_deck":
		open_picker("ai")
	elif id.begins_with("bot:"):
		open_picker(id)
	elif id == "copy":
		copy_invite()
	elif id == "opponent":
		_open_ai_menu()
	elif id == "remove_vsbot":
		await service.remove_bot(-1)
		_render()
	elif id.begins_with("remove_bot:"):
		await service.remove_bot(int(id.substr(11)))
		_render()
	elif id.begins_with("kick:"):
		await service.remove_player(id.substr(5))
		_render()


## Scelta del deck per `target`: "yours", "shared", "ai" o "bot:<id>"; solo i deck adatti.
func open_picker(target: String) -> void:
	var t := _table()
	if t == null or (target != "yours" and not is_host()):
		return
	var f := facts()
	_pick_target = target
	var list: Array = decks.get("decks") if decks != null and decks.get("decks") is Array else []
	var fit := DeckPicker.fitting(list, f["bucket"], f["format_id"])
	var heading := tr("Choose your deck")
	var current := my_deck_id()
	match target:
		"shared":
			heading = tr("Choose the shared deck")
			current = str(t.config.get("sharedDeckId", ""))
		"ai":
			heading = tr("Choose the AI's deck")
			current = str(t.config.get("botDeckId", ""))
		_:
			if target.begins_with("bot:"):
				heading = tr("Choose its deck")
				current = ""
	# Testi del selettore del sito: "No {format} decks." oppure "No decks yet.".
	var empty := tr("No %s decks.") % _format_words(f) if not list.is_empty() else tr("No decks yet.")
	_picker.open(fit, heading, current, empty)


func deck_picker() -> DeckPicker:
	return _picker


func _on_deck_picked(deck_id: String) -> void:
	var target := _pick_target
	var ok := false
	match target:
		"yours":
			ok = await service.set_deck(deck_id)
			if ok and deck_id != _illegal_deck:
				_issues_hidden = true
		"shared":
			ok = await service.update({"sharedDeckId": deck_id})
		"ai":
			ok = await service.update({"botDeckId": deck_id})
		_:
			if target.begins_with("bot:"):
				var id := target.substr(4)
				var seats: Array = []
				for b in facts()["bots"]:
					var e := {"id": str(b.get("id", "")), "deckId": str(b["deckId"]) if b.get("deckId") is String else ""}
					if e["id"] == id:
						e["deckId"] = deck_id
					seats.append(e)
				ok = await service.update({"botSeats": seats})
	if is_inside_tree():
		_render()


func _open_ai_menu() -> void:
	if not is_host():
		return
	var c := _table().config
	var ai: bool = c.get("aiOpponent") == true
	var profile := str(c["aiProfile"]) if c.get("aiProfile") is String else "Default"
	_ai_menu.clear()
	_ai_menu.add_radio_check_item(tr("Auto-pilot") + " — " + tr("Passes every turn · mirrors your deck"), 0)
	_ai_menu.set_item_checked(0, not ai)
	_ai_menu.add_separator(tr("Forge AI"))
	for i in AI_PROFILES.size():
		var p: Array = AI_PROFILES[i]
		_ai_menu.add_radio_check_item(tr(p[1]) + " — " + tr(p[2]), i + 1)
		_ai_menu.set_item_checked(_ai_menu.get_item_index(i + 1), ai and profile == p[0])
	_ai_menu.reset_size()
	_ai_menu.popup_centered()


func ai_menu() -> PopupMenu:
	return _ai_menu


func _on_ai_menu(id: int) -> void:
	var changes := {"aiOpponent": false} if id == 0 else {"aiOpponent": true, "aiProfile": AI_PROFILES[id - 1][0]}
	var ok: bool = await service.update(changes)
	if not ok and is_inside_tree() and shell != null:
		shell.show_toast(service.last_error if service.last_error != "" else tr("Couldn't change the bot."))
	_render()


## "Fix it in the editor": l'editor si apre con l'elenco dei problemi e "Back to the table" (il
## `returnTo` del sito).
func fix_deck() -> void:
	var id := my_deck_id()
	if id == "" or shell == null:
		return
	var tid := service.table.id if service != null and service.table != null else open_id
	shell.open_deck(id, {"kind": "table", "id": tid, "issues": true})


func _on_begin() -> void:
	var a := action()
	if a["kind"] == "begin" and is_limited():
		_begin_limited()
		return
	match a["kind"]:
		"pick":
			open_picker(str(a.get("target", "yours")))
		"begin":
			if _launching:
				return
			_launching = true
			_issues_hidden = false
			_render()
			var mine := my_deck_id()
			var host := is_host()
			var cfg: Dictionary = _table().config.duplicate(true)
			var id: String = await service.launch()
			_launching = false
			# Come `Fe` del sito: la config si ricorda solo quando il launch dell'host dà la partita.
			if id != "" and host:
				TableMemory.remember(settings, cfg)
			if not is_inside_tree():
				return
			if id == "" and not service.last_issues.is_empty() and service.issues_title.begins_with(tr("Your deck")):
				_illegal_deck = mine
			_render()


func leave_seat() -> void:
	if _leaving or service == null:
		return
	_leaving = true
	_render()
	await service.leave()
	_leaving = false
	if is_inside_tree():
		_render()


func close_table() -> void:
	if not is_host() or _leaving:
		return
	if _humans().size() > 1:
		_ask(tr("Close this table?"), tr("The other players go back to the tables list."),
			tr("Close table"), leave_seat)
	else:
		leave_seat()


# --- segnali del servizio -----------------------------------------------------------------------

func _on_closed(reason: String) -> void:
	if shell == null or not is_inside_tree():
		return
	if shell.has_method("game_open") and shell.game_open():
		return # la partita del tavolo è aperta: la Shell torna a Gioca quando finisce
	if shell.has_method("current_screen") and shell.current_screen() != self:
		return
	_back_to_play(reason)


func _back_to_play(reason: String) -> void:
	if shell == null:
		return
	shell.show_screen("play")
	if reason != "":
		shell.show_toast(reason, "", Callable(), 8.0)


func _on_match_started(match_id: String) -> void:
	if not is_inside_tree() or match_id == "" or shell == null:
		return
	_match_id = match_id
	var t := _table()
	var fmt: Variant = t.config.get("format") if t != null else null
	if fmt == null or str(fmt) == "" or str(fmt) in GAME_FORMATS:
		shell.open_game(match_id)
		return
	if _game_notices.has(match_id):
		return
	_game_notices[match_id] = true
	var bucket := TableMemory.bucket_of(str(fmt))
	shell.show_toast(tr("The packs are opening") if bucket == "sealed" else tr("The draft is starting"))


# --- accesso per test e strumenti ---------------------------------------------------------------

## Partita di questo tavolo ("" finché non parte): la Shell, chiusa una partita aperta sopra il
## tavolo, torna a Gioca solo se era questa.
func match_id() -> String:
	if _match_id != "":
		return _match_id
	var t := _table()
	return t.match_id if t != null else ""


func title_text() -> String:
	return _title.text


func sub_text() -> String:
	return _sub.get_parsed_text()


func rename_button() -> Button:
	return _rename


func visibility_button(v: String) -> Button:
	return _vis.get(v)


func invite_box() -> Control:
	return _invite_box


func copy_button() -> Button:
	return _copy


func add_bot_button() -> Button:
	return _add_bot


func seat_rows() -> Array[TableSeatRow]:
	return _seat_rows


func options() -> TableOptions:
	return _options


func chat() -> TableChat:
	return _chat


func begin_button() -> Button:
	return _begin


func status_text() -> String:
	return _status.text if _status.visible else ""


func countdown_text() -> String:
	return _countdown.text if _countdown.visible else ""


func leave_button() -> Button:
	return _leave


func close_button() -> Button:
	return _close


func issues_box() -> Control:
	return _issues


func issues_title() -> String:
	return _issues_title.text


func issue_lines() -> Array[String]:
	var out: Array[String] = []
	for c in _issues_list.get_children():
		out.append((c as Label).text)
	return out


func fix_button() -> Button:
	return _fix


func error_text() -> String:
	return _error.text if _error.visible else ""


func loading_visible() -> bool:
	return _loading.visible


func set_by_text() -> String:
	return _opts_meta.text


# --- Limited (fase 4) ---

## true per i tavoli draft (`booster`) e sealed.
func is_limited() -> bool:
	var t := _table()
	return t != null and str(t.config.get("format", "")) in ["booster", "sealed", "winston", "richman"]


func _is_sealed() -> bool:
	var t := _table()
	return t != null and str(t.config.get("format", "")) == "sealed"


## Azione principale di un tavolo Limited: solo l'host avvia; varianti e torneo non si avviano
## dal client.
func _limited_action() -> Dictionary:
	var t := _table()
	match LimitedCore.blocked(t.config):
		"variant":
			return {"kind": "status", "label": tr("This draft variant isn't available in the desktop client yet.")}
		"tournament":
			return {"kind": "status", "label": tr("Tournament setup is now limited. Turn this off to use casual games.")}
	if _limited_starting:
		return {"kind": "status", "label": tr("The packs are opening") if _is_sealed() else tr("The draft is starting")}
	if t.status != "waiting":
		return {"kind": "status", "label": tr("The packs are opening") if _is_sealed() else tr("The draft is starting")}
	if not is_host():
		return {"kind": "status", "label": tr("Only the host begins")}
	return {"kind": "begin", "label": tr("Begin sealed") if _is_sealed() else tr("Begin the draft")}


func _begin_limited() -> void:
	if _limited_starting or service == null:
		return
	_limited_starting = true
	_render()
	var cfg: Dictionary = _table().config.duplicate(true)
	var ok := false
	if _is_sealed():
		ok = await service.start_sealed()
	else:
		ok = await service.start_draft()
	_limited_starting = false
	if not is_inside_tree():
		return
	if ok:
		TableMemory.remember(settings, cfg)
	elif shell != null:
		shell.show_toast(service.last_error)
	_render()


func _on_draft_started(lobby_id: String, _draft_id: String) -> void:
	if draft != null and draft.has_method("begin"):
		draft.begin(lobby_id)
	if shell != null and shell.has_method("open_draft"):
		shell.open_draft()


func _on_sealed_started(lobby_id: String) -> void:
	if draft != null and draft.has_method("begin_sealed"):
		draft.begin_sealed(lobby_id)
	if shell != null and shell.has_method("open_build"):
		shell.open_build({"source": "sealed", "id": lobby_id})


## Edizioni e cube per il popup "Packs from" (una volta, solo per l'host di un tavolo Limited).
## "Your cubes" senza cube: la scheda Cubes dell'elenco, per crearne uno.
func _on_cubes_requested() -> void:
	if shell == null:
		return
	shell.show_screen("decks")
	var cur: Variant = shell.current_screen() if shell.has_method("current_screen") else null
	if cur is Object and (cur as Object).has_method("set_kind"):
		cur.set_kind("cube")


func _load_limited_data() -> void:
	if _limited_data or not is_limited() or not is_host() or session == null or not "api" in session \
			or session.api == null:
		return
	_limited_data = true
	var ed: Dictionary = await LimitedCore.fetch_editions(session.api)
	if ed["ok"] and is_inside_tree():
		_options.editions = LimitedCore.editions(ed["data"])
	var cubes: Dictionary = await LimitedCore.cubes(session.api)
	if cubes["ok"] and is_inside_tree() and cubes["data"] is Array:
		_options.cubes = cubes["data"]
