class_name LimitedBuildScreen
extends Control
## Costruzione del deck limited (fase 4), dopo un draft o un sealed: mazzo con le pile del deck
## editor, pool al posto della sideboard, terre base, "Mana curve", conto "{n}/40" e "Save deck".
## Il deck si crea solo al salvataggio (`POST /api/decks`), poi il pool gli viene assegnato
## (claim); se il claim fallisce si ripete solo quello, senza duplicare il deck.
##
## Sorgente "run" (draft classificato, progetto D): pool da `GET /api/ranked-draft/run/cards`, il
## deck già salvato nella run si ripristina, il salvataggio è `PUT /api/ranked-draft/run/deck` e
## si torna alla pagina Limited. Nessun timer.
##
## Le pile e la striscia del pool sono i componenti dell'editor, sopra una bozza `LimitedDraft`:
## "+" prende una copia dal pool, "−" la rimanda nel pool (le terre base sono libere).

## Bozza del deck limited: mazzo = main, pool = sideboard; le carte non escono dal pool.
class LimitedDraft extends DeckDraft:
	var _basics: Array = Array(LimitedCore.basics())

	## Aggiunta senza regole (caricamento del pool).
	func load_card(card_name: String, zone: String) -> void:
		super.add(card_name, zone, 1)

	func add(card_name: String, zone: String = "main", n: int = 1, printing: String = "") -> void:
		if card_name in _basics:
			if zone == "main":
				super.add(card_name, zone, n, printing)
			return
		var from := "sideboard" if zone == "main" else "main"
		move(card_name, from, zone, mini(n, copies(card_name, from)))

	func remove(card_name: String, zone: String = "main", n: int = 1) -> void:
		if card_name in _basics:
			super.remove(card_name, zone, n)
			return
		move(card_name, zone, "sideboard" if zone == "main" else "main", n)


## Iniettabili (test); se null, gli autoload `Session`, `Draft`, `CardCatalog`, `Settings`.
var session: Node = null
var draft_service: Node = null
var catalog: Node = null
var settings: Node = null
var shell: Node = null

var _pool: Dictionary = {}
var _ref: Dictionary = {}
var _draft: LimitedDraft = null
var _deck_id := ""
var _saving := false
var _title: Label
var _count: Label
var _rule: Label
var _save: Button
var _back: Button
var _note: Label
var _hint: Label
var _banner: HBoxContainer
var _banner_text: Label
var _piles: DeckPiles
var _basics: BasicLandsPanel
var _stats: DeckStats
var _side: SideboardStrip
var _back_dialog: ConfirmationDialog


func _ready() -> void:
	for pair in [["session", "Session"], ["draft_service", "Draft"], ["catalog", "CardCatalog"], ["settings", "Settings"]]:
		if get(pair[0]) == null:
			set(pair[0], get_node_or_null("/root/" + pair[1]))
	_build()
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(func(_n: String, _s: String) -> void:
			if _piles != null:
				_piles.redraw_cards())
	if catalog != null and catalog.has_signal("info_ready"):
		catalog.info_ready.connect(func(_n: String) -> void: _render(true))


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 24
	root.offset_right = -24
	root.offset_top = 16
	root.offset_bottom = -16
	root.add_theme_constant_override("separation", 12)
	add_child(root)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	root.add_child(top)
	_back = PlayScreen.ghost_button(tr("Back"), 13, Vector2(14, 5))
	_back.pressed.connect(go_back)
	top.add_child(_back)
	_title = Label.new()
	_title.add_theme_font_override("font", PlayScreen.CINZEL)
	_title.add_theme_font_size_override("font_size", 20)
	_title.add_theme_color_override("font_color", PlayScreen.GOLD2)
	top.add_child(_title)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	var counts := VBoxContainer.new()
	top.add_child(counts)
	_count = Label.new()
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count.add_theme_font_override("font", PlayScreen.inter(800))
	_count.add_theme_font_size_override("font_size", 18)
	_count.add_theme_color_override("font_color", PlayScreen.INK)
	counts.add_child(_count)
	_rule = Label.new()
	_rule.add_theme_font_size_override("font_size", 12)
	_rule.add_theme_color_override("font_color", PlayScreen.DIM)
	counts.add_child(_rule)
	_save = PlayScreen.gold_button(tr("Save deck"), 15, Vector2(22, 8))
	_save.tooltip_text = tr("Save deck to my library") + " (Ctrl+Enter)"
	_save.pressed.connect(save)
	top.add_child(_save)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_size_override("font_size", 13)
	_note.add_theme_color_override("font_color", PlayScreen.RED)
	root.add_child(_note)
	_banner = HBoxContainer.new()
	_banner.visible = false
	_banner.add_theme_constant_override("separation", 10)
	root.add_child(_banner)
	_banner_text = Label.new()
	_banner_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_banner_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_banner_text.add_theme_font_size_override("font_size", 13)
	_banner_text.add_theme_color_override("font_color", PlayScreen.INK)
	_banner.add_child(_banner_text)
	var close := PlayScreen.ghost_button(tr("Close"), 12, Vector2(10, 4))
	close.tooltip_text = tr("Close the draft complete note")
	close.pressed.connect(func() -> void: _banner.visible = false)
	_banner.add_child(close)
	_hint = Label.new()
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", PlayScreen.DIM)
	_hint.visible = false
	root.add_child(_hint)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	root.add_child(body)
	_piles = DeckPiles.new()
	_piles.settings = settings
	_piles.texture_of = func(c: DeckCard) -> Texture2D: return _texture(c.name) if c != null else null
	_piles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_piles.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_piles)
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(260, 0)
	right.add_theme_constant_override("separation", 14)
	body.add_child(right)
	_basics = BasicLandsPanel.new()
	_basics.changed.connect(func() -> void: _render(false))
	right.add_child(_basics)
	_stats = DeckStats.new()
	right.add_child(_stats)
	_side = SideboardStrip.new()
	_side.title_format = "Pool (%d)"
	_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_side)
	# Menu della carta (clic destro): la carta passa dall'altra parte ("To sideboard" / "To the deck").
	_piles.card_menu.connect(func(n: String, _z: String, _at: Vector2) -> void: move(n, false))
	_side.card_menu.connect(func(n: String, _z: String, _at: Vector2) -> void: move(n, true))
	_back_dialog = ConfirmationDialog.new()
	_back_dialog.title = tr("Leave without saving?")
	_back_dialog.dialog_text = tr("Your pool stays on the server: you can build it later from Yours.")
	_back_dialog.ok_button_text = tr("Leave")
	_back_dialog.cancel_button_text = tr("Stay")
	_back_dialog.confirmed.connect(func() -> void:
		if shell != null:
			shell.show_screen("limited" if _is_run() else "play"))
	add_child(_back_dialog)
	_render(true)


## Apre il pool `{source: "draft"|"sealed", id}`. false se non si legge o è vuoto.
func open(ref: Dictionary) -> bool:
	_note.text = ""
	var run := str(ref.get("source", "")) == "run"
	var r: Dictionary
	if run:
		r = await LimitedCore.fetch_run_pool(session.api if session != null and "api" in session else null)
	else:
		var cells: Object = session.cell_api if session != null and "cell_api" in session else null
		r = await LimitedCore.fetch_pool(cells, str(ref.get("source", "draft")), str(ref.get("id", "")))
	if not is_inside_tree():
		return false
	if not r["ok"]:
		_note.text = str(r["error"]) if str(r["error"]) != "" else tr("Failed to load pool")
		return false
	_pool = r["data"]
	if (_pool.get("cards", []) as Array).is_empty():
		_note.text = tr("Nothing to build")
		return false
	var side: Array = []
	if str(_pool["source"]) == "draft" and draft_service != null and "on_side" in draft_service:
		side = Array(draft_service.on_side)
	if run and draft_service != null and "on_side" in draft_service and str(draft_service.get("draft_id")) == str(_pool.get("id", "")):
		side = Array(draft_service.on_side)
	var split: Dictionary = LimitedCore.run_initial_split(_pool, side) if run else LimitedCore.initial_split(_pool, side)
	_draft = LimitedDraft.new(null, _info)
	for n in split["deck"]:
		_draft.load_card(n, "main")
	for n in split["pool"]:
		_draft.load_card(n, "sideboard")
	var basics: Dictionary = split.get("basics", {})
	for b in basics:
		_draft.add(str(b), "main", int(basics[b]))
	_draft.changed.connect(func() -> void: _render(false))
	_ref = ref.duplicate()
	_piles.draft = _draft
	_side.draft = _draft
	_basics.draft = _draft
	_deck_id = "" if run or draft_service == null or not draft_service.has_method("pending_deck") else draft_service.pending_deck(ref)
	_hint.visible = run
	_hint.text = tr("Take as long as you need. Your matches start once you submit it, and you can change it between matches.") if run else ""
	_banner.visible = run and ref.get("banner", false) == true
	_banner_text.text = tr("Draft complete.") + " " + tr("Build a deck of at least 40 cards from your pool and save it, then find your matches from Limited. There is no clock.") if _banner.visible else ""
	_back_dialog.dialog_text = tr("Your pool stays with your run: you can build it later from Limited.") if run \
			else tr("Your pool stays on the server: you can build it later from Yours.")
	if catalog != null and catalog.has_method("request"):
		catalog.request(_pool["cards"])
	_render(true)
	return true


func _info(n: String) -> Dictionary:
	if catalog == null or not catalog.has_method("info"):
		return {}
	var v: Variant = catalog.info(n)
	return v if v is Dictionary else {}


func _texture(n: String) -> Texture2D:
	if catalog == null or not catalog.has_method("texture") or n == "":
		return null
	var t: Texture2D = catalog.texture(n, "normal")
	if catalog.has_method("placeholder") and t == catalog.placeholder():
		return null
	return t


func _render(full: bool) -> void:
	if _title == null:
		return
	_title.text = title_text()
	var n := _draft.count("main") if _draft != null else 0
	var min_deck := LimitedCore.min_deck()
	_count.text = count_text()
	_count.add_theme_color_override("font_color", PlayScreen.GREEN if n >= min_deck else PlayScreen.INK)
	_rule.text = tr("Mainboard must be at least 40 cards") if n < min_deck else ""
	_save.disabled = _saving or _draft == null or n < min_deck
	_save.text = tr("Saving…") if _saving else tr("Save deck")
	_back.disabled = _saving
	if _draft != null:
		_piles.render(full)
		_stats.update(_draft)
		_side.refresh()
		_basics.refresh()


func save() -> void:
	if _saving or _draft == null or _draft.count("main") < LimitedCore.min_deck():
		return
	_saving = true
	_render(false)
	var basics := _basics.counts()
	var deck: Array = []
	for c in _draft.cards("main"):
		if not c.name in basics:
			for i in c.count:
				deck.append(c.name)
	var side: Array = []
	for c in _draft.cards("sideboard"):
		for i in c.count:
			side.append(c.name)
	if _is_run():
		await _save_run(deck, side, basics)
		return
	var name := LimitedCore.deck_name(str(_pool["source"]), Time.get_date_string_from_system())
	var body: Dictionary = LimitedCore.deck_body(_pool, name, deck, side, basics)
	var cells: Object = session.cell_api if session != null and "cell_api" in session else null
	var api: Object = session.api if session != null and "api" in session else null
	var r: Dictionary = await LimitedCore.save_deck(api, cells, _pool, body, _deck_id)
	_saving = false
	_deck_id = str(r.get("deck_id", ""))
	# Prima di tutto (anche a schermata chiusa nel frattempo): il pool reclamato non è più da
	# costruire; un deck creato con claim fallito resta da riprendere da qualunque schermata.
	if draft_service != null and draft_service.has_method("set_pending_deck"):
		draft_service.set_pending_deck(_ref, "" if r["ok"] else _deck_id)
	if r["ok"] and draft_service != null and draft_service.has_method("clear_pool"):
		draft_service.clear_pool()
	if not is_inside_tree():
		return
	if r["ok"]:
		var id := _deck_id
		if shell != null:
			shell.show_toast(tr("Saved to your decks"), tr("Open"), func() -> void:
				if shell.has_method("open_deck"):
					shell.open_deck(id))
			shell.show_screen("play")
		return
	if shell != null:
		shell.show_toast(str(r["error"]) if str(r["error"]) != "" else tr("Failed to save deck"))
	_render(false)


func _is_run() -> bool:
	return str(_pool.get("source", "")) == "run"


## Salvataggio nella run: `PUT /api/ranked-draft/run/deck`, poi la pagina Limited. Un deck non
## valido (`deck_illegal`) resta qui con i problemi nella nota.
func _save_run(deck: Array, side: Array, basics: Dictionary) -> void:
	_note.text = ""
	var body: Dictionary = LimitedCore.run_deck_body(_pool, deck, side, basics)
	var r: Dictionary = await LimitedCore.save_run_deck(session.api if session != null and "api" in session else null, body)
	_saving = false
	if r["ok"] and draft_service != null and draft_service.has_method("clear_pool"):
		draft_service.clear_pool()
	if not is_inside_tree():
		return
	if r["ok"]:
		if shell != null:
			shell.show_screen("limited")
		return
	var issues: Array = Array(r.get("issues", []))
	if not issues.is_empty():
		_note.text = "\n".join([str(r["error"])] + issues.map(func(i): return "• " + str(i)))
	elif shell != null:
		shell.show_toast(str(r["error"]) if str(r["error"]) != "" else tr("Failed to save deck"))
	_render(false)


## Sposta una copia tra mazzo e pool ("To the deck" / "To sideboard").
func move(card_name: String, to_deck: bool) -> void:
	if _draft == null:
		return
	if to_deck:
		_draft.move(card_name, "sideboard", "main", 1)
	else:
		_draft.move(card_name, "main", "sideboard", 1)


func go_back() -> void:
	_back_dialog.popup_centered()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.ctrl_pressed and (k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER):
		save()
		accept_event()


func before_leave() -> void:
	if _piles != null:
		_piles.close_popups()
	_back_dialog.hide()


# --- accesso per i test --------------------------------------------------------------------------

func title_text() -> String:
	var sealed := str(_pool.get("source", "")) == "sealed" or (_is_run() and str(_pool.get("mode", "")) == "sealed")
	var kind := tr("Sealed pool") if sealed else tr("Draft pool")
	return tr("Build your deck") + " · " + kind


func _names(zone: String) -> Array:
	var out: Array = []
	if _draft == null:
		return out
	for c in _draft.cards(zone):
		for i in c.count:
			out.append(c.name)
	return out


func deck_names() -> Array:
	return _names("main")


func pool_names() -> Array:
	return _names("sideboard")


func count_text() -> String:
	return "%d/%d" % [_draft.count("main") if _draft != null else 0, LimitedCore.min_deck()]


func rule_text() -> String:
	return _rule.text


func note_text() -> String:
	return _note.text


func hint_text() -> String:
	return _hint.text


func banner_text() -> String:
	return _banner_text.text if _banner.visible else ""


func save_button() -> Button:
	return _save


func basics_panel() -> BasicLandsPanel:
	return _basics


func build_draft() -> LimitedDraft:
	return _draft


func back_button() -> Button:
	return _back


func piles() -> DeckPiles:
	return _piles


func pool_strip() -> SideboardStrip:
	return _side


func back_dialog() -> ConfirmationDialog:
	return _back_dialog


## true con un pool aperto e non salvato (salvando si esce): la shell non porta altrove da sola.
func blocks_takeover() -> bool:
	return _draft != null
