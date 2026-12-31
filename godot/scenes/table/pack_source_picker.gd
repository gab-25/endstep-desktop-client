class_name PackSourcePicker
extends PopupPanel
## Popup "Packs from" del tavolo Limited (TableView del sito): set ufficiale (anche diverso per
## ogni pacchetto del draft), chaos o un cube dell'account. Ogni scelta emette `chosen` con il
## corpo del `PATCH` calcolato dal core (`LimitedCore.pack_source_body`).

signal chosen(changes: Dictionary)
## "Your cubes" senza cube: porta alla scheda Cubes per crearne uno.
signal cubes_requested()

const RANDOM := "RANDOM"

var _sealed := false
var _packs := 3
var _editions: Dictionary = {}
var _cubes: Array = []
var _box: VBoxContainer
var _tabs: Dictionary = {}
var _page: VBoxContainer
var _every: CheckBox
var _pack_sets: Array = [] # OptionButton per pacchetto (modo "Pack N")
var _cubes_note: Label
var _cubes_button: Button
var _cube_id := ""
var _cube_buttons: Array = []


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1d1710")
	sb.border_color = Color(PlayScreen.GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(14)
	add_theme_stylebox_override("panel", sb)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	_box.custom_minimum_size = Vector2(380, 0)
	add_child(_box)
	var title := _label(tr("Packs from"), 15, PlayScreen.GOLD2, 800)
	_box.add_child(title)
	_box.add_child(DeckDialog.segment([["set", tr("Official set")], ["chaos", tr("Chaos")], ["cube", tr("Your cubes")]],
		_tabs, _show))
	_page = VBoxContainer.new()
	_page.add_theme_constant_override("separation", 8)
	_box.add_child(_page)


## Apre il popup per il tavolo (`config`), con le edizioni di `LimitedCore.editions` e i cube.
func open_for(config: Dictionary, sealed: bool, editions: Dictionary, cubes: Array) -> void:
	_sealed = sealed
	_packs = int(config.get("packsPerPlayer", 3)) if config.get("packsPerPlayer") != null else 3
	_editions = editions
	_cubes = cubes
	_cube_id = str(config.get("cubeId", "")) if config.get("cubeId") != null else ""
	var src := str(config.get("packSource", "cube")) if config.get("packSource") != null else "cube"
	_show(src if src in ["set", "chaos", "cube"] else "cube")
	if is_inside_tree():
		popup_centered()


func _show(tab: String) -> void:
	DeckDialog.set_segment(_tabs, tab)
	for c in _page.get_children():
		_page.remove_child(c)
		c.queue_free()
	_pack_sets = []
	_every = null
	_cubes_note = null
	_cubes_button = null
	_cube_buttons = []
	match tab:
		"set":
			_build_sets()
		"chaos":
			_page.add_child(_label(tr("Every pack from a different set"), 13, PlayScreen.DIM, 500))
			var b := PlayScreen.gold_button(tr("Use chaos"), 14, Vector2(18, 6))
			b.pressed.connect(choose_chaos)
			_page.add_child(b)
		"cube":
			_build_cubes()


func _set_items() -> Array:
	# [codice, etichetta] in ordine: casuale, recenti, tutti A–Z (senza doppioni).
	var items: Array = [[RANDOM, tr("Random set")]]
	var seen := {}
	for e in _editions.get("recent", []):
		items.append([str(e["code"]), "%s · %s" % [tr("Recent"), str(e["name"])]])
		seen[str(e["code"])] = true
	for e in _editions.get("all", []):
		if not seen.has(str(e["code"])):
			items.append([str(e["code"]), str(e["name"])])
	return items


func _set_option() -> OptionButton:
	var o := OptionButton.new()
	o.fit_to_longest_item = false
	o.add_theme_font_size_override("font_size", 13)
	for it in _set_items():
		o.add_item(it[1])
		o.set_item_metadata(o.item_count - 1, it[0])
	return o


func _build_sets() -> void:
	_page.add_child(_label(tr("Cards from a printed set, gathered into packs"), 13, PlayScreen.DIM, 500))
	var all := _set_option()
	_page.add_child(all)
	_pack_sets = [all]
	if not _sealed and _packs > 1:
		_every = CheckBox.new()
		_every.text = tr("Set for every pack")
		_every.button_pressed = true
		_every.add_theme_font_size_override("font_size", 13)
		_every.toggled.connect(func(on: bool) -> void:
			while _pack_sets.size() > 1:
				var o: Control = _pack_sets.pop_back()
				o.get_parent().remove_child(o)
				o.queue_free()
			if not on:
				for i in range(1, _packs):
					var row := _set_option()
					row.tooltip_text = tr("Pack %d") % (i + 1)
					_page.add_child(row)
					_pack_sets.append(row))
		_page.add_child(_every)
	var b := PlayScreen.gold_button(tr("Choose"), 14, Vector2(18, 6))
	b.pressed.connect(func() -> void:
		choose_set(_pack_sets.map(func(o: OptionButton) -> String: return str(o.get_item_metadata(o.selected)))))
	_page.add_child(b)


func _build_cubes() -> void:
	if _cubes.is_empty():
		_cubes_note = _label(tr("You have no cube yet. Build a cube to draft from one."), 13, PlayScreen.DIM, 500)
		_page.add_child(_cubes_note)
		_cubes_button = PlayScreen.ghost_button(tr("Your cubes"), 13, Vector2(14, 5))
		_cubes_button.pressed.connect(func() -> void:
			hide()
			cubes_requested.emit())
		_page.add_child(_cubes_button)
		return
	for c in _cubes:
		var b := Button.new()
		var n := int(c.get("cardCount", 0)) if c.get("cardCount") != null else 0
		b.text = "%s · %s" % [str(c.get("name", "")), tr("1 card") if n == 1 else tr("%d cards") % n]
		if str(c.get("id", "")) == _cube_id:
			b.add_theme_color_override("font_color", PlayScreen.GOLD2)
		_cube_buttons.append(b)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.add_theme_font_size_override("font_size", 13)
		var id := str(c.get("id", ""))
		b.pressed.connect(func() -> void: choose_cube(id))
		_page.add_child(b)


## Set scelti: uno solo = per tutti i pacchetti; altrimenti uno per pacchetto.
func choose_set(codes: Array) -> void:
	var list: Array[String] = []
	for c in codes:
		list.append(str(c))
	_emit(LimitedCore.pack_source_body("set", list, _packs, _sealed, ""))


func choose_chaos() -> void:
	_emit(LimitedCore.pack_source_body("chaos", [], _packs, _sealed, ""))


func choose_cube(cube_id: String) -> void:
	_emit(LimitedCore.pack_source_body("cube", [], _packs, _sealed, cube_id))


## Testo della scheda "Your cubes" senza cube ("" se ce ne sono).
func cubes_note() -> String:
	if _cubes_note == null:
		_show("cube")
	return _cubes_note.text if _cubes_note != null else ""


func cubes_button() -> Button:
	return _cubes_button


## Testi delle voci dei cube (nome e carte).
func cube_labels() -> Array:
	if _cube_buttons.is_empty() and _cubes_note == null:
		_show("cube")
	return _cube_buttons.map(func(b: Button) -> String: return b.text)


func _emit(changes: Dictionary) -> void:
	chosen.emit(changes)
	hide()


static func _label(text: String, size: int, color: Color, weight: int) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
