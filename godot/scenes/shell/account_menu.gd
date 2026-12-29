class_name AccountMenu
extends PopupPanel
## Menu dell'account (mockup menu-account-m4): nome e avatar, poi le voci del sito nello stesso
## ordine (Profile, Settings, Dev log, Report a problem, Sound, Sign out) più quelle del client
## (Open a replay…, About Endstep Desktop). Si chiude con Esc o cliccando fuori (PopupPanel).
## Emette `chosen(id)` e si chiude; "Sound" è un interruttore (`sound_toggled`).

signal chosen(id: String)
signal sound_toggled(on: bool)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const SIGN_OUT := Color("#ffb3a8")
const WIDTH := 290

var _items: Dictionary = {} # etichetta -> Button
var _order: Array[String] = []
var _name: Label
var _list: VBoxContainer


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1c150e")
	sb.border_color = Color(GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.shadow_color = Color(0, 0, 0, 0.8)
	sb.shadow_size = 18
	sb.set_content_margin_all(7)
	add_theme_stylebox_override("panel", sb)
	transparent_bg = true
	_list = VBoxContainer.new()
	_list.custom_minimum_size = Vector2(WIDTH, 0)
	_list.add_theme_constant_override("separation", 2)
	add_child(_list)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	var head_m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		head_m.add_theme_constant_override("margin_" + side, 9 if side != "bottom" else 6)
	head_m.add_child(head)
	_list.add_child(head_m)
	var av := TextureRect.new()
	av.texture = ShellTopBar._avatar(42)
	av.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	head.add_child(av)
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 0)
	who.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(who)
	_name = Label.new()
	var f := FontVariation.new()
	f.base_font = preload("res://assets/fonts/Cinzel.ttf")
	f.variation_opentype = {ShellTopBar._tag("wght"): 700}
	f.spacing_glyph = 1
	_name.add_theme_font_override("font", f)
	_name.add_theme_font_size_override("font_size", 18)
	who.add_child(_name)
	var sub := Label.new()
	sub.text = tr("Signed in to endstep.cc")
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", DIM)
	who.add_child(sub)

	_sep()
	_item("Profile", "profile")
	_item("Settings", "settings")
	_item("Dev log", "devlog")
	_item("Open a replay…", "replay", ".esreplay")
	_item("Report a problem", "report")
	_sep()
	var sound := CheckButton.new()
	sound.text = tr("Sound")
	_style_item(sound, INK)
	# Acceso non vuol dire evidenziato: lo stato si legge dall'interruttore (oro come nel mockup).
	sound.add_theme_stylebox_override("pressed", sound.get_theme_stylebox("normal"))
	sound.add_theme_icon_override("checked", _switch(true))
	sound.add_theme_icon_override("unchecked", _switch(false))
	sound.add_theme_icon_override("checked_disabled", _switch(true))
	sound.add_theme_icon_override("unchecked_disabled", _switch(false))
	sound.toggled.connect(func(on: bool) -> void: sound_toggled.emit(on))
	_add(sound, "Sound")
	_sep()
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	_item("About Endstep Desktop", "about")
	# Seconda riga sotto l'etichetta, come nel mockup.
	var about := _items["About Endstep Desktop"] as Button
	about.get_theme_stylebox("normal").content_margin_bottom = 26
	about.get_theme_stylebox("hover").content_margin_bottom = 26
	var sub2 := Label.new()
	sub2.text = tr("Unofficial client · v%s") % version
	sub2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub2.add_theme_font_size_override("font_size", 12)
	sub2.add_theme_color_override("font_color", DIM)
	sub2.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	sub2.grow_vertical = Control.GROW_DIRECTION_BEGIN
	sub2.offset_left = 12
	sub2.offset_bottom = -8
	about.add_child(sub2)
	_sep()
	_item("Sign out", "signout", "", SIGN_OUT)


func _item(label: String, id: String, hint: String = "", color: Color = INK) -> void:
	var b := Button.new()
	b.text = tr(label)
	_style_item(b, color)
	b.pressed.connect(func() -> void:
		hide()
		chosen.emit(id))
	if hint != "":
		var h := Label.new()
		h.text = hint
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_theme_font_size_override("font_size", 12)
		h.add_theme_color_override("font_color", DIM)
		h.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
		h.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		h.offset_right = -12
		h.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		b.add_child(h)
	_add(b, label)


func _add(b: Button, label: String) -> void:
	_items[label] = b
	_order.append(label)
	_list.add_child(b)


func _style_item(b: Button, color: Color) -> void:
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 15)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0, 0, 0, 0)
	normal.set_corner_radius_all(8)
	normal.content_margin_left = 12
	normal.content_margin_right = 12
	normal.content_margin_top = 8
	normal.content_margin_bottom = 8
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(GOLD, 0.16)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_stylebox_override("hover_pressed", hover)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", color)
	b.add_theme_color_override("font_focus_color", color)
	b.add_theme_color_override("font_pressed_color", color)
	b.add_theme_color_override("font_hover_color", GOLD2)
	b.add_theme_color_override("font_hover_pressed_color", GOLD2)


## Interruttore disegnato: pillola oro con il pomello scuro a destra (acceso), grigia a sinistra
## (spento).
static func _switch(on: bool) -> ImageTexture:
	var w := 34
	var h := 18
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var track := GOLD if on else Color(1, 1, 1, 0.18)
	var knob := Color("#1a1006") if on else DIM
	var kc := Vector2(w - h / 2.0, h / 2.0) if on else Vector2(h / 2.0, h / 2.0)
	for y in h:
		for x in w:
			var p := Vector2(x + 0.5, y + 0.5)
			# distanza dal segmento centrale della pillola
			var cx := clampf(p.x, h / 2.0, w - h / 2.0)
			var d := p.distance_to(Vector2(cx, h / 2.0))
			var col := Color(0, 0, 0, 0)
			if d <= h / 2.0:
				col = track
				col.a *= clampf(h / 2.0 - d, 0.0, 1.0)
			var dk := p.distance_to(kc)
			if dk <= h / 2.0 - 3.0:
				var k := knob
				k.a = clampf(h / 2.0 - 3.0 - dk, 0.0, 1.0)
				col = col.blend(k)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


func _sep() -> void:
	var s := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = Color(1, 1, 1, 0.09)
	line.grow_begin = -4
	line.grow_end = -4
	s.add_theme_stylebox_override("separator", line)
	s.add_theme_constant_override("separation", 7)
	_list.add_child(s)


## Apre il menu sotto `anchor` (rettangolo globale del bottone), allineato a destra.
func open_below(anchor: Rect2, username: String, sound_on: bool) -> void:
	_name.text = username
	(_items["Sound"] as CheckButton).set_pressed_no_signal(sound_on)
	reset_size()
	var w := maxi(size.x, WIDTH + 14)
	popup(Rect2i(Vector2i(int(anchor.end.x) - w, int(anchor.end.y) + 8), Vector2i(w, 0)))


func username() -> String:
	return _name.text


## Etichette delle voci, in ordine (le etichette inglesi, prima della traduzione).
func item_labels() -> Array[String]:
	return _order.duplicate()


func item(label: String) -> Button:
	return _items.get(label)


## Finestra "About" (variante del mockup M4): dichiara che il client non è ufficiale.
class AboutDialog extends PopupPanel:
	signal open_url_requested(url: String)

	const RELEASES_URL := "https://github.com/gab-25/endstep-desktop-client/releases"
	const ISSUES_URL := "https://github.com/gab-25/endstep-desktop-client/issues"

	func _init() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#1c150e")
		sb.border_color = Color(AccountMenu.GOLD, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(14)
		sb.shadow_color = Color(0, 0, 0, 0.8)
		sb.shadow_size = 18
		sb.content_margin_left = 26
		sb.content_margin_right = 26
		sb.content_margin_top = 22
		sb.content_margin_bottom = 22
		add_theme_stylebox_override("panel", sb)
		transparent_bg = true
		var box := VBoxContainer.new()
		box.custom_minimum_size = Vector2(480, 0)
		box.add_theme_constant_override("separation", 12)
		add_child(box)
		var title := Label.new()
		title.text = "ENDSTEP DESKTOP"
		var f := FontVariation.new()
		f.base_font = preload("res://assets/fonts/Cinzel.ttf")
		f.variation_opentype = {ShellTopBar._tag("wght"): 700}
		f.spacing_glyph = 3
		title.add_theme_font_override("font", f)
		title.add_theme_font_size_override("font_size", 22)
		title.add_theme_color_override("font_color", AccountMenu.GOLD2)
		box.add_child(title)
		var v := Label.new()
		v.text = tr("Version %s") % str(ProjectSettings.get_setting("application/config/version", ""))
		v.add_theme_font_size_override("font_size", 13)
		v.add_theme_color_override("font_color", AccountMenu.DIM)
		box.add_child(v)
		var warn := PanelContainer.new()
		var wsb := StyleBoxFlat.new()
		wsb.bg_color = Color(AccountMenu.GOLD, 0.08)
		wsb.border_color = Color(AccountMenu.GOLD, 0.45)
		wsb.set_border_width_all(1)
		wsb.set_corner_radius_all(8)
		wsb.set_content_margin_all(12)
		warn.add_theme_stylebox_override("panel", wsb)
		var wl := Label.new()
		wl.custom_minimum_size = Vector2(454, 0)
		wl.text = tr("Unofficial client.") + " " + tr("This app is not made, endorsed or supported by Endstep. "
			+ "It talks to endstep.cc with your account, as the website does. Please report its bugs here, "
			+ "not to Endstep.")
		wl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		wl.add_theme_font_size_override("font_size", 14)
		warn.add_child(wl)
		box.add_child(warn)
		var legal := Label.new()
		legal.custom_minimum_size = Vector2(480, 0)
		legal.text = tr("Cinzel and Inter fonts under the SIL Open Font License. Sounds under CC0. "
			+ "Magic: The Gathering card names and images belong to Wizards of the Coast.")
		legal.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		legal.add_theme_font_size_override("font_size", 13)
		legal.add_theme_color_override("font_color", AccountMenu.DIM)
		box.add_child(legal)
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_END
		row.add_theme_constant_override("separation", 10)
		box.add_child(row)
		var rel := Button.new()
		rel.text = tr("Releases page")
		rel.pressed.connect(func() -> void: open_url_requested.emit(RELEASES_URL))
		row.add_child(rel)
		var bug := Button.new()
		bug.text = tr("Report a client bug")
		bug.pressed.connect(func() -> void: open_url_requested.emit(ISSUES_URL))
		row.add_child(bug)
		var close := Button.new()
		close.text = tr("Close")
		close.theme_type_variation = &"GoldButton"
		close.pressed.connect(hide)
		row.add_child(close)
