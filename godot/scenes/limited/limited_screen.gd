class_name LimitedScreen
extends Control
## Pagina "Limited" (fase 4, progetto D): rating Limited, run classificate (una cornice per la run
## aperta o il pod, altrimenti una per prodotto), avvisi di chiusura, tavoli Limited aperti e run
## recenti. È solo vista: stato e azioni sono dell'autoload `RankedDraft`, che la schermata mette
## al ritmo di 30 s finché è aperta (`set_watching`). Testi del sito (`RankedDraftView`).

## Iniettabili (test); se null, gli autoload `RankedDraft`, `Lobby`, `CardCatalog`, `Settings`.
var ranked: Node = null
var lobby: Node = null
var catalog: Node = null
var settings: Node = null
var shell: Node = null
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
var session: Node = null
## Servizio del tavolo per "New table" e "Join" (`PlayScreen.run_table_action`).
var make_table_service: Callable = func() -> Node: return TableService.new()

## Un'azione sui tavoli in volo (contratto di `PlayScreen.run_table_action`).
signal table_busy_changed(busy: bool)

var _scroll: ScrollContainer
var _body: VBoxContainer
var _meta: Label
var _rating_l: Label
var _rating: Label
var _rating_s: Label
var _content: VBoxContainer
var _notice: VBoxContainer
var _notice_title: Label
var _notice_text: Label
var _notice_button: Button
var _frames: Array[RankedFrame] = []
var _action_error: Label
var _tables_anchor: Control
var _ticker: Timer
var _frames_key := ""
var _recent: VBoxContainer
var _recent_grid: GridContainer
var _recent_rows: Array = []


func _ready() -> void:
	if ranked == null:
		ranked = get_node_or_null("/root/RankedDraft")
	if lobby == null:
		lobby = get_node_or_null("/root/Lobby")
	if catalog == null:
		catalog = get_node_or_null("/root/CardCatalog")
	if settings == null:
		settings = get_node_or_null("/root/Settings")
	if session == null:
		session = get_node_or_null("/root/Session")
	_build()
	if ranked != null:
		ranked.changed.connect(render)
		if ranked.has_signal("failed"):
			ranked.failed.connect(_on_failed)
	if lobby != null and lobby.has_signal("list_updated"):
		lobby.list_updated.connect(func(_l: String) -> void: render_tables())
	table_busy_changed.connect(func(_b: bool) -> void: render_tables())
	_ticker = Timer.new()
	_ticker.wait_time = 1.0
	_ticker.timeout.connect(_tick)
	add_child(_ticker)
	_ticker.start()
	render()


func _enter_tree() -> void:
	if ranked != null and ranked.has_method("set_watching"):
		ranked.set_watching(true)


func _exit_tree() -> void:
	if ranked != null and is_instance_valid(ranked) and ranked.has_method("set_watching"):
		ranked.set_watching(false)


func now_ms() -> int:
	return clock.call()


func _label(size: int, color: Color, wrap := true) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 32)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 28)
	_scroll.add_child(margin)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 18)
	margin.add_child(_body)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 20)
	_body.add_child(head)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(titles)
	var title := _label(30, PlayScreen.GOLD2, false)
	title.name = "Title"
	title.text = tr("Limited")
	title.add_theme_font_override("font", PlayScreen.cinzel(700))
	titles.add_child(title)
	_meta = _label(13, PlayScreen.DIM)
	_meta.text = tr("Ranked runs and open tables for draft and sealed.")
	titles.add_child(_meta)
	var rating := PanelContainer.new()
	rating.add_theme_stylebox_override("panel", PlayScreen.panel_style())
	head.add_child(rating)
	var rv := VBoxContainer.new()
	rating.add_child(rv)
	_rating_l = _label(11, PlayScreen.GOLD, false)
	_rating_l.text = tr("Limited rating")
	rv.add_child(_rating_l)
	_rating = _label(22, PlayScreen.INK, false)
	_rating.add_theme_font_override("font", PlayScreen.inter(800))
	rv.add_child(_rating)
	_rating_s = _label(12, PlayScreen.DIM, false)
	rv.add_child(_rating_s)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 16)
	_body.add_child(_content)
	_notice = VBoxContainer.new()
	_notice.add_theme_constant_override("separation", 8)
	_body.add_child(_notice)
	_notice_title = _label(18, PlayScreen.INK)
	_notice_title.add_theme_font_override("font", PlayScreen.inter(700))
	_notice.add_child(_notice_title)
	_notice_text = _label(13, PlayScreen.DIM)
	_notice.add_child(_notice_text)
	_notice_button = PlayScreen.ghost_button("", 13, Vector2(14, 5))
	_notice_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_notice_button.pressed.connect(_on_notice_button)
	_notice.add_child(_notice_button)
	_action_error = _label(13, PlayScreen.RED)
	_action_error.visible = false
	_body.add_child(_action_error)
	_tables_anchor = VBoxContainer.new()
	_tables_anchor.name = "OpenTables"
	_tables_anchor.add_theme_constant_override("separation", 8)
	_body.add_child(_tables_anchor)
	_build_tables()
	build_sections(_body)


## Sezioni sotto le cornici: "Recent runs" (i tavoli aperti stanno in `_tables_anchor`).
func build_sections(parent: VBoxContainer) -> void:
	_recent = VBoxContainer.new()
	_recent.add_theme_constant_override("separation", 8)
	_recent.visible = false
	parent.add_child(_recent)
	var t := _label(18, PlayScreen.GOLD2, false)
	t.text = tr("Recent runs")
	t.add_theme_font_override("font", PlayScreen.cinzel(700))
	_recent.add_child(t)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", PlayScreen.panel_style())
	_recent.add_child(panel)
	_recent_grid = GridContainer.new()
	_recent_grid.columns = 5
	_recent_grid.add_theme_constant_override("h_separation", 28)
	_recent_grid.add_theme_constant_override("v_separation", 8)
	panel.add_child(_recent_grid)


var _notice_action := ""


func _on_notice_button() -> void:
	match _notice_action:
		"settings":
			if shell != null:
				shell.show_screen("settings")
		"tables":
			_scroll.ensure_control_visible(_tables_anchor)
		"retry":
			if ranked != null:
				ranked.refresh()


func _on_failed(message: String) -> void:
	_action_error.text = message
	_action_error.visible = message != ""


func _tick() -> void:
	if not is_visible_in_tree() or ranked == null:
		return
	var k := str(ranked.kind)
	if k in ["pod", "looking"] or ranked.hub.get("readyCheck") != null or ranked.hub.get("podCooldownUntil") != null:
		for f in _frames:
			f.render(ranked.hub)


# --- vista ---------------------------------------------------------------------------------------

func render() -> void:
	if _content == null or ranked == null:
		return
	var hub: Dictionary = ranked.hub
	_render_rating(hub)
	_notice.visible = false
	_notice_button.visible = false
	if not ranked.busy and str(ranked.last_error) == "":
		_action_error.visible = false
	if ranked.read_failed and hub.is_empty():
		_show_notice(tr("Ranked could not be read."), "", tr("Try again"), "retry")
		_set_frames([])
		render_sections(hub)
		return
	if not ranked.loaded:
		_show_notice(tr("Loading…"), "", "", "")
		_set_frames([])
		render_sections(hub)
		return
	match str(ranked.view):
		"run":
			var p := _run_product(hub)
			_set_frames([[p, true]])
		"closed":
			var n: Dictionary = RankedCore.entry_notice(hub)
			_show_notice(str(n.get("title", "")), str(n.get("error", "")), tr("Open settings") if n.get("settings", false) else "", "settings")
			_set_frames([])
		"empty":
			_show_notice(tr("No ranked cube or set is open right now"), tr("When one opens, it will be here. Open tables are still running draft and sealed."), tr("See open tables"), "tables")
			_set_frames([])
		_:
			var list: Array = []
			for p in hub.get("products", []):
				if p is Dictionary:
					list.append([p, false])
			_set_frames(list)
	render_sections(hub)


## Sezioni sotto le cornici: run recenti (Task 7) e tavoli aperti (Task 8).
func render_sections(hub: Dictionary) -> void:
	_render_recent(hub)
	render_tables()


var _new_table: MenuButton
var _table_search: LineEdit
var _table_list: VBoxContainer
var _tables_empty: Label
var _table_rows: Array = []


## "Open tables": tavoli Limited dell'elenco pubblico (e i propri), "New table" con Draft table /
## Sealed table, ricerca. Azioni con `PlayScreen.run_table_action` (come Gioca).
func _build_tables() -> void:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	_tables_anchor.add_child(head)
	var t := _label(18, PlayScreen.GOLD2, false)
	t.text = tr("Open tables")
	t.add_theme_font_override("font", PlayScreen.cinzel(700))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	_table_search = LineEdit.new()
	_table_search.placeholder_text = tr("Search tables")
	_table_search.clear_button_enabled = true
	_table_search.custom_minimum_size = Vector2(220, 0)
	_table_search.text_changed.connect(func(_q: String) -> void: render_tables())
	head.add_child(_table_search)
	_new_table = MenuButton.new()
	_new_table.text = tr("New table")
	_new_table.flat = false
	var menu := _new_table.get_popup()
	menu.add_item(tr("Draft table"), 0)
	menu.add_item(tr("Sealed table"), 1)
	menu.id_pressed.connect(func(id: int) -> void: _create_table("draft" if id == 0 else "sealed"))
	head.add_child(_new_table)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", PlayScreen.panel_style())
	_tables_anchor.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	_table_list = VBoxContainer.new()
	_table_list.add_theme_constant_override("separation", 6)
	box.add_child(_table_list)
	_tables_empty = _label(13, PlayScreen.DIM, false)
	_tables_empty.text = tr("No open tables.")
	box.add_child(_tables_empty)


func _me_id() -> String:
	var u: Variant = session.get("user") if session != null else null
	return str(u.get("id", "")) if u is Dictionary else ""


## Tavoli Limited da mostrare: i propri per primi, poi quelli dell'elenco pubblico.
func _limited_tables() -> Array:
	if lobby == null:
		return []
	var me := _me_id()
	var seen := {}
	var out: Array = []
	var mine: Array = lobby.get("my_tables") if lobby.get("my_tables") is Array else []
	var listed: Array = lobby.get("tables") if lobby.get("tables") is Array else []
	for t in mine + listed:
		if not t is TableInfo or seen.has(t.id) or not NowPanel.is_limited(t):
			continue
		seen[t.id] = true
		out.append(t)
	out.sort_custom(func(a: TableInfo, b: TableInfo) -> bool: return a.is_host(me) and not b.is_host(me))
	return out


func render_tables() -> void:
	if _table_list == null:
		return
	for c in _table_list.get_children():
		c.queue_free()
	_table_rows = []
	var q := _table_search.text.strip_edges().to_lower()
	var me := _me_id()
	var busy := PlayScreen.table_busy_static()
	for t: TableInfo in _limited_tables():
		if q != "" and not NowPanel._table_search(t).to_lower().contains(q):
			continue
		var s := NowPanel._seats(t)
		var full := s.x >= s.y or ((t.raw.get("openSeats") is float or t.raw.get("openSeats") is int) and int(t.raw["openSeats"]) <= 0)
		var mine := t.is_host(me) or lobby.get("my_tables") is Array and (lobby.get("my_tables") as Array).any(func(m): return m is TableInfo and m.id == t.id)
		var meta := " · ".join([NowPanel._table_format(t), NowPanel._seated_text(t)] + ([tr("Private")] if t.is_private else []))
		var verb := tr("Open") if mine else (tr("Full") if full else tr("Join"))
		_table_rows.append("%s — %s — %s" % [t.name, meta, verb])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var n := _label(14, PlayScreen.INK, false)
		n.text = t.name
		v.add_child(n)
		var m := _label(12, PlayScreen.DIM, false)
		m.text = meta
		v.add_child(m)
		row.add_child(v)
		var b := PlayScreen.gold_button(verb, 13, Vector2(14, 5)) if verb == tr("Join") else PlayScreen.ghost_button(verb, 13, Vector2(14, 5))
		b.disabled = verb == tr("Full") or (busy and verb == tr("Join"))
		var id := t.id
		if mine:
			b.pressed.connect(func() -> void:
				if shell != null:
					shell.open_table(id))
		elif not full:
			b.pressed.connect(func() -> void: join_table(id))
		row.add_child(b)
		_table_list.add_child(row)
	_tables_empty.visible = _table_rows.is_empty()
	_new_table.disabled = busy


## "Join" di un tavolo: restituisce l'errore ("" se riuscito), mostrato anche come toast.
func join_table(id: String) -> String:
	var err: String = await PlayScreen.run_table_action(self, "join", id)
	if err != "" and shell != null:
		shell.show_toast(err)
	return err


func _create_table(kind: String) -> void:
	var err: String = await PlayScreen.run_table_action(self, "create", kind)
	if err != "" and shell != null:
		shell.show_toast(err)


## Elenchi di `Lobby` mostrati (contratto con la Shell, come Gioca).
func interest_lists() -> Array:
	return ["lobbies", "lobbiesMine"]


func _render_recent(hub: Dictionary) -> void:
	_recent_rows = []
	for r in hub.get("recent", []) if hub.get("recent") is Array else []:
		if r is Dictionary:
			_recent_rows.append(recent_row(r))
	_recent.visible = not _recent_rows.is_empty()
	for c in _recent_grid.get_children():
		c.queue_free()
	if _recent_rows.is_empty():
		return
	for h in ["Run", "Mode", "Record", "Rating", "Change"]:
		var l := _label(11, PlayScreen.GOLD, false)
		l.text = tr(h)
		_recent_grid.add_child(l)
	for row in _recent_rows:
		for i in row.size():
			var l := _label(13, PlayScreen.INK if i != 2 or row[i] != tr("Did not count") else PlayScreen.DIM, false)
			l.text = row[i]
			_recent_grid.add_child(l)


## Celle di una run recente: Run, Mode, Record, Rating ("1,506 → 1,520"), Change ("+14").
static func recent_row(r: Dictionary) -> Array:
	var void_run := str(r.get("status", "")) == "void"
	var name := str(r.get("productName", "")) if r.get("productName") != null and str(r.get("productName", "")) != "" else "Ranked run"
	var mode := "Sealed" if str(r.get("mode", "")) == "sealed" else "Draft"
	var record := "Did not count"
	if not void_run:
		var rec: Dictionary = RankedCore.record(r)
		record = "%d–%d" % [int(rec["won"]), int(rec["lost"])] + ("–%d" % int(rec["drawn"]) if int(rec["drawn"]) > 0 else "")
	var rating := ""
	var change := ""
	var st: Variant = r.get("settled")
	if st is Dictionary and not void_run:
		rating = "%s → %s" % [PlayScreen.thousands(int(round(RankedFrame.num(st.get("ratingBefore"))))), PlayScreen.thousands(int(round(RankedFrame.num(st.get("ratingAfter")))))]
		var d := int(round(RankedFrame.num(st.get("playedDelta")) + RankedFrame.num(st.get("leaveDelta"))))
		change = "+%d" % d if d > 0 else str(d)
		var leave := int(round(RankedFrame.num(st.get("leaveDelta"))))
		if leave != 0:
			change += " (%s from leaving)" % ("+%d" % leave if leave > 0 else str(leave))
	return [name, mode, record, rating, change]


func _run_product(hub: Dictionary) -> Dictionary:
	var products: Array = hub.get("products", []) if hub.get("products") is Array else []
	var id := ""
	if hub.get("run") is Dictionary:
		id = str(hub["run"].get("productId", ""))
	elif hub.get("pod") is Dictionary:
		id = str(hub["pod"].get("productId", ""))
	for p in products:
		if p is Dictionary and str(p.get("id", "")) == id:
			return p
	return products[0] if not products.is_empty() and products[0] is Dictionary else {}


func _set_frames(list: Array) -> void:
	var key := ""
	for e in list:
		key += "%s:%s|" % [e[0].get("id", ""), e[1]]
	if key != _frames_key:
		_frames_key = key
		for f in _frames:
			f.queue_free()
		_frames.clear()
		for i in list.size():
			var f := RankedFrame.new(self, list[i][0], list[i][1])
			f.lead = i == 0
			_content.add_child(f)
			_frames.append(f)
	else:
		for i in list.size():
			_frames[i].product = list[i][0]
	for f in _frames:
		f.render(ranked.hub)


func _show_notice(title: String, text: String, button: String, action: String) -> void:
	_notice.visible = true
	_notice_title.text = title
	_notice_text.text = text
	_notice_text.visible = text != ""
	_notice_button.text = button
	_notice_button.visible = button != ""
	_notice_action = action


func _render_rating(hub: Dictionary) -> void:
	var r: Variant = hub.get("rating")
	if r is Dictionary and (r.get("rating") is int or r.get("rating") is float):
		_rating.text = PlayScreen.thousands(int(round(RankedFrame.num(r["rating"]))))
		var parts: Array = []
		var delta: Variant = _last_delta(hub)
		if delta != null:
			var d := int(round(RankedFrame.num(delta)))
			parts.append(("+%d" % d if d > 0 else str(d)) + " " + tr("from your last run"))
		var n := int(RankedFrame.num(r.get("matchesPlayed")))
		parts.append("%s rated %s" % [PlayScreen.thousands(n), "match" if n == 1 else "matches"])
		_rating_s.text = " · ".join(parts)
	else:
		_rating.text = tr("None yet")
		_rating_s.text = tr("Your first finished run sets it.")


## `playedDelta + leaveDelta` della run più recente conclusa e contata.
func _last_delta(hub: Dictionary) -> Variant:
	for r in hub.get("recent") if hub.get("recent") is Array else []:
		if r is Dictionary and r.get("settled") is Dictionary and str(r.get("status", "")) != "void":
			var s: Dictionary = r["settled"]
			return RankedFrame.num(s.get("playedDelta")) + RankedFrame.num(s.get("leaveDelta"))
	return null


# --- accesso per i test --------------------------------------------------------------------------

func header_text() -> String:
	return (_body.get_child(0).get_child(0).get_node("Title") as Label).text


func header_meta() -> String:
	return _meta.text


func rating_text() -> String:
	return "%s %s" % [_rating.text, _rating_s.text]


func notice_title() -> String:
	return _notice_title.text if _notice.visible else ""


func notice_text() -> String:
	return _notice_text.text if _notice.visible else ""


func settings_button() -> Button:
	return _notice_button


func empty_text() -> String:
	return notice_title()


func error_text() -> String:
	return notice_title() if _notice_action == "retry" else ""


func retry_button() -> Button:
	return _notice_button


func action_error_text() -> String:
	return _action_error.text if _action_error.visible else ""


func frames() -> Array[RankedFrame]:
	return _frames


func recent_rows() -> Array:
	return _recent_rows


func table_rows() -> Array:
	return _table_rows


func tables_empty_text() -> String:
	return _tables_empty.text if _tables_empty.visible else ""


func new_table_menu() -> PopupMenu:
	return _new_table.get_popup()


func table_search() -> LineEdit:
	return _table_search
