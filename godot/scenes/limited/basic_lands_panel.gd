class_name BasicLandsPanel
extends VBoxContainer
## "Basic lands" della costruzione limited: una riga per terra base con − n +. Le copie sono nel
## mazzo della bozza (`draft`, zona main): illimitate e mai nel pool.

signal changed()

var draft: DeckDraft = null:
	set(v):
		draft = v
		refresh()

var _counts: Dictionary = {} # nome -> Label


func _init() -> void:
	add_theme_constant_override("separation", 4)
	var title := Label.new()
	title.text = tr("Basic lands")
	title.add_theme_font_override("font", PlayScreen.inter(700))
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", PlayScreen.DIM)
	add_child(title)
	for b in LimitedCore.basics():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		add_child(row)
		var l := Label.new()
		l.text = b
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", PlayScreen.INK)
		row.add_child(l)
		row.add_child(_button("−", tr("Remove a %s") % b, remove.bind(b, 1)))
		var n := Label.new()
		n.custom_minimum_size = Vector2(24, 0)
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		n.add_theme_font_override("font", PlayScreen.inter(800))
		n.add_theme_font_size_override("font_size", 13)
		n.add_theme_color_override("font_color", PlayScreen.GOLD2)
		row.add_child(n)
		_counts[b] = n
		row.add_child(_button("+", tr("Add a %s") % b, add.bind(b, 1)))


func _button(text: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(26, 24)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(cb)
	return b


func add(land: String, n: int = 1) -> void:
	if draft == null:
		return
	draft.add(land, "main", n)
	refresh()
	changed.emit()


func remove(land: String, n: int = 1) -> void:
	if draft == null or draft.copies(land, "main") == 0:
		return
	draft.remove(land, "main", n)
	refresh()
	changed.emit()


## Copie di ogni terra base nel mazzo (nome → n).
func counts() -> Dictionary:
	var out := {}
	for b in LimitedCore.basics():
		out[b] = draft.copies(b, "main") if draft != null else 0
	return out


func refresh() -> void:
	var c := counts()
	for b in _counts:
		(_counts[b] as Label).text = str(c.get(b, 0))
