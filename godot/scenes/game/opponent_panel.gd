class_name OpponentPanel
extends PanelContainer
## Riquadro compatto di un avversario nel tavolo a più giocatori (`mockup-multigiocatore-7b21.html`):
## ritratto, nome, orologio, vita, comandante nella zona di comando, mano, grimorio, cimitero,
## esilio, la fila piccola delle fasi, danno da comandante verso di te e il suo campo in piccolo.
## Le CardView arrivano dal tavolo, che le possiede e le riusa: qui si dispongono soltanto. Clic
## sul ritratto = clic sul giocatore (bersagli, difensore); clic sul resto del riquadro =
## ingrandisci o rimetti a posto.

signal focus_toggled(seat: int)
signal avatar_clicked(seat: int, button: int)
signal zone_requested(seat: int, zone: String)

const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
## Valori speciali di `cmd_damage` in set_player: riga nascosta, oppure danno non attribuibile
## (comandanti omonimi e id che non si trova): si mostra "—".
const CMD_HIDDEN := -1
const CMD_UNKNOWN := -2
## Altezza di una carta della zona di comando.
const CMD_CARD_H := 58.0

var seat: int = -1
## Di turno: bordo d'oro e alone.
var active: bool = false:
	set(v):
		active = v
		_restyle()
## Ingrandito al centro del tavolo.
var focused: bool = false:
	set(v):
		focused = v
		_restyle()

var area: PlayerArea
## Fila piccola delle fasi sotto il ritratto (gli stop valgono per tutti gli avversari).
var phase_row: PhaseRow
var _sb: StyleBoxFlat
var _avatar_sb: StyleBoxFlat
var _initial: Label
var _name: Label
var _clock: Label
var _turn_tag: Label
var _life: Label
var _cmd_slot: Control
var _hand: Label
var _zones: Dictionary = {} # "library"/"graveyard"/"exile" -> Button
var _cmd_damage_row: HBoxContainer
var _cmd_damage: Label
var _lethal: Label
var _cmd_views: Array[CardView] = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	gui_input.connect(_on_gui_input)
	_sb = StyleBoxFlat.new()
	_sb.set_corner_radius_all(12)
	_sb.set_border_width_all(1)
	_sb.set_content_margin_all(8)
	_sb.shadow_size = 0
	add_theme_stylebox_override("panel", _sb)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 4)
	add_child(col)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", 8)
	col.add_child(head)
	var avatar := PanelContainer.new()
	avatar.name = "Avatar"
	avatar.custom_minimum_size = Vector2(38, 38)
	avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_avatar_sb = StyleBoxFlat.new()
	_avatar_sb.bg_color = Color("#9a7442")
	_avatar_sb.set_corner_radius_all(19)
	_avatar_sb.border_color = GOLD
	_avatar_sb.set_border_width_all(2)
	_avatar_sb.shadow_color = Color(GOLD, 0.45)
	_avatar_sb.shadow_size = 6
	avatar.add_theme_stylebox_override("panel", _avatar_sb)
	avatar.mouse_filter = Control.MOUSE_FILTER_STOP
	avatar.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			avatar.accept_event()
			avatar_clicked.emit(seat, ev.button_index))
	_initial = Label.new()
	_initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_initial.add_theme_font_override("font", CINZEL)
	_initial.add_theme_font_size_override("font_size", 17)
	_initial.add_theme_color_override("font_color", Color("#1a1006"))
	avatar.add_child(_initial)
	head.add_child(avatar)

	var who := VBoxContainer.new()
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.add_theme_constant_override("separation", 0)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(who)
	var name_row := HBoxContainer.new()
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.add_theme_constant_override("separation", 6)
	who.add_child(name_row)
	_name = _label(13, INK)
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_child(_name)
	_turn_tag = _label(10, Color("#1a1006"))
	_turn_tag.text = tr("Their turn")
	var tag_sb := StyleBoxFlat.new()
	tag_sb.bg_color = GOLD
	tag_sb.set_corner_radius_all(8)
	tag_sb.content_margin_left = 6
	tag_sb.content_margin_right = 6
	_turn_tag.add_theme_stylebox_override("normal", tag_sb)
	_turn_tag.visible = false
	who.add_child(_turn_tag)
	_clock = _label(11, DIM)
	_clock.visible = false
	name_row.add_child(_clock)
	_life = _label(28, Color.WHITE)
	_life.text = "—"
	_life.add_theme_font_override("font", CINZEL)
	_life.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_life.add_theme_constant_override("shadow_offset_y", 2)
	_life.add_theme_constant_override("shadow_outline_size", 4)
	_life.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_life)
	_cmd_slot = Control.new()
	_cmd_slot.name = "CommandZone"
	_cmd_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cmd_slot.custom_minimum_size = Vector2(0, CMD_CARD_H)
	_cmd_slot.visible = false
	head.add_child(_cmd_slot)

	var info := HFlowContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_theme_constant_override("h_separation", 5)
	info.add_theme_constant_override("v_separation", 3)
	col.add_child(info)
	_hand = _label(11, DIM)
	info.add_child(_hand)
	for z in [["library", tr("Library")], ["graveyard", tr("Graveyard")], ["exile", tr("Exile")]]:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.set_meta("label", z[1])
		b.add_theme_font_size_override("font_size", 10)
		b.add_theme_color_override("font_color", INK)
		b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
		for st in ["normal", "hover", "pressed"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(1, 1, 1, 0.07 if st == "normal" else 0.13)
			sb.border_color = Color(1, 1, 1, 0.1) if st == "normal" else Color(GOLD, 0.6)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(9)
			sb.content_margin_left = 6
			sb.content_margin_right = 6
			b.add_theme_stylebox_override(st, sb)
		var zone: String = z[0]
		b.pressed.connect(func() -> void: zone_requested.emit(seat, zone))
		info.add_child(b)
		_zones[zone] = b
	phase_row = PhaseRow.new()
	phase_row.name = "PhaseRow"
	phase_row.compact = true
	phase_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(phase_row)
	_cmd_damage_row = HBoxContainer.new()
	_cmd_damage_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cmd_damage_row.add_theme_constant_override("separation", 4)
	_cmd_damage_row.visible = false
	col.add_child(_cmd_damage_row)
	_cmd_damage_row.add_child(_label(11, DIM, tr("Commander damage to you:")))
	_cmd_damage = _label(12, GOLD_LIGHT, "0")
	_cmd_damage_row.add_child(_cmd_damage)
	_lethal = _label(10, RED, tr("Lethal"))
	_lethal.visible = false
	_cmd_damage_row.add_child(_lethal)

	area = PlayerArea.new()
	area.name = "Area"
	area.top = true
	area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	area.custom_minimum_size = Vector2(0, 40)
	col.add_child(area)
	_restyle()


static func _label(font_size: int, col: Color, text := "") -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	return l


func _restyle() -> void:
	if _sb == null:
		return
	# Ingrandito sta sopra il tuo campo: fondo quasi opaco con un velo d'oro.
	_sb.bg_color = Color(0.1, 0.075, 0.05, 0.95) if focused else Color(0, 0, 0, 0.25)
	_sb.border_color = GOLD if active else Color(1, 1, 1, 0.09)
	_sb.set_border_width_all(2 if active or focused else 1)
	_sb.shadow_color = Color(GOLD, 0.35) if active else Color(0, 0, 0, 0.5)
	_sb.shadow_size = 18 if active else (24 if focused else 0)
	if _turn_tag != null:
		_turn_tag.visible = active


## Aggiorna testi e contatori. `cmd_damage`: danno da comandante verso di te, CMD_HIDDEN o
## CMD_UNKNOWN. `lethal_at`: soglia (`commanderDamageToLose` dello stato), 0 = nessuna soglia.
func set_player(p: PlayerState, cmd_damage: int, lethal_at: int = 21) -> void:
	_name.text = p.name
	_initial.text = p.name.substr(0, 1).to_upper()
	_life.text = str(p.life)
	_hand.text = tr("Hand %d ·") % p.hand_size
	for z in _zones:
		var n := 0
		match z:
			"library":
				n = p.library_size
			"graveyard":
				n = p.graveyard.size()
			"exile":
				n = p.exile.size()
		var b: Button = _zones[z]
		b.text = "%s %d" % [b.get_meta("label"), n]
	_cmd_damage_row.visible = cmd_damage != CMD_HIDDEN
	_cmd_damage.text = "—" if cmd_damage == CMD_UNKNOWN else str(maxi(cmd_damage, 0))
	var lethal := lethal_at > 0 and cmd_damage >= lethal_at
	_lethal.visible = lethal
	_cmd_damage.add_theme_color_override("font_color", RED if lethal else GOLD_LIGHT)


## Il danno da comandante mostrato ha raggiunto la soglia.
func is_lethal() -> bool:
	return _cmd_damage_row.visible and _lethal.visible


func set_clock(text: String, col: Color) -> void:
	_clock.visible = text != ""
	_clock.text = text
	_clock.add_theme_color_override("font_color", col)


func clock_label() -> Label:
	return _clock


func set_avatar_highlight(col: Color, strong: bool) -> void:
	_avatar_sb.border_color = col
	_avatar_sb.shadow_color = Color(col, 0.8 if strong else 0.45)
	_avatar_sb.set_border_width_all(3 if strong else 2)


## Carte della zona di comando (solo comandanti, compagni, vanguard).
func set_commanders(views: Array) -> void:
	_cmd_views.assign(views)
	place_small(views, _cmd_slot, CMD_CARD_H)


func commander_views() -> Array[CardView]:
	return _cmd_views.duplicate()


func life_label() -> Label:
	return _life


func zone_button(zone: String) -> Control:
	return _zones.get(zone)


func hand_label() -> Label:
	return _hand


func commander_damage_text() -> String:
	return _cmd_damage.text if _cmd_damage_row.visible else ""


func counts_text() -> String:
	var parts := [_hand.text.trim_suffix(" ·")]
	for z in ["library", "graveyard", "exile"]:
		parts.append((_zones[z] as Button).text)
	return " · ".join(parts)


## Dispone CardView piccole affiancate in `slot`, alte `card_h`; lo slot si allarga a misura.
static func place_small(views: Array, slot: Control, card_h: float) -> void:
	var s := card_h / CardView.DEFAULT_SIZE.y
	var x := 0.0
	for v: CardView in views:
		if v.get_parent() != slot:
			if v.get_parent() != null:
				v.reparent(slot, false)
			else:
				slot.add_child(v)
		v.hover_zoom = false
		var base := v.custom_minimum_size if v.custom_minimum_size != Vector2.ZERO else CardView.DEFAULT_SIZE
		v.size = base
		v.pivot_offset = Vector2.ZERO
		v.rotation_degrees = 0.0
		v.scale = Vector2(s, s)
		v.position = Vector2(x, 0)
		x += base.x * s + 4.0
	slot.custom_minimum_size = Vector2(maxf(x - 4.0, 0.0), card_h)
	slot.visible = not views.is_empty()


func _on_gui_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		focus_toggled.emit(seat)
