class_name ShellTopBar
extends PanelContainer
## Barra superiore della Shell (mockup lobby-deck-b7c2 e menu-account-m4): logo, voci di
## navigazione a pillola (la attiva in oro), contatore "N online · M games" (U11), icona delle
## segnalazioni con i non letti (U19), Social e bottone dell'account. Solo vista: emette segnali,
## la Shell decide. Fino a `COMPACT_WIDTH` px compresi Metagame e Leaderboard passano nel menu "More", come
## il sito (U17).

signal navigate(id: String)
signal reports_pressed()
signal social_pressed()
signal account_pressed()

const NAV_IDS := ["play", "limited", "decks", "tournaments", "history", "metagame", "leaderboard"]
const NAV_LABELS := {
	"play": "Play", "limited": "Limited", "decks": "Decks", "tournaments": "Tournaments",
	"history": "History", "metagame": "Metagame", "leaderboard": "Leaderboard",
}
## Voci che il sito sposta in "More" fino a 1360 px compresi.
const MORE_IDS := ["metagame", "leaderboard"]
const COMPACT_WIDTH := 1360.0

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const GREEN := Color("#7ee06a")
const RED := Color("#ff6a5a")
const DARK := Color("#1a1006")
const LINE := Color(1, 1, 1, 0.09)
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const INTER := preload("res://assets/fonts/Inter.ttf")

var _nav: Dictionary = {} # id -> Button
var _more: MenuButton
var _active := ""
var _active_btn: Button = null
var _counter: Label
var _counter_box: HBoxContainer
var _reports: IconButton
var _social: IconButton
var _account: Button
var _compact := false
var _pill_on: StyleBoxFlat
var _pill_off: StyleBoxFlat
var _pill_hover: StyleBoxFlat


## Bottone rotondo con un'icona disegnata (niente glifi: Inter non ha ⚑ e ✉) e un pallino o un
## numero rosso in alto a destra.
class IconButton extends Button:
	var kind := ""
	var badge := 0

	func _init(k: String) -> void:
		kind = k
		custom_minimum_size = Vector2(36, 36)
		focus_mode = Control.FOCUS_NONE
		for s in ["normal", "hover", "pressed", "focus", "disabled"]:
			add_theme_stylebox_override(s, StyleBoxEmpty.new())

	func _draw() -> void:
		var c := size / 2.0
		var hover := is_hovered()
		draw_circle(c, 17.0, Color(1, 1, 1, 0.11 if hover else 0.06))
		var col := ShellTopBar.INK if hover else ShellTopBar.DIM
		if kind == "reports":
			# bandierina
			var x := c.x - 5.0
			draw_line(Vector2(x, c.y - 8), Vector2(x, c.y + 9), col, 2.0, true)
			draw_colored_polygon(PackedVector2Array([Vector2(x, c.y - 8), Vector2(x + 11, c.y - 4.5),
				Vector2(x, c.y - 1)]), col)
		else:
			# busta
			var r := Rect2(c.x - 9, c.y - 6.5, 18, 13)
			draw_rect(r, col, false, 1.6, true)
			draw_polyline(PackedVector2Array([r.position, Vector2(c.x, c.y + 1), Vector2(r.end.x, r.position.y)]),
				col, 1.6, true)
		if badge > 0:
			var font := get_theme_default_font()
			var txt := "99+" if badge > 99 else str(badge)
			var w := maxf(16.0, font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 8.0)
			var box := Rect2(size.x - w + 3.0, -3.0, w, 16.0)
			var sb := StyleBoxFlat.new()
			sb.bg_color = ShellTopBar.RED
			sb.set_corner_radius_all(8)
			draw_style_box(sb, box)
			draw_string(font, Vector2(box.position.x, box.position.y + 12.0), txt, HORIZONTAL_ALIGNMENT_CENTER,
				box.size.x, 11, Color.WHITE)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_ENTER or what == NOTIFICATION_MOUSE_EXIT:
			queue_redraw()


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.42)
	sb.border_color = LINE
	sb.border_width_bottom = 1
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	add_theme_stylebox_override("panel", sb)
	_pill_on = _pill(GOLD)
	_pill_off = _pill(Color(0, 0, 0, 0))
	_pill_hover = _pill(Color(1, 1, 1, 0.06))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	add_child(row)

	var logo := Label.new()
	logo.text = "ENDSTEP"
	var lf := FontVariation.new()
	lf.base_font = CINZEL
	lf.variation_opentype = {_tag("wght"): 700}
	lf.spacing_glyph = 4
	logo.add_theme_font_override("font", lf)
	logo.add_theme_font_size_override("font_size", 21)
	logo.add_theme_color_override("font_color", GOLD2)
	row.add_child(logo)

	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 4)
	row.add_child(nav)
	for id in NAV_IDS:
		var b := _nav_button(tr(NAV_LABELS[id]))
		b.pressed.connect(func() -> void: navigate.emit(id))
		_nav[id] = b
		nav.add_child(b)
	_more = MenuButton.new()
	_more.text = tr("More")
	_more.flat = false # MenuButton è piatto di base: senza, la pillola accesa non si vede
	_style_pill(_more, false)
	_more.visible = false
	var pop := _more.get_popup()
	for i in MORE_IDS.size():
		pop.add_item(tr(NAV_LABELS[MORE_IDS[i]]), i)
	pop.id_pressed.connect(func(i: int) -> void: navigate.emit(MORE_IDS[i]))
	nav.add_child(_more)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	_counter_box = HBoxContainer.new()
	_counter_box.add_theme_constant_override("separation", 7)
	_counter_box.visible = false
	var dot := Control.new()
	dot.custom_minimum_size = Vector2(9, 9)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.draw.connect(func() -> void: dot.draw_circle(dot.size / 2.0, 4.0, GREEN))
	_counter_box.add_child(dot)
	_counter = Label.new()
	_counter.add_theme_font_size_override("font_size", 14)
	_counter.add_theme_color_override("font_color", DIM)
	_counter_box.add_child(_counter)
	row.add_child(_counter_box)

	_reports = IconButton.new("reports")
	_reports.tooltip_text = tr("Reports")
	_reports.pressed.connect(func() -> void: reports_pressed.emit())
	row.add_child(_reports)
	_social = IconButton.new("social")
	_social.tooltip_text = tr("Social")
	_social.pressed.connect(func() -> void: social_pressed.emit())
	row.add_child(_social)

	_account = Button.new()
	_account.icon = _avatar(28)
	_account.focus_mode = Control.FOCUS_NONE
	_account.add_theme_constant_override("h_separation", 9)
	_account.add_theme_font_override("font", _weight(600))
	_account.add_theme_font_size_override("font_size", 15)
	_account.add_theme_color_override("font_color", INK)
	_set_account_style(false)
	_account.pressed.connect(func() -> void: account_pressed.emit())
	var caret := Control.new()
	caret.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caret.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	caret.offset_left = -18
	caret.offset_right = -6
	caret.draw.connect(func() -> void:
		var c := caret.size / 2.0
		caret.draw_colored_polygon(PackedVector2Array([c + Vector2(-4, -2), c + Vector2(4, -2), c + Vector2(0, 3)]),
			GOLD2 if _account.get_meta("open", false) else DIM))
	_account.add_child(caret)
	row.add_child(_account)

	resized.connect(_update_compact)


static func _tag(name: String) -> int:
	return TextServerManager.get_primary_interface().name_to_tag(name)


static func _weight(w: int) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = INTER
	f.variation_opentype = {_tag("wght"): w}
	return f


static func _pill(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 13
	sb.content_margin_right = 13
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


## Avatar segnaposto: cerchio dorato a gradiente (il sito usa l'immagine del profilo, fase 4).
static func _avatar(d: int) -> ImageTexture:
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var r := d / 2.0
	var light := Vector2(d * 0.35, d * 0.3)
	for y in d:
		for x in d:
			var p := Vector2(x + 0.5, y + 0.5)
			var dist := p.distance_to(Vector2(r, r))
			if dist > r:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var a := clampf(r - dist, 0.0, 1.0)
			var col: Color
			if dist > r - 2.0:
				col = GOLD
			else:
				col = Color("#d9b37a").lerp(Color("#6a4a22"), clampf(p.distance_to(light) / (d * 0.8), 0.0, 1.0))
			col.a = a
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


func _nav_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	_style_pill(b, false)
	return b


func _style_pill(b: Button, on: bool) -> void:
	b.add_theme_font_override("font", _weight(600))
	b.add_theme_font_size_override("font_size", 15)
	b.add_theme_stylebox_override("normal", _pill_on if on else _pill_off)
	b.add_theme_stylebox_override("hover", _pill_on if on else _pill_hover)
	b.add_theme_stylebox_override("pressed", _pill_on if on else _pill_hover)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for c in ["font_color", "font_focus_color"]:
		b.add_theme_color_override(c, DARK if on else DIM)
	for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, DARK if on else INK)


func _set_account_style(open: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(GOLD, 0.16) if open else Color(0, 0, 0, 0)
	sb.set_corner_radius_all(999)
	if open:
		sb.border_color = Color(GOLD, 0.6)
		sb.set_border_width_all(1)
	sb.content_margin_left = 3
	sb.content_margin_right = 24
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	var hover := sb.duplicate() as StyleBoxFlat
	if not open:
		hover.bg_color = Color(1, 1, 1, 0.06)
	_account.add_theme_stylebox_override("normal", sb)
	_account.add_theme_stylebox_override("hover", hover)
	_account.add_theme_stylebox_override("pressed", hover)
	_account.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_account.add_theme_color_override("font_hover_color", GOLD2)
	_account.add_theme_color_override("font_pressed_color", GOLD2)


func _update_compact() -> void:
	var c := size.x <= COMPACT_WIDTH
	if c == _compact and _more.visible == c:
		return
	_compact = c
	for id in MORE_IDS:
		_nav[id].visible = not c
	_more.visible = c
	set_active(_active)


# --- API ----------------------------------------------------------------------------------------

## Illumina la voce `id` (una di `NAV_IDS`, o "" per nessuna).
func set_active(id: String) -> void:
	_active = id if id in NAV_IDS else ""
	_active_btn = null
	for k in _nav:
		_style_pill(_nav[k], k == _active)
		if k == _active:
			_active_btn = _nav[k]
	var in_more := _compact and _active in MORE_IDS
	_style_pill(_more, in_more)
	if in_more:
		_active_btn = _more


func active_id() -> String:
	return _active


## true se `b` è la pillola accesa (la voce attiva, o "More" con la voce attiva dentro).
func is_active(b: Button) -> bool:
	return b != null and b == _active_btn


func nav_button(id: String) -> Button:
	return _nav.get(id)


func more_button() -> MenuButton:
	return _more


func reports_button() -> Button:
	return _reports


func social_button() -> Button:
	return _social


func account_button() -> Button:
	return _account


func set_username(username: String) -> void:
	_account.text = username


## Stato "aperto" del bottone dell'account (menu visibile).
func set_account_open(open: bool) -> void:
	_account.set_meta("open", open)
	_set_account_style(open)
	for c in _account.get_children():
		(c as Control).queue_redraw()


func set_figures(online: int, games: int) -> void:
	_counter.text = figures_text(online, games)
	_counter_box.visible = online > 0 or games > 0


func counter_text() -> String:
	return _counter.text


## Testo del contatore come il sito (`kl` di main): "1,897 online · 362 games".
static func figures_text(online: int, games: int) -> String:
	var g := TranslationServer.translate("game") if games == 1 else TranslationServer.translate("games")
	return TranslationServer.translate("%s online · %s %s") % [group(online), group(games), g]


## Numero con le migliaia separate da virgole (`toLocaleString("en-US")`).
static func group(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


func set_reports(unread: int) -> void:
	_reports.badge = maxi(0, unread)
	_reports.tooltip_text = tr("Reports") if unread <= 0 else tr("Reports, %d unread") % unread
	_reports.queue_redraw()


func reports_count() -> int:
	return _reports.badge
