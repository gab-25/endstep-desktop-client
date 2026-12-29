class_name TableOptions
extends GridContainer
## Opzioni del tavolo (mockup tavolo-lobby-m2, pannello "TABLE"; sito: righe di TableView).
## L'host le cambia, gli altri le leggono soltanto: Stakes (sola lettura), Game, Format (solo
## Constructed), Match (Bo1/Bo3), Players, Clock (minuti, 0 = "No clock"; non contro il bot),
## Spectators e Rewind. Le opzioni del draft non ci sono fino alla fase 4. Un tavolo della coda
## classificata (`config.ranked`) ha le regole del ladder: tutto in sola lettura.
##
## Ogni modifica diventa `change_requested(changes)` con i campi del `PATCH` (U14); il cambio di
## gioco è `game_requested(game)` (la lobby chiede conferma e manda `Formats`/`yt` del sito).

signal change_requested(changes: Dictionary)
signal game_requested(game: String)

## Giochi del tavolo in fase 3 (Draft e Sealed con Limited, fase 4), con i testi del sito (`J`).
const GAMES := ["constructed", "commander", "duelCommander", "canadianHighlander", "momir", "fish",
	"freeplay"]
const GAME_LABELS := {"constructed": "Constructed", "commander": "Commander",
	"duelCommander": "Duel Commander", "canadianHighlander": "Canadian Highlander",
	"momir": "Momir Basic", "fish": "Forgetful Fish", "freeplay": "Freeplay", "draft": "Draft",
	"sealed": "Sealed"}
## Formati del gioco Constructed (gli altri formatId sono giochi a sé).
const CONSTRUCTED_FORMATS := ["casual", "Standard", "Pioneer", "Modern", "Legacy", "Vintage", "Pauper"]
## `podSize` ammessi dal sito (`wC`).
const POD_SIZES := [2, 3, 4, 6, 8]
const FONT := 13
## Pausa prima di scrivere l'orologio cambiato con le frecce.
const CLOCK_DELAY := 0.6

var _editable := false
var _table: TableInfo = null
var _layout := "" # righe e modo dell'ultima costruzione
var _rows: Dictionary = {} # chiave -> Control del valore


var _clock_timer: Timer


func _init() -> void:
	_clock_timer = Timer.new()
	_clock_timer.one_shot = true
	_clock_timer.wait_time = CLOCK_DELAY
	_clock_timer.timeout.connect(flush_clock)
	add_child(_clock_timer, false, Node.INTERNAL_MODE_FRONT)
	columns = 2
	add_theme_constant_override("h_separation", 14)
	add_theme_constant_override("v_separation", 7)


## Mostra le opzioni di `t`; `editable` per l'host (non sui tavoli classificati).
func set_table(t: TableInfo, editable: bool) -> void:
	_table = t
	_editable = editable and t.config.get("ranked") != true and t.status == "waiting"
	var keys := row_keys()
	var layout := ",".join(keys) + ("|edit" if _editable else "|ro")
	if layout != _layout:
		_layout = layout
		_build(keys)
	_fill()


## Gioco del sito del tavolo (`J[y]`).
static func game_of(t: TableInfo) -> String:
	return TableMemory.game_key(TableMemory.bucket_of(str(t.config.get("format", ""))),
		str(t.config.get("formatId", "")))


## Campi del `PATCH` per passare al gioco `game` (`yt` di TableView): formato e posti del gioco,
## bot dei pod tolti; Duel Commander al meglio delle 3.
static func game_change(game: String, config: Dictionary) -> Dictionary:
	var cur := str(config["formatId"]) if config.get("formatId") is String else Formats.CASUAL
	var special := TableMemory.SPECIAL_GAMES.has(cur)
	var a := {"format": "constructed", "podSize": 2}
	match game:
		"constructed":
			if special:
				a["formatId"] = Formats.CASUAL
		"commander", "duelCommander":
			a["format"] = "commander"
			a["formatId"] = "Commander" if game == "commander" else "duel-commander"
			if game == "duelCommander":
				a["gamesPerMatch"] = 3
		"canadianHighlander":
			a["formatId"] = "canadian-highlander"
		"freeplay":
			a["format"] = "freeplay"
			if cur != Formats.CASUAL:
				a["formatId"] = Formats.CASUAL
		"momir":
			a["formatId"] = "momir-basic"
			a["gamesPerMatch"] = 1
		"fish":
			a["formatId"] = "forgetful-fish"
			a["gamesPerMatch"] = 1
	a["botSeats"] = []
	return a


## Chiavi delle righe mostrate, in ordine.
func row_keys() -> Array:
	var keys := ["stakes", "game"]
	if _table == null:
		return keys
	if game_of(_table) == "constructed":
		keys.append("format")
	keys.append_array(["match", "players"])
	if _table.config.get("vsBot") != true:
		keys.append("clock")
	keys.append_array(["spectators", "rewind"])
	return keys


func is_editable() -> bool:
	return _editable


## Controllo del valore della riga `key` (OptionButton, SpinBox, HBox di due bottoni o Label).
func control(key: String) -> Control:
	return _rows.get(key)


## Testo in sola lettura della riga `key` ("" se la riga si modifica).
func value_text(key: String) -> String:
	var c: Control = _rows.get(key)
	return (c as Label).text if c is Label else ""


func _build(keys: Array) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rows.clear()
	for k in keys:
		var l := Label.new()
		l.text = tr(_label(k))
		l.add_theme_font_override("font", PlayScreen.inter(600))
		l.add_theme_font_size_override("font_size", 12)
		l.add_theme_color_override("font_color", PlayScreen.DIM)
		l.custom_minimum_size = Vector2(92, 0)
		add_child(l)
		var v: Control
		if not _editable or k == "stakes":
			v = _ro_label()
		else:
			match k:
				"game", "format", "players":
					v = _select(k)
				"clock":
					v = _clock()
				_:
					v = _seg(k)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(v)
		_rows[k] = v


static func _label(k: String) -> String:
	return {"stakes": "Stakes", "game": "Game", "format": "Format", "match": "Match",
		"players": "Players", "clock": "Clock", "spectators": "Spectators", "rewind": "Rewind"}[k]


func _fill() -> void:
	if _table == null:
		return
	var c := _table.config
	var game := game_of(_table)
	var vs_bot: bool = c.get("vsBot") == true
	var fid := str(c.get("formatId", "")) if c.get("formatId") is String else Formats.CASUAL
	var games := int(c.get("gamesPerMatch", 1)) if (c.get("gamesPerMatch") is int or c.get("gamesPerMatch") is float) else 1
	var pod := 2 if vs_bot else (int(c["podSize"]) if (c.get("podSize") is int or c.get("podSize") is float) else 2)
	var clock := int(c["timeBankSeconds"]) if (c.get("timeBankSeconds") is int or c.get("timeBankSeconds") is float) else 0
	var spect: bool = c.get("allowSpectators") != false
	var rewind: bool = c.get("rollbackEnabled") == true
	var ro := {
		"stakes": tr("Ranked") if c.get("ranked") == true else tr("Casual"),
		"game": tr(GAME_LABELS.get(game, game)),
		"format": tr("Casual") if fid == Formats.CASUAL else Formats.label("constructed", fid),
		"match": tr("Best of %d") % games,
		"players": str(pod),
		"clock": (tr("%d min each") % roundi(clock / 60.0)) if clock > 0 else tr("No clock"),
		"spectators": tr("On") if spect else tr("Off"),
		"rewind": tr("On") if rewind else tr("Off"),
	}
	for k in _rows:
		var v: Control = _rows[k]
		if v is Label:
			(v as Label).text = ro[k]
			continue
		v.set_block_signals(true)
		match k:
			"game":
				_select_id(v, GAMES.find(game))
			"format":
				var ids := _format_ids()
				_select_id(v, ids.find(fid))
			"players":
				_select_id(v, POD_SIZES.find(pod))
				(v as OptionButton).disabled = vs_bot
			"clock":
				if not (_clock_timer != null and not _clock_timer.is_stopped()):
					(v.get_child(0) as SpinBox).set_value_no_signal(roundi(clock / 60.0))
				_clock_hint(v)
			"match":
				_seg_set(v, 1 if games == 3 else 0)
			"spectators":
				_seg_set(v, 1 if spect else 0)
			"rewind":
				_seg_set(v, 1 if rewind else 0)
		v.set_block_signals(false)


func _format_ids() -> Array:
	var ids := CONSTRUCTED_FORMATS.duplicate()
	var fid := str(_table.config.get("formatId", "")) if _table != null and _table.config.get("formatId") is String else ""
	if fid != "" and not fid in ids and not TableMemory.SPECIAL_GAMES.has(fid):
		ids.append(fid) # formato fuori elenco (per esempio dalla coda): resta visibile
	return ids


func _ro_label() -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", PlayScreen.inter(600))
	l.add_theme_font_size_override("font_size", FONT)
	l.add_theme_color_override("font_color", PlayScreen.INK)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	return l


func _select(k: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.fit_to_longest_item = false
	o.add_theme_font_override("font", PlayScreen.inter(600))
	o.add_theme_font_size_override("font_size", FONT)
	o.add_theme_color_override("font_color", PlayScreen.INK)
	o.add_theme_color_override("font_hover_color", PlayScreen.INK)
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		o.add_theme_stylebox_override(st, _field_style(st == "hover"))
	o.get_popup().add_theme_font_size_override("font_size", FONT)
	match k:
		"game":
			for i in GAMES.size():
				o.add_item(tr(GAME_LABELS[GAMES[i]]), i)
			o.item_selected.connect(func(i: int) -> void: game_requested.emit(GAMES[i]))
		"format":
			var ids := _format_ids()
			for i in ids.size():
				var fid: String = ids[i]
				o.add_item(tr("Casual") if fid == Formats.CASUAL else Formats.label("constructed", fid), i)
			o.item_selected.connect(func(i: int) -> void:
				change_requested.emit({"formatId": _format_ids()[i]}))
		"players":
			for i in POD_SIZES.size():
				o.add_item(str(POD_SIZES[i]), i)
			o.item_selected.connect(func(i: int) -> void:
				change_requested.emit({"podSize": POD_SIZES[i]}))
	return o


func _clock() -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var s := SpinBox.new()
	s.min_value = 0
	s.max_value = 999
	s.step = 1
	s.custom_minimum_size = Vector2(84, 0)
	s.select_all_on_focus = true
	s.add_theme_font_size_override("font_size", FONT)
	var e := s.get_line_edit()
	e.add_theme_font_size_override("font_size", FONT)
	e.add_theme_color_override("font_color", PlayScreen.INK)
	e.add_theme_stylebox_override("normal", _field_style(false))
	e.add_theme_stylebox_override("focus", _field_style(true))
	box.add_child(s)
	var hint := Label.new()
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", PlayScreen.DIM)
	box.add_child(hint)
	# Le frecce cambiano il valore a ogni clic: si scrive solo l'ultimo, dopo una breve pausa.
	s.value_changed.connect(func(_v: float) -> void:
		_clock_hint(box)
		_clock_timer.start())
	return box


## Manda subito il valore dell'orologio in attesa (fine della pausa, o test).
func flush_clock() -> void:
	if _clock_timer != null:
		_clock_timer.stop()
	var s := clock_spin()
	if s != null:
		change_requested.emit({"timeBankSeconds": int(s.value) * 60})


## Restituisce lo SpinBox della riga Clock.
func clock_spin() -> SpinBox:
	var box: Control = _rows.get("clock")
	return box.get_child(0) as SpinBox if box is HBoxContainer else null


func _clock_hint(box: Control) -> void:
	if not (box is HBoxContainer):
		return
	var s := box.get_child(0) as SpinBox
	(box.get_child(1) as Label).text = tr("min each") if s.value > 0 else tr("No clock")


func _seg(k: String) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var labels := ["Bo1", "Bo3"] if k == "match" else ["Off", "On"]
	for i in 2:
		var b := Button.new()
		b.text = tr(labels[i])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", PlayScreen.inter(600))
		b.add_theme_font_size_override("font_size", FONT)
		b.add_theme_color_override("font_color", PlayScreen.DIM)
		b.add_theme_color_override("font_hover_color", PlayScreen.INK)
		b.add_theme_color_override("font_pressed_color", PlayScreen.GOLD2)
		b.add_theme_color_override("font_hover_pressed_color", PlayScreen.GOLD2)
		for st in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			var sb := StyleBoxFlat.new()
			var on: bool = st in ["pressed", "hover_pressed"]
			sb.bg_color = Color(PlayScreen.GOLD, 0.2) if on else Color(0, 0, 0, 0.3)
			sb.border_color = PlayScreen.LINE
			sb.set_border_width_all(1)
			sb.corner_radius_top_left = 999 if i == 0 else 0
			sb.corner_radius_bottom_left = 999 if i == 0 else 0
			sb.corner_radius_top_right = 999 if i == 1 else 0
			sb.corner_radius_bottom_right = 999 if i == 1 else 0
			sb.content_margin_top = 4
			sb.content_margin_bottom = 4
			b.add_theme_stylebox_override(st, sb)
		b.pressed.connect(_on_seg.bind(k, i, box))
		box.add_child(b)
	return box


func _on_seg(k: String, i: int, box: HBoxContainer) -> void:
	_seg_set(box, i)
	match k:
		"match":
			change_requested.emit({"gamesPerMatch": 3 if i == 1 else 1})
		"spectators":
			change_requested.emit({"allowSpectators": i == 1})
		"rewind":
			change_requested.emit({"rollbackEnabled": i == 1})


## Bottone `i` (0 = Bo1/Off, 1 = Bo3/On) della riga a due scelte `key`.
func seg_button(key: String, i: int) -> Button:
	var box: Control = _rows.get(key)
	return box.get_child(i) as Button if box is HBoxContainer and box.get_child_count() > i else null


static func _seg_set(box: Control, i: int) -> void:
	for j in box.get_child_count():
		var b := box.get_child(j) as Button
		b.set_pressed_no_signal(j == i)


static func _select_id(v: Control, i: int) -> void:
	var o := v as OptionButton
	if i >= 0:
		o.select(i)


static func _field_style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.35)
	sb.border_color = Color(1, 1, 1, 0.28 if hover else 0.16)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb
