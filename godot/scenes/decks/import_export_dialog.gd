class_name ImportExportDialog
extends DeckDialog
## Dialogo "Import / Export" del deck builder (Task 18), con i testi del sito (`Se` e `ve` di
## `deckFormats`, `deckExport`, `On` di `DeckEditorPage`; mappa API U5).
##
## Import: "From" "A list" (il testo incollato, letto da `DeckText.parse`) oppure "A link"
## (`DeckImport.from_link`, una richiesta, mai ripetuta da sola). Prima di applicare si
## controllano i nomi (`DeckImport.unknown_names`). Se ci sono righe non lette, nomi non trovati o
## nomi non controllati, il dialogo li elenca e "Import" chiede conferma ("Import anyway"): nessuna
## carta sparisce in silenzio (Review Focus 3). Nell'editor, sopra un deck con carte, chiede anche
## di sostituire la lista ("Replace the deck?"). Applicare è di chi apre il dialogo
## (`import_ready`): l'editor sostituisce il contenuto, l'elenco crea un deck nuovo e poi chiama
## `finish` oppure `fail`.
##
## Export: "Plain text", "MTGA", "MTGO" (`DeckText.export`), "Copy" e "Save to Downloads" (la
## cartella Download, come il replay). L'avviso MTGO del sito ("re-importing it into Endstep folds
## the sideboard into the maindeck") qui non vale: questo client legge la riga vuota come sideboard.

## Il deck letto, pronto da applicare: la forma di `DeckText.parse` (più `label` per un link).
signal import_ready(result: Dictionary)
## Cube letto da Cube Cobra (`{name, description, cubecobraId, cards}`), modalità "cubecobra".
signal cubecobra_ready(cube: Dictionary)

const KINDS := [["text", "Plain text"], ["mtga", "MTGA"], ["mtgo", "MTGO"]]
const HINTS := {
	"text": "Card names with printings and section headers — reads back into Endstep, Moxfield, and Archidekt.",
	"mtga": "MTG Arena format: Deck / Sideboard headers and (SET) collector printings.",
	"mtgo": "Magic Online text: names only, sideboard after a blank line. Carries no printings.",
}
const LINK_SITES := "Moxfield, Archidekt, TappedOut, MTGTop8, MTGGoldfish and Deckstats"
const LIST_HINT := "One card per line. A “Sideboard” line starts the sideboard; MTGA and MTGO exports work as they are."
## Righe e nomi mostrati al massimo per elenco (gli altri: "…and N more").
const REVIEW_MAX := 12

## Iniettabili (test): `importer` (`from_link`, `unknown_names`, `unchecked`), la copia negli appunti
## e la cartella Download.
var importer: Variant = null
## Per "Import from Cube Cobra": il servizio `Cubes` (`import_cubecobra(text) -> Dictionary`).
var cube_importer: Node = null
var copy_fn: Callable = func(t: String) -> void: DisplayServer.clipboard_set(t)
var download_dir := ""

var tab := "import"
var source := "list"
## "list" (crea un deck nuovo) o "editor" (sostituisce il contenuto).
var context := "list"
var _current_cards := 0
var _deck_name := ""
var _deck: Deck = null
var _kind := "text"
var _pending: Dictionary = {}
var _busy := false
var _gen := 0
## Nessuna carta letta, solo righe illeggibili: la revisione resta sotto la lista, senza conferma.
var _unreadable := false

var _tabs: Dictionary = {}
var _tab_row: Control
var _import_box: VBoxContainer
var _export_box: VBoxContainer
var _sources: Dictionary = {}
var _list_box: VBoxContainer
var _list: TextEdit
var _link_box: VBoxContainer
var _from_row: Control
var _link_label: Label
var _link_hint: Label
var _link: LineEdit
var _error: Label
var _paste_instead: Button
var _review: VBoxContainer
var _review_text: RichTextLabel
var _kinds: Dictionary = {}
var _hint: Label
var _out: TextEdit
var _status: Label
var _cancel: Button
var _back: Button
var _import_btn: Button
var _save_btn: Button
var _copy_btn: Button


func _init() -> void:
	super._init()
	set_width(620)
	# Un clic fuori non chiude il dialogo (si perderebbe la lista incollata).
	popup_window = false
	exclusive = false
	close_requested.connect(hide)
	# Chiuso (Cancel, Shell) durante una lettura: la risposta si scarta e non si applica nulla.
	visibility_changed.connect(func() -> void:
		if not visible:
			_gen += 1
			_busy = false
			_pending = {}
			_unreadable = false)
	_tab_row = segment([["import", tr("Import")], ["export", tr("Export")]], _tabs, set_tab, 14)
	_tab_row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	body().add_child(_tab_row)
	_build_import()
	_build_export()
	_cancel = add_action(tr("Cancel"), "text")
	_cancel.pressed.connect(hide)
	_back = add_action(tr("Back"), "outline")
	_back.pressed.connect(_back_to_form)
	_import_btn = add_action(tr("Import"), "solid")
	_import_btn.pressed.connect(func() -> void: press_import())
	_save_btn = add_action(tr("Save to Downloads"), "outline")
	_save_btn.pressed.connect(func() -> void: save_to_downloads())
	_copy_btn = add_action(tr("Copy"), "solid")
	_copy_btn.pressed.connect(copy)


func _importer() -> Variant:
	if importer == null:
		importer = DeckImport.new()
	return importer


func _build_import() -> void:
	_import_box = VBoxContainer.new()
	_import_box.add_theme_constant_override("separation", 10)
	body().add_child(_import_box)
	var from := HBoxContainer.new()
	_from_row = from
	from.add_theme_constant_override("separation", 12)
	_import_box.add_child(from)
	from.add_child(label(tr("From"), 14, INK, 600))
	from.add_child(segment([["list", tr("A list")], ["link", tr("A link")]], _sources, set_source))
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 4)
	_import_box.add_child(_list_box)
	_list_box.add_child(label(tr("The list"), 14, INK, 600))
	_list = TextEdit.new()
	_list.custom_minimum_size = Vector2(0, 230)
	_list.placeholder_text = "4 Lightning Bolt\n4 Monastery Swiftspear\n…"
	_list.add_theme_font_size_override("font_size", 14)
	_list.add_theme_stylebox_override("normal", field_style(false))
	_list.add_theme_stylebox_override("focus", field_style(true))
	_list.text_changed.connect(_on_input_changed)
	_list_box.add_child(_list)
	var lh := label(tr(LIST_HINT), 13, DIM)
	lh.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list_box.add_child(lh)
	_link_box = VBoxContainer.new()
	_link_box.add_theme_constant_override("separation", 4)
	_import_box.add_child(_link_box)
	_link_label = label(tr("The deck's link"), 14, INK, 600)
	_link_box.add_child(_link_label)
	_link = LineEdit.new()
	_link.placeholder_text = "https://moxfield.com/decks/…"
	_link.add_theme_font_size_override("font_size", 14)
	_link.add_theme_stylebox_override("normal", field_style(false))
	_link.add_theme_stylebox_override("focus", field_style(true))
	_link.text_changed.connect(func(_t: String) -> void: _on_input_changed())
	_link.text_submitted.connect(func(_t: String) -> void: press_import())
	_link_box.add_child(_link)
	var kh := label(tr("From %s.") % LINK_SITES, 13, DIM)
	_link_hint = kh
	kh.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_link_box.add_child(kh)
	var er := HBoxContainer.new()
	er.add_theme_constant_override("separation", 8)
	_import_box.add_child(er)
	_error = label("", 14, RED, 600)
	_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	er.add_child(_error)
	_paste_instead = flat_button(tr("Paste the list instead"), 14, GOLD2)
	_paste_instead.visible = false
	_paste_instead.pressed.connect(set_source.bind("list"))
	er.add_child(_paste_instead)
	_review = VBoxContainer.new()
	_review.add_theme_constant_override("separation", 8)
	_review.visible = false
	_import_box.add_child(_review)
	_review_text = RichTextLabel.new()
	_review_text.bbcode_enabled = true
	# A misura fissa con lo scorrimento: `fit_content` misurerebbe il testo a larghezza zero.
	_review_text.fit_content = false
	_review_text.scroll_active = true
	_review_text.custom_minimum_size = Vector2(0, 300)
	_review_text.add_theme_font_size_override("normal_font_size", 14)
	_review_text.add_theme_font_size_override("bold_font_size", 14)
	_review_text.add_theme_color_override("default_color", INK)
	_review.add_child(_review_text)


func _build_export() -> void:
	_export_box = VBoxContainer.new()
	_export_box.add_theme_constant_override("separation", 8)
	body().add_child(_export_box)
	var fr := HBoxContainer.new()
	fr.add_theme_constant_override("separation", 12)
	_export_box.add_child(fr)
	fr.add_child(label(tr("Format"), 14, INK, 600))
	var items: Array = []
	for k in KINDS:
		items.append([k[0], tr(k[1])])
	fr.add_child(segment(items, _kinds, set_kind))
	_hint = label("", 13, DIM)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_export_box.add_child(_hint)
	_export_box.add_child(label(tr("The list"), 14, INK, 600))
	_out = TextEdit.new()
	_out.editable = false
	_out.custom_minimum_size = Vector2(0, 260)
	_out.add_theme_font_size_override("font_size", 14)
	_out.add_theme_color_override("font_readonly_color", INK)
	_out.add_theme_stylebox_override("normal", field_style(false))
	_out.add_theme_stylebox_override("read_only", field_style(false))
	_out.add_theme_stylebox_override("focus", field_style(true))
	_export_box.add_child(_out)
	_status = label("", 14, GREEN, 600)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_export_box.add_child(_status)


# --- apertura -----------------------------------------------------------------------------------

## Import dall'elenco: crea un deck nuovo.
## "Import from Cube Cobra" (fase 4): indirizzo o id di un cube di Cube Cobra. `replaces` >= 0 =
## dall'editor (con le carte attuali del cube); -1 = dall'elenco (cube nuovo).
func open_cubecobra(replaces: int = -1) -> void:
	context = "cubecobra"
	_deck = null
	_current_cards = maxi(replaces, 0)
	_deck_name = ""
	_tab_row.visible = false
	_reset_import()
	source = "cubecobra"
	_from_row.visible = false
	_link_label.text = tr("Cube Cobra link or ID")
	_link.placeholder_text = "https://cubecobra.com/cube/overview/…"
	_link_hint.text = ""
	tab = "import"
	var sub := ""
	if replaces > 0:
		sub = tr("Replaces the %d cards in this cube") % replaces
	elif replaces == 0:
		sub = tr("Fills this cube")
	set_heading(tr("Import from Cube Cobra"), sub)
	_sync()
	open_centered()


## Testo del campo del link (test e strumenti).
func set_link_text(t: String) -> void:
	_link.text = t
	_on_input_changed()


func subheading_text() -> String:
	return sub_text()


func _press_cubecobra() -> void:
	var text := _link.text.strip_edges()
	if DecksCore.cubecobra_id(text) == "":
		_error.text = tr("Enter a Cube Cobra link or ID.")
		_sync()
		return
	if cube_importer == null:
		return
	var gen := _gen
	_busy = true
	_sync()
	var r: Dictionary = await cube_importer.import_cubecobra(text)
	if gen != _gen or not is_instance_valid(self):
		return
	_busy = false
	if not r.get("ok", false):
		_error.text = str(r.get("error", "")) if str(r.get("error", "")) != "" else tr("The cube could not be made.")
		_sync()
		return
	hide()
	cubecobra_ready.emit(r.get("cube", {}))


func open_import() -> void:
	_from_row.visible = true
	_link_label.text = tr("The deck's link")
	_link.placeholder_text = "https://moxfield.com/decks/…"
	_link_hint.text = tr("From %s.") % LINK_SITES
	context = "list"
	_deck = null
	_current_cards = 0
	_deck_name = ""
	_tab_row.visible = false
	_reset_import()
	set_tab("import")
	open_centered()


## Export di `deck` dall'elenco.
func open_export(deck: Deck) -> void:
	context = "list"
	_deck = deck
	_deck_name = deck.name
	_tab_row.visible = false
	_status.text = ""
	set_tab("export")
	open_centered()


## Dall'editor: le due schede; Import sostituisce il contenuto di `deck`.
func open_editor(deck: Deck, start_tab: String = "import") -> void:
	_from_row.visible = true
	_link_label.text = tr("The deck's link")
	_link_hint.text = tr("From %s.") % LINK_SITES
	context = "editor"
	_deck = deck
	_deck_name = deck.name
	_current_cards = deck.count("main") + deck.count("sideboard") + deck.commanders.size()
	_tab_row.visible = true
	_reset_import()
	_status.text = ""
	set_tab(start_tab)
	open_centered()


func set_tab(t: String) -> void:
	tab = t if t in ["import", "export"] else "import"
	DeckDialog.set_segment(_tabs, tab)
	if tab == "export":
		set_heading(tr("Export %s") % _deck_name if _deck_name != "" else tr("Export the deck"),
				tr("Copy or download it as a card list."))
		set_kind(_kind)
	else:
		var sub := tr("It opens once it is read.")
		if context == "editor":
			sub = tr("It replaces this deck's list (it asks first).") if _current_cards > 0 else tr("It fills this deck.")
		set_heading(tr("Import a deck"), sub)
	_sync()


func set_source(s: String) -> void:
	source = s if s in ["list", "link", "cubecobra"] else "list"
	DeckDialog.set_segment(_sources, source)
	_error.text = ""
	_paste_instead.visible = false
	_sync()


func set_kind(k: String) -> void:
	_kind = k if HINTS.has(k) else "text"
	DeckDialog.set_segment(_kinds, _kind)
	_hint.text = tr(HINTS[_kind])
	_out.text = DeckText.export(_deck, _kind) if _deck != null else ""
	_out.placeholder_text = tr("This deck has no cards yet.") if _deck != null else tr("Reading the list…")
	_status.text = ""
	_sync()


func _reset_import() -> void:
	_gen += 1
	_busy = false
	_pending = {}
	_list.text = ""
	_link.text = ""
	_error.text = ""
	_paste_instead.visible = false
	_review.visible = false
	_unreadable = false
	set_source("list")


func _sync() -> void:
	var imp := tab == "import"
	_import_box.visible = imp
	_export_box.visible = not imp
	var reviewing := imp and not _pending.is_empty()
	_list_box.visible = imp and source == "list" and not reviewing
	_link_box.visible = imp and source in ["link", "cubecobra"] and not reviewing
	_review.visible = reviewing or (imp and _unreadable)
	_cancel.text = tr("Cancel") if imp else tr("Close")
	_back.visible = reviewing
	_import_btn.visible = imp
	_save_btn.visible = not imp
	_copy_btn.visible = not imp
	var empty_in := _list.text.strip_edges() == "" if source == "list" else _link.text.strip_edges() == ""
	if source == "cubecobra":
		empty_in = false
	_import_btn.disabled = _busy or (not reviewing and empty_in)
	if _busy:
		_import_btn.text = tr("Reading…")
	elif reviewing:
		_import_btn.text = tr("Import anyway") if _has_problems(_pending) else tr("Replace the deck")
	else:
		_import_btn.text = tr("Import")
	_save_btn.disabled = _out.text == ""
	_copy_btn.disabled = _out.text == ""
	if visible:
		fit_window.call_deferred()


func _on_input_changed() -> void:
	if _error.text != "" and not _busy:
		_error.text = ""
		_paste_instead.visible = false
	_unreadable = false
	_sync()


# --- import -------------------------------------------------------------------------------------

## "Import": legge, controlla i nomi e applica, oppure mostra cosa non va e chiede conferma. Nella
## revisione, conferma e applica. Si può aspettare: finisce quando la lettura è finita (o
## abbandonata). Le attese su rete e catalogo vivono fuori dall'istanza (`_link_then`,
## `_names_then`, statiche): chiuso o liberato il dialogo, la risposta si scarta.
func press_import() -> void:
	if _busy:
		return
	if source == "cubecobra":
		await _press_cubecobra()
		return
	if not _pending.is_empty():
		_apply(_pending)
		return
	var gen := _gen
	_error.text = ""
	_paste_instead.visible = false
	_unreadable = false
	if source == "link":
		if _link.text.strip_edges() == "":
			return
		_busy = true
		_sync()
		var w := Waiter.new()
		_link_then(_importer(), _link.text, _on_link_read.bind(gen, w), w)
		await w.done
		return
	var parsed := DeckText.parse(_list.text)
	parsed["source_label"] = tr("your list")
	if _cards_in(parsed) == 0 and parsed["errors"].is_empty():
		_error.text = tr(DeckText.NOTHING_READ)
		_sync()
		return
	_busy = true
	_sync()
	var w2 := Waiter.new()
	_check_names(parsed, gen, w2)
	await w2.done


## Fine di un'attesa statica: chi aspetta `press_import` riprende su questo oggetto.
class Waiter extends RefCounted:
	signal done()


static func _link_then(imp: Variant, url: String, done: Callable, _w: Waiter) -> void:
	var parsed: Dictionary = await imp.from_link(url)
	# Dialogo liberato: nessuno da riprendere (chi aspettava `press_import` non c'è più).
	if done.is_valid():
		done.call(parsed)


static func _names_then(imp: Variant, names: Array, done: Callable, _w: Waiter) -> void:
	var unknown: Array = await imp.unknown_names(names)
	if done.is_valid():
		done.call(unknown, (imp.unchecked as Array).duplicate())


func _on_link_read(parsed: Dictionary, gen: int, w: Waiter) -> void:
	if gen != _gen:
		w.done.emit.call_deferred() # dopo lo stack: chi aspetta può liberare il dialogo
		return
	if str(parsed.get("error", "")) != "":
		_busy = false
		_error.text = parsed["error"]
		var code := str(parsed.get("code", ""))
		_paste_instead.visible = code in ["unsupported_site", "fetch_blocked"]
		_sync()
		w.done.emit.call_deferred() # dopo lo stack: chi aspetta può liberare il dialogo
		return
	parsed["source_label"] = str(parsed.get("label", "")) if str(parsed.get("label", "")) != "" else tr("the link")
	_check_names(parsed, gen, w)


func _check_names(parsed: Dictionary, gen: int, w: Waiter) -> void:
	var names: Array = []
	for c in parsed["main"] + parsed["sideboard"]:
		names.append(c.name)
	names.append_array(parsed["commanders"])
	_names_then(_importer(), names, _on_names_checked.bind(parsed, gen, w), w)


func _on_names_checked(unknown: Array, unchecked: Array, parsed: Dictionary, gen: int, w: Waiter) -> void:
	if gen != _gen:
		w.done.emit.call_deferred() # dopo lo stack: chi aspetta può liberare il dialogo
		return
	parsed["unknown"] = unknown
	parsed["unchecked"] = unchecked
	_busy = false
	if _cards_in(parsed) == 0:
		# Solo righe illeggibili: niente da importare, si dice quali.
		_pending = {}
		_unreadable = true
		_error.text = tr(DeckText.NOTHING_READ)
		_show_review(parsed)
		_sync()
	elif _has_problems(parsed) or (context == "editor" and _current_cards > 0):
		_pending = parsed
		_show_review(parsed)
		_sync()
	else:
		_apply(parsed)
	w.done.emit.call_deferred() # dopo lo stack: chi aspetta può liberare il dialogo


static func _cards_in(p: Dictionary) -> int:
	return DeckDraft.total(p["main"]) + DeckDraft.total(p["sideboard"]) + (p["commanders"] as Array).size()


static func _has_problems(p: Dictionary) -> bool:
	return not (p.get("errors", []) as Array).is_empty() or not (p.get("unknown", []) as Array).is_empty() \
			or not (p.get("unchecked", []) as Array).is_empty()


func _show_review(p: Dictionary) -> void:
	var t := ""
	var n := _cards_in(p)
	t += "[b]%s[/b]\n" % (tr("1 card read.") if n == 1 else tr("%d cards read.") % n)
	var errors: Array = p.get("errors", [])
	if not errors.is_empty():
		t += "\n[color=#ff6a5a][b]%s[/b][/color]\n" % (tr("1 line was not read:") if errors.size() == 1
				else tr("%d lines were not read:") % errors.size())
		for e in errors.slice(0, REVIEW_MAX):
			t += "• %s  [color=#a99a82]%s[/color]\n" % [_esc(str(e["text"]).strip_edges()), tr("line %d") % int(e["line"])]
		t += _more(errors.size())
	var unknown: Array = p.get("unknown", [])
	if not unknown.is_empty():
		t += "\n[color=#ff6a5a][b]%s[/b][/color]\n" % (tr("1 name was not found:") if unknown.size() == 1
				else tr("%d names were not found:") % unknown.size())
		for u in unknown.slice(0, REVIEW_MAX):
			t += "• %s\n" % _esc(str(u))
		t += _more(unknown.size())
	var unchecked: Array = p.get("unchecked", [])
	if not unchecked.is_empty():
		t += "\n[color=#ffd88a][b]%s[/b][/color]\n" % tr(DeckImport.UNCHECKED)
		for u in unchecked.slice(0, REVIEW_MAX):
			t += "• %s\n" % _esc(str(u))
		t += _more(unchecked.size())
	if _has_problems(p) and n > 0:
		t += "\n[color=#a99a82]%s[/color]\n" % tr("Lines that were not read stay out of the deck. Names that were not found go in as they are, so you can fix them in the editor.")
	if context == "editor" and _current_cards > 0 and n > 0:
		t += "\n[b]%s[/b] %s\n" % [tr("Replace the deck?"), tr("Importing puts the %d imported cards in place of the %d cards in %s.") % [n, _current_cards, _esc(_deck_name)]]
	_review_text.text = t


func _more(total: int) -> String:
	return ("[color=#a99a82]%s[/color]\n" % (tr("…and %d more") % (total - REVIEW_MAX))) if total > REVIEW_MAX else ""


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


func _back_to_form() -> void:
	_pending = {}
	_review.visible = false
	_sync()


func _apply(p: Dictionary) -> void:
	_pending = {}
	_busy = context == "list"
	_sync()
	if _busy:
		_import_btn.text = tr("Importing…")
	import_ready.emit(p)


## L'import è stato applicato: chiude.
func finish() -> void:
	_busy = false
	hide()


## L'import non è riuscito (per esempio il deck non si è creato): il messaggio resta nel dialogo,
## niente si ripete da solo.
func fail(message: String) -> void:
	_busy = false
	_error.text = message
	_sync()


# --- export -------------------------------------------------------------------------------------

func copy() -> void:
	if _out.text == "":
		return
	copy_fn.call(_out.text)
	_status.add_theme_color_override("font_color", GREEN)
	_status.text = tr("Copied.")


## Scrive la lista nella cartella Download (`<nome>.txt`, senza sovrascrivere). Il percorso, ""
## se non riuscito (il motivo nel dialogo).
func save_to_downloads() -> String:
	if _out.text == "":
		return ""
	var dir := download_dir if download_dir != "" else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	_status.add_theme_color_override("font_color", RED)
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		_status.text = tr("Downloads folder not found")
		return ""
	var base := file_stem(_deck_name)
	var path := dir.path_join(base + ".txt")
	var n := 2
	while FileAccess.file_exists(path):
		path = dir.path_join("%s-%d.txt" % [base, n])
		n += 1
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_status.text = tr("Could not download. Select the list and copy it.")
		return ""
	f.store_string(_out.text)
	f.close()
	_status.add_theme_color_override("font_color", GREEN)
	_status.text = tr("Saved to Downloads as %s.") % path.get_file()
	return path


## Nome del file come `_e` del sito: minuscole, ogni gruppo di caratteri fuori da `[\w.-]`
## diventa "_", niente "_" ai bordi; "deck" se non resta nulla.
static func file_stem(deck_name: String) -> String:
	var s := RegEx.create_from_string("[^\\w.-]+").sub(deck_name.strip_edges().to_lower(), "_", true)
	s = s.lstrip("_").rstrip("_")
	return s if s != "" else "deck"


# --- accessori (test, strumenti) -----------------------------------------------------------------

func list_field() -> TextEdit:
	return _list


func link_field() -> LineEdit:
	return _link


func import_button() -> Button:
	return _import_btn


func copy_button() -> Button:
	return _copy_btn


func save_button() -> Button:
	return _save_btn


func error_text() -> String:
	return _error.text


func is_reviewing() -> bool:
	return not _pending.is_empty()


func review_text() -> String:
	return _review_text.get_parsed_text()


func export_text() -> String:
	return _out.text


func status_text() -> String:
	return _status.text


func hint_text() -> String:
	return _hint.text
