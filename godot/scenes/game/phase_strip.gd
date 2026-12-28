class_name PhaseStrip
extends VBoxContainer
## Le 12 fasi e sottofasi del turno, sempre visibili, con quella corrente illuminata.

## Nomi delle fasi come sul sito (modello delle fasi del bundle di endstep.cc).
const LABELS := ["Untap", "Upkeep", "Draw", "Main 1", "Begin Combat", "Attackers", "Blockers",
		"Damage", "End Combat", "Main 2", "End Step", "Cleanup"]
const GOLD := Color("#e0a84a")

## Indice in LABELS della fase illuminata, -1 se nessuna.
var current: int = -1

var _cells: Array[PanelContainer] = []
var _labels: Array[Label] = []
var _on_box: StyleBoxFlat
var _off_box: StyleBoxFlat


## Indice della fase per `phase`/`step` del server, -1 se non riconosciuta.
static func step_index(phase: String, step: String) -> int:
	for s in [step.to_upper(), phase.to_upper()]:
		var i := _match(s)
		if i >= 0:
			return i
	return -1


static func _match(s: String) -> int:
	if s == "" or s == "UNKNOWN":
		return -1
	if s.contains("UNTAP"):
		return 0
	if s.contains("UPKEEP"):
		return 1
	if s.contains("DRAW"):
		return 2
	if s.contains("MAIN1") or s.contains("PRECOMBAT"):
		return 3
	if s.contains("MAIN2") or s.contains("POSTCOMBAT"):
		return 9
	if s.contains("COMBAT_END") or s.contains("END_COMBAT"):
		return 8
	if s.contains("ATTACK"):
		return 5
	if s.contains("BLOCK"):
		return 6
	if s.contains("DAMAGE"):
		return 7
	if s.contains("COMBAT"):
		return 4
	if s.contains("CLEANUP"):
		return 11
	if s.contains("END"):
		return 10
	return -1


func _init() -> void:
	add_theme_constant_override("separation", 3)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_off_box = StyleBoxFlat.new()
	_off_box.bg_color = Color(0, 0, 0, 0.35)
	_off_box.border_color = Color(1, 1, 1, 0.06)
	_off_box.set_border_width_all(1)
	_off_box.set_corner_radius_all(4)
	_off_box.content_margin_left = 7
	_off_box.content_margin_right = 7
	_off_box.content_margin_top = 1
	_off_box.content_margin_bottom = 1
	_on_box = _off_box.duplicate()
	_on_box.bg_color = GOLD
	_on_box.shadow_color = Color(GOLD, 0.6)
	_on_box.shadow_size = 6
	for t in LABELS:
		var cell := PanelContainer.new()
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_theme_stylebox_override("panel", _off_box)
		var l := Label.new()
		l.text = tr(String(t)).to_upper()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l.add_theme_font_size_override("font_size", 10)
		l.add_theme_color_override("font_color", Color("#a99a82"))
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(l)
		add_child(cell)
		_cells.append(cell)
		_labels.append(l)


func set_step(phase: String, step: String) -> void:
	set_current(step_index(phase, step))


func set_current(i: int) -> void:
	current = i
	for k in _cells.size():
		var on := k == i
		_cells[k].add_theme_stylebox_override("panel", _on_box if on else _off_box)
		_labels[k].add_theme_color_override("font_color", Color("#1a1006") if on else Color("#a99a82"))
