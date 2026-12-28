extends VBoxContainer
## ASSIGN_DAMAGE e DIVIDE_SHIELD: uno stepper per opzione, il danno letale di ciascuna e il
## totale rimasto. Regole del sito (`Dt`, `Ft`, `Nt` in react-*.js):
## - totale = `maxValue` (se manca, il primo numero del messaggio);
## - letale = `lethalDamage` (se manca, costituzione meno danno già subito); nessuno per i giocatori;
## - un'opzione giocatore (`types` con "Player") prende l'eccedenza (travolgere): resta a 0 finché
##   ogni bloccante non ha il letale, salvo `overrideOrder`;
## - "Assegna in automatico": il letale a ciascuno nell'ordine, il resto al giocatore se c'è,
##   altrimenti all'ultima opzione toccata;
## - si conferma solo se la somma è uguale al totale. Invio CHOOSE_CARDS {orderedCards: quantità}.

const CARD_SIZE := Vector2(110, 154)
const NO_LETHAL := -1

var host: DecisionOverlays
var _p: PendingAction
var _total := 0
var _free_spill := false
var _targets: Array = [] # [{id, name, spill, lethal, card}]
var _amounts: Array = []
var _value_labels: Array[Label] = []
var _lethal_labels: Array[Label] = []
var _minus: Array[Button] = []
var _plus: Array[Button] = []


func setup(p: PendingAction, _st: GameState) -> bool:
	_p = p
	var opts := DecisionOverlays.card_options(p)
	if opts.is_empty() or opts.size() != _raw_count(p):
		return false
	if p.raw.get("maxValue") != null:
		_total = Card.to_int(p.raw["maxValue"], -1)
	else:
		_total = _number_in(p.message)
	if _total < 0:
		return false
	_free_spill = p.raw.get("overrideOrder") == true
	for o in opts:
		var c := Card.from_dict(o)
		var spill := c.types.has("Player")
		var lethal := NO_LETHAL
		if not spill:
			if o.get("lethalDamage") != null:
				lethal = Card.to_int(o["lethalDamage"], NO_LETHAL)
			elif o.get("toughness") != null and str(o["toughness"]).is_valid_int():
				lethal = maxi(0, c.toughness - c.damage)
		_targets.append({"id": c.id, "name": c.name, "spill": spill, "lethal": lethal, "card": c})
	_amounts.resize(_targets.size())
	_amounts.fill(0)
	if _targets[0]["lethal"] != NO_LETHAL:
		_amounts = _auto()
	_build()
	return true


static func _raw_count(p: PendingAction) -> int:
	return (p.raw["cardOptions"] as Array).size() if p.raw.get("cardOptions") is Array else 0


static func _number_in(text: String) -> int:
	var re := RegEx.create_from_string("\\d+")
	var m := re.search(text)
	return m.get_string().to_int() if m != null else -1


func _build() -> void:
	add_theme_constant_override("separation", 10)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 22)
	add_child(row)
	var names: Array = []
	for i in _targets.size():
		var t: Dictionary = _targets[i]
		var col := VBoxContainer.new()
		col.alignment = BoxContainer.ALIGNMENT_END
		col.add_theme_constant_override("separation", 6)
		row.add_child(col)
		if t["spill"]:
			col.add_child(_player_tile(str(t["name"]).trim_suffix(" (defender)")))
		else:
			col.add_child(host.card_view(t["card"], CARD_SIZE))
			names.append(t["name"])
		var stepper := HBoxContainer.new()
		stepper.alignment = BoxContainer.ALIGNMENT_CENTER
		stepper.add_theme_constant_override("separation", 6)
		var minus := DecisionBar._round_button("−")
		minus.pressed.connect(func() -> void: step(i, -1))
		var val := DecisionOverlays._label(22, DecisionOverlays.INK)
		val.add_theme_font_override("font", DecisionOverlays.CINZEL)
		val.custom_minimum_size.x = 34
		val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var plus := DecisionBar._round_button("+")
		plus.pressed.connect(func() -> void: step(i, 1))
		stepper.add_child(minus)
		stepper.add_child(val)
		stepper.add_child(plus)
		col.add_child(stepper)
		var leth := DecisionOverlays._label(12, DecisionOverlays.DIM)
		leth.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(leth)
		_value_labels.append(val)
		_lethal_labels.append(leth)
		_minus.append(minus)
		_plus.append(plus)
	host.request_images(names)
	_update()


func _player_tile(player_name: String) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(CARD_SIZE.x, CARD_SIZE.x)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.06)
	sb.border_color = DecisionOverlays.GOLD
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(int(CARD_SIZE.x / 2.0))
	p.add_theme_stylebox_override("panel", sb)
	var l := DecisionOverlays._label(14, DecisionOverlays.INK)
	l.text = player_name
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p.add_child(l)
	return p


# --- regole -------------------------------------------------------------------------------------

func total() -> int:
	return _total


func amounts() -> Array:
	return _amounts.duplicate()


func lethal() -> Array:
	var out: Array = []
	for t in _targets:
		out.append(t["lethal"])
	return out


func remaining() -> int:
	return _total - _sum(_amounts)


static func _sum(a: Array) -> int:
	var s := 0
	for v in a:
		s += int(v)
	return s


func _all_lethal(a: Array) -> bool:
	for i in _targets.size():
		var t: Dictionary = _targets[i]
		if not t["spill"] and t["lethal"] != NO_LETHAL and int(a[i]) < int(t["lethal"]):
			return false
	return true


## Sotto il letale le opzioni giocatore tornano a 0 (come `Mt` del sito).
func _normalize(a: Array) -> Array:
	if _free_spill or _all_lethal(a):
		return a
	var out := a.duplicate()
	for i in _targets.size():
		if _targets[i]["spill"]:
			out[i] = 0
	return out


func _locked(i: int) -> bool:
	return _targets[i]["spill"] and not _free_spill and not _all_lethal(_amounts)


## Aggiunge `delta` all'opzione `i`, nei limiti del totale e senza andare sotto 0.
func step(i: int, delta: int) -> void:
	if i < 0 or i >= _amounts.size() or delta == 0:
		return
	if delta > 0:
		if _locked(i):
			return
		delta = mini(delta, remaining())
		if delta <= 0:
			return
	var a := _amounts.duplicate()
	a[i] = maxi(0, int(a[i]) + delta)
	_amounts = _normalize(a)
	_update()
	host.refresh()


## Letale in ordine ai bloccanti, il resto al giocatore se c'è, altrimenti all'ultimo toccato.
func _auto() -> Array:
	var a: Array = []
	a.resize(_targets.size())
	a.fill(0)
	var rest := _total
	var last := -1
	var spill := -1
	for i in _targets.size():
		var t: Dictionary = _targets[i]
		if t["spill"]:
			if spill < 0:
				spill = i
			continue
		if rest <= 0:
			break
		var give: int = rest if t["lethal"] == NO_LETHAL else mini(int(t["lethal"]), rest)
		a[i] = give
		rest -= give
		last = i
	if rest > 0:
		var to := spill if spill >= 0 else (last if last >= 0 else _targets.size() - 1)
		a[to] = int(a[to]) + rest
	return a


func auto_assign() -> void:
	_amounts = _auto()
	_update()
	host.refresh()


func _update() -> void:
	for i in _targets.size():
		var t: Dictionary = _targets[i]
		var v := int(_amounts[i])
		_value_labels[i].text = str(v)
		var l := _lethal_labels[i]
		if t["spill"]:
			l.text = tr("to the player (trample)") if _p.type == "ASSIGN_DAMAGE" else tr("to the player")
			if _locked(i):
				l.text += tr(" · after lethal")
			l.add_theme_color_override("font_color", DecisionOverlays.DIM)
		elif t["lethal"] == NO_LETHAL:
			l.text = ""
		elif v >= int(t["lethal"]):
			l.text = tr("lethal ✓")
			l.add_theme_color_override("font_color", DecisionOverlays.GREEN)
		else:
			l.text = tr("lethal %d") % int(t["lethal"])
			l.add_theme_color_override("font_color", DecisionOverlays.DIM)
		_minus[i].disabled = v <= 0
		_plus[i].disabled = remaining() <= 0 or _locked(i)


func title() -> String:
	return tr("Assign damage") if _p.type == "ASSIGN_DAMAGE" else tr("Divide the shield")


## Larghezza utile: una colonna per bersaglio.
func preferred_width() -> float:
	var n := maxi(_targets.size(), 1)
	return maxf(n * (CARD_SIZE.x + 22.0) - 22.0, 560.0)


func subtitle() -> String:
	return DecisionOverlays.with_source(_p.message, _p)


func info() -> String:
	return tr("%d of %d left to assign") % [remaining(), _total]


func buttons() -> Array:
	var act := GameActions.assign_damage(_amounts.duplicate())
	return [
		{"label": tr("Auto-assign"), "action": auto_assign},
		{"label": tr("CONFIRM"), "primary": true, "disabled": remaining() != 0,
			"action": func() -> void: host.submit(self, act)},
	]
