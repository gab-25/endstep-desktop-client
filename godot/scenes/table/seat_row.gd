class_name TableSeatRow
extends PanelContainer
## Un posto della lobby del tavolo (mockup tavolo-lobby-m2; sito: `In`, `Rn`, `Ln` e la riga dei
## posti liberi di TableView). La lobby decide cosa mostrare con `setup(info)`; ogni bottone emette
## `action(id)`.
##
## `info`:
## - `kind`: "player" | "vsbot" | "bot" | "open";
## - `name`, `tags` (`[[testo, "host"|"bot"|""]]`), `mine` (bordo oro), `avatar` (testo nel cerchio);
## - `deck` (facoltativo): `{title, sub, bad (sub in rosso), cover (Texture2D), button (testo del
##   bottone, "" = sola lettura), button_id, fix (link "Fix it in the editor")}`;
## - `state` (testo a destra), `ready` (verde);
## - `actions`: `[[id, testo]]` bottoni piccoli a destra.

signal action(id: String)

const AV := 40.0

var kind := ""
var _info: Dictionary = {}
var _buttons: Dictionary = {} # id -> Button


func setup(info: Dictionary) -> void:
	_info = info
	kind = str(info.get("kind", "player"))
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_buttons.clear()
	var open: bool = kind == "open"
	var mine: bool = info.get("mine", false)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(PlayScreen.GOLD, 0.06) if mine else (Color(0, 0, 0, 0) if open else Color(1, 1, 1, 0.035))
	sb.border_color = Color(PlayScreen.GOLD, 0.45) if mine else (Color(1, 1, 1, 0.16) if open else PlayScreen.LINE)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	add_child(row)
	var av := _Avatar.new()
	av.text = str(info.get("avatar", ""))
	av.bot = kind in ["vsbot", "bot"]
	av.empty = open
	av.custom_minimum_size = Vector2(AV, AV)
	av.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(av)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 5)
	mid.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(mid)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 7)
	mid.add_child(head)
	var name_l := Label.new()
	name_l.text = str(info.get("name", ""))
	name_l.add_theme_font_override("font", PlayScreen.inter(700))
	name_l.add_theme_font_size_override("font_size", 14)
	name_l.add_theme_color_override("font_color", PlayScreen.DIM if open else PlayScreen.INK)
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_l.custom_minimum_size = Vector2(minf(name_l.get_theme_font("font").get_string_size(
		name_l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 2.0, 170.0), 0)
	name_l.clip_text = true
	head.add_child(name_l)
	for t in info.get("tags", []):
		head.add_child(_tag(str(t[0]), str(t[1])))
	if info.get("deck") is Dictionary:
		mid.add_child(_deck_box(info["deck"]))

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 6)
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.size_flags_horizontal = Control.SIZE_SHRINK_END
	row.add_child(right)
	var state := str(info.get("state", ""))
	if state != "":
		var st := Label.new()
		var ready: bool = info.get("ready", false)
		st.text = ("✓ " if ready else "○ ") + state
		st.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		st.add_theme_font_override("font", PlayScreen.inter(700))
		st.add_theme_font_size_override("font_size", 13)
		st.add_theme_color_override("font_color", PlayScreen.GREEN if ready else PlayScreen.DIM)
		st.name = "State"
		right.add_child(st)
	var acts: BoxContainer = HBoxContainer.new() if open else VBoxContainer.new()
	acts.add_theme_constant_override("separation", 6)
	right.add_child(acts)
	for a in info.get("actions", []):
		var b := PlayScreen.ghost_button(str(a[1]), 12, Vector2(11, 4))
		b.size_flags_horizontal = Control.SIZE_SHRINK_END
		b.pressed.connect(func() -> void: action.emit(str(a[0])))
		acts.add_child(b)
		_buttons[str(a[0])] = b


## Bottone dell'azione `id` (anche quello del deck e il link "Fix it in the editor"), o null.
func button(id: String) -> Button:
	return _buttons.get(id)


func info() -> Dictionary:
	return _info


func state_text() -> String:
	return str(_info.get("state", ""))


func _tag(text: String, style: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PlayScreen.inter(600))
	l.add_theme_font_size_override("font_size", 11)
	var col := PlayScreen.DIM
	if style == "host":
		col = PlayScreen.GOLD2
	elif style == "bot":
		col = TableLobbyScreen.BLUE
	l.add_theme_color_override("font_color", col)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = Color(col, 0.5) if style != "" else PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 7
	sb.content_margin_right = 7
	sb.content_margin_top = 0
	sb.content_margin_bottom = 1
	l.add_theme_stylebox_override("normal", sb)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


func _deck_box(d: Dictionary) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.35)
	sb.border_color = Color(PlayScreen.RED, 0.6) if d.get("bad", false) else PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 5
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	p.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 9)
	p.add_child(row)
	var cov := TextureRect.new()
	cov.custom_minimum_size = Vector2(52, 36)
	cov.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cov.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	cov.texture = d.get("cover")
	cov.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var cov_bg := Panel.new()
	var cb := StyleBoxFlat.new()
	cb.bg_color = Color(1, 1, 1, 0.06)
	cb.set_corner_radius_all(5)
	cov_bg.add_theme_stylebox_override("panel", cb)
	cov_bg.custom_minimum_size = Vector2(52, 36)
	cov_bg.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	cov_bg.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cov.set_anchors_preset(Control.PRESET_FULL_RECT)
	cov_bg.add_child(cov)
	row.add_child(cov_bg)
	var txt := VBoxContainer.new()
	txt.add_theme_constant_override("separation", 0)
	txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	txt.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(txt)
	var t := Label.new()
	t.text = str(d.get("title", ""))
	t.add_theme_font_override("font", PlayScreen.inter(600))
	t.add_theme_font_size_override("font_size", 13)
	t.add_theme_color_override("font_color", PlayScreen.INK)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.clip_text = true
	txt.add_child(t)
	var sub_row := HBoxContainer.new()
	sub_row.add_theme_constant_override("separation", 8)
	txt.add_child(sub_row)
	var s := Label.new()
	s.text = ("! " if d.get("bad", false) else "") + str(d.get("sub", ""))
	s.add_theme_font_override("font", PlayScreen.inter(600 if d.get("bad", false) else 500))
	s.add_theme_font_size_override("font_size", 12)
	s.add_theme_color_override("font_color", PlayScreen.RED if d.get("bad", false) else PlayScreen.DIM)
	s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	s.clip_text = true
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub_row.add_child(s)
	if d.get("fix", false):
		# Il testo del problema resta intero, il link subito dopo.
		s.clip_text = false
		s.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		s.size_flags_horizontal = Control.SIZE_FILL
		var fix := _link(tr("Fix it in the editor"))
		fix.pressed.connect(func() -> void: action.emit("fix"))
		sub_row.add_child(fix)
		_buttons["fix"] = fix
	var btn := str(d.get("button", ""))
	if btn != "":
		var b := _link(btn)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var id := str(d.get("button_id", "deck"))
		b.pressed.connect(func() -> void: action.emit(id))
		row.add_child(b)
		_buttons[id] = b
	return p


static func _link(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 12)
	b.add_theme_color_override("font_color", PlayScreen.GOLD2)
	b.add_theme_color_override("font_hover_color", PlayScreen.GOLD2.lightened(0.2))
	b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD)
	var empty := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "focus"]:
		b.add_theme_stylebox_override(st, empty)
	return b


## Cerchio del giocatore (iniziale, oro), del bot ("AI", blu) o del posto libero (tratteggio).
class _Avatar extends Control:
	var text := ""
	var bot := false
	var empty := false

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0 - 1.5
		if empty:
			draw_arc(c, r, 0, TAU, 40, Color(1, 1, 1, 0.2), 1.5, true)
			return
		var fill := Color("#24405f") if bot else Color("#6a4a22")
		var ring := TableLobbyScreen.BLUE if bot else PlayScreen.GOLD
		draw_circle(c, r, fill)
		draw_circle(c + Vector2(-r * 0.25, -r * 0.3), r * 0.55, Color(1, 1, 1, 0.12))
		draw_arc(c, r, 0, TAU, 48, ring, 2.0, true)
		if text != "":
			var font := PlayScreen.inter(700)
			var fs := 14
			var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, c + Vector2(-w / 2.0, fs * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				fs, Color("#0b1a2a") if bot else PlayScreen.INK)
