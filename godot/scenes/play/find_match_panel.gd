class_name FindMatchPanel
extends VBoxContainer
## Scheda "Find a match" di Gioca (mockup lobby-deck-b7c2; sito: `ew`, `ow`, `Cw`, `kw`).
##
## - **Carte dei formati**: i formati fissati (U12, `GET /api/me/format-pins`; senza pin quelli
##   predefiniti del sito, `HC`) più quelli spuntati, poi "All formats…" con l'elenco intero di
##   `formatOptions` (`GET /api/queue`, tramite l'elenco "queue" di `Lobby`). Si spuntano più
##   formati; il deck di ognuno si sceglie da `DeckPicker` (solo i deck adatti). Il rating viene da
##   `GET /api/queue/activity` (`ratings`) e da `you.ratings`.
## - **Opzioni** (U18): "Length" (`lengthOptions`), "Stakes" e "Opponents within" (solo se la coda
##   ha formati ranked, come il sito).
## - **"Find match"**: attivo con almeno un formato spuntato e un deck per ogni formato spuntato che
##   lo vuole (Momir Basic no), fuori da cooldown e server occupati. Chiama `Matchmaking.join` una
##   volta. Durante la ricerca: tempo trascorso `m:ss` da `searching_since`, formati in coda e
##   "Leave queue" (`Matchmaking.cancel`). Il sito non ha un'attesa media: sotto c'è la riga delle
##   partite recenti di `queue/activity` ("N games matching … in the last 2 hours").
## - **"Play vs bot"**: `BotMatch.start` con il deck del primo formato spuntato che ne ha uno
##   (altrimenti si sceglie il deck; un ospite senza deck riceve quello di prova), poi
##   `Shell.open_game`. Gli errori vanno nella riga di stato.
## Le scelte si salvano in `Settings`, sezione `play`.

## Formati fissati predefiniti del sito (`HC`), finché l'utente non ne salva altri.
const DEFAULT_PINS := ["Pauper", "Modern", "Premodern", "Commander"]
const PINS_PATH := "/api/me/format-pins"
const ACTIVITY_PATH := "/api/queue/activity"
## Il sito rilegge `queue/activity` 400 ms dopo l'ultimo cambio e la tiene 60 s (`queueActivity`).
const ACTIVITY_DELAY := 0.4
const ACTIVITY_TTL := 60.0
const COLUMNS := 5
const STAKES := [["casual", "Casual"], ["ranked", "Ranked"], ["either", "Either"]]
const LENGTHS_FALLBACK := [
	{"value": "any", "label": "Any"}, {"value": "quick", "label": "Quick"},
	{"value": "standard", "label": "Standard"}, {"value": "long", "label": "Long"},
]
const GAPS_FALLBACK := [100, 200, 400]
const BOT_PICK := "\nbot"
const Settings_GAP_MIN := 25
const Settings_GAP_MAX := 1000

## Pin letti per utente (`formatPins` del sito ha staleTime infinita: una lettura per sessione).
static var _pins_cache: Dictionary = {}
## Risposte di `queue/activity` per query: {at, data}.
static var _activity_cache: Dictionary = {}
const ACTIVITY_CACHE_MAX := 32


## Svuota le cache di pin e attività (uscita dall'account: la Shell la chiama in `_exit_tree`).
static func clear_caches() -> void:
	_pins_cache.clear()
	_activity_cache.clear()
	_last_decks_cache.clear()


## `GET /api/me/last-decks` → `{lastDecks: [{bucket, formatId, deckId}]}` (`ve` di useAuth): l'ultimo
## deck usato per formato. Una lettura per sessione (il sito la tiene 5 min, `lastDecks`).
const LAST_DECKS_PATH := "/api/me/last-decks"
static var _last_decks_cache: Dictionary = {} # id utente -> Array

var screen: PlayScreen

var _ticked: Array = []
var _deck_of: Dictionary = {}
var _length := "any"
var _stakes := "either"
var _gap := 0
var _pins: Variant = null # null = predefiniti
var _pins_ready := false
var _pin_inflight := false
var _pin_next: Variant = null
var _ratings: Dictionary = {}
var _activity: Dictionary = {}
var _activity_key := ""
var _activity_due := -1.0
var _activity_inflight := ""
var _status := ""
var _status_error := false
var _bot_busy := false
var _pending_preselect := ""
## Termini propri per formato (`overrides` del sito): id -> {stakes, length}.
var _overrides: Dictionary = {}
## Campo "Your own gap": testo in modifica e validità (`K` del sito).
var _gap_text := ""
var _gap_editing := false
## Deck proposti per il bot quando l'elenco dei deck era vuoto (id -> dizionario di BotMatch).
var _bot_choices: Dictionary = {}
## Ultimi deck per formato (null finché non letti) e precompilazione già fatta (`z` del sito).
var _last_decks: Variant = null
var _last_applied := false
var _shown: Array = [null] # mai uguale al primo elenco, anche vuoto

var _grid: CardGrid
var _cards: Dictionary = {} # id -> FormatCard
var _more: Button
var _more_link: Button
var _chips: Dictionary = {} # "group/value" -> Button
var _len_box: Control
var _stakes_box: Control
var _gap_box: Control
var _go_row: HBoxContainer
var _find_btn: Button
var _bot_btn: Button
var _hint: Label
var _search_row: HBoxContainer
var _timer: Label
var _queue_label: Label
var _leave_btn: Button
var _activity_label: Label
var _status_label: Label
var _picker: DeckPicker
var _picker_for := ""
var _all: AllFormatsDialog
var _terms: TermsDialog
var _gap_edit: LineEdit
var _gap_note: Label


## Griglia delle carte: `COLUMNS` per riga, larghe uguali, alte 4/3 della larghezza (mockup 3:4).
class CardGrid extends Container:
	var columns := 5
	var gap := 12.0

	func _card_size() -> Vector2:
		var w := floorf((size.x - gap * (columns - 1)) / columns)
		return Vector2(w, roundf(w * 4.0 / 3.0)) if w > 0.0 else Vector2(120, 160)

	func _count() -> int:
		return get_children().filter(func(c: Node) -> bool: return c is Control and c.visible).size()

	func _get_minimum_size() -> Vector2:
		var rows := ceili(float(_count()) / columns)
		var cs := _card_size()
		return Vector2(0, rows * cs.y + maxi(rows - 1, 0) * gap)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			update_minimum_size()
		elif what == NOTIFICATION_SORT_CHILDREN:
			var cs := _card_size()
			var i := 0
			for c in get_children():
				if not (c is Control) or not c.visible:
					continue
				var col := i % columns
				var row := i / columns
				fit_child_in_rect(c, Rect2(Vector2(col * (cs.x + gap), row * (cs.y + gap)), cs))
				i += 1


## "All formats" del sito (`XC`): cerca, spunta e fissa ogni formato di `formatOptions`.
class AllFormatsDialog extends PopupPanel:
	signal tick_requested(id: String)
	signal pin_requested(id: String, pinned: bool)

	var _filter: LineEdit
	var _list: VBoxContainer
	var _rows: Dictionary = {} # id -> [CheckBox, Button]
	var _options: Array = []
	var _icon_on := PlayScreen.check_icon(true)
	var _icon_off := PlayScreen.check_icon(false)

	func _init() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#1c150e")
		sb.border_color = Color(PlayScreen.GOLD, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(14)
		sb.shadow_color = Color(0, 0, 0, 0.8)
		sb.shadow_size = 18
		for side in ["left", "right"]:
			sb.set("content_margin_" + side, 22)
		for side in ["top", "bottom"]:
			sb.set("content_margin_" + side, 18)
		add_theme_stylebox_override("panel", sb)
		transparent_bg = true
		title = TranslationServer.translate("All formats")
		var box := VBoxContainer.new()
		box.custom_minimum_size = Vector2(480, 0)
		box.add_theme_constant_override("separation", 10)
		add_child(box)
		var t := Label.new()
		t.text = title
		t.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
		t.add_theme_font_size_override("font_size", 18)
		t.add_theme_color_override("font_color", PlayScreen.GOLD2)
		box.add_child(t)
		var sub := Label.new()
		sub.text = TranslationServer.translate("Tick to queue a format now. Pin it to keep it on Play.")
		sub.add_theme_font_size_override("font_size", 13)
		sub.add_theme_color_override("font_color", PlayScreen.DIM)
		box.add_child(sub)
		_filter = LineEdit.new()
		_filter.placeholder_text = TranslationServer.translate("Find a format")
		_filter.add_theme_font_size_override("font_size", 14)
		_filter.text_changed.connect(func(_t: String) -> void: _apply_filter())
		box.add_child(_filter)
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.custom_minimum_size = Vector2(0, 380)
		box.add_child(scroll)
		_list = VBoxContainer.new()
		_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list.add_theme_constant_override("separation", 2)
		scroll.add_child(_list)
		var done := Button.new()
		done.text = TranslationServer.translate("Done")
		done.size_flags_horizontal = Control.SIZE_SHRINK_END
		done.add_theme_font_size_override("font_size", 14)
		done.pressed.connect(hide)
		box.add_child(done)

	## Ricostruisce l'elenco, raggruppato in "Constructed" e "Variants" come il sito (`YC`).
	func set_options(options: Array, ticked: Array, pins: Array) -> void:
		var ids := options.map(func(o: Dictionary) -> String: return str(o["id"]))
		if ids != _options.map(func(o: Dictionary) -> String: return str(o["id"])):
			_options = options.duplicate(true)
			for c in _list.get_children():
				_list.remove_child(c)
				c.queue_free()
			_rows.clear()
			for g in [["constructed", "Constructed"], ["variant", "Variants"]]:
				var items := _options.filter(func(o: Dictionary) -> bool:
					return str(o.get("group", "constructed")) == g[0])
				if items.is_empty():
					continue
				var h := Label.new()
				h.text = TranslationServer.translate(g[1]).to_upper()
				h.add_theme_font_size_override("font_size", 11)
				h.add_theme_color_override("font_color", PlayScreen.DIM)
				h.set_meta("group", true)
				_list.add_child(h)
				for o in items:
					_list.add_child(_row(o))
		for id in _rows:
			var r: Array = _rows[id]
			(r[0] as CheckBox).set_pressed_no_signal(id in ticked)
			var pin: Button = r[1]
			var on: bool = id in pins
			pin.set_meta("on", on)
			pin.text = TranslationServer.translate("Pinned to Play") if on else TranslationServer.translate("Keep on Play")
			pin.tooltip_text = TranslationServer.translate("On Play for good. Press to unpin.") if on \
				else TranslationServer.translate("Keep on Play")
			pin.add_theme_color_override("font_color", PlayScreen.GOLD2 if on else PlayScreen.DIM)
		_apply_filter()

	func _row(o: Dictionary) -> Control:
		var id := str(o["id"])
		var row := HBoxContainer.new()
		row.set_meta("label", str(o.get("displayName", id)).to_lower())
		var cb := CheckBox.new()
		cb.text = str(o.get("displayName", id))
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.add_theme_font_size_override("font_size", 14)
		cb.add_theme_icon_override("checked", _icon_on)
		cb.add_theme_icon_override("unchecked", _icon_off)
		cb.add_theme_constant_override("h_separation", 10)
		cb.toggled.connect(func(_on: bool) -> void: tick_requested.emit(id))
		row.add_child(cb)
		var pin := Button.new()
		pin.flat = true
		pin.focus_mode = Control.FOCUS_NONE
		pin.add_theme_font_size_override("font_size", 12)
		pin.pressed.connect(func() -> void: pin_requested.emit(id, not bool(pin.get_meta("on", false))))
		row.add_child(pin)
		_rows[id] = [cb, pin]
		return row

	func _apply_filter() -> void:
		var q := _filter.text.strip_edges().to_lower()
		for c in _list.get_children():
			if c.has_meta("label"):
				c.visible = q == "" or str(c.get_meta("label")).contains(q)

	func format_ids() -> Array:
		return _rows.keys()

	## Spunta o toglie la spunta (come il clic sulla casella).
	func tick(id: String) -> void:
		if _rows.has(id):
			tick_requested.emit(id)


## "Length and stakes for this format" del sito (`rw`): termini propri di un formato spuntato.
class TermsDialog extends PopupPanel:
	signal terms_changed(id: String, terms: Dictionary)
	signal reset_requested(id: String)

	var _id := ""
	var _box: VBoxContainer

	func _init() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#1c150e")
		sb.border_color = Color(PlayScreen.GOLD, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(14)
		sb.shadow_color = Color(0, 0, 0, 0.8)
		sb.shadow_size = 18
		for side in ["left", "right"]:
			sb.set("content_margin_" + side, 22)
		for side in ["top", "bottom"]:
			sb.set("content_margin_" + side, 18)
		add_theme_stylebox_override("panel", sb)
		transparent_bg = true
		_box = VBoxContainer.new()
		_box.custom_minimum_size = Vector2(400, 0)
		_box.add_theme_constant_override("separation", 10)
		add_child(_box)

	func _label(text: String, size: int, color: Color, font: Font = null) -> Label:
		var l := Label.new()
		l.text = text
		l.add_theme_font_size_override("font_size", size)
		l.add_theme_color_override("font_color", color)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		if font != null:
			l.add_theme_font_override("font", font)
		return l

	## `o`: opzione del formato; `eff`: termini effettivi; `own`: termini propri; `lengths`:
	## [[valore, etichetta, blurb]]; `others`: riepilogo dei termini comuni ("Any clock · Either stakes").
	func open(o: Dictionary, eff: Dictionary, own: bool, ladder: bool, lengths: Array,
			others: String, chip: Callable) -> void:
		_id = str(o["id"])
		var fmt := str(o.get("displayName", _id))
		title = fmt
		for c in _box.get_children():
			_box.remove_child(c)
			c.queue_free()
		_box.add_child(_label(fmt, 18, PlayScreen.GOLD2, PlayScreen.cinzel(700, 1)))
		_box.add_child(_label(TranslationServer.translate("Length and stakes for this format"), 13,
			PlayScreen.DIM))
		_box.add_child(_label(TranslationServer.translate("Length").to_upper(), 11, PlayScreen.DIM))
		var lrow := HFlowContainer.new()
		lrow.add_theme_constant_override("h_separation", 6)
		var len_off: bool = ladder and eff["stakes"] == "ranked"
		for l in lengths:
			var b: Button = chip.call(str(l[1]), eff["length"] == l[0], len_off)
			b.tooltip_text = str(l[2]) if l.size() > 2 else ""
			b.pressed.connect(func() -> void:
				terms_changed.emit(_id, {"stakes": eff["stakes"], "length": str(l[0])}))
			lrow.add_child(b)
		_box.add_child(lrow)
		var note := ""
		if ladder and eff["stakes"] == "ranked":
			note = "Ranked's clock is fixed by its ladder, so this doesn't apply."
		elif ladder and eff["stakes"] == "either":
			note = "Casual games only — ranked uses the ladder's clock."
		if note != "":
			_box.add_child(_label(TranslationServer.translate(note), 12, PlayScreen.DIM))
		if ladder:
			_box.add_child(_label(TranslationServer.translate("Stakes").to_upper(), 11, PlayScreen.DIM))
			if o.get("ranked") == true:
				var srow := HBoxContainer.new()
				srow.add_theme_constant_override("separation", 6)
				for st in FindMatchPanel.STAKES:
					var b: Button = chip.call(TranslationServer.translate(st[1]), eff["stakes"] == st[0], false)
					b.pressed.connect(func() -> void:
						terms_changed.emit(_id, {"stakes": st[0], "length": eff["length"]}))
					srow.add_child(b)
				_box.add_child(srow)
			else:
				_box.add_child(_label(TranslationServer.translate("Casual") + " · " +
					(TranslationServer.translate("No %s ladder") % fmt), 13, PlayScreen.INK))
		if own:
			var same := Button.new()
			same.text = TranslationServer.translate("Same as the others: ") + others
			same.flat = true
			same.alignment = HORIZONTAL_ALIGNMENT_LEFT
			same.add_theme_font_size_override("font_size", 13)
			same.add_theme_color_override("font_color", PlayScreen.GOLD2)
			same.pressed.connect(func() -> void:
				reset_requested.emit(_id)
				hide())
			_box.add_child(same)
		var done := Button.new()
		done.text = TranslationServer.translate("Done")
		done.size_flags_horizontal = Control.SIZE_SHRINK_END
		done.add_theme_font_size_override("font_size", 14)
		done.pressed.connect(hide)
		_box.add_child(done)
		reset_size()
		if not visible:
			popup_centered()

	func format_id() -> String:
		return _id

	## Bottone con il testo `text` (per i test).
	func button(text: String) -> Button:
		for b in find_children("*", "Button", true, false):
			if (b as Button).text == text:
				return b
		return null


func _init(owner_screen: PlayScreen = null) -> void:
	screen = owner_screen
	add_theme_constant_override("separation", 16)


func _ready() -> void:
	_load_settings()
	_build()
	var lobby: Node = screen.lobby
	if lobby != null and lobby.has_signal("list_updated"):
		lobby.list_updated.connect(_on_list_updated)
	var mm: Node = screen.matchmaking
	if mm != null and mm.has_signal("status_changed"):
		mm.status_changed.connect(_on_mm_status)
	var dk: Node = screen.decks
	if dk != null and dk.has_signal("list_changed"):
		dk.list_changed.connect(_on_decks_changed)
	var cat: Node = screen.catalog
	if cat != null and cat.has_signal("texture_ready"):
		cat.texture_ready.connect(_on_texture_ready)
	var ses: Node = screen.session
	if ses != null and ses.has_signal("signed_out"):
		ses.signed_out.connect(_on_signed_out)
	_load_pins()
	_load_last_decks()
	_schedule_activity()
	refresh()


# --- costruzione ---------------------------------------------------------------------------------

func _build() -> void:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	var hint := Label.new()
	hint.text = tr("Tick to queue a format now. Pin it to keep it on Play.")
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", PlayScreen.DIM)
	hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(hint)
	# "All formats…" come link del sito quando l'ultima riga delle carte è piena.
	_more_link = Button.new()
	_more_link.text = "+ " + tr("All formats…")
	_more_link.flat = true
	_more_link.focus_mode = Control.FOCUS_NONE
	_more_link.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_more_link.add_theme_font_override("font", PlayScreen.inter(600))
	_more_link.add_theme_font_size_override("font_size", 13)
	_more_link.add_theme_color_override("font_color", PlayScreen.GOLD2)
	_more_link.add_theme_color_override("font_hover_color", PlayScreen.INK)
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		_more_link.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	_more_link.pressed.connect(_open_all_formats)
	head.add_child(_more_link)

	_grid = CardGrid.new()
	_grid.columns = COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_grid)
	_more = Button.new()
	_more.text = "+\n" + tr("All formats…")
	_more.focus_mode = Control.FOCUS_NONE
	_more.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_more.add_theme_font_size_override("font_size", 13)
	_more.add_theme_color_override("font_color", PlayScreen.DIM)
	_more.add_theme_color_override("font_hover_color", PlayScreen.GOLD2)
	_more.add_theme_color_override("font_disabled_color", Color(PlayScreen.DIM, 0.5))
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.05 if s == "hover" else 0.03)
		sb.border_color = Color(PlayScreen.GOLD, 0.5) if s == "hover" else Color(1, 1, 1, 0.18)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(10)
		_more.add_theme_stylebox_override(s, sb)
	_more.pressed.connect(_open_all_formats)
	_grid.add_child(_more)

	var opts := GridContainer.new()
	opts.columns = 2
	opts.add_theme_constant_override("h_separation", 18)
	opts.add_theme_constant_override("v_separation", 12)
	add_child(opts)
	_len_box = _chip_group("length", tr("Length"), [])
	opts.add_child(_len_box)
	var stakes := []
	for s in STAKES:
		stakes.append([s[0], tr(s[1])])
	_stakes_box = _chip_group("stakes", tr("Stakes"), stakes)
	opts.add_child(_stakes_box)
	_gap_box = _chip_group("rating_range", tr("Opponents within"), [])
	opts.add_child(_gap_box)
	var gline: HBoxContainer = _gap_box.get_meta("line")
	var pm := Label.new()
	pm.text = "±"
	pm.add_theme_font_size_override("font_size", 13)
	pm.add_theme_color_override("font_color", PlayScreen.DIM)
	pm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gline.add_child(pm)
	_gap_edit = LineEdit.new()
	_gap_edit.placeholder_text = tr("other")
	_gap_edit.max_length = 4
	_gap_edit.custom_minimum_size = Vector2(66, 0)
	_gap_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gap_edit.add_theme_font_size_override("font_size", 13)
	_gap_edit.text_changed.connect(_on_gap_text)
	_gap_edit.text_submitted.connect(func(_t: String) -> void: _commit_gap())
	_gap_edit.focus_exited.connect(_commit_gap)
	gline.add_child(_gap_edit)
	_gap_note = Label.new()
	_gap_note.add_theme_font_size_override("font_size", 12)
	_gap_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gline.add_child(_gap_note)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 2)
	add_child(spacer)

	_go_row = HBoxContainer.new()
	_go_row.add_theme_constant_override("separation", 14)
	add_child(_go_row)
	_find_btn = Button.new()
	_find_btn.text = tr("Find match")
	_find_btn.focus_mode = Control.FOCUS_NONE
	_find_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_find_btn.add_theme_font_override("font", PlayScreen.cinzel(700, 2))
	_find_btn.add_theme_font_size_override("font_size", 20)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_find_btn.add_theme_color_override(c, PlayScreen.DARK)
	_find_btn.add_theme_color_override("font_disabled_color", Color(PlayScreen.GOLD2, 0.5))
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		_find_btn.add_theme_stylebox_override(s, _gold_style(s))
	_find_btn.pressed.connect(_on_find)
	_go_row.add_child(_find_btn)
	_bot_btn = _ghost(tr("Play vs bot"))
	_bot_btn.pressed.connect(_on_bot)
	_go_row.add_child(_bot_btn)
	_hint = Label.new()
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", PlayScreen.DIM)
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_go_row.add_child(_hint)

	_search_row = HBoxContainer.new()
	_search_row.add_theme_constant_override("separation", 18)
	add_child(_search_row)
	var sbox := VBoxContainer.new()
	sbox.add_theme_constant_override("separation", 0)
	_search_row.add_child(sbox)
	var st := Label.new()
	st.text = tr("Searching").to_upper()
	st.add_theme_font_override("font", PlayScreen.cinzel(700, 2))
	st.add_theme_font_size_override("font_size", 13)
	st.add_theme_color_override("font_color", PlayScreen.GOLD)
	sbox.add_child(st)
	_timer = Label.new()
	_timer.text = "0:00"
	_timer.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_timer.add_theme_font_size_override("font_size", 32)
	_timer.add_theme_color_override("font_color", PlayScreen.GOLD2)
	sbox.add_child(_timer)
	_queue_label = Label.new()
	_queue_label.add_theme_font_size_override("font_size", 14)
	_queue_label.add_theme_color_override("font_color", PlayScreen.INK)
	_queue_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_queue_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_queue_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_search_row.add_child(_queue_label)
	_leave_btn = _ghost(tr("Leave queue"))
	_leave_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_leave_btn.pressed.connect(_on_leave)
	_search_row.add_child(_leave_btn)

	_activity_label = Label.new()
	_activity_label.add_theme_font_size_override("font_size", 13)
	_activity_label.add_theme_color_override("font_color", PlayScreen.DIM)
	_activity_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_activity_label)
	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status_label)

	_picker = DeckPicker.new()
	_picker.catalog = screen.catalog
	_picker.picked.connect(_on_deck_picked)
	add_child(_picker)
	_terms = TermsDialog.new()
	_terms.terms_changed.connect(_set_terms)
	_terms.reset_requested.connect(_reset_terms)
	add_child(_terms)
	_all = AllFormatsDialog.new()
	_all.tick_requested.connect(toggle)
	_all.pin_requested.connect(_set_pin)
	add_child(_all)


func _chip_group(group: String, label: String, items: Array) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var l := Label.new()
	l.text = label.to_upper()
	l.add_theme_font_size_override("font_size", 11)
	l.add_theme_color_override("font_color", PlayScreen.DIM)
	box.add_child(l)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	box.add_child(line)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	line.add_child(row)
	box.set_meta("row", row)
	box.set_meta("line", line)
	box.set_meta("group", group)
	_fill_chips(box, items)
	return box


## Sostituisce i chip del gruppo se i valori cambiano. `items`: [[valore, etichetta, suggerimento?]].
func _fill_chips(box: VBoxContainer, items: Array) -> void:
	var row: HBoxContainer = box.get_meta("row")
	var group: String = box.get_meta("group")
	var want := items.map(func(i: Array) -> String: return str(i[0]) + "=" + str(i[1]))
	if box.get_meta("items", []) == want:
		return
	box.set_meta("items", want)
	for c in row.get_children():
		row.remove_child(c)
		c.queue_free()
	for k in _chips.keys():
		if str(k).begins_with(group + "/"):
			_chips.erase(k)
	for i in items:
		var b := Button.new()
		b.text = str(i[1])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", PlayScreen.inter(600))
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", PlayScreen.INK)
		b.add_theme_color_override("font_hover_color", PlayScreen.INK)
		b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD2)
		b.add_theme_color_override("font_hover_pressed_color", PlayScreen.GOLD2)
		b.add_theme_color_override("font_disabled_color", Color(PlayScreen.DIM, 0.7))
		for s in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(s, _chip_style(s))
		if i.size() > 2:
			b.tooltip_text = str(i[2])
		var value: Variant = i[0]
		b.pressed.connect(_on_chip.bind(group, value))
		_chips[group + "/" + str(value)] = b
		row.add_child(b)


func _chip_style(state: String) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var on: bool = state in ["pressed", "hover_pressed", "disabled_on"]
	sb.bg_color = Color(PlayScreen.GOLD, 0.18) if on else Color(1, 1, 1, 0.04)
	sb.border_color = PlayScreen.GOLD if on else (Color(PlayScreen.GOLD, 0.5) if state == "hover" else PlayScreen.LINE)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 13
	sb.content_margin_right = 13
	sb.content_margin_top = 5
	sb.content_margin_bottom = 6
	if state == "disabled":
		sb.bg_color = Color(1, 1, 1, 0.02)
	elif state == "disabled_on":
		sb.bg_color = Color(PlayScreen.GOLD, 0.12)
		sb.border_color = Color(PlayScreen.GOLD, 0.7)
	return sb


func _gold_style(state: String) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PlayScreen.GOLD.lightened(0.12) if state == "hover" else PlayScreen.GOLD
	sb.border_color = PlayScreen.GOLD2
	if state == "disabled":
		sb.bg_color = Color(PlayScreen.GOLD, 0.14)
		sb.border_color = Color(PlayScreen.GOLD, 0.45)
		sb.set_border_width_all(1)
	sb.border_width_top = 1
	sb.set_corner_radius_all(999)
	if state != "disabled":
		sb.shadow_color = Color(PlayScreen.GOLD, 0.35)
		sb.shadow_size = 10
	sb.content_margin_left = 34
	sb.content_margin_right = 34
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _ghost(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_color_override("font_color", PlayScreen.INK)
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.11 if s == "hover" else 0.07)
		sb.border_color = Color(1, 1, 1, 0.16)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(999)
		sb.content_margin_left = 20
		sb.content_margin_right = 20
		sb.content_margin_top = 9
		sb.content_margin_bottom = 9
		b.add_theme_stylebox_override(s, sb)
	return b


# --- dati ----------------------------------------------------------------------------------------

## `formatOptions` di `GET /api/queue`; finché non è letto, i formati da deck di `Formats.ALL`
## (constructed e commander) più Freeplay, senza ladder.
func options() -> Array:
	var info: Variant = screen.lobby.get("queue_info") if screen.lobby != null else null
	if info is Dictionary and info.get("formatOptions") is Array and not info["formatOptions"].is_empty():
		var out := []
		for o in info["formatOptions"]:
			if o is Dictionary and str(o.get("id", "")) != "":
				out.append(o)
		return out
	var fb := []
	for f in Formats.ALL:
		if f["bucket"] in ["constructed", "commander"] and not fb.any(func(o): return o["id"] == f["format_id"]):
			fb.append({"id": f["format_id"], "displayName": f["label"], "bucket": f["bucket"],
				"formatId": f["format_id"], "group": "constructed" if f["bucket"] == "constructed" else "variant",
				"ranked": false})
	fb.append({"id": "freeplay", "displayName": "Freeplay", "bucket": "freeplay", "formatId": "casual",
		"group": "variant", "ranked": false})
	return fb


func _option(id: String) -> Dictionary:
	for o in options():
		if str(o["id"]) == id:
			return o
	return {}


func _queue_info() -> Dictionary:
	var info: Variant = screen.lobby.get("queue_info") if screen.lobby != null else null
	return info if info is Dictionary else {}


## true se almeno un formato della coda ha un ladder (`Ux` del sito).
func any_ladder() -> bool:
	return options().any(func(o: Dictionary) -> bool: return o.get("ranked") == true)


func _pins_list() -> Array:
	return _pins if _pins is Array else DEFAULT_PINS


## Carte mostrate: fissati, poi spuntati (`KC` del sito), solo formati esistenti.
func shown_formats() -> Array:
	var ids := options().map(func(o: Dictionary) -> String: return str(o["id"]))
	var out := []
	for id in _pins_list() + _ticked:
		if id in ids and not (id in out):
			out.append(id)
	return out


func ticked() -> Array:
	return _ticked.duplicate()


func _deck_list() -> Array:
	var d: Node = screen.decks
	if d == null:
		return []
	var v: Variant = d.get("decks")
	return v if v is Array else []


func _deck(id: String) -> Deck:
	if id == "":
		return null
	for d in _deck_list():
		if d is Deck and d.id == id:
			return d
	return null


## Deck scelto per il formato `id` ("" se nessuno o se non è più tra i deck).
func deck_for(id: String) -> String:
	var d := _deck(str(_deck_of.get(id, "")))
	return d.id if d != null else ""


func _needs_deck(o: Dictionary) -> bool:
	return not (str(o.get("formatId", o.get("id", ""))) in Formats.NO_DECK_FORMAT_IDS)


func _status_mm() -> String:
	var t := _mm_text("status")
	return t if t != "" else "idle"


func _mm_text(prop: String) -> String:
	var mm: Node = screen.matchmaking
	var v: Variant = mm.get(prop) if mm != null else null
	return v if v is String else ""


func _mm_num(prop: String) -> float:
	var mm: Node = screen.matchmaking
	var v: Variant = mm.get(prop) if mm != null else null
	return float(v) if v is float or v is int else 0.0


func searching() -> bool:
	return _status_mm() in ["joining", "searching", "cancelling"]


func _locked() -> bool:
	return searching() or _bot_busy


func _now() -> float:
	return float(screen.clock.call())


## true quando `GET /api/queue` è letta: prima ranked e ladder non si conoscono e il corpo della
## coda sarebbe sbagliato (il sito: `W = M ? tS(M, j) : null`).
func queue_loaded() -> bool:
	var fo: Variant = _queue_info().get("formatOptions")
	return fo is Array and not fo.is_empty()


## Limiti di "Opponents within" (`ratingRangeBounds`, 25–1000).
func gap_bounds() -> Vector2i:
	var b: Variant = _queue_info().get("ratingRangeBounds")
	if b is Dictionary and (b.get("min") is int or b.get("min") is float) \
			and (b.get("max") is int or b.get("max") is float):
		return Vector2i(int(b["min"]), int(b["max"]))
	return Vector2i(Settings_GAP_MIN, Settings_GAP_MAX)


func _gap_valid(v: int) -> bool:
	var b := gap_bounds()
	return v == 0 or (v >= b.x and v <= b.y)


## true se il gap si applica: un formato spuntato ranked con stakes diverso da casual (`Qx`).
func gap_applies() -> bool:
	if not any_ladder():
		return false
	return _ticked.any(func(id: String) -> bool:
		var o := _option(id)
		return o.get("ranked") == true and effective_terms(id)["stakes"] != "casual")


## Gap in modifica non valido (`K` del sito).
func _gap_bad() -> bool:
	if not _gap_editing or _gap_text == "":
		return false
	return not (_gap_text.is_valid_int() and _gap_valid(_gap_text.to_int()) and _gap_text.to_int() > 0)


## Motivo per cui "Find match" è spento ("" se è acceso): testi del sito (`oe`). Il deck non
## blocca: il sito lo sceglie anche nel tavolo abbinato.
func hint_text() -> String:
	if not queue_loaded():
		return tr("Loading…")
	var ticked_opts := _ticked.map(_option).filter(func(o: Dictionary) -> bool: return not o.is_empty())
	if ticked_opts.is_empty():
		return tr("Tick at least one format.")
	if _mm_num("cooldown_until") > _now():
		return tr("Matchmaking is paused.")
	if _mm_num("busy_until") > _now():
		return tr("New games are paused for a moment.")
	if gap_applies() and (_gap_bad() or not _gap_valid(_gap)):
		var b := gap_bounds()
		return tr("Enter %d to %d.") % [b.x, b.y]
	return ""


## Suggerimento (non blocca): il primo formato spuntato che vuole un deck e non ce l'ha.
func suggestion_text() -> String:
	for id in _ticked:
		var o := _option(id)
		if not o.is_empty() and _needs_deck(o) and deck_for(id) == "":
			return tr("Choose a %s deck") % str(o.get("displayName", id))
	return ""


## Termini effettivi del formato `id` (`Wx` del sito): propri o comuni; con un ladder i formati
## non ranked sono sempre casual, senza ladder "either".
func effective_terms(id: String) -> Dictionary:
	var r: Dictionary = _overrides.get(id, {"stakes": _stakes, "length": _length})
	if not any_ladder():
		return {"stakes": "either", "length": r["length"]}
	if _option(id).get("ranked") == true:
		return {"stakes": r["stakes"], "length": r["length"]}
	return {"stakes": "casual", "length": r["length"]}


func _length_label(v: String) -> String:
	var lo: Variant = _queue_info().get("lengthOptions")
	for l in (lo if lo is Array and not lo.is_empty() else LENGTHS_FALLBACK):
		if l is Dictionary and str(l.get("value", "")) == v:
			return str(l.get("label", v))
	return v


## Riepilogo dei termini (`lS` del sito): ["Ranked", "ladder clock"] oppure [durata, stakes].
func terms_summary(t: Dictionary) -> Array:
	var clock := tr("Any clock") if t["length"] == "any" else _length_label(t["length"])
	if t["stakes"] == "ranked":
		return [tr("Ranked"), tr("ladder clock")]
	if any_ladder():
		return [clock, {"casual": tr("Casual"), "either": tr("Either stakes")}.get(t["stakes"], tr("Casual"))]
	return [clock, tr("Casual")]


func can_find() -> bool:
	return hint_text() == "" and not _locked() and _status_mm() in ["idle", "found"]


# --- azioni --------------------------------------------------------------------------------------

## Spunta o toglie la spunta del formato `id` (clic sulla carta o nell'elenco completo).
func toggle(id: String) -> void:
	if _locked() or _option(id).is_empty():
		return
	if id in _ticked:
		_ticked.erase(id)
	else:
		_ticked.append(id)
	_changed()


## Sceglie il deck `deck_id` per il formato `id` ("" toglie la scelta).
func set_deck(id: String, deck_id: String) -> void:
	if deck_id == "":
		_deck_of.erase(id)
	else:
		_deck_of[id] = deck_id
	_changed()


func open_deck_picker(id: String) -> void:
	var o := _option(id)
	if o.is_empty() or _locked():
		return
	var fmt := str(o.get("displayName", id))
	var list := DeckPicker.fitting(_deck_list(), str(o.get("bucket", "constructed")),
		str(o.get("formatId", id)))
	var current := deck_for(id)
	_picker_for = id
	var heading := (tr("Change your %s deck") if current != "" else tr("Choose a %s deck")) % fmt
	_picker.open(list, heading, current, tr("No %s deck") % fmt)


func deck_picker() -> DeckPicker:
	return _picker


func all_formats_dialog() -> AllFormatsDialog:
	return _all


func _open_all_formats() -> void:
	if _locked():
		return
	_all.set_options(options(), _ticked, _pins_list())
	_all.reset_size()
	_all.popup_centered()


func _on_deck_picked(deck_id: String) -> void:
	var id := _picker_for
	_picker_for = ""
	if id == BOT_PICK:
		if _bot_choices.has(deck_id):
			_start_bot(_bot_choices[deck_id])
			return
		var d := _deck(deck_id)
		if d != null:
			_start_bot(_bot_dict(d))
		return
	if id == "":
		return
	_deck_of[id] = deck_id
	if not (id in _ticked):
		_ticked.append(id) # come il sito (`qx`): scegliere il deck spunta il formato
	_changed()


func _on_chip(group: String, value: Variant) -> void:
	match group:
		"length":
			_length = str(value)
		"stakes":
			_stakes = str(value)
		"rating_range":
			_gap = int(value)
			_gap_editing = false
			_gap_text = ""
	if group in ["length", "stakes"]:
		# Come `Xx`: i termini propri uguali ai nuovi comuni non sono più propri.
		for id in _overrides.keys():
			if _overrides[id]["stakes"] == _stakes and _overrides[id]["length"] == _length:
				_overrides.erase(id)
	_changed()


## Termini propri del formato `id` (`Jx`): uguali ai comuni = nessun termine proprio.
func _set_terms(id: String, t: Dictionary) -> void:
	if t["stakes"] == _stakes and t["length"] == _length:
		_overrides.erase(id)
	else:
		_overrides[id] = {"stakes": str(t["stakes"]), "length": str(t["length"])}
	_changed()
	_open_terms_dialog(id, false)


func _reset_terms(id: String) -> void:
	_overrides.erase(id)
	_changed()


func open_terms(id: String) -> void:
	_open_terms_dialog(id, true)


func _open_terms_dialog(id: String, force: bool) -> void:
	var o := _option(id)
	if o.is_empty() or _locked() or not (id in _ticked):
		return
	if not force and not (_terms.visible and _terms.format_id() == id):
		return
	var common := terms_summary({"stakes": _stakes if any_ladder() else "either", "length": _length})
	_terms.open(o, effective_terms(id), _overrides.has(id), any_ladder(), _lengths(),
		"%s · %s" % common, func(text: String, on: bool, off: bool) -> Button:
			var b := Button.new()
			b.text = text
			b.toggle_mode = true
			b.button_pressed = on
			b.disabled = off
			b.focus_mode = Control.FOCUS_NONE
			b.add_theme_font_override("font", PlayScreen.inter(600))
			b.add_theme_font_size_override("font_size", 13)
			b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD2)
			b.add_theme_color_override("font_hover_pressed_color", PlayScreen.GOLD2)
			for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
				b.add_theme_stylebox_override(st, _chip_style(st))
			return b)


func terms_dialog() -> TermsDialog:
	return _terms


func _lengths() -> Array:
	var out := []
	var lo: Variant = _queue_info().get("lengthOptions")
	for l in (lo if lo is Array and not lo.is_empty() else LENGTHS_FALLBACK):
		if l is Dictionary:
			out.append([str(l.get("value", "")), str(l.get("label", "")), str(l.get("blurb", ""))])
	return out


## Campo "Your own gap": solo cifre, al massimo 4 (come `cw` del sito).
func _on_gap_text(t: String) -> void:
	var digits := ""
	for ch in t:
		if ch >= "0" and ch <= "9":
			digits += ch
	digits = digits.substr(0, 4)
	if digits != t:
		_gap_edit.text = digits
		_gap_edit.caret_column = digits.length()
	_gap_text = digits
	_gap_editing = true
	refresh()


## Conferma del gap scritto (Invio o uscita dal campo): valido → diventa il gap, altrimenti si
## torna al valore di prima.
func _commit_gap() -> void:
	if not _gap_editing:
		return
	_gap_editing = false
	var t := _gap_text
	_gap_text = ""
	if t != "" and t.is_valid_int() and t.to_int() > 0 and _gap_valid(t.to_int()):
		_gap = t.to_int()
		_changed()
		return
	refresh()


func gap_edit() -> LineEdit:
	return _gap_edit


func _changed() -> void:
	_save_settings()
	_schedule_activity()
	refresh()


func _on_find() -> void:
	# "Find match" non prende il focus: un gap scritto senza Invio va confermato qui.
	_commit_gap()
	if not can_find():
		return
	var sel := []
	for id in _ticked:
		var o := _option(id)
		if o.is_empty():
			continue
		var e := {"format_id": id, "deck_id": deck_for(id), "ranked": o.get("ranked") == true}
		if _overrides.has(id):
			e["stakes"] = _overrides[id]["stakes"]
			e["length"] = _overrides[id]["length"]
		sel.append(e)
	_set_status("")
	var mm: Node = screen.matchmaking
	if mm == null or not mm.has_method("join"):
		return
	await mm.join(sel, _stakes, _length, _gap, any_ladder())
	if is_instance_valid(self):
		refresh()


func _on_leave() -> void:
	var mm: Node = screen.matchmaking
	if mm == null or not mm.has_method("cancel") or _status_mm() != "searching":
		return
	await mm.cancel()
	if is_instance_valid(self):
		refresh()


## "Play vs bot": il deck del primo formato spuntato che ne ha uno; altrimenti si sceglie.
func _on_bot() -> void:
	if _bot_busy or searching():
		return
	for id in _ticked:
		var d := _deck(deck_for(id))
		if d != null:
			_start_bot(_bot_dict(d))
			return
	var all := _deck_list()
	if not all.is_empty():
		_picker_for = BOT_PICK
		_picker.open(all, tr("Choose your deck"))
		return
	# Elenco vuoto (forse non ancora arrivato o fallito): si rilegge. Si parte da soli solo con il
	# deck di prova appena creato per l'ospite; altrimenti l'utente sceglie dall'elenco letto.
	_bot_busy = true
	_set_status(tr("Loading decks…"))
	var r: Variant = await screen.practice_decks.call()
	if not is_instance_valid(self):
		return
	_bot_busy = false
	var list: Array = r.get("decks", []) if r is Dictionary else []
	if list.is_empty():
		_set_status(BotMatch.last_error if BotMatch.last_error != "" \
			else tr("Build a deck on endstep.cc to play vs bot."), true)
		return
	var dk: Node = screen.decks
	if dk != null and dk.has_method("load_list"):
		dk.load_list()
	if r.get("created") == true:
		_set_status("")
		_start_bot(list[0])
		return
	_set_status("")
	_bot_choices.clear()
	var shown: Array[Deck] = []
	for d in list:
		if d is Dictionary and str(d.get("id", "")) != "":
			_bot_choices[str(d["id"])] = d
			shown.append(Deck.from_dict({"id": d["id"], "name": d.get("name", ""),
				"format": d.get("format", ""), "formatId": d.get("formatId", "")}))
	_picker_for = BOT_PICK
	_picker.open(shown, tr("Choose your deck"))


static func _bot_dict(d: Deck) -> Dictionary:
	return {"id": d.id, "name": d.name, "format": d.format, "formatId": d.format_id,
		"commanders": d.commanders.size()}


func _start_bot(deck: Dictionary) -> void:
	_bot_busy = true
	_set_status(tr("Creating the table vs bot…"))
	var r: Dictionary = await screen.start_bot.call(deck)
	if not is_instance_valid(self):
		return
	_bot_busy = false
	_bot_choices.clear()
	var id := str(r.get("match_id", ""))
	if id == "":
		_set_status(str(r.get("error", "")), true)
		return
	_set_status(tr("Resuming your open game") if r.get("resumed") == true else "")
	if screen.shell != null and screen.shell.has_method("open_game"):
		screen.shell.open_game(id)


func _set_status(text: String, error: bool = false) -> void:
	_status = text
	_status_error = error
	refresh()


## "Play with this deck": formato del deck (stesso bucket e formatId; senza formatId: casual per
## constructed, Commander per commander), spuntato con quel deck.
func preselect(deck_id: String) -> void:
	var d := _deck(deck_id)
	if d == null:
		_pending_preselect = deck_id # l'elenco dei deck non è ancora arrivato
		return
	_pending_preselect = ""
	var fid := d.format_id
	if fid == "":
		fid = {"constructed": "casual", "commander": "Commander"}.get(d.format, "")
	var pick := ""
	for o in options():
		var ob := str(o.get("bucket", "constructed"))
		if d.format == "freeplay" and ob == "freeplay":
			pick = str(o["id"])
			break
		if ob == d.format and str(o.get("formatId", o["id"])) == fid:
			pick = str(o["id"])
			break
	if pick == "":
		_set_status(tr("This deck has no format to queue in."), true)
		return
	_deck_of[pick] = d.id
	if not (pick in _ticked):
		_ticked.append(pick)
	_changed()


## "Queue" di una riga di "In queue" (`iS` del sito): formati, stakes e length di quel giocatore,
## con i termini propri per formato dalle sue `intents`. Non entra in coda. Restituisce le scelte
## di prima per l'annullamento (`restore_selection`); {} se la ricerca è in corso.
func set_to_theirs(row: Dictionary) -> Dictionary:
	if _locked() or not (row.get("formats") is Array):
		return {}
	var prev := {"ticked": _ticked.duplicate(), "stakes": _stakes, "length": _length,
		"overrides": _overrides.duplicate(true)}
	_ticked = []
	for f in row["formats"]:
		if f is String and not (f in _ticked):
			_ticked.append(f)
	_stakes = str(row.get("stakes", "either"))
	_length = str(row.get("length", "any"))
	_overrides = {}
	if row.get("intents") is Array:
		for i in row["intents"]:
			if i is Dictionary and i.get("format") is String:
				var t := {"stakes": str(i.get("stakes", _stakes)), "length": str(i.get("length", _length))}
				if t["stakes"] != _stakes or t["length"] != _length:
					_overrides[i["format"]] = t
	_changed()
	return prev


func restore_selection(prev: Dictionary) -> void:
	if prev.is_empty() or _locked():
		return
	_ticked = (prev["ticked"] as Array).duplicate()
	_stakes = prev["stakes"]
	_length = prev["length"]
	_overrides = (prev["overrides"] as Dictionary).duplicate(true)
	_changed()


func close_popups() -> void:
	if _picker.visible:
		_picker.hide()
	if _all.visible:
		_all.hide()


# --- pin (U12) -----------------------------------------------------------------------------------

func _user_id() -> String:
	var u: Variant = screen.session.get("user") if screen.session != null else null
	return str((u as Dictionary).get("id", "")) if u is Dictionary else ""


func _api() -> ApiClient:
	var a: Variant = screen.session.get("api") if screen.session != null else null
	return a if a is ApiClient else null


func _load_pins() -> void:
	var uid := _user_id()
	if _pins_cache.has(uid):
		_pins = _pins_cache[uid]
		_pins_ready = true
		return
	var a := _api()
	if a == null:
		return
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, PINS_PATH)
	if not is_instance_valid(self):
		return
	if not r.ok or not (r.data is Dictionary):
		Log.warn("play: pin non letti (HTTP %d, %s)" % [r.status, r.error])
		return
	var p: Variant = r.data.get("pins")
	_pins = (p as Array).filter(func(x): return x is String) if p is Array else null
	_pins_cache[uid] = _pins
	_pins_ready = true
	refresh()


func _load_last_decks() -> void:
	var uid := _user_id()
	if _last_decks_cache.has(uid):
		_last_decks = _last_decks_cache[uid]
		return
	var a := _api()
	if a == null:
		return
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, LAST_DECKS_PATH)
	if not is_instance_valid(self):
		return
	var list: Array = []
	if r.ok and r.data is Dictionary and r.data.get("lastDecks") is Array:
		for e in r.data["lastDecks"]:
			if e is Dictionary and str(e.get("deckId", "")) != "":
				list.append(e)
		_last_decks_cache[uid] = list
	else:
		# Come il sito (`R([])` su errore): niente precompilazione, nessun nuovo tentativo.
		Log.warn("play: last-decks non letti (HTTP %d, %s)" % [r.status, r.error])
	_last_decks = list
	refresh()


## Precompila i deck dall'ultimo usato (`z` del sito), una volta, con coda, deck e ultimi deck letti:
## per ogni formato senza un deck valido scelto si prende quello dello stesso bucket e formatId,
## se esiste ancora; un deck scelto che non esiste più si toglie.
func _apply_last_decks() -> bool:
	if _last_applied or not (_last_decks is Array) or not queue_loaded() or not _decks_loaded():
		return false
	_last_applied = true
	var ids := {}
	for d in _deck_list():
		if d is Deck:
			ids[d.id] = true
	var changed := false
	for o in options():
		var id := str(o["id"])
		var cur := str(_deck_of.get(id, ""))
		if cur != "" and ids.has(cur):
			continue
		var hit: Variant = null
		for e in _last_decks:
			if str(e.get("bucket", "")) == str(o.get("bucket", "constructed")) \
					and str(e.get("formatId", "")) == str(o.get("formatId", id)):
				hit = e
				break
		if hit != null and ids.has(str(hit["deckId"])):
			_deck_of[id] = str(hit["deckId"])
			changed = true
		elif cur != "":
			_deck_of.erase(id)
			changed = true
	return changed


func _decks_loaded() -> bool:
	var d: Node = screen.decks
	if d != null and d.has_method("list_age"):
		return d.list_age() < INF
	return not _deck_list().is_empty()


func _set_pin(id: String, on: bool) -> void:
	var before: Array = _pins_list().duplicate()
	var after := before.duplicate()
	if on and not (id in after):
		after.append(id)
	elif not on:
		after.erase(id)
	if after == before:
		return
	_pins = after
	_pins_cache[_user_id()] = after
	refresh()
	if not on and screen.shell != null and screen.shell.has_method("show_toast"):
		var o := _option(id)
		screen.shell.show_toast(tr("Unpinned %s.") % str(o.get("displayName", id)), tr("Undo"),
			func() -> void: if is_instance_valid(self): _put_pins(before))
	_put_pins(after)


## `PUT /api/me/format-pins` una volta; i cambi arrivati nel frattempo diventano un solo `PUT`
## successivo (come `_T` del sito). Un errore riporta i pin a quelli del server.
func _put_pins(pins: Array) -> void:
	_pins = pins
	_pins_cache[_user_id()] = pins
	refresh()
	var a := _api()
	if a == null:
		return
	if _pin_inflight:
		_pin_next = pins
		return
	_pin_inflight = true
	var r: ApiResult = await a.request(HTTPClient.METHOD_PUT, PINS_PATH, {"pins": pins})
	if not is_instance_valid(self):
		return
	_pin_inflight = false
	if not r.ok:
		_pin_next = null
		_pins_cache.erase(_user_id())
		if screen.shell != null and screen.shell.has_method("show_toast"):
			screen.shell.show_toast(tr("Couldn't save your pinned formats. They are as they were."))
		_pins_ready = false
		_load_pins()
		return
	if _pin_next != null:
		var next: Array = _pin_next
		_pin_next = null
		_put_pins(next)


# --- partite recenti e rating (queue/activity) ---------------------------------------------------

## Query di `GET /api/queue/activity` come `Ab` del sito: formati ordinati, stakes, length e i gap
## dei formati ranked non casual. "" senza formati.
func activity_query() -> String:
	var formats: Array = []
	var stakes := _stakes if any_ladder() else "either"
	var length := _length
	var ranges := {}
	var terms := {}
	var you: Variant = _queue_info().get("you")
	if searching() and you is Dictionary and you.get("formats") is Array:
		formats = (you["formats"] as Array).map(func(f): return str(f))
		stakes = str(you.get("stakes", stakes))
		length = str(you.get("length", length))
		if you.get("ratingRange") is Dictionary:
			ranges = you["ratingRange"]
		if you.get("intents") is Array:
			for it in you["intents"]:
				if it is Dictionary:
					terms[str(it.get("format", ""))] = {"stakes": str(it.get("stakes", "")),
						"length": str(it.get("length", ""))}
	else:
		for id in _ticked:
			var o := _option(id)
			if o.is_empty():
				continue
			formats.append(id)
			var t := effective_terms(id)
			terms[id] = t
			if _gap > 0 and o.get("ranked") == true and t["stakes"] != "casual":
				ranges[id] = _gap
	if formats.is_empty():
		return ""
	formats.sort()
	var parts := ["formats=" + ",".join(formats).uri_encode(), "stakes=" + stakes.uri_encode(),
		"length=" + length.uri_encode()]
	var r := []
	for f in formats:
		if ranges.has(f):
			r.append("%s:%d" % [f, int(ranges[f])])
	if not r.is_empty():
		parts.append("range=" + ",".join(r).uri_encode())
	var tt := []
	for f in formats:
		var t: Variant = terms.get(f)
		if t is Dictionary and (t["stakes"] != stakes or t["length"] != length):
			tt.append("%s:%s:%s" % [f, t["stakes"], t["length"]])
	if not tt.is_empty():
		parts.append("terms=" + ",".join(tt).uri_encode())
	return "&".join(parts)


func _schedule_activity() -> void:
	var q := activity_query()
	if q == "" or q == _activity_key:
		return
	_activity_due = _now() + (0.0 if searching() else ACTIVITY_DELAY)
	set_process(true)


func _fetch_activity(q: String) -> void:
	var key := _user_id() + "\n" + q
	var c: Variant = _activity_cache.get(key)
	if c is Dictionary and _now() - float(c["at"]) < ACTIVITY_TTL:
		_activity_key = q
		apply_activity(c["data"])
		return
	var a := _api()
	if a == null or _activity_inflight == q:
		return
	_activity_inflight = q
	var r: ApiResult = await a.request(HTTPClient.METHOD_GET, ACTIVITY_PATH + "?" + q)
	if not is_instance_valid(self):
		return
	if _activity_inflight == q:
		_activity_inflight = ""
	if not r.ok or not (r.data is Dictionary):
		Log.warn("play: queue/activity non letta (HTTP %d, %s)" % [r.status, r.error])
		return
	_cache_activity(key, r.data)
	if activity_query() == q:
		_activity_key = q
		apply_activity(r.data)


## Al massimo `ACTIVITY_CACHE_MAX` risposte: prima le scadute, poi le più vecchie.
func _cache_activity(key: String, data: Dictionary) -> void:
	var t := _now()
	for k in _activity_cache.keys():
		if t - float(_activity_cache[k]["at"]) >= ACTIVITY_TTL:
			_activity_cache.erase(k)
	while _activity_cache.size() >= ACTIVITY_CACHE_MAX:
		var oldest := ""
		for k in _activity_cache:
			if oldest == "" or float(_activity_cache[k]["at"]) < float(_activity_cache[oldest]["at"]):
				oldest = k
		_activity_cache.erase(oldest)
	_activity_cache[key] = {"at": t, "data": data}


func activity_cache_size() -> int:
	return _activity_cache.size()


func _on_signed_out() -> void:
	clear_caches()


## Partite recenti e rating da una risposta di `queue/activity` (`{games, ratings, windowHours}`).
func apply_activity(data: Dictionary) -> void:
	if data.get("ratings") is Dictionary:
		for k in data["ratings"]:
			if data["ratings"][k] is int or data["ratings"][k] is float:
				_ratings[str(k)] = int(roundf(float(data["ratings"][k])))
	_activity = {"games": Card.to_int(data.get("games")),
		"hours": Card.to_int(data.get("windowHours"), 2)}
	refresh()


## "N games matching these/your settings in the last H hours" (`Dw` del sito), "" se non letta.
func activity_text() -> String:
	if _activity.is_empty():
		return ""
	var h: int = _activity["hours"]
	var tail := tr("matching %s settings in the last %d %s") % [
		tr("your") if searching() else tr("these"), h, tr("hour") if h == 1 else tr("hours")]
	var n: int = _activity["games"]
	if n == 0:
		return tr("No games") + " " + tail
	return "%d %s %s" % [n, tr("game") if n == 1 else tr("games"), tail]


func _rating(id: String) -> int:
	var you: Variant = _queue_info().get("you")
	if you is Dictionary and you.get("ratings") is Dictionary and you["ratings"].has(id):
		return int(roundf(float(you["ratings"][id])))
	return int(_ratings.get(id, -1))


# --- vista ---------------------------------------------------------------------------------------

func refresh() -> void:
	if _grid == null:
		return
	if _apply_last_decks():
		_changed()
		return
	if _pending_preselect != "" and _deck(_pending_preselect) != null:
		preselect(_pending_preselect)
		return
	var locked := _locked()
	var on_search := searching()
	# Carte.
	var shown := shown_formats()
	if shown != _shown:
		_shown = shown
		for id in _cards.keys():
			if not (id in shown):
				_cards[id].queue_free()
				_grid.remove_child(_cards[id])
				_cards.erase(id)
		for id in shown:
			if not _cards.has(id):
				var card := FormatCard.new(_option(id))
				card.toggle_requested.connect(toggle.bind(id))
				card.choose_requested.connect(open_deck_picker.bind(id))
				card.pin_requested.connect(func(on: bool) -> void: _set_pin(id, on))
				card.terms_requested.connect(open_terms.bind(id))
				_cards[id] = card
				_grid.add_child(card)
		for i in shown.size():
			_grid.move_child(_cards[shown[i]], i)
		_grid.move_child(_more, -1)
		# Quattro colonne come il mockup; cinque da cinque formati in su. La tessera "All formats…"
		# occupa un posto libero dell'ultima riga, altrimenti c'è il link in alto.
		_grid.columns = 4 if shown.size() <= 4 else COLUMNS
		_more.visible = shown.size() % _grid.columns != 0
		_more_link.visible = not _more.visible
		_grid.update_minimum_size()
		_grid.queue_sort()
	var pins := _pins_list()
	for id in _cards:
		var card: FormatCard = _cards[id]
		if not _option(id).is_empty():
			card.option = _option(id)
		var d := _deck(deck_for(id))
		var art: Texture2D = null
		if d != null and d.cover != "" and screen.catalog != null:
			art = screen.catalog.texture(d.cover, "artCrop")
			if art == _placeholder():
				art = null
		var eff := effective_terms(id)
		# Rating solo su carta spuntata, formato ranked e stakes diverso da casual (come il sito).
		var shows_rating: bool = id in _ticked and card.option.get("ranked") == true \
			and eff["stakes"] != "casual" and any_ladder()
		card.set_state(id in _ticked, id in pins, d.name if d != null else "",
			_rating(id) if shows_rating else -1, locked, art)
		var sm := terms_summary(eff)
		card.set_terms("%s · %s" % sm, _overrides.has(id), id in _ticked)
	_more.disabled = locked
	_more_link.disabled = locked
	# Opzioni.
	var info := _queue_info()
	var lengths := []
	var lo: Variant = info.get("lengthOptions")
	for l in (lo if lo is Array and not lo.is_empty() else LENGTHS_FALLBACK):
		if l is Dictionary:
			lengths.append([str(l.get("value", "")), str(l.get("label", "")), str(l.get("blurb", ""))])
	_fill_chips(_len_box as VBoxContainer, lengths)
	var gaps := []
	var go: Variant = info.get("ratingRangeOptions")
	for g in (go if go is Array and not go.is_empty() else GAPS_FALLBACK):
		gaps.append([int(g), "±%d" % int(g)])
	gaps.append([0, tr("Any")])
	_fill_chips(_gap_box as VBoxContainer, gaps)
	var ladder := any_ladder()
	_stakes_box.visible = ladder
	_gap_box.visible = ladder
	var applies := gap_applies()
	var presets := gaps.map(func(g: Array) -> int: return int(g[0]))
	var own_gap := _gap > 0 and not (_gap in presets)
	for k in _chips:
		var b: Button = _chips[k]
		var parts: PackedStringArray = str(k).split("/")
		var cur: String = {"length": _length, "stakes": _stakes, "rating_range": str(_gap)}[parts[0]]
		var on := parts[1] == cur and not (parts[0] == "rating_range" and _gap_editing)
		b.set_pressed_no_signal(on)
		b.disabled = locked
		if parts[0] == "length" and ladder and _stakes == "ranked":
			b.disabled = true
			b.tooltip_text = tr("Ranked's clock is fixed by its ladder, so this doesn't apply.")
		if parts[0] == "rating_range" and not applies:
			b.disabled = true
		# Spenta ma scelta: resta evidenziata (lo stile "disabled" non copre "pressed").
		b.add_theme_stylebox_override("disabled", _chip_style("disabled_on" if on else "disabled"))
		b.add_theme_color_override("font_disabled_color",
			Color(PlayScreen.GOLD2, 0.8) if on else Color(PlayScreen.DIM, 0.7))
	var gb := gap_bounds()
	_gap_edit.tooltip_text = tr("Your own gap, %d to %d") % [gb.x, gb.y]
	_gap_edit.editable = not locked and applies
	if not _gap_edit.has_focus() and not _gap_editing:
		_gap_edit.text = str(_gap) if own_gap else ""
	var gap_on := own_gap or (_gap_editing and _gap_text != "")
	for st in ["normal", "focus", "read_only"]:
		var sb := _chip_style("pressed" if gap_on else "normal")
		sb.set_corner_radius_all(999)
		if _gap_bad():
			sb.border_color = PlayScreen.RED
		_gap_edit.add_theme_stylebox_override(st, sb)
	_gap_edit.add_theme_color_override("font_color", PlayScreen.GOLD2 if gap_on else PlayScreen.INK)
	_gap_edit.add_theme_color_override("font_uneditable_color",
		Color(PlayScreen.GOLD2, 0.8) if gap_on else Color(PlayScreen.DIM, 0.7))
	if _gap_bad():
		_gap_note.text = tr("Enter %d to %d") % [gb.x, gb.y]
		_gap_note.add_theme_color_override("font_color", PlayScreen.RED)
	elif not applies:
		_gap_note.text = tr("Ranked only")
		_gap_note.add_theme_color_override("font_color", PlayScreen.DIM)
	else:
		_gap_note.text = ""
	_gap_note.visible = _gap_note.text != ""
	# Bottoni e righe.
	_go_row.visible = not on_search
	_search_row.visible = on_search
	_find_btn.disabled = not can_find()
	_bot_btn.disabled = _bot_busy or on_search
	_leave_btn.disabled = _status_mm() != "searching"
	var why := hint_text()
	if why == "":
		why = suggestion_text()
	_hint.text = why if why != "" else activity_text()
	_hint.add_theme_color_override("font_color", PlayScreen.DIM)
	_activity_label.text = activity_text() if on_search else ""
	_activity_label.visible = _activity_label.text != ""
	_queue_label.text = queue_text()
	var st := status_text()
	_status_label.text = st
	_status_label.visible = st != ""
	var err := _status_error or (_status == "" and _mm_text("last_error") != "")
	_status_label.add_theme_color_override("font_color", PlayScreen.RED if err else PlayScreen.GOLD2)
	_update_timer()
	set_process(on_search or _activity_due >= 0.0)
	if _all.visible:
		_all.set_options(options(), _ticked, pins)
	if _terms.visible and not (_terms.format_id() in _ticked):
		_terms.hide()


## Formati in coda durante la ricerca (`you.formats`, altrimenti quelli spuntati).
func queue_text() -> String:
	var ids: Array = _ticked
	var you: Variant = _queue_info().get("you")
	if you is Dictionary and you.get("formats") is Array and not you["formats"].is_empty():
		ids = you["formats"]
	var names := ids.map(func(id) -> String:
		return str(_option(str(id)).get("displayName", id)))
	var n := names.size()
	return ("%d %s · " % [n, tr("format") if n == 1 else tr("formats")]) + ", ".join(names)


## Riga di stato: errori di "Play vs bot" e dei pin, poi quelli della coda, poi gli avvisi del
## server ("You're queued for Casual instead of Ranked. Nothing is at stake.").
func status_text() -> String:
	if _status != "":
		return _status
	if _mm_text("last_error") != "":
		return _mm_text("last_error")
	var you: Variant = _queue_info().get("you")
	if searching() and you is Dictionary and you.get("stakesDowngraded") == true:
		return tr("You're queued for Casual instead of Ranked. Nothing is at stake.")
	return ""


func _update_timer() -> void:
	if not searching():
		return
	var since := _mm_num("searching_since")
	var t := "0:00" if since <= 0.0 else elapsed(_now() - since)
	if _timer.text != t:
		_timer.text = t


## Tempo trascorso come `yw` del sito: `m:ss`, oltre l'ora `h:mm:ss`.
static func elapsed(secs: float) -> String:
	var s := maxi(0, floori(secs))
	var m := s / 60
	if m >= 60:
		return "%d:%02d:%02d" % [m / 60, m % 60, s % 60]
	return "%d:%02d" % [m, s % 60]


func _process(_dt: float) -> void:
	_update_timer()
	if _activity_due >= 0.0 and _now() >= _activity_due:
		_activity_due = -1.0
		var q := activity_query()
		if q != "":
			_fetch_activity(q)
	if not searching() and _activity_due < 0.0:
		set_process(false)


func _placeholder() -> Texture2D:
	var c: Node = screen.catalog
	return c.placeholder() if c != null and c.has_method("placeholder") else null


func _on_list_updated(list: String) -> void:
	if list != "queue":
		return
	if searching():
		_schedule_activity()
	refresh()


func _on_mm_status(_s: String) -> void:
	_activity_key = "" # "these" e "your" sono richieste diverse
	_schedule_activity()
	refresh()


func _on_decks_changed() -> void:
	refresh()


func _on_texture_ready(_n: String, size: String) -> void:
	if size == "artCrop":
		refresh()


# --- impostazioni --------------------------------------------------------------------------------

func _load_settings() -> void:
	var s: Node = screen.settings
	if s == null:
		return
	var f: Variant = s.get_value("play", "formats")
	_ticked = (f as Array).duplicate() if f is Array else []
	var d: Variant = s.get_value("play", "decks")
	_deck_of = (d as Dictionary).duplicate() if d is Dictionary else {}
	var l: Variant = s.get_value("play", "length")
	_length = l if l is String else "any"
	var k: Variant = s.get_value("play", "stakes")
	_stakes = k if k is String else "either"
	var g: Variant = s.get_value("play", "rating_range")
	_gap = int(g) if g is int or g is float else 0
	var t: Variant = s.get_value("play", "terms")
	_overrides = (t as Dictionary).duplicate(true) if t is Dictionary else {}


func _save_settings() -> void:
	var s: Node = screen.settings
	if s == null:
		return
	s.set_value("play", "formats", _ticked.duplicate())
	s.set_value("play", "decks", _deck_of.duplicate())
	s.set_value("play", "length", _length)
	s.set_value("play", "stakes", _stakes)
	s.set_value("play", "rating_range", _gap)
	s.set_value("play", "terms", _overrides.duplicate(true))


# --- accesso per i test --------------------------------------------------------------------------

func format_card(id: String) -> FormatCard:
	return _cards.get(id)


func find_button() -> Button:
	return _find_btn


func bot_button() -> Button:
	return _bot_btn


func leave_button() -> Button:
	return _leave_btn


func timer_label() -> Label:
	return _timer


## Tessera o link "All formats…", quello visibile.
func all_formats_button() -> Button:
	return _more if _more.visible else _more_link


## Chip del gruppo "length", "stakes" o "rating_range" con il valore `value` (0 = "Any").
func chip(group: String, value: Variant) -> Button:
	return _chips.get(group + "/" + str(value))
