class_name DecisionBar
extends Control
## Barra delle decisioni in basso a destra (mockup "Sul tavolo: bloccanti" e riquadro azioni di
## `mockup-partita-a1f3.html`): un riquadro col messaggio, sotto i bottoni allineati a destra. Il
## bottone principale (oro) è sempre l'ultimo, quindi resta nello stesso punto.
## Il DecisionController la usa con show_message/set_buttons per le decisioni sul tavolo; le
## decisioni proprie della barra (Task 13) passano da show_prompt.
## Tra il messaggio e i bottoni c'è il posto della scala delle fasi del tavolo (PhaseLadder,
## `mockup-partita-fasi-arena-h9.html`): il tavolo ne fissa la misura con set_ladder_size e ci
## mette sopra la scala. I bottoni hanno sotto una riga di altezza fissa con il sottotitolo del
## bottone principale ("To Combat"), così la scala non si sposta da una decisione all'altra.
## Come il sito, le opzioni delle richieste della barra (sì/no, scelte, modi, abilità, mucchi)
## hanno un tasto numerico ("1", "2"…) disegnato a destra; `press_key` le preme da tastiera.

const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const MAX_TEXT_WIDTH := 430.0
## Sotto questa larghezza libera (barra non ancora disposta) vale MAX_TEXT_WIDTH.
const MIN_TEXT_WIDTH := 120.0
## Righe al massimo del messaggio: oltre, i puntini (il testo intero nel tooltip).
const MAX_MESSAGE_LINES := 3
## Tipi di richiesta gestiti da show_prompt.
const BAR_TYPES: Array[String] = ["YES_NO", "CHOOSE_NUMBER", "CHOOSE_ABILITY", "CHOOSE_TYPE",
	"CHOOSE_COLOR", "CHOOSE_MANA", "CHOOSE_PILE", "CHOOSE_CARD_NAME", "CHOOSE_MODE"]
const DEBOUNCE_SECS := 0.25
const MAX_SUGGESTIONS := 6
const AUTOCOMPLETE_PATH := "/api/cards/autocomplete?q="
## Spazio verticale tra le parti della barra.
const SEPARATION := 8.0
## Altezza fissa della riga dei bottoni e del sottotitolo sotto il principale.
const ROW_HEIGHT := 42.0
const HINT_HEIGHT := 16.0
const FOOTER_GAP := 2.0
const FOOTER_HEIGHT := ROW_HEIGHT + FOOTER_GAP + HINT_HEIGHT
## Tipi senza tasti numerici: i colori sul sito usano le lettere (W U B R G).
const NO_DIGIT_TYPES := ["CHOOSE_COLOR"]

## Come si invia un'azione: `func(action: Dictionary) -> bool` (il DecisionController passa il suo
## `_send`, che applica la guardia di invio singolo).
var send: Callable = Callable()
## Client per l'autocompletamento del nome carta; se null si usa `Session.api`.
var api: ApiClient = null

var _box: VBoxContainer
var _panel: PanelContainer
var _msg: Label
var _sub: Label
var _note: Label
var _row: HBoxContainer
var _slot: Control
var _footer: VBoxContainer
var _hint: Label
var _specs: Array = [] # [{label, primary, action, disabled}]
var _btns: Array[Button] = [] # stesso ordine di _specs
var _enabled := true
var _content: VBoxContainer
var _opt_btns: Array[Button] = []
var _prompt: PendingAction = null
var _num := 0
var _num_lo := 0
var _num_hi := 0
var _num_label: Label
var _num_minus: Button
var _num_plus: Button
var _modes: Array = [] # [{index, description}]
var _mode_sel: Array = [] # indici scelti, nell'ordine di scelta
var _name_edit: LineEdit
var _sugg_box: VBoxContainer
var _sugg: Array[String] = []
var _timer: Timer
var _ac_busy := false
var _gen := 0
var _building := false
var _scroll: ScrollContainer
var _repeat := false
var _multi_type := "CHOOSE_MODE"
var _ac_gen := 0
var _digits := 0 # tasti numerici già dati alle opzioni della richiesta corrente


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_box = VBoxContainer.new()
	_box.name = "Box"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.alignment = BoxContainer.ALIGNMENT_END
	_box.add_theme_constant_override("separation", int(SEPARATION))
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_box)

	_panel = PanelContainer.new()
	_panel.name = "Prompt"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.6)
	sb.border_color = Color(GOLD, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 13
	sb.content_margin_right = 13
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	_panel.add_theme_stylebox_override("panel", sb)
	_box.add_child(_panel)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 3)
	_panel.add_child(col)
	_msg = _label(15, INK)
	_msg.name = "Message"
	_msg.max_lines_visible = MAX_MESSAGE_LINES
	_msg.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_msg)
	_sub = _label(12, DIM)
	_sub.name = "Sub"
	col.add_child(_sub)
	_note = _label(12, RED)
	_note.name = "Note"
	col.add_child(_note)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_theme_constant_override("separation", 6)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content)
	col.add_child(_scroll)

	_slot = Control.new()
	_slot.name = "LadderSlot"
	_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot.size_flags_horizontal = Control.SIZE_SHRINK_END
	_box.add_child(_slot)

	_footer = VBoxContainer.new()
	_footer.name = "Footer"
	_footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_footer.size_flags_horizontal = Control.SIZE_SHRINK_END
	_footer.add_theme_constant_override("separation", int(FOOTER_GAP))
	_box.add_child(_footer)
	_row = HBoxContainer.new()
	_row.name = "Buttons"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.alignment = BoxContainer.ALIGNMENT_END
	_row.add_theme_constant_override("separation", 8)
	_row.size_flags_horizontal = Control.SIZE_SHRINK_END
	_row.custom_minimum_size.y = ROW_HEIGHT
	_footer.add_child(_row)
	_hint = _label(12, Color("#d9ccb4"))
	_hint.name = "PrimaryHint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_hint.custom_minimum_size.y = HINT_HEIGHT
	_hint.size_flags_horizontal = Control.SIZE_SHRINK_END
	_footer.add_child(_hint)
	resized.connect(_on_resized)
	visible = false


## Posto della scala delle fasi tra il messaggio e i bottoni (ZERO = nessuno).
func set_ladder_size(v: Vector2) -> void:
	if not _slot.custom_minimum_size.is_equal_approx(v):
		_slot.custom_minimum_size = v


## Rettangolo globale del posto della scala (vuoto se la barra è nascosta).
func ladder_slot_rect() -> Rect2:
	return _slot.get_global_rect() if is_visible_in_tree() else Rect2()


## Rettangolo globale dei bottoni e del sottotitolo (vuoto se non ci sono bottoni).
func footer_rect() -> Rect2:
	if not is_visible_in_tree() or not _footer.visible:
		return Rect2()
	return _footer.get_global_rect()


## Rettangoli (globali) delle parti visibili della barra: il riquadro del messaggio e i
## pulsanti. La barra occupa tutto l'ancoraggio, ma si vede solo a destra.
func content_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if not is_visible_in_tree():
		return out
	for c in _box.get_children():
		if c is Control and (c as Control).visible:
			var r := (c as Control).get_global_rect()
			if r.has_area():
				out.append(r)
	return out


static func _label(font_size: int, col: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	return l


## Messaggio principale e riga secondaria (vuota = nascosta). Mostra la barra e toglie la nota.
func show_message(text: String, sub: String) -> void:
	if not _building:
		_reset_content()
	_set_text(_msg, text, 15)
	_set_text(_sub, sub, 12)
	show_note("")
	_panel.visible = text != "" or sub != ""
	visible = true


## Nota in rosso sotto il messaggio (azione respinta); vuota = nascosta.
func show_note(text: String) -> void:
	_set_text(_note, text, 12)


## `buttons`: [{label, primary: bool, action: Callable, disabled?: bool, hint?: String,
## tooltip?: String, key?: String}]. I principali vanno in fondo. `hint` è il sottotitolo sotto il
## principale; `key` è il tasto numerico mostrato nel bottone (vedi press_key). Se etichette, tipi
## e tasti non cambiano, i bottoni esistenti si aggiornano senza ricrearli.
func set_buttons(buttons: Array) -> void:
	if not _building:
		_reset_content() # fuori da show_prompt i widget di una richiesta della barra non restano
	_apply_buttons(buttons)


func _apply_buttons(buttons: Array) -> void:
	var specs: Array = []
	for b in buttons:
		if b is Dictionary and not b.get("primary", false):
			specs.append(b)
	for b in buttons:
		if b is Dictionary and b.get("primary", false):
			specs.append(b)
	var same := specs.size() == _specs.size() and _btns.size() == specs.size()
	if same:
		for i in specs.size():
			if str(specs[i].get("label", "")) != str(_specs[i].get("label", "")) \
					or specs[i].get("primary", false) != _specs[i].get("primary", false) \
					or str(specs[i].get("key", "")) != str(_specs[i].get("key", "")):
				same = false
				break
	_specs = specs
	if not same:
		# Restano nell'albero, nascosti, fino alla fine del frame: niente nodi orfani.
		for b in _btns:
			b.visible = false
			b.queue_free()
		_btns.clear()
		for i in _specs.size():
			var primary: bool = _specs[i].get("primary", false)
			var btn := _make_button(str(_specs[i].get("label", "")), primary)
			var key := str(_specs[i].get("key", ""))
			if key != "":
				KeyBadge.attach(btn, key, primary)
			btn.pressed.connect(_on_pressed.bind(i))
			_row.add_child(btn)
			_btns.append(btn)
	var hint := ""
	for i in _specs.size():
		_btns[i].tooltip_text = str(_specs[i].get("tooltip", ""))
		if _specs[i].get("primary", false):
			hint = str(_specs[i].get("hint", ""))
	_hint.text = hint
	var prim := primary_button()
	_hint.custom_minimum_size.x = prim.get_combined_minimum_size().x if prim != null else 0.0
	set_enabled(_enabled)
	_row.visible = not _specs.is_empty()


func _on_pressed(i: int) -> void:
	if i >= _specs.size():
		return
	var act: Variant = _specs[i].get("action")
	if act is Callable and (act as Callable).is_valid():
		(act as Callable).call()


## Attiva o disattiva tutti i bottoni (dopo un invio, finché non arriva risposta).
func set_enabled(on: bool) -> void:
	_enabled = on
	for i in _btns.size():
		var spec: Dictionary = _specs[i] if i < _specs.size() else {}
		_btns[i].disabled = spec.get("disabled", false) or not on
	for b in _opt_btns:
		if is_instance_valid(b):
			b.disabled = not on
	if _name_edit != null and is_instance_valid(_name_edit):
		_name_edit.editable = on
	_refresh_stepper()


## false se il tipo non è della barra (o la richiesta non ha opzioni utilizzabili).
func show_prompt(prompt: PendingAction) -> bool:
	if prompt == null or not accepts(prompt):
		return false
	if prompt.type == "CHOOSE_NUMBER" and _number_max(prompt) == null:
		return false # senza limite non c'è uno stepper sensato: finestra generica
	_reset_content()
	_prompt = prompt
	var sub := str(prompt.raw.get("sourceCardName", "")) if prompt.raw.get("sourceCardName") != null else ""
	_building = true
	show_message(prompt.message, sub)
	match prompt.type:
		"YES_NO":
			_build_yes_no(prompt)
		"CHOOSE_NUMBER":
			_build_number(prompt)
		"CHOOSE_ABILITY":
			if prompt.max_count > 1:
				_build_mode(prompt, "CHOOSE_ABILITY")
			else:
				_build_ability(prompt)
		"CHOOSE_PILE":
			_build_pile(prompt)
		"CHOOSE_MODE":
			_build_mode(prompt, "CHOOSE_MODE")
		"CHOOSE_CARD_NAME":
			if prompt.string_options.is_empty():
				_build_card_name()
			else:
				_build_choices(prompt.type, prompt.string_options)
		_: # CHOOSE_TYPE, CHOOSE_COLOR, CHOOSE_MANA
			_build_choices(prompt.type, prompt.string_options)
	_building = false
	set_enabled(true)
	_fit_scroll.call_deferred()
	_fit_scroll()
	return true


## Invia solo se il widget appartiene alla richiesta corrente (`g` = generazione alla costruzione).
func _do(g: int, action: Dictionary) -> void:
	if g == _gen and _prompt != null and send.is_valid():
		send.call(action)


## Le opzioni del server si mostrano come arrivano (in inglese, come sul sito); l'azione inviata usa
## sempre il valore originale.
static func label_for(value: String) -> String:
	return value


## Come il sito: la prima risposta (Yes, o la prima opzione) ha il tasto 1, la seconda il 2.
func _build_yes_no(p: PendingAction) -> void:
	var g := _gen
	var specs: Array = []
	if p.string_options.is_empty():
		specs = [
			{"label": tr("No"), "primary": false, "key": "2", "action": func() -> void: _do(g, GameActions.no())},
			{"label": tr("Yes"), "primary": true, "key": "1", "action": func() -> void: _do(g, GameActions.yes())},
		]
	else:
		for i in p.string_options.size():
			var v := str(p.string_options[i])
			specs.append({"label": label_for(v), "primary": i == 0, "key": str(i + 1) if i < 9 else "",
				"action": func() -> void: _do(g, GameActions.yes(v))})
	_apply_buttons(specs)


func _build_choices(type: String, options: Array) -> void:
	var g := _gen
	var flow := HFlowContainer.new()
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.custom_minimum_size.x = MAX_TEXT_WIDTH
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	_content.add_child(flow)
	for o in options:
		var v := str(o)
		var b := _option_button(label_for(v), false, true)
		b.pressed.connect(func() -> void: _do(g, GameActions.string_choice(type, v)))
		flow.add_child(b)
		_opt_btns.append(b)
		if not NO_DIGIT_TYPES.has(type):
			_add_digit(b)
	_apply_buttons([])


func _build_pile(p: PendingAction) -> void:
	var g := _gen
	var piles: Array = p.raw["piles"] if p.raw.get("piles") is Array else []
	var flow := HFlowContainer.new()
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.custom_minimum_size.x = MAX_TEXT_WIDTH
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	_content.add_child(flow)
	var entries: Array = []
	for pile in piles:
		if pile is Dictionary and pile.get("id") != null:
			entries.append([str(pile["id"]), str(pile.get("label", pile["id"]))])
	if entries.is_empty():
		for o in p.string_options:
			entries.append([str(o), str(o)])
	for e in entries:
		var id: String = e[0]
		var b := _option_button(e[1], false, true)
		b.pressed.connect(func() -> void: _do(g, GameActions.string_choice("CHOOSE_PILE", id)))
		flow.add_child(b)
		_opt_btns.append(b)
		_add_digit(b)
	_apply_buttons([])


func _build_ability(p: PendingAction) -> void:
	var g := _gen
	var opts: Array = p.raw["modeOptions"] if p.raw.get("modeOptions") is Array else []
	for o in opts:
		if not (o is Dictionary):
			continue
		var idx := Card.to_int(o.get("index"))
		var b := _option_button(str(o.get("description", "")), false, false)
		b.pressed.connect(func() -> void: _do(g, GameActions.number("CHOOSE_ABILITY", idx)))
		_content.add_child(b)
		_opt_btns.append(b)
		_add_digit(b)
	_apply_buttons([])


func _build_number(p: PendingAction) -> void:
	var g := _gen
	_num_lo = Card.to_int(p.raw.get("minValue"), p.min_count) if p.raw.get("minValue") != null else p.min_count
	_num_hi = maxi(Card.to_int(_number_max(p), _num_lo), _num_lo)
	_num = _num_lo
	var row := HBoxContainer.new()
	row.name = "Stepper"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	_num_minus = _round_button("−")
	_num_minus.pressed.connect(step_number.bind(-1))
	row.add_child(_num_minus)
	_num_label = _label(21, GOLD_LIGHT)
	_num_label.add_theme_font_override("font", CINZEL)
	_num_label.custom_minimum_size.x = 38
	_num_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(_num_label)
	_num_plus = _round_button("+")
	_num_plus.pressed.connect(step_number.bind(1))
	row.add_child(_num_plus)
	_content.add_child(row)
	_refresh_stepper()
	_apply_buttons([{"label": tr("CONFIRM"), "primary": true,
		"action": func() -> void: _do(g, GameActions.number("CHOOSE_NUMBER", _num))}])


func step_number(delta: int) -> void:
	if _num_label == null or not _enabled:
		return
	_num = clampi(_num + delta, _num_lo, _num_hi)
	_refresh_stepper()


func number_value() -> int:
	return _num


func _refresh_stepper() -> void:
	if _num_label == null or not is_instance_valid(_num_label):
		return
	_num_label.text = str(_num)
	_num_minus.disabled = not _enabled or _num <= _num_lo
	_num_plus.disabled = not _enabled or _num >= _num_hi


func _build_mode(p: PendingAction, type: String = "CHOOSE_MODE") -> void:
	_multi_type = type
	_repeat = type == "CHOOSE_MODE" and p.raw.get("allowRepeat") == true
	_modes = []
	var opts: Array = p.raw["modeOptions"] if p.raw.get("modeOptions") is Array else []
	for o in opts:
		if o is Dictionary:
			_modes.append({"index": Card.to_int(o.get("index")), "description": str(o.get("description", ""))})
	_mode_sel = []
	for m in _modes:
		var idx: int = m["index"]
		var b := _option_button(m["description"], not _repeat, false)
		if _repeat:
			b.pressed.connect(_on_mode_added.bind(idx))
		else:
			b.toggled.connect(_on_mode_toggled.bind(idx, b))
		_content.add_child(b)
		_opt_btns.append(b)
		_add_digit(b)
	_refresh_mode_buttons()


func _mode_max() -> int:
	if _prompt == null:
		return 0
	return _prompt.max_count if _prompt.max_count > 0 else _modes.size()


func _on_mode_added(idx: int) -> void:
	if _mode_sel.size() >= _mode_max():
		return
	_mode_sel.append(idx)
	_refresh_mode_buttons()


func _on_mode_toggled(on: bool, idx: int, b: Button) -> void:
	if on:
		if _mode_sel.size() >= _mode_max():
			if _mode_max() == 1:
				_mode_sel.clear()
				for ob in _opt_btns:
					if ob != b:
						ob.set_pressed_no_signal(false)
			else:
				b.set_pressed_no_signal(false)
				return
		_mode_sel.append(idx)
	else:
		_mode_sel.erase(idx)
	_refresh_mode_buttons()


func selected_modes() -> Array:
	return _mode_sel.duplicate()


func _refresh_mode_buttons() -> void:
	if _prompt == null:
		return
	var g := _gen
	var is_mode := _multi_type == "CHOOSE_MODE"
	var ok := _mode_sel.size() >= _prompt.min_count and _mode_sel.size() <= _mode_max()
	var specs: Array = []
	if is_mode and _prompt.raw.get("cancellable") == true:
		specs.append({"label": tr("Cancel"), "primary": false,
			"action": func() -> void: _do(g, GameActions.cancel_modes())})
	if is_mode and _prompt.min_count == 0:
		specs.append({"label": tr("Skip"), "primary": false,
			"action": func() -> void: _do(g, GameActions.skip_modes())})
	if _repeat:
		specs.append({"label": tr("Reset"), "primary": false, "disabled": _mode_sel.is_empty(),
			"action": func() -> void:
				_mode_sel.clear()
				_refresh_mode_buttons()})
		for i in _modes.size():
			var n := _mode_sel.count(_modes[i]["index"])
			_opt_btns[i].text = _modes[i]["description"] + ("  ×%d" % n if n > 0 else "")
			_opt_btns[i].set_pressed_no_signal(false)
	specs.append({"label": tr("CONFIRM"), "primary": true, "disabled": not ok,
		"action": func() -> void:
			var a := GameActions.choose_modes(_mode_sel.duplicate()) if is_mode \
				else GameActions.choose_ability_multi(_mode_sel.duplicate())
			_do(g, a)})
	_apply_buttons(specs)
	set_enabled(_enabled)


# --- nome di carta con autocompletamento ----------------------------------------------------------

func _build_card_name() -> void:
	var g := _gen
	_name_edit = LineEdit.new()
	_name_edit.name = "CardName"
	_name_edit.placeholder_text = tr("Card name")
	_name_edit.custom_minimum_size.x = 280
	_name_edit.add_theme_font_size_override("font_size", 14)
	_name_edit.text_changed.connect(_on_name_typed)
	_name_edit.text_submitted.connect(func(_t: String) -> void: _confirm_name())
	_content.add_child(_name_edit)
	_sugg_box = VBoxContainer.new()
	_sugg_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sugg_box.add_theme_constant_override("separation", 3)
	_content.add_child(_sugg_box)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = DEBOUNCE_SECS
	_timer.timeout.connect(_fetch_suggestions)
	add_child(_timer)
	_refresh_name_button()
	if is_inside_tree():
		_name_edit.grab_focus.call_deferred()


func _refresh_name_button() -> void:
	_apply_buttons([{"label": tr("CONFIRM"), "primary": true, "disabled": _name_edit.text.strip_edges() == "",
		"action": _confirm_name}])


func _confirm_name() -> void:
	var g := _gen
	if _name_edit == null or not _enabled:
		return
	var t := _name_edit.text.strip_edges()
	if t != "":
		_do(g, GameActions.string_choice("CHOOSE_CARD_NAME", t))


## Come se l'utente avesse digitato (per i test).
func type_name(t: String) -> void:
	if _name_edit == null:
		return
	_name_edit.text = t
	_on_name_typed(t)


func suggestions() -> Array[String]:
	return _sugg


func pick_suggestion(i: int) -> void:
	if _name_edit == null or i < 0 or i >= _sugg.size():
		return
	_name_edit.text = _sugg[i]
	_name_edit.caret_column = _sugg[i].length()
	if _timer != null:
		_timer.stop()
	_clear_suggestions()
	_refresh_name_button()
	set_enabled(_enabled)


func _on_name_typed(_t: String) -> void:
	_refresh_name_button()
	set_enabled(_enabled)
	if _timer != null:
		_timer.start()


func _api() -> ApiClient:
	if api != null:
		return api
	var s := get_node_or_null("/root/Session")
	return s.api if s != null else null


func _fetch_suggestions() -> void:
	if _name_edit == null:
		return
	if _ac_busy:
		return # al termine, se il testo è cambiato, si riparte dal debounce
	var q := _name_edit.text.strip_edges()
	if q == "":
		_clear_suggestions()
		return
	var client := _api()
	if client == null:
		return
	_ac_busy = true
	var gen := _ac_gen
	var res: ApiResult = await client.request(HTTPClient.METHOD_GET, AUTOCOMPLETE_PATH + q.uri_encode())
	if not is_instance_valid(self):
		return
	if gen == _ac_gen:
		_ac_busy = false
	if gen != _ac_gen or _name_edit == null:
		return
	if _name_edit.text.strip_edges() != q:
		_timer.start()
		return
	var names: Array[String] = []
	if res != null and res.ok and res.data is Dictionary and res.data.get("data") is Array:
		for n in res.data["data"]:
			if n is String and names.size() < MAX_SUGGESTIONS:
				names.append(n)
	_show_suggestions(names)


func _show_suggestions(names: Array[String]) -> void:
	_clear_suggestions()
	_sugg = names
	for i in names.size():
		var b := _option_button(names[i], false, true)
		b.pressed.connect(pick_suggestion.bind(i))
		b.disabled = not _enabled
		_sugg_box.add_child(b)
		_opt_btns.append(b)
	_fit_scroll()


func _clear_suggestions() -> void:
	_sugg = []
	if _sugg_box == null:
		return
	for c in _sugg_box.get_children():
		_opt_btns.erase(c)
		c.visible = false
		c.queue_free()


# --- pulizia ------------------------------------------------------------------------------------

func _fit_scroll() -> void:
	if _scroll == null or not is_instance_valid(_scroll):
		return
	var need := _content.get_combined_minimum_size().y
	# Messaggio, sottotitolo, nota, posto della scala delle fasi e bottoni.
	var cap := size.y - 70.0 - _slot.custom_minimum_size.y - FOOTER_HEIGHT - 2.0 * SEPARATION
	_scroll.custom_minimum_size.y = need if cap <= 0.0 else minf(need, maxf(cap, 80.0))


func _reset_content() -> void:
	_ac_gen += 1
	_gen += 1
	_ac_busy = false
	_repeat = false
	for c in _content.get_children():
		c.visible = false
		c.queue_free()
	if _timer != null:
		_timer.queue_free()
		_timer = null
	_opt_btns.clear()
	_digits = 0
	_name_edit = null
	_sugg_box = null
	_sugg = []
	_num_label = null
	_num_minus = null
	_num_plus = null
	_modes = []
	_mode_sel = []
	_prompt = null


## Gli stessi casi che show_prompt rifiuta (CHOOSE_NUMBER senza maxValue né max) restano fuori.
func accepts(prompt: PendingAction) -> bool:
	if prompt == null or not BAR_TYPES.has(prompt.type):
		return false
	return not (prompt.type == "CHOOSE_NUMBER" and _number_max(prompt) == null)


## Limite superiore di CHOOSE_NUMBER: `maxValue` come il sito, altrimenti `max`; null se mancano.
## Dal vivo lo stato può portare ancora `min`/`max` della richiesta precedente: `maxValue` vince.
static func _number_max(p: PendingAction) -> Variant:
	if p.raw.get("maxValue") != null:
		return p.raw["maxValue"]
	return p.raw.get("max")


## Tasto numerico al prossimo bottone di opzione (1…9, nell'ordine in cui compaiono).
func _add_digit(b: Button) -> void:
	_digits += 1
	if _digits <= 9:
		KeyBadge.attach(b, str(_digits))


## Tasto numerico `n` (1…9): preme l'opzione o il bottone con quel tasto, se è attivo e visibile.
## Dopo un invio i bottoni sono disattivati, quindi un secondo tasto non invia di nuovo.
func press_key(n: int) -> bool:
	if not is_visible_in_tree() or not _enabled or n < 1 or n > 9:
		return false
	var key := str(n)
	for i in _specs.size():
		if str(_specs[i].get("key", "")) == key and i < _btns.size():
			return _click(_btns[i])
	for b in _opt_btns:
		if is_instance_valid(b) and KeyBadge.key_of(b) == key:
			return _click(b)
	return false


static func _click(b: Button) -> bool:
	if b.disabled or not b.is_visible_in_tree():
		return false
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	else:
		b.pressed.emit()
	return true


func clear() -> void:
	_reset_content()
	set_buttons([])
	show_message("", "")
	visible = false


# --- accesso per test e tasti -----------------------------------------------------------------

func button(label: String) -> Button:
	for b in _btns:
		if b.text == label:
			return b
	for b in _opt_btns:
		if b.text == label:
			return b
	return null


func primary_button() -> Button:
	for i in range(_btns.size() - 1, -1, -1):
		if _specs[i].get("primary", false):
			return _btns[i]
	return null


## Preme il bottone principale se è attivo. true se è partito.
func press_primary() -> bool:
	var b := primary_button()
	if b == null or b.disabled or not visible:
		return false
	b.pressed.emit()
	return true


func message_text() -> String:
	return _msg.text


func sub_text() -> String:
	return _sub.text


## Sottotitolo sotto il bottone principale ("To Combat"), "" se nessuno.
func primary_hint() -> String:
	return _hint.text


func note_text() -> String:
	return _note.text


# --- grafica ------------------------------------------------------------------------------------

## Testo su una riga se ci sta, altrimenti a capo dentro la larghezza libera (_text_width).
## Il messaggio si ferma a MAX_MESSAGE_LINES righe con i puntini; il testo intero va nel tooltip.
func _set_text(l: Label, text: String, font_size: int) -> void:
	l.text = text
	l.visible = text != ""
	var font := l.get_theme_font("font")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x if font != null else 0.0
	var limit := _text_width()
	if w > limit:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = limit
	else:
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.custom_minimum_size.x = 0
	if l == _msg:
		# Stima prudente: oltre circa due righe piene i puntini sono possibili, il tooltip non costa.
		var cut := w > limit * (MAX_MESSAGE_LINES - 1)
		l.tooltip_text = text if cut else ""
		l.mouse_filter = Control.MOUSE_FILTER_PASS if cut else Control.MOUSE_FILTER_IGNORE


## Larghezza massima del testo: MAX_TEXT_WIDTH, ma mai oltre la larghezza della barra (il suo
## ancoraggio, a sinistra della colonna di pila e "Game log" e dentro la finestra) meno i margini
## del riquadro. Prima del primo layout la barra non ha misura: vale MAX_TEXT_WIDTH.
func _text_width() -> float:
	var sb := _panel.get_theme_stylebox("panel")
	var pad := sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT) if sb != null else 0.0
	var free := size.x - pad
	return minf(MAX_TEXT_WIDTH, free) if free >= MIN_TEXT_WIDTH else MAX_TEXT_WIDTH


## La misura della barra cambia (finestra ridimensionata): il testo si adatta.
func _on_resized() -> void:
	for pair in [[_msg, 15], [_sub, 12], [_note, 12]]:
		var l: Label = pair[0]
		if l.text != "":
			_set_text(l, l.text, pair[1])


static func _make_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE # lo Spazio è del DecisionController, non del bottone a fuoco
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if primary:
		b.add_theme_font_override("font", CINZEL)
		b.add_theme_font_size_override("font_size", 17)
		for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(k, Color("#1a1006"))
		b.add_theme_color_override("font_disabled_color", Color(0.1, 0.06, 0.02, 0.55))
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = GOLD_LIGHT if st == "hover" else GOLD
			if st == "disabled":
				sb.bg_color = Color(GOLD, 0.35)
			sb.border_color = GOLD_LIGHT
			sb.border_width_top = 2 if st != "disabled" else 0
			sb.set_corner_radius_all(22)
			sb.content_margin_left = 26
			sb.content_margin_right = 26
			sb.content_margin_top = 7
			sb.content_margin_bottom = 7
			if st != "disabled":
				sb.shadow_color = Color(GOLD, 0.5)
				sb.shadow_size = 10
			if st == "focus":
				sb.draw_center = false
				sb.shadow_size = 0
				sb.set_border_width_all(0)
			b.add_theme_stylebox_override(st, sb)
	else:
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", INK)
		b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(1, 1, 1, 0.07 if st != "hover" else 0.12)
			sb.border_color = Color(GOLD, 0.8) if st == "hover" else Color(1, 1, 1, 0.16)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(16)
			sb.content_margin_left = 16
			sb.content_margin_right = 16
			sb.content_margin_top = 5
			sb.content_margin_bottom = 5
			if st == "focus":
				sb.draw_center = false
				sb.set_border_width_all(0)
			b.add_theme_stylebox_override(st, sb)
	return b


## Voce di un elenco o chip di una scelta (mockup `.opt` e `.chip`): bordo oro quando è scelta.
static func _option_button(text: String, toggle: bool, chip: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
	b.add_theme_color_override("font_pressed_color", GOLD_LIGHT)
	b.add_theme_color_override("font_hover_pressed_color", GOLD_LIGHT)
	if not chip:
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size.x = MAX_TEXT_WIDTH
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		var on: bool = st == "pressed" or st == "hover_pressed"
		sb.bg_color = Color(GOLD, 0.16) if on else Color(1, 1, 1, 0.12 if st == "hover" else 0.05)
		sb.border_color = GOLD if (on or st == "hover") else Color(1, 1, 1, 0.16)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(999 if chip else 10)
		sb.content_margin_left = 14
		sb.content_margin_right = 14
		sb.content_margin_top = 5 if chip else 8
		sb.content_margin_bottom = 5 if chip else 8
		if st == "focus":
			sb.draw_center = false
			sb.set_border_width_all(0)
		b.add_theme_stylebox_override(st, sb)
	return b


static func _round_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(30, 30)
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_color_override("font_color", GOLD_LIGHT)
	for st in ["normal", "hover", "pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(GOLD, 0.18) if st == "hover" else Color(0, 0, 0, 0.0)
		sb.border_color = Color(GOLD, 0.3) if st == "disabled" else GOLD
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(15)
		if st == "focus":
			sb.draw_center = false
			sb.set_border_width_all(0)
		b.add_theme_stylebox_override(st, sb)
	return b
