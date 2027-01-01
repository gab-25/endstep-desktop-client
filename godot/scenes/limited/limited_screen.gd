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
	_build()
	if ranked != null:
		ranked.changed.connect(render)
		if ranked.has_signal("failed"):
			ranked.failed.connect(_on_failed)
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
	_body.add_child(_tables_anchor)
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


## Tavoli Limited aperti: Task 8.
func render_tables() -> void:
	pass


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
		rating = "%s → %s" % [PlayScreen.thousands(int(round(float(st.get("ratingBefore", 0))))), PlayScreen.thousands(int(round(float(st.get("ratingAfter", 0)))))]
		var d := int(round(float(st.get("playedDelta", 0)) + float(st.get("leaveDelta", 0))))
		change = "+%d" % d if d > 0 else str(d)
		var leave := int(round(float(st.get("leaveDelta", 0))))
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
	if r is Dictionary and r.get("rating") != null:
		_rating.text = PlayScreen.thousands(int(round(float(r["rating"]))))
		var parts: Array = []
		var delta: Variant = _last_delta(hub)
		if delta != null:
			var d := int(round(float(delta)))
			parts.append(("+%d" % d if d > 0 else str(d)) + " " + tr("from your last run"))
		var n := int(r.get("matchesPlayed", 0))
		parts.append("%s rated %s" % [PlayScreen.thousands(n), "match" if n == 1 else "matches"])
		_rating_s.text = " · ".join(parts)
	else:
		_rating.text = tr("None yet")
		_rating_s.text = tr("Your first finished run sets it.")


## `playedDelta + leaveDelta` della run più recente conclusa e contata.
func _last_delta(hub: Dictionary) -> Variant:
	for r in hub.get("recent", []):
		if r is Dictionary and r.get("settled") is Dictionary and str(r.get("status", "")) != "void":
			var s: Dictionary = r["settled"]
			return float(s.get("playedDelta", 0)) + float(s.get("leaveDelta", 0))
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
