class_name ReplayControls
extends Control
## Comandi del lettore di replay (sezione Replay del mockup): barra in alto con titolo, punto di
## vista, "Scarica .esreplay" e "Chiudi"; barra in basso con ⏮ ◀ ▶ ▶| velocità, timeline con i
## turni e le gare, tempo. Pilota un ReplayFeed; non tocca il tavolo.
## Tastiera mentre è visibile: Spazio play/pausa, ← / → un passo indietro / avanti.

signal close_requested()

const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const TOP_HEIGHT := 46.0
const BOTTOM_HEIGHT := 64.0
const SPEEDS := [0.5, 1.0, 2.0, 4.0]

## Cartella di destinazione di "Scarica"; vuota = Download dell'utente. Iniettabile nei test.
var download_dir: String = ""

var feed: ReplayFeed = null
var _bytes: PackedByteArray = PackedByteArray()
var _title: Label
var _pov: Label
var _notice: Label
var _download: Button
var _first: Button
var _back: Button
var _play: Button
var _fwd: Button
var _speed: Button
var _timeline: ReplayTimeline
var _time: Label
var _shown_playing := false
var _bottom: PanelContainer


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_top()
	_build_bottom()


func _build_top() -> void:
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = TOP_HEIGHT
	bar.add_theme_stylebox_override("panel", _style(Color(0, 0, 0, 0.55), Color(1, 1, 1, 0.08), 0, 0))
	add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	bar.add_child(row)
	_title = Label.new()
	_title.add_theme_color_override("font_color", GOLD_LIGHT)
	_title.add_theme_font_size_override("font_size", 17)
	row.add_child(_title)
	_pov = Label.new()
	_pov.add_theme_color_override("font_color", INK)
	_pov.add_theme_font_size_override("font_size", 13)
	row.add_child(_pov)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_notice = Label.new()
	_notice.add_theme_color_override("font_color", DIM)
	_notice.add_theme_font_size_override("font_size", 12)
	row.add_child(_notice)
	_download = _button(tr("Download replay"))
	_download.pressed.connect(func() -> void: download())
	row.add_child(_download)
	var close := _button(tr("✕ Leave replay"))
	close.pressed.connect(func() -> void: close_requested.emit())
	row.add_child(close)


func _build_bottom() -> void:
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_top = -BOTTOM_HEIGHT
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.add_theme_stylebox_override("panel", _style(Color(0, 0, 0, 0.6), Color(1, 1, 1, 0.08), 0, 0))
	add_child(bar)
	_bottom = bar
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	bar.add_child(row)
	_first = _round("⏮", tr("Start of the game (again: previous game)"))
	_first.pressed.connect(prev_game)
	row.add_child(_first)
	_back = _round("◀", tr("Step back (←)"))
	_back.pressed.connect(func() -> void: _step(-1))
	row.add_child(_back)
	_play = _round("▶", tr("Play / pause (Space)"), true)
	_play.pressed.connect(toggle_play)
	row.add_child(_play)
	_fwd = _round("▶|", tr("Step forward (→)"))
	_fwd.pressed.connect(func() -> void: _step(1))
	row.add_child(_fwd)
	_speed = _button("1×")
	_speed.tooltip_text = tr("Playback speed")
	_speed.custom_minimum_size = Vector2(54, 34)
	_speed.pressed.connect(cycle_speed)
	row.add_child(_speed)
	_timeline = ReplayTimeline.new()
	_timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_timeline.custom_minimum_size = Vector2(200, 44)
	_timeline.seek_ratio.connect(seek_at_ratio)
	row.add_child(_timeline)
	_time = Label.new()
	_time.add_theme_color_override("font_color", DIM)
	_time.custom_minimum_size = Vector2(170, 0)
	_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_time)


## Barra dei comandi in basso (il tavolo, e la mano, finiscono sopra).
func bottom_bar() -> Control:
	return _bottom


func bind(f: ReplayFeed, source_bytes: PackedByteArray = PackedByteArray()) -> void:
	if feed != null and feed.position_changed.is_connected(_on_position):
		feed.position_changed.disconnect(_on_position)
	feed = f
	_bytes = source_bytes
	_download.visible = not _bytes.is_empty()
	var h := f.header()
	var names := PackedStringArray()
	for p in h.get("players", []):
		if p is Dictionary:
			names.append(str(p.get("name", "?")))
	var title := tr("Replay")
	if not names.is_empty():
		title += " · " + " vs ".join(names)
	if str(h.get("formatId", "")) != "":
		title += " · " + str(h["formatId"])
	_title.text = title
	var seat := Card.to_int(h.get("seat", -1), -1)
	var players: Array = h.get("players", []) if h.get("players") is Array else []
	_pov.visible = seat >= 0 and seat < players.size()
	if _pov.visible:
		_pov.text = tr("From %s's point of view") % str(players[seat].get("name", "?"))
	_timeline.setup(f.timeline(), f.duration_ms())
	f.position_changed.connect(_on_position)
	_speed.text = _speed_text(f.speed)
	_refresh()


func _exit_tree() -> void:
	if feed != null and is_instance_valid(feed) and feed.position_changed.is_connected(_on_position):
		feed.position_changed.disconnect(_on_position)


# --- comandi ------------------------------------------------------------------------------------

func toggle_play() -> void:
	if feed == null:
		return
	if feed.is_playing():
		feed.pause()
	else:
		feed.play()
	_refresh()


func cycle_speed() -> void:
	if feed == null:
		return
	var i := SPEEDS.find(feed.speed)
	feed.speed = SPEEDS[(i + 1) % SPEEDS.size()]
	_speed.text = _speed_text(feed.speed)


func _step(n: int) -> void:
	if feed == null:
		return
	feed.pause()
	feed.step(n)
	_refresh()


## ⏮: all'inizio della gara corrente; se ci si è già vicini, a quella precedente.
func prev_game() -> void:
	if feed == null:
		return
	var tl := feed.timeline()
	var pos := feed.current_position()
	if tl.is_empty() or pos.is_empty():
		return
	var starts := {}
	for e in tl:
		if not starts.has(e["game"]):
			starts[e["game"]] = e
	var cur: int = pos["game"]
	var target: Dictionary = starts.get(cur, tl[0])
	if pos["frame_index"] <= int(target["frame_index"]) + 1:
		var best := -1
		for g in starts:
			if g < cur and g > best:
				best = g
		if best >= 0:
			target = starts[best]
	feed.pause()
	feed.seek(target["game"], target["turn"])
	_refresh()


## Salta al turno più vicino alla posizione `ratio` (0..1) della durata. Ritorna la voce scelta.
func seek_at_ratio(ratio: float) -> Dictionary:
	if feed == null:
		return {}
	var e := _timeline.entry_at(ratio)
	if e.is_empty():
		return {}
	feed.seek(e["game"], e["turn"])
	_refresh()
	return e


## Scrive il file originale nella cartella Download. Ritorna il percorso, "" se non riuscito.
func download() -> String:
	if _bytes.is_empty():
		_notice.text = tr("Nothing to save")
		return ""
	var dir := download_dir if download_dir != "" else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		_notice.text = tr("Downloads folder not found")
		return ""
	var name := download_filename(feed.header() if feed != null else {})
	var path := dir.path_join(name)
	var n := 2
	while FileAccess.file_exists(path):
		path = dir.path_join("%s-%d.esreplay" % [name.trim_suffix(".esreplay"), n])
		n += 1
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_notice.text = tr("Download failed. Try again.")
		return ""
	f.store_buffer(_bytes)
	f.close()
	_notice.text = tr("Saved to %s") % path
	return path


## "endstep-replay-<data>-<giocatori>.esreplay", solo caratteri sicuri.
static func download_filename(header: Dictionary) -> String:
	var date := str(header.get("recordedAt", "")).substr(0, 10)
	var re := RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}$")
	if re.search(date) == null:
		date = Time.get_date_string_from_system()
	var names := PackedStringArray()
	for p in header.get("players", []):
		if p is Dictionary and str(p.get("name", "")) != "":
			names.append(_safe(str(p["name"])))
	var who := "-".join(names)
	if who == "":
		who = "match"
	return "endstep-replay-%s-%s.esreplay" % [date, who.substr(0, 60)]


static func _safe(s: String) -> String:
	var out := ""
	for ch in s:
		var c: int = ch.unicode_at(0)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) \
				or ch == "_" or ch == "-"
		out += ch if ok else "_"
	return out


# --- tastiera -----------------------------------------------------------------------------------

func _unhandled_key_input(ev: InputEvent) -> void:
	if feed == null or not is_visible_in_tree() or not (ev is InputEventKey):
		return
	if handle_key(ev):
		get_viewport().set_input_as_handled()


func handle_key(ev: InputEventKey) -> bool:
	if not ev.pressed or ev.echo or ev.ctrl_pressed or ev.alt_pressed or ev.meta_pressed:
		return false
	match ev.keycode:
		KEY_SPACE:
			toggle_play()
		KEY_LEFT:
			_step(-1)
		KEY_RIGHT:
			_step(1)
		_:
			return false
	return true


# --- aggiornamento ------------------------------------------------------------------------------

func _process(_d: float) -> void:
	if feed != null and feed.is_playing() != _shown_playing:
		_refresh()


func _on_position(_game: int, _turn: int, _frame: int) -> void:
	_refresh()


func _refresh() -> void:
	if feed == null:
		return
	_shown_playing = feed.is_playing()
	_play.text = "⏸" if _shown_playing else "▶"
	var pos := feed.current_position()
	if pos.is_empty():
		return
	var dur := feed.duration_ms()
	_time.text = "T%d · %s / %s" % [pos["turn"], format_time(pos["t"]), format_time(dur)]
	_timeline.set_position_state(pos["t"], pos["game"], pos["turn"])


static func format_time(ms: float) -> String:
	var s := int(ms / 1000.0)
	return "%02d:%02d" % [s / 60, s % 60]


static func _speed_text(v: float) -> String:
	return "%s×" % str(v) if v != int(v) else "%d×" % int(v)


# --- accesso per i test -------------------------------------------------------------------------

func timeline_node() -> ReplayTimeline:
	return _timeline


func play_button() -> Button:
	return _play


func speed_button() -> Button:
	return _speed


func back_button() -> Button:
	return _back


func forward_button() -> Button:
	return _fwd


func first_button() -> Button:
	return _first


func download_button() -> Button:
	return _download


func title_text() -> String:
	return _title.text


func pov_text() -> String:
	return _pov.text if _pov.visible else ""


func time_text() -> String:
	return _time.text


func notice_text() -> String:
	return _notice.text


# --- stile ---------------------------------------------------------------------------------------

static func _style(bg: Color, border: Color, bw: int, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb


static func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	return b


static func _round(text: String, tip: String, primary := false) -> Button:
	var b := _button(text)
	b.tooltip_text = tip
	var d := 52 if primary else 42
	b.custom_minimum_size = Vector2(d, d)
	if primary:
		var sb := _style(GOLD, GOLD_LIGHT, 0, d / 2)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		for s in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(s, sb)
		b.add_theme_color_override("font_color", Color("#1a1006"))
		b.add_theme_color_override("font_hover_color", Color("#1a1006"))
		b.add_theme_color_override("font_pressed_color", Color("#1a1006"))
	else:
		var sb := _style(Color(1, 1, 1, 0.08), Color(1, 1, 1, 0.15), 1, d / 2)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		b.add_theme_stylebox_override("normal", sb)
	return b


## Timeline: barra, parte percorsa, tick per ogni turno, etichette "Gara N", manopola.
class ReplayTimeline:
	extends Control

	signal seek_ratio(ratio: float)

	var _entries: Array = []
	var _duration := 1.0
	var _t := 0.0
	var _dragging := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func setup(entries: Array, duration_ms: float) -> void:
		_entries = entries
		_duration = maxf(duration_ms, 1.0)
		queue_redraw()

	func set_position_state(t_ms: float, _game: int, _turn: int) -> void:
		_t = t_ms
		queue_redraw()

	## Voce di timeline (game, turn, frame_index, t) più vicina al rapporto `ratio`.
	func entry_at(ratio: float) -> Dictionary:
		var target := clampf(ratio, 0.0, 1.0) * _duration
		var best: Dictionary = {}
		var best_d := INF
		for e in _entries:
			var d := absf(float(e["t"]) - target)
			if d < best_d:
				best_d = d
				best = e
		return best

	## Rapporto 0..1 di un tick.
	func ratio_of(e: Dictionary) -> float:
		return clampf(float(e["t"]) / _duration, 0.0, 1.0)

	func tick_count() -> int:
		return _entries.size()

	## Etichette delle gare con la loro posizione: [{game, ratio}].
	func game_marks() -> Array:
		var out: Array = []
		var seen := {}
		for e in _entries:
			if not seen.has(e["game"]):
				seen[e["game"]] = true
				out.append({"game": e["game"], "ratio": ratio_of(e)})
		return out

	func _gui_input(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
			_dragging = ev.pressed
			if ev.pressed:
				seek_ratio.emit(_ratio_for_x(ev.position.x))
		elif ev is InputEventMouseMotion and _dragging:
			seek_ratio.emit(_ratio_for_x(ev.position.x))

	func _ratio_for_x(x: float) -> float:
		return clampf((x - 8.0) / maxf(size.x - 16.0, 1.0), 0.0, 1.0)

	func _x(ratio: float) -> float:
		return 8.0 + ratio * (size.x - 16.0)

	func _draw() -> void:
		var cy := size.y * 0.45
		draw_rect(Rect2(8, cy - 2, size.x - 16, 4), Color(1, 1, 1, 0.12))
		var cur := clampf(_t / _duration, 0.0, 1.0)
		draw_rect(Rect2(8, cy - 2, (size.x - 16) * cur, 4), ReplayControls.GOLD)
		for e in _entries:
			var x := _x(ratio_of(e))
			draw_rect(Rect2(x - 1, cy - 5, 2, 10), Color(1, 1, 1, 0.35))
		var font := get_theme_default_font()
		for m in game_marks():
			draw_string(font, Vector2(_x(m["ratio"]) - 4, size.y - 3), tr("Game %d") % m["game"],
					HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ReplayControls.GOLD_LIGHT)
		var kx := _x(cur)
		draw_circle(Vector2(kx, cy), 8.0, Color(ReplayControls.GOLD_LIGHT, 0.3))
		draw_circle(Vector2(kx, cy), 6.0, ReplayControls.GOLD_LIGHT)
