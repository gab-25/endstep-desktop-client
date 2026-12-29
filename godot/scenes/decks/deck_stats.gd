class_name DeckStats
extends VBoxContainer
## Statistiche dell'editor (mockup b7c2, colonna di destra): "Mana curve" a barre (1, 2, 3, 4,
## 5+; lo 0 solo se c'è) e le copie del main per tipo ("creatures", "other spells", "lands",
## come il sito). Le terre non entrano nella curva.

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const TYPE_LABELS := [["Creatures", "Creatures"], ["Spells", "Other spells"], ["Lands", "Lands"]]


## Barre della curva con il numero sopra e il costo sotto.
class CurveBars extends Control:
	var values: Dictionary = {}
	var _font: FontVariation
	var _font_b: FontVariation

	func _init() -> void:
		custom_minimum_size = Vector2(0, 92)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font = PlayScreen.inter(500)
		_font_b = PlayScreen.inter(600)

	func keys() -> Array:
		var out: Array = []
		for k in ["0", "1", "2", "3", "4", "5+"]:
			if k != "0" or int(values.get("0", 0)) > 0:
				out.append(k)
		return out

	func _draw() -> void:
		var ks := keys()
		if ks.is_empty():
			return
		var top := 0
		for k in ks:
			top = maxi(top, int(values.get(k, 0)))
		var gap := 6.0
		var w := (size.x - gap * (ks.size() - 1)) / ks.size()
		var label_h := 16.0
		var num_h := 16.0
		var bar_max := size.y - label_h - num_h - 4.0
		for i in ks.size():
			var k: String = ks[i]
			var v := int(values.get(k, 0))
			var x := i * (w + gap)
			var h := maxf(2.0, bar_max * (float(v) / maxf(1.0, float(top)))) if v > 0 else 2.0
			var y := size.y - label_h - h
			var sb := StyleBoxFlat.new()
			sb.bg_color = GOLD2 if v > 0 else Color(1, 1, 1, 0.12)
			if v > 0:
				sb.bg_color = GOLD2.lerp(Color("#9c6c22"), 0.35)
			sb.corner_radius_top_left = 3
			sb.corner_radius_top_right = 3
			draw_style_box(sb, Rect2(x, y, w, h))
			draw_string(_font_b, Vector2(x, y - 4), str(v), HORIZONTAL_ALIGNMENT_CENTER, w, 12, INK)
			draw_string(_font, Vector2(x, size.y - 3), k, HORIZONTAL_ALIGNMENT_CENTER, w, 12, DIM)


var _curve: CurveBars
var _types: Dictionary = {} # chiave -> Label del numero
var _curve_values: Dictionary = {}
var _type_values: Dictionary = {}


func _init() -> void:
	add_theme_constant_override("separation", 8)
	add_child(_head(tr("Mana curve")))
	_curve = CurveBars.new()
	add_child(_curve)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	add_child(box)
	for t in TYPE_LABELS:
		var row := HBoxContainer.new()
		box.add_child(row)
		var l := Label.new()
		l.text = tr(t[1])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", DIM)
		row.add_child(l)
		var n := Label.new()
		n.add_theme_font_override("font", PlayScreen.inter(600))
		n.add_theme_font_size_override("font_size", 13)
		n.add_theme_color_override("font_color", INK)
		row.add_child(n)
		_types[t[0]] = n


func update(draft: DeckDraft) -> void:
	_curve_values = draft.curve() if draft != null else {}
	_type_values = draft.type_counts() if draft != null else {}
	_curve.values = _curve_values
	_curve.queue_redraw()
	for k in _types:
		_types[k].text = str(_type_values.get(k, 0))


func curve_values() -> Dictionary:
	return _curve_values


func type_values() -> Dictionary:
	return _type_values


static func _head(text: String) -> Label:
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_override("font", PlayScreen.inter(700))
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", DIM)
	return l
