class_name DecisionOverlays
extends Control
## Finestre di decisione sopra il tavolo (mockup "Finestre sopra il tavolo" di
## `mockup-decisioni-9c34.html`): velo scuro, finestra al centro con titolo, testo del server,
## contenuto e bottoni in basso. "Riduci" la chiude in una pillola "Decisione in attesa" che la
## riapre; una nuova richiesta la riapre sempre.
##
## Contenuti (un file per tipo, stessa interfaccia: `setup(p, st) -> bool`, `title()`,
## `subtitle()`, `info()`, `buttons()`; vedi OverlayBody più sotto):
## - MULLIGAN → overlay_mulligan.gd;
## - CHOOSE_CARDS e CHOOSE_TARGETS (zone nascoste) → overlay_choose_cards.gd;
## - ARRANGE_CARDS e ORDER_BLOCKERS/ORDER_ATTACKERS/ORDER_ABILITIES → overlay_arrange.gd;
## - ASSIGN_DAMAGE e DIVIDE_SHIELD → overlay_damage.gd;
## - CHOOSE_CARDS con contextType "sideboard" (o sideboardState) → overlay_sideboard.gd;
## - tutto il resto, o una richiesta a cui mancano i campi necessari → overlay_generic.gd.
##
## Ogni invio passa da `send` (il `_send` del DecisionController, con la guardia di invio
## singolo) e solo se arriva dal contenuto della richiesta corrente: un bottone rimasto da una
## richiesta precedente non invia nulla.

const MULLIGAN := preload("res://scenes/game/overlay_mulligan.gd")
const CHOOSE := preload("res://scenes/game/overlay_choose_cards.gd")
const ARRANGE := preload("res://scenes/game/overlay_arrange.gd")
const DAMAGE := preload("res://scenes/game/overlay_damage.gd")
const SIDEBOARD := preload("res://scenes/game/overlay_sideboard.gd")
const GENERIC := preload("res://scenes/game/overlay_generic.gd")
const CARD_VIEW := preload("res://scenes/game/card_view.tscn")
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const GREEN := Color("#7ee06a")
const ORDER_TYPES := ["ORDER_BLOCKERS", "ORDER_ATTACKERS", "ORDER_ABILITIES"]
## Larghezza della finestra rispetto allo schermo, per tipo (come il mockup).
const WIDTHS := {"mulligan": 0.7, "choose": 0.72, "arrange": 0.70, "damage": 0.66,
	"sideboard": 0.84, "generic": 0.5}
## Larghezza massima della finestra: a risoluzioni grandi segue il contenuto fino a qui.
const MAX_PANEL_WIDTH := 1280.0
const MIN_PANEL_WIDTH := 480.0
## Margini interni della finestra (sinistra + destra).
const PANEL_PAD := 44.0

## `func(action: Dictionary) -> bool`.
var send: Callable = Callable()
## Catalogo delle immagini per le carte; se null le CardView usano l'autoload CardCatalog.
var catalog: Node = null
## Posto del giocatore locale (la mano del mulligan).
var local_seat := -1

var _veil: ColorRect
var _panel: PanelContainer
var _title: Label
var _src: Label
var _note: Label
var _holder: VBoxContainer
var _info: Label
var _row: HBoxContainer
var _reduce: Button
var _pill: Button
var _body: Control = null
var _kind := ""
var _specs: Array = []
var _btns: Array[Button] = []
var _gen := 0
var _enabled := true
var _minimized := false


func _init() -> void:
	name = "DecisionOverlays"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_veil = ColorRect.new()
	_veil.name = "Veil"
	_veil.color = Color(0.02, 0.016, 0.012, 0.72)
	_veil.mouse_filter = Control.MOUSE_FILTER_STOP # il tavolo sotto non riceve clic
	_veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_veil)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_panel = PanelContainer.new()
	_panel.name = "Window"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.08, 0.05, 0.97)
	sb.border_color = Color(GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.shadow_color = Color(0, 0, 0, 0.7)
	sb.shadow_size = 30
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	_panel.add_theme_stylebox_override("panel", sb)
	center.add_child(_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_panel.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	_title = _label(24, GOLD_LIGHT)
	_title.name = "Title"
	_title.add_theme_font_override("font", CINZEL)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_reduce = DecisionBar._make_button(tr("Hide"), false)
	_reduce.name = "Reduce"
	_reduce.tooltip_text = tr("Hide the window to see the board")
	_reduce.pressed.connect(minimize)
	head.add_child(_reduce)
	_src = _label(14, DIM)
	_src.name = "Source"
	_src.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_src)
	_note = _label(13, RED)
	_note.name = "Note"
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_note)
	_holder = VBoxContainer.new()
	_holder.name = "Body"
	col.add_child(_holder)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	col.add_child(foot)
	_info = _label(13, DIM)
	_info.name = "Info"
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	foot.add_child(_info)
	_row = HBoxContainer.new()
	_row.name = "Buttons"
	_row.add_theme_constant_override("separation", 8)
	_row.alignment = BoxContainer.ALIGNMENT_END
	foot.add_child(_row)
	_pill = DecisionBar._make_button(tr("Show prompt"), true)
	_pill.name = "Pill"
	_pill.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_pill.position.y = 14
	_pill.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_pill.pressed.connect(restore)
	add_child(_pill)
	resized.connect(_fit_width)
	_set_open(false)


static func _label(font_size: int, col: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	return l


# --- API ----------------------------------------------------------------------------------------

## Mostra la finestra per la richiesta. `st` può essere null. null chiude.
func show_prompt(prompt: PendingAction, st: GameState) -> void:
	# Stessa finestra di sideboard (stessa gara, stesse carte) con un promptVersion nuovo: si
	# aggiorna senza perdere le modifiche; i bottoni si rifanno, quelli vecchi non valgono più.
	if prompt != null and _body != null and _kind == "sideboard" and kind_for(prompt) == "sideboard" \
			and _body.same_session(prompt, st):
		_body.update(prompt, st)
		_gen += 1
		_free_buttons()
		_specs = []
		_set_text(_src, _body.subtitle())
		show_note(_body.initial_note())
		_enabled = true
		restore()
		refresh()
		return
	_drop_body()
	if prompt == null:
		_set_open(false)
		return
	_kind = kind_for(prompt)
	var body := _make_body(_kind)
	if not body.setup(prompt, st):
		body.free()
		_kind = "generic"
		body = _make_body(_kind)
		body.setup(prompt, st)
	_body = body
	_holder.add_child(body)
	_title.text = body.title()
	_set_text(_src, body.subtitle())
	show_note(body.initial_note() if body.has_method("initial_note") else "")
	_enabled = true
	_minimized = false
	_set_open(true)
	_fit_width()
	refresh()


## Stato nuovo con la stessa richiesta: aggiorna i dati che cambiano senza perdere le scelte
## in corso (oggi solo il sideboard: avversario pronto e timer).
func update_prompt(prompt: PendingAction, st: GameState) -> void:
	if _body == null or prompt == null or kind_for(prompt) != _kind or not _body.has_method("update"):
		return
	_body.update(prompt, st)
	refresh()


## Tipo di finestra per una richiesta (prima di controllare i campi).
static func kind_for(p: PendingAction) -> String:
	if p == null:
		return ""
	match p.type:
		"MULLIGAN":
			return "mulligan"
		"CHOOSE_CARDS":
			if str(p.raw.get("contextType", "")) == "sideboard" or p.raw.has("sideboardState"):
				return "sideboard"
			return "choose"
		"CHOOSE_TARGETS":
			return "choose"
		"ARRANGE_CARDS", "ORDER_BLOCKERS", "ORDER_ATTACKERS", "ORDER_ABILITIES":
			return "arrange"
		"ASSIGN_DAMAGE", "DIVIDE_SHIELD":
			return "damage"
	return "generic"


func clear() -> void:
	_drop_body()
	_set_open(false)


## "mulligan", "choose", "arrange", "damage", "sideboard", "generic" o "" se chiusa.
func kind() -> String:
	return _kind


func body() -> Control:
	return _body


func is_open() -> bool:
	return _body != null


func is_minimized() -> bool:
	return _minimized


func panel_visible() -> bool:
	return _panel.is_visible_in_tree()


func pill() -> Button:
	return _pill


func title_text() -> String:
	return _title.text


func src_text() -> String:
	return _src.text


func note_text() -> String:
	return _note.text


func minimize() -> void:
	if _body == null:
		return
	_minimized = true
	_set_open(true)


func restore() -> void:
	_minimized = false
	_set_open(_body != null)
	_fit_width()


## Nota in rosso (azione respinta, mazzo non valido); vuota = nascosta.
func show_note(text: String) -> void:
	_set_text(_note, text)


## Attiva o disattiva i bottoni (dopo un invio, finché non arriva risposta).
func set_enabled(on: bool) -> void:
	_enabled = on
	_apply_enabled()
	if _body != null and _body.has_method("set_enabled"):
		_body.set_enabled(on)


## Bottone visibile con questo testo (finestra, contenuto o pillola), null se non c'è.
func button(label: String) -> Button:
	return _find_button(self, label)


## Bottone principale del piede, null se non c'è.
func primary_button() -> Button:
	for i in _specs.size():
		if _specs[i].get("primary", false) and i < _btns.size():
			return _btns[i]
	return null


## Spazio: preme il bottone principale. Non vale per il sideboard (invio non ripetibile, il
## sito usa Invio) né a finestra ridotta.
func press_primary() -> bool:
	if _body == null or _minimized or _kind == "sideboard":
		return false
	var b := primary_button()
	if b == null or b.disabled:
		return false
	b.pressed.emit()
	return true


## Tasto numerico `n` (1…9): preme il bottone del piede con quel tasto (`key` nelle specifiche
## dei contenuti, es. "Keep 7" [1] e "Mulligan" [2]). Non a finestra ridotta né dopo un invio.
func press_key(n: int) -> bool:
	if _body == null or _minimized or not _enabled or not is_visible_in_tree():
		return false
	for i in _specs.size():
		if str(_specs[i].get("key", "")) == str(n) and i < _btns.size():
			var b := _btns[i]
			if b.disabled:
				return false
			b.pressed.emit()
			return true
	return false


# --- per i contenuti ----------------------------------------------------------------------------

## Invio dal contenuto `from`: solo se è quello della richiesta corrente.
func submit(from: Node, action: Dictionary) -> bool:
	if from == null or from != _body or not send.is_valid():
		return false
	return send.call(action)


## Ricostruisce piede e testi dopo un cambio nel contenuto.
func refresh() -> void:
	if _body == null:
		return
	_set_text(_info, _body.info())
	# Senza testo informativo i bottoni restano comunque a destra.
	_row.size_flags_horizontal = Control.SIZE_FILL if _info.visible else Control.SIZE_EXPAND_FILL
	var specs: Array = []
	for b in _body.buttons():
		if b is Dictionary and not b.get("primary", false):
			specs.append(b)
	for b in _body.buttons():
		if b is Dictionary and b.get("primary", false):
			specs.append(b)
	var same := specs.size() == _specs.size() and _btns.size() == specs.size()
	if same:
		for i in specs.size():
			if str(specs[i].get("label", "")) != str(_specs[i].get("label", "")) \
					or specs[i].get("primary", false) != _specs[i].get("primary", false) \
				or str(specs[i].get("key", "")) != str(_specs[i].get("key", "")):
				same = false
				break
	_specs = specs
	if not same:
		_free_buttons()
		for i in _specs.size():
			var primary: bool = _specs[i].get("primary", false)
			var btn := DecisionBar._make_button(str(_specs[i].get("label", "")), primary)
			if str(_specs[i].get("key", "")) != "":
				KeyBadge.attach(btn, str(_specs[i]["key"]), primary)
			btn.pressed.connect(_on_pressed.bind(_gen, i))
			_row.add_child(btn)
			_btns.append(btn)
	_apply_enabled()


func card_view(c: Card, card_size: Vector2) -> CardView:
	var v: CardView = CARD_VIEW.instantiate()
	v.catalog = catalog
	v.custom_minimum_size = card_size
	v.size = card_size
	v.bind(c)
	return v


## Chiede al catalogo le immagini delle carte mostrate (una richiesta sola).
func request_images(names: Array) -> void:
	var cat: Node = catalog if catalog != null else get_node_or_null("/root/CardCatalog")
	if cat == null or not cat.has_method("request"):
		return
	var uniq: Array = []
	for n in names:
		var s := str(n)
		if s != "" and not uniq.has(s):
			uniq.append(s)
	if not uniq.is_empty():
		cat.request(uniq)


## Opzioni carta valide (Dictionary) di una richiesta.
static func card_options(p: PendingAction) -> Array:
	var out: Array = []
	if p != null and p.raw.get("cardOptions") is Array:
		for o in p.raw["cardOptions"]:
			if o is Dictionary:
				out.append(o)
	return out


## Testo con sourceCardName in coda, se c'è.
static func with_source(text: String, p: PendingAction) -> String:
	var src := Card.to_str(p.raw.get("sourceCardName")) if p != null else ""
	if src == "" or text.contains(src):
		return text
	return src if text == "" else "%s · %s" % [text, src]


# --- interni ------------------------------------------------------------------------------------

func _make_body(k: String) -> Control:
	var script: GDScript = GENERIC
	match k:
		"mulligan":
			script = MULLIGAN
		"choose":
			script = CHOOSE
		"arrange":
			script = ARRANGE
		"damage":
			script = DAMAGE
		"sideboard":
			script = SIDEBOARD
	var b: Control = script.new()
	b.host = self
	return b


func _on_pressed(g: int, i: int) -> void:
	if g != _gen or i >= _specs.size() or _specs[i].get("disabled", false) or not _enabled:
		return
	var act: Variant = _specs[i].get("action")
	if act is Callable and (act as Callable).is_valid():
		(act as Callable).call()


func _apply_enabled() -> void:
	for i in _btns.size():
		var spec: Dictionary = _specs[i] if i < _specs.size() else {}
		_btns[i].disabled = spec.get("disabled", false) or not _enabled


func _drop_body() -> void:
	_gen += 1
	if _body != null and is_instance_valid(_body):
		_body.visible = false
		_body.queue_free()
	_body = null
	_kind = ""
	_minimized = false
	_specs = []
	_free_buttons()
	_set_text(_info, "")


func _free_buttons() -> void:
	# Restano nell'albero, nascosti, fino alla fine del frame: niente nodi orfani.
	for b in _btns:
		b.visible = false
		b.queue_free()
	_btns.clear()


func _set_open(open: bool) -> void:
	var full := open and not _minimized
	_veil.visible = full
	_panel.visible = full
	_pill.visible = open and _minimized
	visible = open


func _fit_width() -> void:
	var w := size.x if size.x > 0.0 else get_viewport_rect().size.x
	# Tetto: una frazione dello schermo (finestre strette) e MAX_PANEL_WIDTH (schermi grandi).
	var cap := minf(MAX_PANEL_WIDTH, w * float(WIDTHS.get(_kind, 0.6)))
	var want := cap
	if _body != null and _body.has_method("preferred_width"):
		want = float(_body.preferred_width()) + PANEL_PAD
	_panel.custom_minimum_size.x = maxf(MIN_PANEL_WIDTH, minf(want, cap))
	_src.custom_minimum_size.x = _panel.custom_minimum_size.x - PANEL_PAD
	# La finestra è in un CenterContainer: tornando alla misura minima resta centrata.
	_panel.size.x = _panel.custom_minimum_size.x


static func _set_text(l: Label, text: String) -> void:
	l.text = text
	l.visible = text != ""


static func _find_button(n: Node, label: String) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).text == label and (c as Button).is_visible_in_tree() \
				and not c.is_queued_for_deletion():
			return c
		var r := _find_button(c, label)
		if r != null:
			return r
	return null
