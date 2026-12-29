class_name DeckEditor
extends Control
## Editor dei deck (Task 17, mockup b7c2 "Deck builder"). In alto l'intestazione con la copertina,
## il nome modificabile ("Deck name"), il formato, "60 cards + 15 sideboard" e lo stato del
## salvataggio ("Saved", "Saving…", "Not saved" con "Try again"), poi "Import / Export" e
## "PLAY WITH THIS DECK". Al centro le pile (`DeckPiles`), a destra la curva e i tipi
## (`DeckStats`) con la sideboard in fondo (`SideboardStrip`). A sinistra c'è il posto della
## ricerca (`search_slot`, Task 18), nascosto finché è vuoto.
##
## Salvataggio come il sito (U6): ogni modifica cambia subito la vista e, dopo `save_delay`
## (500 ms) senza altre modifiche, parte `Decks.save` con il deck intero (il servizio manda solo i
## campi cambiati, uno alla volta, sempre l'ultima versione). `before_leave()` lo manda subito ed è
## idempotente: la Shell può chiamarla più volte. Un errore non si ripete da solo: la vista torna
## all'ultima versione del server e lo stato dice "Not saved" con "Try again", che riapplica le
## modifiche e le rimanda. Se il deck viene eliminato (`Decks.deck_deleted`) l'editor torna a
## Decks senza salvare.
##
## `return_to` è la destinazione del ritorno (per esempio il tavolo, Task 18), qui solo ricordata.

## "Import / Export" (Task 18).
signal import_export_requested()

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const LINE := Color(1, 1, 1, 0.09)
const SAVE_DELAY := 0.5
const NAME_MAX := 200
## Alla chiusura della finestra il salvataggio in corso ha al massimo questo tempo (come il
## `beforeunload` del sito, che manda il flush e lascia uscire).
const QUIT_WAIT := 3.0

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `show_screen`,
## `current_screen` e `show_toast`.
var decks: Node = null
var catalog: Node = null
var settings: Node = null
var shell: Node = null
var save_delay := SAVE_DELAY

var deck_id := ""
var return_to: Dictionary = {}

var _draft: DeckDraft = null
## Ultima versione nota del server (aperta o salvata).
var _server: Deck = null
## Ultimo deck passato a `Decks.save`.
var _sent: Deck = null
var _awaiting := false
var _failed := false
var _failed_message := ""
## La bozza al momento dell'errore: "Try again" la riapplica.
var _failed_draft: Deck = null
var _closed := false
var _open_gen := 0
var _shown_gen := -1
## Ultimo "Try again" rimandato da `Decks.retry_save` (editor riaperto dopo un errore): a
## salvataggio riuscito la vista prende la versione del server.
var _remote_retry := false
## Chiusura della finestra in attesa della fine del salvataggio.
var _quitting := false
## Iniettabili (test): uscita dal client e attesa massima del salvataggio alla chiusura.
var quit: Callable = func() -> void: get_tree().quit()
var quit_wait := QUIT_WAIT
var _render_queued := false

var _timer: Timer
var _cover: TextureRect
var _bg_art: TextureRect
var _name: LineEdit
var _format: Label
var _legal: Label
var _count: Label
var _status: Label
var _try_again: Button
var _import: Button
var _play: Button
var _search_slot: PanelContainer
var _piles: DeckPiles
var _stats: DeckStats
var _side: SideboardStrip
var _message: Label
var _body: Control


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_flush)
	add_child(_timer)


func _ready() -> void:
	decks = _autoload(decks, "Decks")
	catalog = _autoload(catalog, "CardCatalog")
	settings = _autoload(settings, "Settings")
	_build()
	if decks != null:
		for pair in [["deck_saved", _on_saved], ["save_failed", _on_save_failed], ["deck_deleted", _on_deleted],
				["put_saved", _on_put_saved]]:
			if decks.has_signal(pair[0]):
				decks.connect(pair[0], pair[1])
	if catalog != null:
		if catalog.has_signal("texture_ready"):
			catalog.texture_ready.connect(_on_texture_ready)
		if catalog.has_signal("info_ready"):
			catalog.info_ready.connect(_on_info_ready)
	DeckToasts.of(shell, decks)
	_render()


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


## Apre il deck `id` (`Decks.fetch`). `back` è la destinazione del ritorno (Task 18). Si può
## aspettare: finisce quando il deck è mostrato (o l'errore). L'attesa della rete non vive
## nell'editor (`_fetch_then`, statica): se l'editor si libera prima della risposta, la risposta
## si scarta senza riprendere una funzione su un'istanza che non c'è più.
func open(id: String, back: Dictionary = {}) -> void:
	deck_id = id
	return_to = back
	if not is_node_ready():
		await ready
	_open_gen += 1
	var gen := _open_gen
	_set_message(tr("Loading…"))
	if decks == null:
		_on_fetched(null, id, gen)
		return
	var w := Waiter.new()
	_fetch_then(decks, id, _on_fetched.bind(id, gen), w)
	if _shown_gen != gen:
		await w.done


## Fine di `_fetch_then`: chi aspetta `open` riprende su questo oggetto, non sull'editor.
class Waiter extends RefCounted:
	signal done()


## `Decks.fetch` fuori dall'istanza: `done` (un Callable sull'editor) si chiama, e `w.done` si
## emette, solo se l'editor c'è ancora.
static func _fetch_then(dk: Node, id: String, done: Callable, w: Waiter) -> void:
	var d: Deck = await dk.fetch(id)
	if done.is_valid():
		done.call(d)
		w.done.emit()


func _on_fetched(d: Deck, id: String, gen: int) -> void:
	if gen != _open_gen or deck_id != id:
		return
	_shown_gen = gen
	if d == null:
		var err: String = str(decks.get("last_error")) if decks != null else ""
		_set_message(err if err != "" else tr("Couldn't open the deck"))
		return
	_server = d
	_draft = DeckDraft.new(d, _card_info)
	_draft.changed.connect(_on_draft_changed)
	_piles.draft = _draft
	_side.draft = _draft
	# Un salvataggio di questo deck fallito prima (per esempio dopo l'uscita dall'editor): la
	# vista è quella del server, con "Not saved" e "Try again" (che rimanda la versione rimasta
	# in `Decks`).
	if decks != null and decks.has_method("has_failed") and decks.has_failed(id):
		_failed = true
		_failed_draft = null
		_failed_message = str(decks.failed_message(id)) if decks.has_method("failed_message") else ""
	if catalog != null and catalog.has_method("request"):
		var names: Array = []
		for c in d.main + d.sideboard:
			names.append(c.name)
		names.append_array(d.commanders)
		catalog.request(names)
	_set_message("")
	_render(true)


func draft() -> DeckDraft:
	return _draft


## Salva subito le modifiche in sospeso (la Shell la chiama prima di lasciare la schermata, a volte
## due volte: la seconda non fa nulla).
func before_leave() -> void:
	if _piles != null:
		_piles.close_popups()
	# Un nome scritto ma non ancora confermato fa parte delle modifiche da salvare.
	if _name != null and _name.has_focus():
		_commit_name(_name.text)
	_flush()


# --- costruzione --------------------------------------------------------------------------------

func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	margin.add_child(col)
	col.add_child(_build_header())

	_message = Label.new()
	_message.add_theme_font_size_override("font_size", 15)
	_message.add_theme_color_override("font_color", DIM)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	col.add_child(_message)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 16)
	col.add_child(body)
	_body = body
	_search_slot = PanelContainer.new()
	_search_slot.add_theme_stylebox_override("panel", PlayScreen.panel_style())
	_search_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_slot.size_flags_stretch_ratio = 0.22
	_search_slot.visible = false
	body.add_child(_search_slot)
	_piles = DeckPiles.new()
	_piles.settings = settings
	_piles.texture_of = _card_texture
	_piles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_piles.size_flags_stretch_ratio = 0.57
	body.add_child(_piles)
	var right := PanelContainer.new()
	var rsb := PlayScreen.panel_style()
	for side in ["left", "right", "top", "bottom"]:
		rsb.set("content_margin_" + side, 14)
	right.add_theme_stylebox_override("panel", rsb)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 0.21
	right.custom_minimum_size = Vector2(250, 0)
	body.add_child(right)
	var rcol := VBoxContainer.new()
	rcol.add_theme_constant_override("separation", 16)
	right.add_child(rcol)
	_stats = DeckStats.new()
	rcol.add_child(_stats)
	_side = SideboardStrip.new()
	_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rcol.add_child(_side)


func _build_header() -> Control:
	var head := PanelContainer.new()
	head.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	head.add_theme_stylebox_override("panel", sb)
	# Illustrazione della copertina sfumata verso sinistra (come il mockup).
	var art := Control.new()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(art)
	_bg_art = TextureRect.new()
	_bg_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg_art.anchor_left = 0.35
	_bg_art.modulate.a = 0.75
	_bg_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.add_child(_bg_art)
	var fade := TextureRect.new()
	var g := Gradient.new()
	g.set_color(0, Color(0.039, 0.031, 0.024, 1.0))
	g.set_color(1, Color(0.039, 0.031, 0.024, 0.35))
	g.add_point(0.3, Color(0.039, 0.031, 0.024, 0.97))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 256
	gt.height = 4
	fade.texture = gt
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.add_child(fade)

	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 14)
	pad.add_theme_constant_override("margin_right", 16)
	pad.add_theme_constant_override("margin_top", 10)
	pad.add_theme_constant_override("margin_bottom", 10)
	head.add_child(pad)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	pad.add_child(row)
	var cover_frame := PanelContainer.new()
	var csb := StyleBoxFlat.new()
	csb.bg_color = Color("#2a2218")
	csb.border_color = GOLD
	csb.set_border_width_all(2)
	csb.set_corner_radius_all(8)
	cover_frame.add_theme_stylebox_override("panel", csb)
	cover_frame.custom_minimum_size = Vector2(56, 56)
	cover_frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cover_frame.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	row.add_child(cover_frame)
	_cover = TextureRect.new()
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.custom_minimum_size = Vector2(52, 52)
	cover_frame.add_child(_cover)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(titles)
	_name = LineEdit.new()
	_name.max_length = NAME_MAX
	_name.placeholder_text = tr("Untitled")
	_name.tooltip_text = tr("Deck name")
	_name.flat = true
	_name.expand_to_text_length = true
	_name.select_all_on_focus = true
	_name.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_name.add_theme_font_size_override("font_size", 24)
	_name.add_theme_color_override("font_color", INK)
	_name.add_theme_color_override("caret_color", GOLD2)
	for st in ["normal", "focus", "read_only"]:
		var nsb := StyleBoxFlat.new()
		nsb.bg_color = Color(0, 0, 0, 0.35 if st == "focus" else 0.0)
		nsb.border_color = Color(GOLD, 0.6) if st == "focus" else Color(0, 0, 0, 0)
		nsb.border_width_bottom = 1
		nsb.content_margin_left = 2
		nsb.content_margin_right = 6
		_name.add_theme_stylebox_override(st, nsb)
	_name.text_submitted.connect(func(t: String) -> void:
		_commit_name(t)
		_name.release_focus())
	_name.focus_exited.connect(func() -> void: _commit_name(_name.text))
	titles.add_child(_name)
	var meta := HBoxContainer.new()
	meta.add_theme_constant_override("separation", 8)
	titles.add_child(meta)
	_format = _label(14, DIM, 600)
	meta.add_child(_format)
	_legal = _label(14, Color("#7ee06a"), 700)
	_legal.visible = false # legalità: Task 18
	meta.add_child(_legal)
	meta.add_child(_label(14, DIM, 400, "·"))
	_count = _label(14, DIM, 500)
	meta.add_child(_count)
	meta.add_child(_label(14, DIM, 400, "·"))
	_status = _label(14, DIM, 600)
	_status.mouse_filter = Control.MOUSE_FILTER_PASS
	meta.add_child(_status)
	_try_again = Button.new()
	_try_again.text = tr("Try again")
	_try_again.flat = true
	_try_again.focus_mode = Control.FOCUS_NONE
	_try_again.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_try_again.add_theme_font_override("font", PlayScreen.inter(700))
	_try_again.add_theme_font_size_override("font_size", 14)
	_try_again.add_theme_color_override("font_color", GOLD2)
	_try_again.add_theme_color_override("font_hover_color", Color.WHITE)
	_try_again.add_theme_constant_override("h_separation", 0)
	var tsb := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "focus"]:
		_try_again.add_theme_stylebox_override(st, tsb)
	_try_again.pressed.connect(retry)
	_try_again.visible = false
	meta.add_child(_try_again)

	_import = PlayScreen.ghost_button(tr("Import / Export"), 14, Vector2(16, 7))
	_import.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_import.pressed.connect(_on_import_export)
	row.add_child(_import)
	_play = PlayScreen.gold_button(tr("Play with this deck").to_upper(), 15, Vector2(24, 10))
	_play.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_play.pressed.connect(_on_play)
	row.add_child(_play)
	return head


func _label(size: int, color: Color, weight: int, text: String = "") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


# --- accessori (test, strumenti, Task 18) ----------------------------------------------------------

func piles() -> DeckPiles:
	return _piles


func stats() -> DeckStats:
	return _stats


func sideboard() -> SideboardStrip:
	return _side


func search_slot() -> PanelContainer:
	return _search_slot


func name_field() -> LineEdit:
	return _name


func play_button() -> Button:
	return _play


func import_button() -> Button:
	return _import


func try_again_button() -> Button:
	return _try_again


func count_text() -> String:
	return _count.text


func format_text() -> String:
	return _format.text


func status_text() -> String:
	return _status.text


func status_tooltip() -> String:
	return _status.tooltip_text


func error_text() -> String:
	return _message.text if _message.visible else ""


## "saved", "saving" oppure "error".
func save_state() -> String:
	if _failed:
		return "error"
	if _awaiting or not _timer.is_stopped() or (_draft != null and _draft.dirty):
		return "saving"
	return "saved"


# --- vista --------------------------------------------------------------------------------------

func _render(full: bool = false) -> void:
	_render_queued = false
	var has := _draft != null
	_body.visible = has
	_play.disabled = not has
	_import.disabled = not has
	if not has:
		_name.text = ""
		_name.editable = false
		_count.text = ""
		_format.text = ""
		_sync_status()
		return
	var d := _draft.deck()
	_name.editable = true
	if not _name.has_focus():
		_name.text = d.name
	_format.text = _format_label(d)
	_count.text = _count_label(d.count("main") + d.commanders.size(), d.count("sideboard"))
	var cov := _cover_name(d)
	var tex: Texture2D = _card_texture(cov, "artCrop") if cov != "" else null
	_cover.texture = tex
	_bg_art.texture = tex
	_piles.render(full)
	_stats.update(_draft)
	_side.refresh()
	_sync_status()


func _count_label(main: int, side: int) -> String:
	return tr("%d cards + %d sideboard") % [main, side]


static func _format_label(d: Deck) -> String:
	if d.format_id != "":
		return d.format_id
	if d.format == "commander":
		return "Commander"
	return TranslationServer.translate("No format")


## Copertina: quella scelta, altrimenti la prima carta che non è una terra (come il sito).
func _cover_name(d: Deck) -> String:
	if d.cover != "":
		return d.cover
	for c in d.main:
		if not DeckDraft.is_land(_card_info(c.name)):
			return c.name
	return d.main[0].name if not d.main.is_empty() else ""


func _sync_status() -> void:
	var st := save_state() if _draft != null else ""
	match st:
		"error":
			_status.text = tr("Not saved")
			_status.add_theme_color_override("font_color", RED)
			_status.tooltip_text = _failed_message
		"saving":
			_status.text = tr("Saving…")
			_status.add_theme_color_override("font_color", DIM)
			_status.tooltip_text = ""
		"saved":
			_status.text = tr("Saved")
			_status.add_theme_color_override("font_color", DIM)
			_status.tooltip_text = ""
		_:
			_status.text = ""
	_try_again.visible = st == "error"


func _set_message(text: String) -> void:
	_message.text = text
	_message.visible = text != ""


func _card_info(card_name: String) -> Dictionary:
	if catalog == null or not catalog.has_method("info"):
		return {}
	var v: Variant = catalog.info(card_name)
	return v if v is Dictionary else {}


func _card_texture(card_name: String, size: String = "normal") -> Texture2D:
	if catalog == null or card_name == "":
		return null
	var t: Texture2D = catalog.texture(card_name, size)
	if catalog.has_method("placeholder") and t == catalog.placeholder():
		return null
	return t


func _queue_render() -> void:
	if _render_queued:
		return
	_render_queued = true
	_render.call_deferred()


func _on_info_ready(card_name: String) -> void:
	if _draft == null:
		return
	if _draft.copies(card_name, "main") > 0 or _draft.copies(card_name, "sideboard") > 0:
		_queue_render()


func _on_texture_ready(card_name: String, _size: String) -> void:
	if _draft == null:
		return
	if _draft.copies(card_name, "main") > 0:
		_piles.redraw_cards()
	if card_name == _cover_name(_draft.deck()):
		_queue_render()


# --- modifiche e salvataggio --------------------------------------------------------------------

func _on_draft_changed() -> void:
	if _closed:
		return
	if _draft.dirty:
		# Una modifica nuova dopo un errore riparte dalla versione del server mostrata.
		_failed = false
		_failed_draft = null
		if _timer.is_inside_tree():
			_timer.start(save_delay)
	_render()


func _commit_name(text: String) -> void:
	if _draft == null:
		return
	var n := text.strip_edges().left(NAME_MAX)
	if n == "":
		_name.text = _draft.deck().name
		return
	var old := _draft.deck().name
	if n == old:
		return
	_draft.set_name(n)
	# L'Undo vive in `DeckToasts` (figlio della Shell): funziona anche dopo l'uscita dall'editor.
	var notes := DeckToasts.of(shell, decks)
	if notes != null:
		notes.toast(tr("Renamed to %s.") % n, notes.undo_rename.bind(weakref(self), deck_id, old))


## Undo della rinomina con l'editor ancora aperto sul deck: torna nella bozza (e si salva con il
## resto). false se l'editor non può farlo (chiuso, altro deck).
func undo_rename(id: String, old_name: String) -> bool:
	if _closed or _draft == null or id != deck_id or not is_inside_tree():
		return false
	_draft.set_name(old_name)
	return true


func _flush() -> void:
	_timer.stop()
	if _closed or _draft == null or not _draft.dirty or decks == null:
		_sync_status()
		return
	_draft.dirty = false
	_sent = _draft.to_deck()
	_awaiting = true
	_remote_retry = false
	_failed = false
	_failed_draft = null
	decks.save(_sent)
	_sync_status()


## "Try again": riapplica le modifiche non salvate e le rimanda subito. Riaperto l'editor dopo un
## errore (le modifiche sono solo in `Decks`), le rimanda `Decks.retry_save`.
func retry() -> void:
	if not _failed or _draft == null or _closed:
		return
	var again := _failed_draft
	_failed = false
	_failed_draft = null
	_failed_message = ""
	if again == null:
		if decks != null and decks.has_method("retry_save"):
			_awaiting = true
			_remote_retry = true
			decks.retry_save(deck_id)
		_render()
		return
	_draft.replace(again)
	_draft.dirty = true
	_flush()
	_render()


## Ultima versione nota del server: i campi del `PUT` di `Decks.server_fields` (aggiornati a ogni
## `PUT` riuscito, anche con altri salvataggi in coda) sopra il deck aperto; null se `Decks` non
## la conosce.
func _server_deck() -> Deck:
	if _server == null:
		return null
	var fields: Dictionary = decks.server_fields(deck_id) if decks != null and decks.has_method("server_fields") else {}
	if fields.is_empty():
		return null
	var raw: Dictionary = _server.raw.duplicate(true)
	raw.merge(fields, true)
	raw["id"] = deck_id
	var d := Deck.from_dict(raw)
	return d


func _on_put_saved(id: String) -> void:
	if id != deck_id or _closed:
		return
	var d := _server_deck()
	if d != null:
		_server = d


func _on_saved(id: String) -> void:
	if id != deck_id or _closed:
		return
	_awaiting = false
	var d := _server_deck()
	if d != null:
		_server = d
	elif _sent != null:
		_server = _sent
	# "Try again" dopo la riapertura: la vista prende la versione salvata.
	if _remote_retry and _draft != null and not _draft.dirty and _timer.is_stopped() and _server != null:
		_draft.replace(_server)
	_remote_retry = false
	_sync_status()


func _on_save_failed(id: String, message: String) -> void:
	if id != deck_id or _closed or _draft == null:
		return
	_awaiting = false
	_remote_retry = false
	_timer.stop()
	_failed = true
	_failed_message = message
	_failed_draft = _draft.to_deck()
	# Come il sito: la vista torna all'ultima versione del server (con i PUT già riusciti).
	var srv := _server_deck()
	if srv != null:
		_server = srv
	if _server != null:
		_draft.replace(_server)
	_draft.dirty = false
	_render()


## Il deck è stato eliminato: niente più salvataggi. Se l'editor è la schermata davanti si torna a
## Decks; sotto una partita (o fuori dalla Shell) si chiude solo l'editor, la partita resta.
func _on_deleted(id: String) -> void:
	if id != deck_id or _closed:
		return
	_closed = true
	_timer.stop()
	_body.visible = false
	_play.disabled = true
	_import.disabled = true
	_set_message(tr("This deck has been deleted."))
	if shell == null or not shell.has_method("show_screen"):
		return
	var current: Variant = shell.current_screen() if shell.has_method("current_screen") else null
	var game: bool = shell.game_open() if shell.has_method("game_open") else false
	if current == self and not game:
		shell.show_screen("decks")


func is_closed() -> bool:
	return _closed


# --- chiusura della finestra --------------------------------------------------------------------

func _enter_tree() -> void:
	# La chiusura passa da qui (`_notification`) finché l'editor è aperto: prima il salvataggio.
	get_tree().auto_accept_quit = false


func _exit_tree() -> void:
	get_tree().auto_accept_quit = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_on_close_request()


## Chiusura della finestra: flush delle modifiche e attesa della risposta del `PUT`, al massimo
## `quit_wait` secondi; poi si esce comunque (un errore resta in `Decks`, non si ritenta).
func _on_close_request() -> void:
	if _quitting:
		return
	_quitting = true
	before_leave()
	var t0 := Time.get_ticks_msec()
	while _pending_save() and (Time.get_ticks_msec() - t0) / 1000.0 < quit_wait:
		await get_tree().process_frame
	quit.call()


func _pending_save() -> bool:
	if _closed or _failed:
		return false
	return _awaiting or (decks != null and decks.has_method("is_saving") and decks.is_saving(deck_id))


# --- azioni -------------------------------------------------------------------------------------

func _on_play() -> void:
	if _draft == null:
		return
	before_leave()
	if shell == null:
		return
	var id := deck_id
	shell.show_screen("play")
	var s: Variant = shell.current_screen()
	if s != null and s.has_method("preselect_deck"):
		s.preselect_deck(id)


func _on_import_export() -> void:
	if import_export_requested.get_connections().is_empty():
		if shell != null and shell.has_method("show_toast"):
			shell.show_toast(tr("Coming in a later update"))
		return
	import_export_requested.emit()
