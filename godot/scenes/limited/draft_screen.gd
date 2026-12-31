class_name DraftScreen
extends Control
## Schermata del draft (fase 4). Mostra la sessione dell'autoload `Draft`, che continua anche
## quando questa schermata non c'è: uscire con la barra in alto non abbandona il draft (solo
## "Leave draft…" lo fa).
##
## In alto: "Booster draft · Pack {p} · pick {n}", il tempo rimasto, "Undo pick" (solo con
## `canUndo`) e "Leave draft…". Al centro il pacchetto come immagini: clic = selezione provvisoria
## (bordo oro), doppio clic, Invio o "Pick {nome}" = scelta, clic destro = carta ingrandita. A
## destra il pod ("The table: {n} drafters"). In basso le scelte per colore e "On the side".
## Colori e costo per l'ordinamento vengono da `CardCatalog` (`info`).

const SORTS := [["pack", "Pack order"], ["colour", "Colour"], ["cmc", "Mana value"], ["name", "Name"]]
const COLOUR_GROUPS := [["W", "W"], ["U", "U"], ["B", "B"], ["R", "R"], ["G", "G"], ["multi", "Multi"],
	["colorless", "Colourless"], ["land", "Lands"], ["unresolved", "Other"]]
const COMPLETE_DELAY := 0.6
const TILE_W := 150.0

## Iniettabili (test); se null, gli autoload `Draft`, `CardCatalog` e la Shell.
var draft: Node = null
var catalog: Node = null
var shell: Node = null

var _sort := "pack"
var _completing := false
var _header: Label
var _timer: Label
var _undo: Button
var _leave: Button
var _pack_title: Label
var _sort_btn: OptionButton
var _grid: GridContainer
var _note: Label
var _pick: Button
var _table_title: Label
var _players: VBoxContainer
var _picks_title: Label
var _picks_row: HBoxContainer
var _side_title: Label
var _side_list: VBoxContainer
var _menu: PopupMenu
var _menu_card := ""
var _preview: CardPreview
var _leave_dialog: ConfirmationDialog
var _tick: Timer
var _tiles: Dictionary = {}
var _picks_groups: Dictionary = {}
## Avviso d'inattività e pacchetto a cui si riferisce (sparisce col pacchetto dopo).
var _idle_text := ""
var _idle_for := ""


func _ready() -> void:
	if draft == null:
		draft = get_node_or_null("/root/Draft")
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	_build()
	if draft != null:
		draft.state_changed.connect(func(_s: Dictionary) -> void: _render())
		draft.completed.connect(_on_completed)
		draft.ended.connect(_on_ended)
		draft.failed.connect(_toast)
		draft.seat_released.connect(_toast)
		draft.idle_warning.connect(_on_idle_warning)
		# Riaperta a draft già finito (rientro da Yours, scelta automatica in background): il
		# segnale `completed` è già partito, si va comunque alla costruzione.
		if _state().get("isComplete") == true and draft.has_method("pool_ref") and not draft.pool_ref().is_empty():
			_on_completed(draft.pool_ref())
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	if catalog != null and catalog.has_signal("info_ready"):
		catalog.info_ready.connect(func(_n: String) -> void:
			if _sort != "pack" or not _picks_groups.is_empty():
				_render())
	_render()


func _state() -> Dictionary:
	return draft.state if draft != null else {}


# --- costruzione ---------------------------------------------------------------------------------

func _label(size: int, color: Color, weight: int = 600) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _small_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 13)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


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
	# Barra in alto.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	root.add_child(top)
	_header = _label(20, PlayScreen.GOLD2, 800)
	_header.add_theme_font_override("font", PlayScreen.CINZEL)
	top.add_child(_header)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_timer = _label(15, PlayScreen.INK, 700)
	top.add_child(_timer)
	_undo = _small_button(tr("Undo pick"))
	_undo.tooltip_text = tr("Undo pick") + " (Ctrl+Z)"
	_undo.pressed.connect(undo_pick)
	top.add_child(_undo)
	_leave = _small_button(tr("Leave draft…"))
	_leave.pressed.connect(leave_draft)
	top.add_child(_leave)
	# Centro: pacchetto e pod.
	var mid := HBoxContainer.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 18)
	root.add_child(mid)
	var pack := VBoxContainer.new()
	pack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pack.add_theme_constant_override("separation", 8)
	mid.add_child(pack)
	var pack_bar := HBoxContainer.new()
	pack_bar.add_theme_constant_override("separation", 10)
	pack.add_child(pack_bar)
	_pack_title = _label(15, PlayScreen.INK, 700)
	pack_bar.add_child(_pack_title)
	var gap2 := Control.new()
	gap2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pack_bar.add_child(gap2)
	var sort_l := _label(13, PlayScreen.DIM)
	sort_l.text = tr("Sort pack")
	pack_bar.add_child(sort_l)
	_sort_btn = OptionButton.new()
	_sort_btn.focus_mode = Control.FOCUS_NONE
	_sort_btn.add_theme_font_size_override("font_size", 13)
	for s in SORTS:
		_sort_btn.add_item(tr(s[1]))
	_sort_btn.item_selected.connect(func(i: int) -> void: set_sort(SORTS[i][0]))
	pack_bar.add_child(_sort_btn)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pack.add_child(scroll)
	_grid = GridContainer.new()
	_grid.columns = 7
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	scroll.add_child(_grid)
	scroll.resized.connect(func() -> void:
		_grid.columns = maxi(1, int((scroll.size.x + 10.0) / (TILE_W + 10.0))))
	var pick_bar := HBoxContainer.new()
	pick_bar.add_theme_constant_override("separation", 12)
	pack.add_child(pick_bar)
	_note = _label(13, PlayScreen.DIM, 500)
	_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pick_bar.add_child(_note)
	_pick = PlayScreen.gold_button(tr("Choose a card"), 15, Vector2(22, 8))
	_pick.pressed.connect(func() -> void: _do_pick(draft.selected if draft != null else ""))
	pick_bar.add_child(_pick)
	var side := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PlayScreen.PANEL
	sb.border_color = PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(12)
	side.add_theme_stylebox_override("panel", sb)
	side.custom_minimum_size = Vector2(230, 0)
	mid.add_child(side)
	var side_box := VBoxContainer.new()
	side_box.add_theme_constant_override("separation", 6)
	side.add_child(side_box)
	_table_title = _label(14, PlayScreen.GOLD2, 700)
	side_box.add_child(_table_title)
	_players = VBoxContainer.new()
	_players.add_theme_constant_override("separation", 4)
	side_box.add_child(_players)
	# In basso: scelte per colore e "On the side".
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 18)
	bottom.custom_minimum_size = Vector2(0, 170)
	root.add_child(bottom)
	var picks := VBoxContainer.new()
	picks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(picks)
	_picks_title = _label(14, PlayScreen.INK, 700)
	picks.add_child(_picks_title)
	var pscroll := ScrollContainer.new()
	pscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picks.add_child(pscroll)
	_picks_row = HBoxContainer.new()
	_picks_row.add_theme_constant_override("separation", 14)
	pscroll.add_child(_picks_row)
	var side_col := VBoxContainer.new()
	side_col.custom_minimum_size = Vector2(230, 0)
	bottom.add_child(side_col)
	_side_title = _label(14, PlayScreen.INK, 700)
	side_col.add_child(_side_title)
	var sscroll := ScrollContainer.new()
	sscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_col.add_child(sscroll)
	_side_list = VBoxContainer.new()
	sscroll.add_child(_side_list)
	# Popup e finestre.
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	_preview = CardPreview.new()
	_preview.catalog = catalog
	_preview.visible = false
	_preview.mouse_filter = Control.MOUSE_FILTER_STOP
	_preview.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			_preview.visible = false)
	add_child(_preview)
	_leave_dialog = ConfirmationDialog.new()
	_leave_dialog.title = tr("Leave draft")
	_leave_dialog.dialog_text = tr("Leave this draft? A bot picks for your seat for the rest of the draft.")
	_leave_dialog.ok_button_text = tr("Leave draft")
	_leave_dialog.cancel_button_text = tr("Stay")
	_leave_dialog.confirmed.connect(_confirm_leave)
	add_child(_leave_dialog)
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(tick)
	add_child(_tick)
	_tick.start()


# --- disegno -------------------------------------------------------------------------------------

func _info(n: String) -> Dictionary:
	if catalog == null or not catalog.has_method("info"):
		return {}
	var v: Variant = catalog.info(n)
	return v if v is Dictionary else {}


func _sorted_pack() -> Array:
	var pack: Array = (_state().get("pack", []) as Array).duplicate()
	match _sort:
		"name":
			pack.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		"cmc":
			pack.sort_custom(func(a: String, b: String) -> bool:
				return float(_info(a).get("cmc", 99)) < float(_info(b).get("cmc", 99)))
		"colour":
			var order := COLOUR_GROUPS.map(func(g: Array) -> String: return g[0])
			pack.sort_custom(func(a: String, b: String) -> bool:
				return order.find(_colour_key(a)) < order.find(_colour_key(b)))
	return pack


func _colour_key(n: String) -> String:
	var info := _info(n)
	if info.is_empty():
		return "unresolved"
	var k := DeckDraft.group_key(info, "color")
	return k if COLOUR_GROUPS.any(func(g: Array) -> bool: return g[0] == k) else "unresolved"


func _render() -> void:
	if _header == null:
		return
	var s := _state()
	var pack: Array = s.get("pack", []) if not s.is_empty() else []
	var picks: Array = s.get("picks", []) if not s.is_empty() else []
	if catalog != null and catalog.has_method("request"):
		catalog.request(pack + picks)
	_header.text = tr("Booster draft") + (" · " + header_text() if not s.is_empty() else "")
	_undo.visible = s.get("canUndo") == true
	_pack_title.text = tr("Your pack (%d)") % pack.size()
	# Pacchetto.
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_tiles.clear()
	for n in _sorted_pack():
		var t := Tile.new()
		t.card_name = n
		t.screen = self
		t.texture = _texture(n)
		t.selected = draft != null and draft.selected == n
		t.custom_minimum_size = Vector2(TILE_W, TILE_W * 88.0 / 63.0)
		t.tooltip_text = n
		_grid.add_child(t)
		_tiles[n] = t
	var sel: String = draft.selected if draft != null else ""
	_pick.disabled = sel == "" or not pack.has(sel) or (draft != null and draft.picking)
	_pick.text = tr("Pick %s") % sel if sel != "" and pack.has(sel) else tr("Choose a card")
	_pick.visible = not pack.is_empty()
	if _completing:
		_note.text = tr("Draft complete") + " · " + tr("Opening deck building…")
	elif s.is_empty():
		_note.text = tr("Opening your first pack")
	elif pack.is_empty():
		_note.text = tr("Waiting for your next pack")
	elif _idle_text != "" and _idle_for == header_text():
		_note.text = _idle_text
	else:
		_note.text = tr("Click to choose, Enter or double-click to pick; right-click, or the Menu key, to read it.")
	# Pod.
	_table_title.text = table_title()
	for c in _players.get_children():
		_players.remove_child(c)
		c.queue_free()
	for line in players_text():
		var l := _label(13, PlayScreen.INK, 500)
		l.text = line
		_players.add_child(l)
	# Scelte.
	_picks_groups = picks_by_colour()
	var shown := 0
	for c in _picks_row.get_children():
		_picks_row.remove_child(c)
		c.queue_free()
	for g in COLOUR_GROUPS:
		var names: Array = _picks_groups.get(g[0], [])
		if names.is_empty():
			continue
		shown += names.size()
		var col := VBoxContainer.new()
		var h := _label(12, PlayScreen.GOLD, 800)
		h.text = "%s (%d)" % [tr(g[1]), names.size()]
		col.add_child(h)
		for n in names:
			col.add_child(_pick_label(n, false))
		_picks_row.add_child(col)
	_picks_title.text = tr("Your picks (%d)") % shown
	var side := side_names()
	_side_title.text = tr("On the side (%d)") % side.size()
	for c in _side_list.get_children():
		_side_list.remove_child(c)
		c.queue_free()
	for n in side:
		_side_list.add_child(_pick_label(n, true))
	tick()


func _pick_label(n: String, on_side: bool) -> Button:
	var b := Button.new()
	b.text = n
	b.flat = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 12)
	b.add_theme_color_override("font_color", PlayScreen.INK)
	b.tooltip_text = tr("Move back to your picks") if on_side else tr("Move to the side")
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_open_menu(n, on_side))
	b.pressed.connect(func() -> void: move_to_side(n, not on_side))
	return b


func _open_menu(n: String, on_side: bool) -> void:
	_menu_card = n
	_menu.clear()
	_menu.add_item(tr("Move back to your picks") if on_side else tr("Move to the side"), 1 if on_side else 0)
	_menu.add_item(tr("Read the card"), 2)
	_menu.position = Vector2i(get_global_mouse_position())
	_menu.popup()


func _on_menu(id: int) -> void:
	match id:
		0:
			move_to_side(_menu_card, true)
		1:
			move_to_side(_menu_card, false)
		2:
			show_card(_menu_card)


func _texture(n: String) -> Texture2D:
	if catalog == null or not catalog.has_method("texture"):
		return null
	var tex: Texture2D = catalog.texture(n, "normal")
	if catalog.has_method("placeholder") and tex == catalog.placeholder():
		return null
	return tex


func _on_texture_ready(n: String, _size: String) -> void:
	if _tiles.has(n) and is_instance_valid(_tiles[n]):
		(_tiles[n] as Tile).texture = _texture(n)
		(_tiles[n] as Tile).queue_redraw()


## Aggiorna il tempo rimasto (ogni secondo).
func tick() -> void:
	if _timer == null or draft == null:
		return
	var left: Variant = draft.seconds_left() if not _state().is_empty() else null
	if left == null or (_state().get("pack", []) as Array).is_empty():
		_timer.text = ""
		return
	var n := int(left)
	var t := ("%ds" % n) if n < 60 else ("%d:%02d" % [n / 60, n % 60])
	_timer.text = tr("%s left to pick") % t
	_timer.add_theme_color_override("font_color", PlayScreen.RED if n <= 10 else PlayScreen.INK)


# --- azioni --------------------------------------------------------------------------------------

func click_card(n: String) -> void:
	if draft == null:
		return
	draft.select(n)
	_render()


func double_click_card(n: String) -> void:
	_do_pick(n)


func _do_pick(n: String) -> void:
	if draft == null or n == "" or draft.picking:
		return
	if not (_state().get("pack", []) as Array).has(n):
		return
	var ok: bool = await draft.pick(n)
	if ok and is_inside_tree():
		_toast_soft(tr("Picked %s.") % n)
	_render()


func undo_pick() -> void:
	if draft != null and _state().get("canUndo") == true:
		draft.undo()


func move_to_side(n: String, on: bool) -> void:
	if draft == null:
		return
	draft.move_to_side(n, on)
	_render()


func set_sort(kind: String) -> void:
	_sort = kind
	_render()


## Carta ingrandita (clic destro).
func show_card(n: String) -> void:
	var c := Card.from_dict({"name": n})
	_preview.show_card(c)
	var h := size.y * 0.8
	_preview.fit_to(Rect2((size - Vector2(h * 63.0 / 88.0, h)) / 2.0, Vector2(h * 63.0 / 88.0, h)))
	_preview.visible = true


func leave_draft() -> void:
	_leave_dialog.popup_centered()


func _confirm_leave() -> void:
	if draft == null:
		return
	var ok: bool = await draft.leave()
	if ok and shell != null:
		shell.show_screen("play")


func _on_completed(ref: Dictionary) -> void:
	_completing = true
	_render()
	await get_tree().create_timer(COMPLETE_DELAY).timeout
	if is_inside_tree() and shell != null and shell.has_method("open_build"):
		shell.open_build(ref)


func _on_ended(message: String) -> void:
	if shell == null or not is_inside_tree():
		return
	shell.show_screen("play")
	if message != "":
		_toast(message)


func _on_idle_warning(seconds: int) -> void:
	_idle_text = tr("Still there? Pick within %d seconds or a bot takes your seat for the rest of the draft.") % seconds
	_idle_for = header_text()
	_render()


func _toast(message: String) -> void:
	if shell != null and shell.has_method("show_toast") and message != "":
		shell.show_toast(message)


func _toast_soft(_message: String) -> void:
	pass


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
		if draft != null and draft.selected != "":
			_do_pick(draft.selected)
			accept_event()
	elif k.keycode == KEY_Z and k.ctrl_pressed:
		undo_pick()
		accept_event()


## La Shell lo chiama prima di cambiare schermata: il draft continua in background.
func before_leave() -> void:
	_menu.hide()
	_preview.visible = false
	_leave_dialog.hide()


# --- accesso per i test --------------------------------------------------------------------------

func header_text() -> String:
	var s := _state()
	if s.is_empty():
		return ""
	return tr("Pack %d · pick %d") % [int(s.get("packNumber", 0)) + 1, int(s.get("pickNumber", 0)) + 1]


func pack_names() -> Array:
	return _tiles.keys()


func pick_button() -> Button:
	return _pick


func timer_text() -> String:
	return _timer.text


func undo_button() -> Button:
	return _undo


func note_text() -> String:
	return _note.text


func leave_dialog() -> ConfirmationDialog:
	return _leave_dialog


func table_title() -> String:
	return tr("The table: %d drafters") % (_state().get("players", []) as Array).size()


## Righe del pod: nome, e per i bot "Bot seat · picks at once".
func players_text() -> Array:
	var out: Array = []
	for p in _state().get("players", []):
		var line := str(p.get("name", ""))
		if p.get("isBot") == true:
			line += " · " + tr("Bot seat · picks at once")
		out.append(line)
	return out


## Scelte (tolte quelle "On the side") per gruppo di colore.
func picks_by_colour() -> Dictionary:
	var side: Array = draft.on_side.duplicate() if draft != null else []
	var out := {}
	for n in _state().get("picks", []):
		var i := side.find(n)
		if i >= 0:
			side.remove_at(i)
			continue
		var k := _colour_key(n)
		if not out.has(k):
			out[k] = []
		out[k].append(n)
	return out


func side_names() -> Array:
	return Array(draft.on_side) if draft != null else []


## Una carta del pacchetto: immagine (o il nome finché manca), bordo oro se selezionata.
class Tile extends TextureRect:
	var card_name := ""
	var screen: DraftScreen = null
	var selected := false
	var _hover := false

	func _init() -> void:
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		material = CardView.rounded_material()
		mouse_entered.connect(func() -> void:
			_hover = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hover = false
			queue_redraw())

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb == null or not mb.pressed or screen == null:
			return
		accept_event()
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			screen.show_card(card_name)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.double_click:
				screen.double_click_card(card_name)
			else:
				screen.click_card(card_name)

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		if texture == null:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color("#2a2218")
			sb.border_color = Color(1, 1, 1, 0.12)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(8)
			draw_style_box(sb, r)
			draw_multiline_string(PlayScreen.inter(700), Vector2(6, 18), card_name, HORIZONTAL_ALIGNMENT_LEFT,
				size.x - 12.0, 12, 4, PlayScreen.INK)
		if selected or _hover:
			var hb := StyleBoxFlat.new()
			hb.draw_center = false
			hb.border_color = PlayScreen.GOLD2 if selected else PlayScreen.GOLD
			hb.set_border_width_all(3 if selected else 2)
			hb.set_corner_radius_all(8)
			draw_style_box(hb, r)
