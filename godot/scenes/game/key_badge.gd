class_name KeyBadge
extends Control
## Piccolo tasto ("1", "E", "⌃⇧") come i `kbd`/keycap del sito: bordo sottile arrotondato e testo
## attenuato. `attach` lo mette dentro un bottone, a destra del testo, allargando il margine destro
## degli stili del bottone perché il testo non ci finisca sotto.

const FONT := preload("res://assets/fonts/Inter.ttf")
const PAD := 4.0
const GAP := 6.0

var text := "":
	set(v):
		text = v
		update_minimum_size()
		queue_redraw()
var font_size := 10:
	set(v):
		font_size = v
		update_minimum_size()
		queue_redraw()
## Su fondo oro (bottone principale) il tasto è scuro.
var dark := false:
	set(v):
		dark = v
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _get_minimum_size() -> Vector2:
	var w := FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var h := float(font_size) + 5.0
	return Vector2(maxf(w + 2.0 * PAD, h), h).ceil()


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	var sb := StyleBoxFlat.new()
	sb.draw_center = true
	sb.bg_color = Color(0, 0, 0, 0.12) if dark else Color(1, 1, 1, 0.04)
	sb.border_color = Color("#1a1006", 0.45) if dark else Color(1, 1, 1, 0.22)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	draw_style_box(sb, r)
	var col := Color("#1a1006", 0.8) if dark else Color("#a99a82")
	var tw := FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var base := roundf((size.y + FONT.get_ascent(font_size) - FONT.get_descent(font_size)) / 2.0)
	draw_string(FONT, Vector2(roundf((size.x - tw) / 2.0), base), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		font_size, col)


## Mette il tasto `key` dentro il bottone `b`, a destra, centrato in verticale. Restituisce il tasto
## (già presente: aggiorna il testo).
static func attach(b: Button, key: String, on_gold := false, fsize := 10) -> KeyBadge:
	var k: KeyBadge = b.get_node_or_null("KeyBadge") as KeyBadge
	if k == null:
		k = KeyBadge.new()
		k.name = "KeyBadge"
		b.add_child(k)
		k.dark = on_gold
		k.font_size = fsize
		k.text = key
		var extra := k.get_combined_minimum_size().x + GAP
		for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			if b.has_theme_stylebox_override(st):
				var sb := b.get_theme_stylebox(st)
				sb.content_margin_right = maxf(sb.content_margin_right, 0.0) + extra
		k.anchor_left = 1.0
		k.anchor_right = 1.0
		k.anchor_top = 0.5
		k.anchor_bottom = 0.5
		k.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		k.grow_vertical = Control.GROW_DIRECTION_BOTH
	else:
		k.text = key
	var m := k.get_combined_minimum_size()
	var right := 8.0
	var sbn := b.get_theme_stylebox("normal") if b.has_theme_stylebox_override("normal") else null
	if sbn != null:
		right = maxf(sbn.content_margin_right - m.x - GAP, 4.0)
	k.offset_right = -right
	k.offset_left = -right - m.x
	k.offset_top = -m.y / 2.0
	k.offset_bottom = m.y / 2.0
	return k


## Testo del tasto attaccato a `b`, "" se non ce n'è.
static func key_of(b: Button) -> String:
	var k := b.get_node_or_null("KeyBadge") as KeyBadge if b != null else null
	return k.text if k != null else ""
