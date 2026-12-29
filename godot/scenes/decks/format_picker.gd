class_name FormatPicker
extends DeckDialog
## Selettore del formato di un deck ("Set format…" dell'elenco e dell'editor, Task 18), come il
## selettore dei formati del sito (`Ps`/`As` di `main`): campo "Find a format", i formati
## "Recent" in tessere, "No format" in cima e poi i gruppi di `FormatChoices` ("Constructed",
## "Commander and variants", "Other games", "Limited", "Casual") con la descrizione. Nell'editor
## ogni formato porta anche la legalità del deck ("Legal", "N issues"). Un clic sceglie e chiude.

## `label` "" = "No format".
signal picked(label: String)

const ROW_H := 40

var _choices: Array = []
var _current := ""
var _recent: Array = []
var _notes: Dictionary = {}
var _scroll: ScrollContainer
var _list: VBoxContainer
var _recent_box: VBoxContainer
var _tiles: HFlowContainer
var _none: Label
var _shown: Array = []


func _init() -> void:
	super._init()
	set_width(460)
	set_filter(tr("Find a format"))
	_filter.text_changed.connect(func(_t: String) -> void: _render())
	_filter.text_submitted.connect(func(_t: String) -> void:
		if not _shown.is_empty():
			pick(_shown[0]))
	_recent_box = VBoxContainer.new()
	_recent_box.add_theme_constant_override("separation", 6)
	body().add_child(_recent_box)
	_recent_box.add_child(label(tr("Recent"), 12, DIM, 700))
	_tiles = HFlowContainer.new()
	_tiles.add_theme_constant_override("h_separation", 6)
	_tiles.add_theme_constant_override("v_separation", 6)
	_recent_box.add_child(_tiles)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 380)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body().add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 1)
	_scroll.add_child(_list)
	_none = label("", 14, DIM)
	_none.visible = false
	body().add_child(_none)
	add_action(tr("Cancel"), "text").pressed.connect(hide)


## Apre il selettore. `choices` da `FormatChoices.choices`; `current` l'etichetta scelta ora ("" =
## nessuna); `recent` le etichette recenti; `notes` formatId -> `{text, ok}` a destra (legalità:
## `ok` true verde, false rosso, null attenuato).
func open_picker(choices: Array, current: String, recent: Array, heading_text: String,
		notes: Dictionary = {}) -> void:
	_choices = choices
	_current = current
	_notes = notes
	var have := {}
	for c in choices:
		have[c["label"]] = true
	_recent = recent.filter(func(l: Variant) -> bool: return have.has(l))
	set_heading(heading_text)
	_filter.text = ""
	_render()
	open_centered(640)
	_filter.grab_focus()


## Etichette mostrate ora, nell'ordine ("" = "No format").
func shown_labels() -> Array:
	return _shown.duplicate()


func recent_labels() -> Array:
	return _recent.duplicate()


## Testo a destra della voce `label` ("" se nessuno).
func note_of(label_text: String) -> String:
	var c := FormatChoices.find(_choices, label_text)
	var n: Variant = _notes.get(c.get("format_id", ""), {}) if not c.is_empty() else {}
	return str(n.get("text", "")) if n is Dictionary else ""


## Sceglie `label` ("" = "No format"), come un clic.
func pick(label_text: String) -> void:
	hide()
	picked.emit(label_text)


func _render() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	for c in _tiles.get_children():
		_tiles.remove_child(c)
		c.queue_free()
	_shown = []
	var q := _filter.text.strip_edges()
	_recent_box.visible = q == "" and not _recent.is_empty()
	for l in _recent:
		var t := PlayScreen.ghost_button(tr(l), 13, Vector2(12, 4))
		if l == _current:
			t.add_theme_color_override("font_color", GOLD2)
		t.pressed.connect(pick.bind(l))
		_tiles.add_child(t)
	if q == "":
		_list.add_child(_row("", tr("No format"), "", {}, _current == ""))
		_shown.append("")
	var groups: Array = []
	var by_group := {}
	for c in FormatChoices.filter(_choices, q):
		if not by_group.has(c["group"]):
			by_group[c["group"]] = []
			groups.append(c["group"])
		by_group[c["group"]].append(c)
	for g in groups:
		var h := label(tr(g).to_upper(), 12, DIM, 700)
		h.add_theme_constant_override("line_spacing", 0)
		var m := MarginContainer.new()
		m.add_theme_constant_override("margin_top", 10)
		m.add_theme_constant_override("margin_bottom", 2)
		m.add_theme_constant_override("margin_left", 8)
		m.add_child(h)
		_list.add_child(m)
		for c in by_group[g]:
			var desc: String = c.get("desc", "")
			var note: Variant = _notes.get(c["format_id"], {})
			_list.add_child(_row(c["label"], tr(c["label"]), tr(desc) if desc != "" else "",
					note if note is Dictionary else {}, c["label"] == _current))
			_shown.append(c["label"])
	_none.text = tr("Nothing matches \"%s\".") % q
	_none.visible = q != "" and _shown.is_empty()
	_scroll.visible = not _shown.is_empty()
	_scroll.custom_minimum_size.y = clampf(view_size().y - 300.0, 240.0, 460.0)
	if visible:
		fit_window.call_deferred()


func _row(value: String, text: String, desc: String, note: Dictionary, current: bool) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, ROW_H)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = text
	for st in ["normal", "hover", "pressed", "focus"]:
		var s := StyleBoxFlat.new()
		s.bg_color = Color(GOLD, 0.16) if st == "hover" else (Color(GOLD, 0.08) if current else Color(0, 0, 0, 0))
		s.set_corner_radius_all(6)
		b.add_theme_stylebox_override(st, s)
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -10
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	var mark := label("✓" if current else "", 14, GOLD2, 700)
	mark.custom_minimum_size = Vector2(14, 0)
	mark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(mark)
	var n := label(text, 14, GOLD2 if current else INK, 600)
	n.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(n)
	var d := label(desc, 13, DIM)
	d.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	d.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	d.clip_text = true
	d.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(d)
	if str(note.get("text", "")) != "":
		var ok: Variant = note.get("ok")
		var nl := label(str(note["text"]), 13, GREEN if ok == true else (RED if ok == false else DIM), 600)
		nl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(nl)
	for c in row.get_children():
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.pressed.connect(pick.bind(value))
	return b
