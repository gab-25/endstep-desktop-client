class_name NowPanel
extends VBoxContainer
## Pannello "What's happening now" di Gioca (sito: `AS`, `BS`, `QS`, `eC`, `lC`
## di main; mappa API U10). Solo lettura dagli elenchi di `Lobby`; nessuna richiesta propria.
##
## Schede, con i conteggi del sito:
## - **Tables** (`lobbies`): tavoli pubblici, i propri per primi. "Join" (`PlayScreen.table_action`
##   "join", poi la lobby), "Full" spento se i posti sono pieni, "Open" per i propri. Sotto, "Your
##   table": i propri tavoli privati (`lobbiesMine`) che non sono nell'elenco, con "Open". Come il
##   sito (`FS(lobbies, "constructed")`, `wx`) si mostrano solo i tavoli della famiglia Constructed:
##   draft e sealed (Limited) sono nascosti, con la riga "N limited tables not shown" e "Show all
##   tables"; mostrato, un tavolo Limited ha "Join" come gli altri. La
##   ricerca guarda nome, host, giocatori seduti e formato (`kx`, senza il codice d'invito).
## - **In queue** (`queue`): chi è in coda (anonimo se Ranked). "Queue" porta le sue scelte in
##   "Find a match" ("Set to theirs: …" con Undo), senza entrare in coda; niente "Queue" sulla
##   propria riga né mentre si è in coda.
## - **Live** (`spectatable`, letta solo con questa scheda aperta): partite in corso dalla più
##   recente, senza le proprie; con la scheda aperta il conteggio è quello delle righe, chiusa è
##   "~N" dal contatore della barra (`GET /api/live/figures`), come il sito. "Watch" apre lo spettatore; con `watchable` false la riga dice "Closed to
##   watchers" e non ha bottone.
## - **Yours** (`activeMatches`, `lobbiesMine`): le proprie partite ("Back", `Shell.open_game`) e i
##   propri tavoli ("Return", `Shell.open_table`). Le partite in corso vengono solo da
##   `activeMatches`: all'avvio il tavolo esce da `lobbiesMine` (U15). Draft (fase 4) esclusi.
## Finché l'utente non sceglie una scheda si apre Yours se c'è qualcosa di proprio, altrimenti
## Tables (come il sito). La ricerca filtra la scheda aperta per giocatore, formato e nome del
## tavolo.
##
## Tables, In queue e Live come il sito (`Bx`, `Rx`, `RS`, `LS` di main):
## - pagine da `PAGE` righe ("8 of 12 tables" con "Show 4 more" / "Show fewer"), che tornano alla
##   prima a ogni cambio di ricerca o di filtro;
## - con il puntatore o il fuoco sull'elenco le righe restano ferme: le nuove aspettano nella riga
##   "N new tables" con "Show", quelle sparite restano spente (un tavolo "Full"). Così un clic su
##   "Join" non finisce sul tavolo arrivato sotto il cursore. Uscendo dall'elenco, o con "Show",
##   l'elenco si aggiorna e le righe nuove si vedono evidenziate.

signal tab_changed(id: String)

const TABS := ["tables", "queue", "live", "yours"]
const TAB_LABELS := {"tables": "Tables", "queue": "In queue", "live": "Live", "yours": "Yours"}
const BUCKET_LABELS := {"constructed": "Constructed", "commander": "Commander", "draft": "Draft",
	"sealed": "Sealed", "freeplay": "Freeplay"}
## Righe per pagina (`TS` del sito; `ES` = 5 vale solo sotto i 720 px di larghezza).
const PAGE := 8
## Schede con pagine e righe ferme sotto il puntatore.
const PAGED := ["tables", "queue", "live"]

var screen: PlayScreen
## Sessione del draft (autoload `Draft`); iniettabile (test).
var draft: Node = null

var _user_tab := ""
var _query := ""
var _tab_buttons: Dictionary = {}
var _tab_counts: Dictionary = {} # id -> Label
var _search: LineEdit
var _list: VBoxContainer
var _empty: Label
var _empty_text := ""
var _rows: Array[NowRow] = []
var _tick: Timer
## "Show all tables": anche i tavoli Limited (il sito parte dalla famiglia Constructed).
var _show_all := false
var _hidden_limited := 0
var _hidden_row: HBoxContainer
var _hidden_label: Label
var _show_all_btn: Button
## Contenitore dell'elenco (riga delle nuove, righe, pagine): il puntatore sopra ferma le righe.
var _box: VBoxContainer
var _waiting_row: HBoxContainer
var _waiting_label: Label
var _waiting_btn: Button
var _more_row: HBoxContainer
var _more_label: Label
var _more_btn: Button
## Righe delle sezioni fuori dalle pagine ("Your table").
var _extra: VBoxContainer
## Righe ferme: scheda -> chiavi nell'ordine mostrato (assente se l'elenco non è fermo).
var _order: Dictionary = {}
## Ultima riga vista per chiave, per scheda: le sparite restano finché l'elenco è fermo.
var _seen: Dictionary = {}
## Righe mostrate per scheda e chiave (ricerca e filtri) a cui valgono.
var _page: Dictionary = {}
var _page_key: Dictionary = {}
var _was_frozen := false
## Iniettabile (test): true con il puntatore sull'elenco.
var pointer_inside: Callable = func() -> bool:
	return _box != null and _box.is_visible_in_tree() \
		and _box.get_global_rect().has_point(_box.get_global_mouse_position())


## Riga di un elenco: titolo, meta, etichetta, azione (bottone) o nota.
class NowRow extends PanelContainer:
	var key := ""
	var _title: Label
	var _meta: Label
	var _tag: Label = null
	var _action: Button = null
	var _note: Label = null
	var _meta_fn: Callable

	func _init(item: Dictionary) -> void:
		key = str(item.get("key", ""))
		mouse_filter = Control.MOUSE_FILTER_PASS
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.03)
		if item.get("fresh", false):
			# Riga arrivata con l'ultimo aggiornamento (`es-play-row-fresh`).
			sb.bg_color = Color(PlayScreen.GOLD, 0.08)
			sb.border_color = Color(PlayScreen.GOLD, 0.6)
			sb.border_width_left = 2
		if item.get("gone", false):
			modulate.a = 0.55
		sb.set_corner_radius_all(8)
		sb.content_margin_left = 12
		sb.content_margin_right = 10
		sb.content_margin_top = 7
		sb.content_margin_bottom = 7
		add_theme_stylebox_override("panel", sb)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		add_child(row)
		var text := VBoxContainer.new()
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.add_theme_constant_override("separation", 0)
		row.add_child(text)
		_title = Label.new()
		_title.text = str(item.get("title", ""))
		_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title.clip_text = true
		_title.add_theme_font_override("font", PlayScreen.inter(600))
		_title.add_theme_font_size_override("font_size", 14)
		_title.add_theme_color_override("font_color", PlayScreen.INK)
		text.add_child(_title)
		_meta = Label.new()
		_meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_meta.clip_text = true
		_meta.add_theme_font_size_override("font_size", 12)
		_meta.add_theme_color_override("font_color", PlayScreen.DIM)
		text.add_child(_meta)
		var m: Variant = item.get("meta", "")
		if m is Callable:
			_meta_fn = m
		else:
			_meta.text = str(m)
		update_meta()
		var tag := str(item.get("tag", ""))
		if tag != "":
			_tag = Label.new()
			_tag.text = tag
			var gold: bool = item.get("tag_gold", false)
			_tag.add_theme_font_size_override("font_size", 12)
			_tag.add_theme_color_override("font_color", PlayScreen.GOLD2 if gold else PlayScreen.DIM)
			var ts := StyleBoxFlat.new()
			ts.bg_color = Color(0, 0, 0, 0)
			ts.border_color = Color(PlayScreen.GOLD, 0.5) if gold else PlayScreen.LINE
			ts.set_border_width_all(1)
			ts.set_corner_radius_all(999)
			ts.content_margin_left = 8
			ts.content_margin_right = 8
			ts.content_margin_top = 1
			ts.content_margin_bottom = 2
			_tag.add_theme_stylebox_override("normal", ts)
			_tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(_tag)
		var verb := str(item.get("verb", ""))
		if verb != "":
			var gold_btn: bool = item.get("gold", false)
			_action = PlayScreen.gold_button(verb, 12, Vector2(14, 4)) if gold_btn \
				else PlayScreen.ghost_button(verb, 12, Vector2(14, 4))
			if gold_btn:
				_action.add_theme_font_override("font", PlayScreen.inter(700))
			_action.custom_minimum_size = Vector2(64, 0)
			_action.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			_action.disabled = item.get("off", false)
			_action.tooltip_text = str(item.get("tip", ""))
			var act: Variant = item.get("action")
			if act is Callable and (act as Callable).is_valid():
				_action.pressed.connect(act)
			row.add_child(_action)
		elif str(item.get("note", "")) != "":
			_note = Label.new()
			_note.text = str(item["note"])
			_note.add_theme_font_size_override("font_size", 12)
			_note.add_theme_color_override("font_color", PlayScreen.DIM)
			_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(_note)

	func update_meta() -> void:
		if _meta_fn.is_valid():
			_meta.text = str(_meta_fn.call())

	func title_text() -> String:
		return _title.text

	func meta_text() -> String:
		return _meta.text

	func tag_text() -> String:
		return _tag.text if _tag != null else ""

	func action_button() -> Button:
		return _action

	func note_text() -> String:
		return _note.text if _note != null else ""


func _init(s: PlayScreen = null) -> void:
	screen = s
	add_theme_constant_override("separation", 0)
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_build()
	var l: Node = screen.lobby if screen != null else null
	if l != null:
		if l.has_signal("list_updated"):
			l.list_updated.connect(func(_n: String) -> void: refresh())
		if l.has_signal("figures_changed"):
			l.figures_changed.connect(refresh)
	var mm: Node = screen.matchmaking if screen != null else null
	if mm != null and mm.has_signal("status_changed"):
		mm.status_changed.connect(func(_s: String) -> void: refresh())
	# Tempi di attesa e durata delle partite: un aggiornamento al secondo, solo del testo.
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	_tick.start()
	refresh()


func _build() -> void:
	var bar := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = PlayScreen.LINE
	sb.border_width_bottom = 1
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	bar.add_theme_stylebox_override("panel", sb)
	add_child(bar)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 2)
	bar.add_child(tabs)
	for id in TABS:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.text = tr(TAB_LABELS[id])
		b.add_theme_font_override("font", PlayScreen.inter(600))
		b.add_theme_font_size_override("font_size", 15)
		b.pressed.connect(show_tab.bind(id))
		_tab_buttons[id] = b
		var cell := HBoxContainer.new()
		cell.add_theme_constant_override("separation", 0)
		cell.add_child(b)
		var c := Label.new()
		c.add_theme_font_size_override("font_size", 12)
		c.add_theme_color_override("font_color", PlayScreen.DIM)
		var cs := StyleBoxFlat.new()
		cs.bg_color = Color(1, 1, 1, 0.08)
		cs.set_corner_radius_all(999)
		cs.content_margin_left = 7
		cs.content_margin_right = 7
		cs.content_margin_top = 0
		cs.content_margin_bottom = 1
		c.add_theme_stylebox_override("normal", cs)
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		c.mouse_filter = Control.MOUSE_FILTER_PASS
		c.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				show_tab(id))
		_tab_counts[id] = c
		cell.add_child(c)
		var pad := Control.new()
		pad.custom_minimum_size = Vector2(8, 0)
		cell.add_child(pad)
		tabs.add_child(cell)

	var tools := MarginContainer.new()
	for side in ["left", "right"]:
		tools.add_theme_constant_override("margin_" + side, 14)
	tools.add_theme_constant_override("margin_top", 12)
	tools.add_theme_constant_override("margin_bottom", 8)
	add_child(tools)
	_search = LineEdit.new()
	_search.placeholder_text = tr("Search players, formats, tables")
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", 13)
	_search.add_theme_color_override("font_color", PlayScreen.INK)
	_search.add_theme_color_override("font_placeholder_color", Color(PlayScreen.DIM, 0.8))
	_search.add_theme_color_override("caret_color", PlayScreen.GOLD2)
	for st in ["normal", "focus"]:
		var e := StyleBoxFlat.new()
		e.bg_color = Color(0, 0, 0, 0.35)
		e.border_color = Color(PlayScreen.GOLD, 0.6) if st == "focus" else PlayScreen.LINE
		e.set_border_width_all(1)
		e.set_corner_radius_all(999)
		e.content_margin_left = 14
		e.content_margin_right = 10
		e.content_margin_top = 6
		e.content_margin_bottom = 6
		_search.add_theme_stylebox_override(st, e)
	_search.text_changed.connect(func(t: String) -> void:
		_query = t
		refresh())
	tools.add_child(_search)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right"]:
		m.add_theme_constant_override("margin_" + side, 10)
	m.add_theme_constant_override("margin_bottom", 10)
	scroll.add_child(m)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	m.add_child(box)
	_box = box
	_waiting_row = HBoxContainer.new()
	_waiting_row.add_theme_constant_override("separation", 10)
	_waiting_row.visible = false
	box.add_child(_waiting_row)
	_waiting_label = _meta_label()
	_waiting_row.add_child(_waiting_label)
	_waiting_btn = _link_button(tr("Show"))
	_waiting_btn.pressed.connect(func() -> void:
		_order.erase(current_tab())
		refresh())
	_waiting_row.add_child(_waiting_btn)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	box.add_child(_list)
	_more_row = HBoxContainer.new()
	_more_row.add_theme_constant_override("separation", 10)
	_more_row.visible = false
	box.add_child(_more_row)
	_more_label = _meta_label()
	_more_row.add_child(_more_label)
	_more_btn = _link_button("")
	_more_btn.pressed.connect(_on_more)
	_more_row.add_child(_more_btn)
	_extra = VBoxContainer.new()
	_extra.add_theme_constant_override("separation", 6)
	box.add_child(_extra)
	_hidden_row = HBoxContainer.new()
	_hidden_row.add_theme_constant_override("separation", 10)
	_hidden_row.visible = false
	box.add_child(_hidden_row)
	_hidden_label = Label.new()
	_hidden_label.add_theme_font_size_override("font_size", 12)
	_hidden_label.add_theme_color_override("font_color", PlayScreen.DIM)
	_hidden_row.add_child(_hidden_label)
	_show_all_btn = Button.new()
	_show_all_btn.text = tr("Show all tables")
	_show_all_btn.flat = true
	_show_all_btn.focus_mode = Control.FOCUS_NONE
	_show_all_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_show_all_btn.add_theme_font_override("font", PlayScreen.inter(600))
	_show_all_btn.add_theme_font_size_override("font_size", 12)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		_show_all_btn.add_theme_color_override(c, PlayScreen.GOLD2)
	for st in ["normal", "hover", "pressed", "focus"]:
		_show_all_btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	_show_all_btn.pressed.connect(func() -> void:
		_show_all = true
		refresh())
	_hidden_row.add_child(_show_all_btn)
	_empty = Label.new()
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.add_theme_font_size_override("font_size", 13)
	_empty.add_theme_color_override("font_color", PlayScreen.DIM)
	_empty.custom_minimum_size = Vector2(0, 60)
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	box.add_child(_empty)


# --- schede --------------------------------------------------------------------------------------

func current_tab() -> String:
	if _user_tab != "":
		return _user_tab
	return "yours" if _yours_count() > 0 else "tables"


func show_tab(id: String) -> void:
	if not (id in TABS):
		return
	var changed := id != current_tab()
	_user_tab = id
	refresh()
	if changed:
		tab_changed.emit(id)


func tab_button(id: String) -> Button:
	return _tab_buttons.get(id)


## Conteggio mostrato sulla scheda `id`.
func tab_count(id: String) -> String:
	match id:
		"tables":
			return str(_list_of("tables").size())
		"queue":
			return str(_queue_rows().size())
		"live":
			var n := int(_lobby_get("matches_in_progress", 0))
			if current_tab() == "live" or n <= 0:
				return str(_live_items().size())
			return "~" + str(n)
		"yours":
			return str(_yours_count())
	return ""


func search_edit() -> LineEdit:
	return _search


func rows() -> Array[NowRow]:
	return _rows.duplicate()


func empty_text() -> String:
	return _empty_text


## "N limited tables not shown", "" se la riga è nascosta.
func hidden_text() -> String:
	return _hidden_label.text if _hidden_row.visible else ""


func show_all_button() -> Button:
	return _show_all_btn


## "3 new tables", "" se la riga è nascosta.
func waiting_text() -> String:
	return _waiting_label.text if _waiting_row.visible else ""


func waiting_button() -> Button:
	return _waiting_btn


## "8 of 12 tables", "" se la riga delle pagine è nascosta.
func more_text() -> String:
	return _more_label.text if _more_row.visible else ""


## "Show 4 more" o "Show fewer".
func more_button() -> Button:
	return _more_btn


func _meta_label() -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", PlayScreen.DIM)
	return l


func _link_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 12)
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, PlayScreen.GOLD2)
	for st in ["normal", "hover", "pressed", "focus"]:
		b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	return b


# --- dati ----------------------------------------------------------------------------------------

func _lobby_get(prop: String, fallback: Variant) -> Variant:
	var l: Node = screen.lobby if screen != null else null
	if l == null:
		return fallback
	var v: Variant = l.get(prop)
	return fallback if v == null else v


func _list_of(id: String) -> Array:
	var prop: String = {"tables": "tables", "mine": "my_tables", "live": "live_matches",
		"matches": "my_matches"}[id]
	var v: Variant = _lobby_get(prop, [])
	return v if v is Array else []


func _queue_info() -> Dictionary:
	var v: Variant = _lobby_get("queue_info", {})
	return v if v is Dictionary else {}


func _queue_rows() -> Array:
	var v: Variant = _lobby_get("queue_entries", [])
	if v is Array and not (v as Array).is_empty():
		return v
	var info := _queue_info()
	return info["rows"] if info.get("rows") is Array else []


func _yours_count() -> int:
	return _list_of("mine").size() + _list_of("matches").size() + _limited_items().size()


func _me() -> Dictionary:
	var s: Node = screen.session if screen != null else null
	var u: Variant = s.get("user") if s != null else null
	return u if u is Dictionary else {}


func _now() -> float:
	return float(screen.clock.call()) if screen != null else Time.get_unix_time_from_system()


## Formato breve del sito (`gx`: il banlist se non è casual e diverso dal gioco, altrimenti il
## gioco): "Pauper", "Constructed", "Commander", "Draft".
static func short_format(bucket: String, format_id: String) -> String:
	var b := "draft" if bucket == "booster" else (bucket if bucket != "" else "constructed")
	if format_id == "" or format_id == Formats.CASUAL:
		return BUCKET_LABELS.get(b, Formats.label(b, format_id))
	return Formats.label(b, format_id)


static func _table_format(t: TableInfo) -> String:
	return short_format(str(t.config.get("format", "constructed")), str(t.config.get("formatId", "")))


## Posti occupati e posti del tavolo (`fx` del sito: `seats.length`, `podSize ?? 2`).
static func _seats(t: TableInfo) -> Vector2i:
	var seated: int = (t.raw["seats"] as Array).size() if t.raw.get("seats") is Array else 0
	var cap := int(t.config.get("podSize", 2)) if t.config.get("podSize") != null else 2
	return Vector2i(seated, cap)


static func _seated_text(t: TableInfo) -> String:
	var s := _seats(t)
	return TranslationServer.translate("%d/%d seated") % [s.x, s.y]


## Durata come la colonna "Running" del sito (`xx`): "just now", "12m", "1h 05m".
static func running(started_iso: String, now: float) -> String:
	var t := iso_to_unix(started_iso)
	if t <= 0.0:
		return ""
	var secs := int(floor(now - t))
	if secs < 60:
		return TranslationServer.translate("just now")
	var mins := secs / 60
	if mins < 60:
		return TranslationServer.translate("%dm") % mins
	return TranslationServer.translate("%dh %02dm") % [mins / 60, mins % 60]


## Attesa come la colonna "Waiting" della coda (`$S`): "12s", "3 min", "1h 5m".
static func waited(secs: float) -> String:
	var n := maxi(0, int(floor(secs)))
	if n < 60:
		return TranslationServer.translate("%ds") % n
	var m := n / 60
	if m < 60:
		return TranslationServer.translate("%d min") % m
	return TranslationServer.translate("%dh %dm") % [m / 60, m % 60]


static func iso_to_unix(s: String) -> float:
	if s.length() < 19:
		return 0.0
	return float(Time.get_unix_time_from_datetime_string(s.substr(0, 19)))


func _rebuild_items() -> Array:
	match current_tab():
		"tables":
			return _table_items()
		"queue":
			return _queue_items()
		"live":
			return _live_items()
		"yours":
			return _yours_items()
	return []


## true per i tavoli della famiglia Limited (`wx` del sito: draft, cioè `booster`, e sealed).
static func is_limited(t: TableInfo) -> bool:
	return str(t.config.get("format", "")) in ["booster", "draft", "sealed"]


## Testo su cui cerca la ricerca dei tavoli (`kx`): nome, host, giocatori seduti, formato e gioco.
static func _table_search(t: TableInfo) -> String:
	var parts := [t.name]
	if t.raw.get("seats") is Array:
		for e in t.raw["seats"]:
			if e is Dictionary and e.get("username") is String and e.get("identityHidden") != true:
				parts.append(e["username"])
	parts.append(_table_format(t))
	var b := str(t.config.get("format", "constructed"))
	parts.append(BUCKET_LABELS.get("draft" if b == "booster" else b, b))
	return " ".join(parts)


func _table_items() -> Array:
	var me := str(_me().get("id", ""))
	var q := _query.strip_edges().to_lower()
	var listed: Array = _list_of("tables").duplicate()
	listed.sort_custom(func(a: TableInfo, b: TableInfo) -> bool:
		return a.is_host(me) and not b.is_host(me))
	var out := []
	var ids := []
	_hidden_limited = 0
	for t: TableInfo in listed:
		ids.append(t.id)
		var limited := is_limited(t)
		if limited and not _show_all:
			if q == "" or _table_search(t).to_lower().contains(q):
				_hidden_limited += 1
			continue
		var s := _seats(t)
		var full := s.x >= s.y or ((t.raw.get("openSeats") is float or t.raw.get("openSeats") is int) and int(t.raw["openSeats"]) <= 0)
		var mine := t.is_host(me)
		var meta := [_table_format(t)]
		var gpm: Variant = t.raw.get("gamesPerMatch", t.config.get("gamesPerMatch"))
		if gpm is float or gpm is int:
			meta.append("Bo%d" % int(gpm))
		meta.append(_seated_text(t))
		if t.is_private:
			meta.append(tr("Private"))
		var ranked: bool = str(t.raw.get("stakes", "")) == "ranked" or t.config.get("ranked") == true
		var item := {"key": "t-" + t.id, "title": t.name, "meta": " · ".join(meta),
			"tag": tr("Host") if mine else (tr("Ranked") if ranked else tr("Casual")),
			"tag_gold": mine or ranked,
			"search": _table_search(t)}
		if mine:
			item["verb"] = tr("Open")
			item["action"] = _open_own.bind(t.id)
		elif full:
			item["verb"] = tr("Full")
			item["off"] = true
		else:
			item["verb"] = tr("Join")
			item["gold"] = true
			item["action"] = _join.bind(t.id)
		out.append(item)
	var own := []
	for t: TableInfo in _list_of("mine"):
		if t.id in ids:
			continue
		own.append({"key": "m-" + t.id, "title": t.name, "meta": _own_table_meta(t),
			"tag": tr("Host") if t.is_host(me) else "", "tag_gold": true, "verb": tr("Open"),
			"action": _open_own.bind(t.id), "search": _table_search(t),
			"section": tr("Your table")})
	return out + own


func _own_table_meta(t: TableInfo) -> String:
	var meta := [_table_format(t), _seated_text(t)]
	if t.is_private:
		meta.append(tr("Private"))
	return " · ".join(meta)


func _queue_items() -> Array:
	var info := _queue_info()
	var names := {}
	var ladder := false
	if info.get("formatOptions") is Array:
		for o in info["formatOptions"]:
			if o is Dictionary:
				names[str(o.get("id", ""))] = str(o.get("displayName", o.get("id", "")))
				ladder = ladder or o.get("ranked") == true
	var lengths := {}
	if info.get("lengthOptions") is Array:
		for o in info["lengthOptions"]:
			if o is Dictionary:
				lengths[str(o.get("value", ""))] = str(o.get("label", ""))
	var you: Variant = info.get("you")
	var my_row := str((you as Dictionary).get("rowId", "")) if you is Dictionary else ""
	var out := []
	for r in _queue_rows():
		if not (r is Dictionary) or not (r.get("formats") is Array):
			continue
		var fmts: Array = (r["formats"] as Array).map(func(f: Variant) -> String: return names.get(str(f), str(f)))
		var who := str(r["username"]) if r.get("username") is String and r["username"] != "" \
			else tr("Anonymous")
		var intents := _intents(r)
		var stakes := _stakes_word(intents, ladder)
		var length := _length_word(intents, lengths, ladder)
		var created := float(r.get("createdAt", 0)) / 1000.0
		var title := ", ".join(fmts)
		var item := {"key": "q-" + str(r.get("rowId", "")), "title": title,
			"meta": func() -> String: return " · ".join([who, length, tr("waiting %s") % waited(_now() - created)]),
			"tag": tr(stakes), "tag_gold": stakes == "Ranked",
			"search": " ".join([who] + fmts + ["ranked" if r.get("ranked") == true else "casual"])}
		if str(r.get("rowId", "")) != my_row and not (you is Dictionary):
			item["verb"] = tr("Queue")
			var summary := "%s · %s · %s" % [title, length, tr(stakes)]
			item["action"] = _queue_for.bind(r, summary)
		out.append(item)
	return out


## `rS` del sito: le intenzioni per formato, o i termini comuni per ogni formato.
static func _intents(r: Dictionary) -> Array:
	if r.get("intents") is Array and not (r["intents"] as Array).is_empty():
		return r["intents"]
	return (r["formats"] as Array).map(func(f: Variant) -> Dictionary:
		return {"format": f, "stakes": r.get("stakes", "either"), "length": r.get("length", "any")})


## `fS` del sito.
static func _stakes_word(intents: Array, ladder: bool) -> String:
	var seen := {}
	for i in intents:
		seen[str((i as Dictionary).get("stakes", ""))] = true
	if seen.size() != 1:
		return "Mixed"
	if not ladder:
		return "Casual"
	var s: String = seen.keys()[0]
	return {"either": "Either", "ranked": "Ranked", "casual": "Casual"}.get(s, "Casual")


## `pS` del sito.
func _length_word(intents: Array, lengths: Dictionary, ladder: bool) -> String:
	var seen := {}
	for i in intents:
		var d := i as Dictionary
		var w := ""
		if ladder and d.get("stakes") == "ranked":
			w = tr("Ladder")
		elif str(d.get("length", "any")) == "any":
			w = tr("Any clock")
		else:
			w = tr(lengths.get(str(d.get("length")), str(d.get("length"))))
		seen[w] = true
	return seen.keys()[0] if seen.size() == 1 else tr("Mixed")


func _live_items() -> Array:
	var me := str(_me().get("username", ""))
	var games := _list_of("live").filter(func(m: MatchListing) -> bool: return not (me in m.players))
	games.sort_custom(func(a: MatchListing, b: MatchListing) -> bool:
		return _started(a) > _started(b))
	var out := []
	for m: MatchListing in games:
		var title := (tr("%s vs %s") % [m.players[0], m.players[1]]) if m.players.size() == 2 \
			else " · ".join(m.players)
		var fmt := short_format(str(m.raw.get("format", "")), str(m.raw.get("formatId", "")))
		var start := str(m.raw.get("startedAt", m.raw.get("createdAt", "")))
		var item := {"key": "l-" + m.match_id, "title": title,
			"meta": func() -> String: return _live_meta(m, fmt, start),
			"search": " ".join(m.players + [fmt])}
		if m.stakes != "":
			item["tag"] = tr("Ranked") if m.stakes == "ranked" else tr("Casual")
			item["tag_gold"] = m.stakes == "ranked"
		if m.watchable:
			item["verb"] = tr("Watch")
			item["action"] = _watch.bind(m.match_id)
		else:
			item["note"] = tr("Closed to watchers")
		out.append(item)
	return out


func _live_meta(m: MatchListing, fmt: String, start: String) -> String:
	var meta := [fmt]
	if m.game_number > 0:
		meta.append(tr("game %d") % m.game_number)
	if m.score != "":
		meta.append(m.score)
	meta.append(tr("%d watching") % m.spectator_count)
	var r := running(start, _now())
	if r != "":
		meta.append(r)
	return " · ".join(meta)


static func _started(m: MatchListing) -> float:
	return iso_to_unix(str(m.raw.get("startedAt", m.raw.get("createdAt", ""))))


func _draft_svc() -> Node:
	return draft if draft != null else get_node_or_null("/root/Draft")


## Voci del Limited in "Yours": draft in corso ("Rejoin") e pool finito da costruire ("Build").
func _limited_items() -> Array:
	var out := []
	var drafts: Variant = _lobby_get("active_drafts", [])
	if drafts is Array:
		for e in drafts:
			if not (e is Dictionary) or str(e.get("lobbyId", "")) == "":
				continue
			var meta := tr("Pack %d · pick %d") % [int(e.get("packNumber", 0)) + 1, int(e.get("pickNumber", 0)) + 1]
			if e.get("yourPick") == true:
				meta += " · " + tr("Your pick")
			out.append({"key": "d-" + str(e["lobbyId"]), "title": tr("Booster draft"), "meta": meta,
				"verb": tr("Rejoin"), "gold": true, "action": _rejoin.bind(str(e["lobbyId"])),
				"search": "draft"})
	var svc := _draft_svc()
	var ref: Dictionary = svc.pool_ref() if svc != null and svc.has_method("pool_ref") else {}
	if not ref.is_empty():
		var sealed := str(ref.get("source", "")) == "sealed"
		out.append({"key": "b-" + str(ref.get("id", "")), "title": tr("Sealed pool") if sealed else tr("Draft pool"),
			"meta": tr("Ready to build"), "verb": tr("Build"), "gold": true, "action": _build_pool.bind(ref),
			"search": "sealed" if sealed else "draft"})
	return out


func _rejoin(lobby_id: String) -> void:
	var svc := _draft_svc()
	if svc == null or screen == null or screen.shell == null:
		return
	if await svc.resume_from_lobby(lobby_id):
		screen.shell.open_draft()
	elif screen.shell.has_method("show_toast"):
		screen.shell.show_toast(str(svc.get("last_error")) if svc.get("last_error") != null else tr("This draft isn't running"))


func _build_pool(ref: Dictionary) -> void:
	if screen != null and screen.shell != null and screen.shell.has_method("open_build"):
		screen.shell.open_build(ref)


func _yours_items() -> Array:
	var me := str(_me().get("id", ""))
	var out := _limited_items()
	for m: MatchListing in _list_of("matches"):
		var opp := m.players[0] if not m.players.is_empty() else tr("Opponent")
		var fmt := short_format(str(m.raw.get("format", "")), str(m.raw.get("formatId", "")))
		var state := tr("In progress") if m.raw.get("started") != false else tr("Starting")
		out.append({"key": "y-" + m.match_id, "title": tr("vs %s") % opp,
			"meta": "%s · %s" % [fmt, state], "verb": tr("Back"), "gold": true,
			"action": _back.bind(m.match_id), "search": "%s %s" % [opp, fmt]})
	for t: TableInfo in _list_of("mine"):
		out.append({"key": "y-" + t.id, "title": t.name, "meta": _own_table_meta(t),
			"tag": tr("Host") if t.is_host(me) else "", "tag_gold": true, "verb": tr("Return"),
			"gold": true, "action": _open_own.bind(t.id),
			"search": "%s %s" % [t.name, _table_format(t)]})
	return out


# --- vista ---------------------------------------------------------------------------------------

func refresh() -> void:
	if _list == null:
		return
	var tab := current_tab()
	for id in TABS:
		var b: Button = _tab_buttons[id]
		var on: bool = id == tab
		for st in ["normal", "hover", "pressed", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0, 0, 0, 0)
			sb.border_color = PlayScreen.GOLD if on else Color(0, 0, 0, 0)
			sb.border_width_bottom = 2
			sb.content_margin_left = 10
			sb.content_margin_right = 6
			sb.content_margin_top = 11
			sb.content_margin_bottom = 10
			b.add_theme_stylebox_override(st, sb)
		b.add_theme_color_override("font_color", PlayScreen.GOLD2 if on else PlayScreen.DIM)
		b.add_theme_color_override("font_hover_color", PlayScreen.GOLD2 if on else PlayScreen.INK)
		b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD2)
		(_tab_counts[id] as Label).text = tab_count(id)

	_rows.clear()
	# Subito, non a fine frame: nessuna riga vecchia resta in giro (nessun bottone di riga chiama
	# `refresh` mentre emette il suo segnale).
	for box in [_list, _extra]:
		for c in box.get_children():
			box.remove_child(c)
			c.free()
	var items := _rebuild_items()
	var q := _query.strip_edges().to_lower()
	var shown := items if q == "" else items.filter(func(i: Dictionary) -> bool:
		return str(i.get("search", "")).to_lower().contains(q))
	var waiting := 0
	var total := 0
	var count := 0
	var rows_out := shown
	if tab in PAGED:
		# I propri tavoli privati ("Your table") stanno fuori dalle pagine, in fondo.
		var main := shown.filter(func(i: Dictionary) -> bool: return str(i.get("section", "")) == "")
		var extra := shown.filter(func(i: Dictionary) -> bool: return str(i.get("section", "")) != "")
		var buf := _buffer(tab, main)
		waiting = buf["waiting"]
		var rows: Array = buf["rows"]
		total = rows.size()
		count = mini(_page_size(tab), total)
		rows_out = rows.slice(0, count) + extra
	var section := ""
	for i: Dictionary in rows_out:
		var sec := str(i.get("section", ""))
		if sec != "" and sec != section:
			var h := Label.new()
			h.text = sec.to_upper()
			h.add_theme_font_override("font", PlayScreen.inter(600))
			h.add_theme_font_size_override("font_size", 12)
			h.add_theme_color_override("font_color", PlayScreen.DIM)
			(_extra if sec != "" else _list).add_child(h)
		section = sec
		var row := NowRow.new(i)
		_rows.append(row)
		# Le sezioni ("Your table") stanno sotto la riga delle pagine.
		(_extra if sec != "" else _list).add_child(row)
	_empty_text = ""
	if shown.is_empty():
		_empty_text = _empty_for(tab, items.is_empty())
	_waiting_row.visible = waiting > 0 and not shown.is_empty()
	_waiting_label.text = _waiting_words(tab, waiting)
	var can_more := total > count
	var can_fewer := count > PAGE
	_more_row.visible = (can_more or can_fewer) and not shown.is_empty()
	_more_label.text = _page_words(tab, count, total)
	_more_btn.text = (tr("Show %d more") % mini(PAGE, total - count)) if can_more else tr("Show fewer")
	_empty.text = _empty_text
	_empty.visible = _empty_text != ""
	var hide_n := _hidden_limited if tab == "tables" and not _show_all else 0
	_hidden_row.visible = hide_n > 0
	_hidden_label.text = (tr("%d limited table not shown") if hide_n == 1
		else tr("%d limited tables not shown")) % hide_n


## Righe ferme (`Bx` del sito). Elenco non fermo (o appena liberato): l'ordine è quello attuale e
## le righe che prima non c'erano sono `fresh`. Fermo: l'ordine di prima, le righe sparite restano
## `gone` (azione spenta, un tavolo "Full") e le nuove si contano in `waiting`.
func _buffer(tab: String, cur: Array) -> Dictionary:
	var by := {}
	for i: Dictionary in cur:
		by[i["key"]] = i
	var seen: Dictionary = _seen.get(tab, {})
	for k in by:
		seen[k] = by[k]
	_seen[tab] = seen
	var prev: Variant = _order.get(tab)
	if not _frozen() or prev == null:
		var keys: Array = cur.map(func(i: Dictionary) -> String: return str(i["key"]))
		var old := {}
		if prev is Array:
			for k in prev:
				old[k] = true
		_order[tab] = keys
		for k in seen.keys():
			if not by.has(k):
				seen.erase(k)
		var rows: Array = []
		for i: Dictionary in cur:
			if prev is Array and not old.has(i["key"]):
				var f := i.duplicate()
				f["fresh"] = true
				rows.append(f)
			else:
				rows.append(i)
		return {"rows": rows, "waiting": 0}
	var rows: Array = []
	var known := {}
	for k in prev:
		known[k] = true
		if by.has(k):
			rows.append(by[k])
		elif seen.has(k):
			var g: Dictionary = seen[k].duplicate()
			g["gone"] = true
			g["off"] = true
			g["fresh"] = false
			if tab == "tables" and g.has("verb"):
				g["verb"] = tr("Full")
				g["gold"] = false
			rows.append(g)
	var waiting := 0
	for k in by:
		if not known.has(k):
			waiting += 1
	return {"rows": rows, "waiting": waiting}


## true con il puntatore o il fuoco sull'elenco: le righe restano ferme.
func _frozen() -> bool:
	if pointer_inside.call():
		return true
	var vp := get_viewport() if is_inside_tree() else null
	var f: Control = vp.gui_get_focus_owner() if vp != null else null
	return f != null and _box != null and _box.is_ancestor_of(f)


## Righe da mostrare nella scheda: `PAGE`, di più dopo "Show N more"; si torna a `PAGE` quando
## cambiano ricerca o filtri (`Rx` del sito).
func _page_size(tab: String) -> int:
	var key := "%s|%s" % [_query.strip_edges(), _show_all]
	if _page_key.get(tab) != key:
		_page_key[tab] = key
		_page[tab] = PAGE
	return int(_page.get(tab, PAGE))


func _on_more() -> void:
	var tab := current_tab()
	if _more_btn.text == tr("Show fewer"):
		_page[tab] = PAGE
	else:
		_page[tab] = _page_size(tab) + PAGE
	refresh()


## Testi interi del sito per tr(): "1 new table", "3 new players", "2 new games".
func _waiting_words(tab: String, n: int) -> String:
	match tab:
		"tables":
			return (tr("%d new table") if n == 1 else tr("%d new tables")) % n
		"queue":
			return (tr("%d new player") if n == 1 else tr("%d new players")) % n
		"live":
			return (tr("%d new game") if n == 1 else tr("%d new games")) % n
	return ""


## "8 of 12 tables", "8 of 9 in the queue", "8 of 20 games".
func _page_words(tab: String, shown_n: int, total: int) -> String:
	match tab:
		"tables":
			return tr("%d of %d tables") % [shown_n, total]
		"queue":
			return tr("%d of %d in the queue") % [shown_n, total]
		"live":
			return tr("%d of %d games") % [shown_n, total]
	return ""


func _process(_dt: float) -> void:
	if _list == null or not is_visible_in_tree():
		return
	var f := _frozen()
	if f != _was_frozen:
		_was_frozen = f
		if not f:
			refresh() # uscendo dall'elenco le righe si aggiornano, come il sito


func _empty_for(tab: String, none: bool) -> String:
	match tab:
		"tables":
			if none and _list_of("tables").is_empty():
				var info := _queue_info()
				var n := maxi(0, _queue_rows().size() - (1 if info.get("you") is Dictionary else 0))
				return tr("No open tables.") + (" " + tr("%d in the queue.") % n if n > 0 else "")
			if _query.strip_edges() != "" or _show_all:
				return tr("No tables match.")
			return tr("No constructed tables open.")
		"queue":
			return tr("Nobody in the queue.") if none else tr("Nobody matches.")
		"live":
			return tr("No games in progress.") if none else tr("No games match.")
		"yours":
			return tr("Nothing of yours is in progress.") if none else tr("Nothing of yours matches.")
	return ""


func _on_tick() -> void:
	if not is_visible_in_tree():
		return
	for r in _rows:
		r.update_meta()


# --- azioni --------------------------------------------------------------------------------------

func _join(id: String) -> void:
	if screen == null or screen.table_busy():
		return
	var err: String = await screen.table_action("join", id)
	if err != "" and screen != null and screen.shell != null:
		screen.shell.show_toast(err)


func _open_own(id: String) -> void:
	if screen != null and screen.shell != null:
		screen.shell.open_table(id)


func _back(id: String) -> void:
	if screen != null and screen.shell != null:
		screen.shell.open_game(id)


func _watch(id: String) -> void:
	if screen != null and screen.shell != null:
		screen.shell.open_spectate(id)


func _queue_for(row: Dictionary, summary: String) -> void:
	if screen != null:
		screen.queue_for(row, summary)
