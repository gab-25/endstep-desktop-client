class_name OpenTablePanel
extends VBoxContainer
## Scheda "Open a table" di Gioca (sito: tessere di `ew`, `openTable`, U13, U14,
## U17).
##
## - Una casella per tipo di tavolo (`Formats.TABLE_KINDS`) con il nome e la descrizione del sito.
##   Un clic crea il tavolo come il sito: `POST /lobbies` sempre privato, con la config iniziale
##   del tipo (`Formats.table_config`) e il nome predefinito ("{utente}'s {gioco} table", "vs Bot"
##   → "{utente}'s practice table", cioè un tavolo privato con il bot già seduto: `vsBot`,
##   `aiOpponent`), poi apre la lobby del tavolo (`PlayScreen.table_action`).
## - Draft e Sealed creano il loro tavolo Limited come gli altri giochi (fase 4).
## - "Have an invite code?" accetta il codice o il link `…/join/<codice>` ("Join" attivo con un
##   codice valido, 4–16 lettere o cifre, come il sito); Invio nel campo vale "Join".
## - Gli errori (creazione, codice sconosciuto) restano nella riga di stato sotto il codice.
## Le illustrazioni delle caselle sono segnaposto (il sito ha solo il glifo), da confermare.

const TILE_TEXTS := {
	"constructed": ["Constructed", "Bring your own deck."],
	"vs_bot": ["vs Bot", "Solo practice against the AI."],
	"commander": ["Commander", "100-card singleton, 40 life."],
	"draft": ["Draft", "Open packs, pick cards, pass left."],
	"sealed": ["Sealed", "Open six packs, build a 40-card deck."],
	"momir": ["Momir Basic", "No deck, random creatures."],
	"forgetful_fish": ["Forgetful Fish", "Two duelists, one shared library."],
	"freeplay": ["Freeplay", "Any cards, no deck rules."],
}
## Glifi delle caselle (il sito usa ▣ † ♛ ✦ ❖; gli altri sono nostri).
const GLYPHS := {"constructed": "▣", "vs_bot": "†", "commander": "♛", "draft": "✦",
	"sealed": "❖", "momir": "⚄", "forgetful_fish": "≈", "freeplay": "∞"}
## Illustrazioni segnaposto (artCrop da `CardCatalog`), da confermare.
const ART := {"constructed": "Llanowar Elves", "vs_bot": "Solemn Simulacrum",
	"commander": "Sol Ring", "draft": "Opt", "sealed": "Treasure Map", "momir": "Momir Vig, Simic Visionary",
	"forgetful_fish": "Dandân", "freeplay": "Forest"}
## Fino alla fase 4 (Limited).
## Giochi non ancora disponibili (nessuno dalla fase 4).
const LATER: Array = []
const COLUMNS := 4

var screen: PlayScreen

var _tiles: Dictionary = {} # tipo -> Tile
var _code: LineEdit
var _join: Button
var _status: Label
var _status_text := ""


## Casella di un tipo di tavolo: illustrazione, glifo, nome, descrizione e "Open ›".
class Tile extends Button:
	const ART_H := 64.0
	var kind := ""
	var art: Texture2D = null
	var glyph := ""
	var _title: Label
	var _blurb: Label
	var _go: Label
	var _badge: Label = null

	func _init(k: String, title: String, blurb: String, g: String, later: bool) -> void:
		kind = k
		glyph = g
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(0, 162)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		clip_contents = true
		for st in ["normal", "hover", "pressed", "focus", "disabled"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(1, 1, 1, 0.035)
			var on: bool = st == "hover" or st == "pressed"
			sb.border_color = PlayScreen.GOLD if on else Color(1, 1, 1, 0.1)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(10)
			sb.shadow_color = Color(PlayScreen.GOLD, 0.3) if on else Color(0, 0, 0, 0.45)
			sb.shadow_size = 10 if on else 6
			add_theme_stylebox_override(st, sb)
		var box := VBoxContainer.new()
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		box.offset_left = 10
		box.offset_right = -10
		box.offset_top = ART_H + 20
		box.offset_bottom = -8
		box.add_theme_constant_override("separation", 2)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(box)
		_title = Label.new()
		_title.text = title
		_title.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
		_title.add_theme_font_size_override("font_size", 15)
		_title.add_theme_color_override("font_color", PlayScreen.INK)
		_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title.clip_text = true
		_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(_title)
		_blurb = Label.new()
		_blurb.text = blurb
		_blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_blurb.max_lines_visible = 2
		_blurb.add_theme_font_size_override("font_size", 12)
		_blurb.add_theme_color_override("font_color", PlayScreen.DIM)
		_blurb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(_blurb)
		var fill := Control.new()
		fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(fill)
		_go = Label.new()
		_go.text = tr("Open") + " ›"
		_go.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_go.add_theme_font_override("font", PlayScreen.inter(600))
		_go.add_theme_font_size_override("font_size", 12)
		_go.add_theme_color_override("font_color", PlayScreen.DIM if later else PlayScreen.GOLD2)
		_go.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(_go)
		if later:
			_badge = Label.new()
			_badge.text = tr("Coming soon")
			_badge.add_theme_font_override("font", PlayScreen.inter(700))
			_badge.add_theme_font_size_override("font_size", 11)
			_badge.add_theme_color_override("font_color", PlayScreen.INK)
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0, 0, 0, 0.75)
			sb.border_color = Color(1, 1, 1, 0.25)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(999)
			sb.content_margin_left = 8
			sb.content_margin_right = 8
			sb.content_margin_top = 1
			sb.content_margin_bottom = 2
			_badge.add_theme_stylebox_override("normal", sb)
			_badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
			_badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			_badge.offset_right = -7
			_badge.offset_top = 7
			_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(_badge)
			disabled = true
			mouse_default_cursor_shape = Control.CURSOR_ARROW
			modulate = Color(1, 1, 1, 0.55)
			tooltip_text = tr("Coming soon. Draft and Sealed tables arrive with Limited.")

	static var _shade_tex: GradientTexture2D = null

	static func _shade() -> GradientTexture2D:
		if _shade_tex == null:
			var g := Gradient.new()
			g.set_color(0, Color(0.055, 0.04, 0.027, 0.0))
			g.set_color(1, Color(0.055, 0.04, 0.027, 0.95))
			g.add_point(0.4, Color(0.055, 0.04, 0.027, 0.05))
			_shade_tex = GradientTexture2D.new()
			_shade_tex.gradient = g
			_shade_tex.fill_from = Vector2(0, 0)
			_shade_tex.fill_to = Vector2(0, 1)
			_shade_tex.width = 4
			_shade_tex.height = 64
		return _shade_tex

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			_fit_title()

	## Corpo del nome: il più grande (15–12 px) con cui sta intero nella casella.
	func _fit_title() -> void:
		var avail := size.x - 20.0
		if avail <= 0.0:
			return
		var font: Font = _title.get_theme_font("font")
		var fs := 15
		while fs > 12 and font.get_string_size(_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > avail:
			fs -= 1
		_title.add_theme_font_size_override("font_size", fs)

	func title_text() -> String:
		return _title.text

	func blurb_text() -> String:
		return _blurb.text

	func badge_text() -> String:
		return _badge.text if _badge != null else ""

	func _draw() -> void:
		var w := size.x
		var r := Rect2(1, 1, w - 2, ART_H)
		if art != null:
			# Copertura: la parte centrale-alta dell'illustrazione, larga quanto la casella.
			var ts := art.get_size()
			var scale := maxf(r.size.x / ts.x, r.size.y / ts.y)
			var src := Rect2(Vector2.ZERO, r.size / scale)
			src.position = Vector2((ts.x - src.size.x) / 2.0, (ts.y - src.size.y) * 0.3)
			var tint := Color(0.5, 0.5, 0.5) if disabled else Color.WHITE
			draw_texture_rect_region(art, r, src, tint)
		else:
			draw_rect(r, Color("#2e2217"))
		# Sfumatura verso il fondo della casella.
		draw_texture_rect(_shade(), r, false)
		# Glifo nel cerchio oro, a cavallo dell'illustrazione.
		var c := Vector2(28, ART_H + 2)
		draw_circle(c, 17, Color("#1a130c"))
		draw_arc(c, 17, 0, TAU, 40, PlayScreen.GOLD, 1.5, true)
		var font := get_theme_default_font()
		var fs := 17
		var gs := font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, c + Vector2(-gs.x / 2.0, fs * 0.36), glyph, HORIZONTAL_ALIGNMENT_LEFT,
			-1, fs, PlayScreen.GOLD2)


func _init(s: PlayScreen = null) -> void:
	screen = s
	add_theme_constant_override("separation", 14)


func _ready() -> void:
	_build()
	if screen != null:
		screen.table_busy_changed.connect(func(_b: bool) -> void: refresh())
		var cat: Node = screen.catalog
		if cat != null and cat.has_signal("texture_ready"):
			cat.texture_ready.connect(_on_texture_ready)
	_load_art()
	refresh()


func _build() -> void:
	var head := Label.new()
	head.text = tr("Open a table · you set it up in the table's lobby").to_upper()
	head.add_theme_font_override("font", PlayScreen.inter(600))
	head.add_theme_font_size_override("font_size", 12)
	head.add_theme_color_override("font_color", PlayScreen.DIM)
	add_child(head)

	var grid := GridContainer.new()
	grid.columns = COLUMNS
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	add_child(grid)
	for k in Formats.TABLE_KINDS:
		var t: Array = TILE_TEXTS[k]
		var tile := Tile.new(k, tr(t[0]), tr(t[1]), GLYPHS[k], k in LATER)
		tile.pressed.connect(_on_tile.bind(k))
		_tiles[k] = tile
		grid.add_child(tile)

	var code := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.25)
	sb.border_color = PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	code.add_theme_stylebox_override("panel", sb)
	add_child(code)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	code.add_child(row)
	var l := Label.new()
	l.text = tr("Have an invite code?")
	l.add_theme_font_override("font", PlayScreen.inter(600))
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", PlayScreen.INK)
	row.add_child(l)
	_code = LineEdit.new()
	_code.placeholder_text = "ABCD1234"
	_code.custom_minimum_size = Vector2(170, 0)
	_code.max_length = 200
	_code.add_theme_font_size_override("font_size", 14)
	_code.add_theme_color_override("font_color", PlayScreen.INK)
	_code.add_theme_color_override("font_placeholder_color", Color(PlayScreen.DIM, 0.7))
	_code.add_theme_color_override("caret_color", PlayScreen.GOLD2)
	for st in ["normal", "focus"]:
		var e := StyleBoxFlat.new()
		e.bg_color = Color(0, 0, 0, 0.45)
		e.border_color = PlayScreen.GOLD if st == "focus" else Color(PlayScreen.GOLD, 0.6)
		e.set_border_width_all(1)
		e.set_corner_radius_all(8)
		e.content_margin_left = 12
		e.content_margin_right = 12
		e.content_margin_top = 6
		e.content_margin_bottom = 6
		_code.add_theme_stylebox_override(st, e)
	_code.text_changed.connect(func(_t: String) -> void: refresh())
	_code.text_submitted.connect(func(_t: String) -> void: _on_join())
	row.add_child(_code)
	_join = PlayScreen.gold_button(tr("Join"), 14, Vector2(22, 6))
	_join.pressed.connect(_on_join)
	row.add_child(_join)
	var hint := Label.new()
	hint.text = tr("Paste the code or the whole invite link.")
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", PlayScreen.DIM)
	row.add_child(hint)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", PlayScreen.RED)
	_status.visible = false
	add_child(_status)

	var note := Label.new()
	note.text = tr("New tables open as Private: only people with the invite link can find them. You can make a table Public from its lobby.")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 12)
	note.add_theme_color_override("font_color", PlayScreen.DIM)
	add_child(note)


func _load_art() -> void:
	var cat: Node = screen.catalog if screen != null else null
	if cat == null or not cat.has_method("texture"):
		return
	for k in _tiles:
		var t: Tile = _tiles[k]
		if t.art == null:
			t.art = cat.texture(ART[k], "artCrop")
			t.queue_redraw()


func _on_texture_ready(_n: String, size: String) -> void:
	if size == "artCrop":
		_load_art()


func _busy() -> bool:
	return screen != null and screen.table_busy()


func refresh() -> void:
	var busy := _busy()
	for k in _tiles:
		(_tiles[k] as Tile).disabled = busy or k in LATER
	_join.disabled = busy or TableService.normalize_code(_code.text) == ""
	_status.text = _status_text
	_status.visible = _status_text != ""


func _on_tile(kind: String) -> void:
	if kind in LATER or _busy() or screen == null:
		return
	_status_text = ""
	refresh()
	var err: String = await screen.table_action("create", kind)
	_set_status(err)


func _on_join() -> void:
	if _busy() or screen == null or TableService.normalize_code(_code.text) == "":
		return
	_status_text = ""
	refresh()
	var err: String = await screen.table_action("code", _code.text.strip_edges())
	_set_status(err)


func _set_status(err: String) -> void:
	if not is_inside_tree():
		return
	_status_text = err
	refresh()


func kinds() -> Array:
	return Formats.TABLE_KINDS.duplicate()


func tile(kind: String) -> Tile:
	return _tiles.get(kind)


func code_edit() -> LineEdit:
	return _code


func join_button() -> Button:
	return _join


func status_text() -> String:
	return _status_text
