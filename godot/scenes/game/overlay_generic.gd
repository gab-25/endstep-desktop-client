extends VBoxContainer
## Finestra generica: richiesta di tipo sconosciuto, o a cui mancano i campi che servono alla
## finestra dedicata (Review Focus 4). Mostra `message` e le opzioni disponibili:
## - `stringOptions`: un bottone per valore, invia {type, stringValue} col valore originale;
## - `cardOptions` (con id): si scelgono da `min` a `max` e "CONFERMA" invia CHOOSE_TARGETS
##   {targets} o {type, orderedCards}; per PRIORITY ogni carta è un "Gioca …" (PLAY_CARD);
## - `modeOptions` (senza carte): si scelgono e "CONFERMA" invia {type, orderedCards: indici}.
## Senza carte né modalità da confermare, "OK" invia PASS_PRIORITY per PRIORITY e DECLINE negli
## altri casi; con `stringOptions` niente "OK" ma una rinuncia secondaria. Con una scelta da
## confermare, la rinuncia compare se `min` è 0 o se la conferma non è raggiungibile (meno
## opzioni del minimo). La rinuncia è DECLINE per i tipi noti al sito e NO per gli sconosciuti,
## come il sito. C'è quindi sempre un bottone attivo per rispondere (Review Focus 4).
## I tipi del tavolo arrivati qui malformati usano il loro formato, mai `orderedCards`:
## DECLARE_ATTACKERS {attackers: []}, DECLARE_BLOCKERS {blockers: {}}, PAY_MANA AUTO_PAY o DECLINE.

## Tipi di richiesta che il sito conosce (mappa API): la rinuncia è DECLINE; per gli altri NO.
const KNOWN_TYPES := ["PRIORITY", "YES_NO", "MULLIGAN", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS",
	"CHOOSE_TARGETS", "CHOOSE_CARDS", "CHOOSE_NUMBER", "CHOOSE_COLOR", "CHOOSE_TYPE",
	"CHOOSE_CARD_NAME", "CHOOSE_MODE", "CHOOSE_MANA", "CHOOSE_PILE", "CHOOSE_ABILITY",
	"ARRANGE_CARDS", "ASSIGN_DAMAGE", "DIVIDE_SHIELD", "ORDER_BLOCKERS", "ORDER_ATTACKERS",
	"ORDER_ABILITIES", "PAY_MANA"]
## Tipi del tavolo: niente scelta di carte qui, solo la risposta "vuota" nel loro formato.
const BOARD_TYPES := ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "PAY_MANA"]

var host: DecisionOverlays
var _p: PendingAction
var _strings: Array[String] = []
var _cards: Array = [] # [{id, name}]
var _modes: Array = [] # [{index, description}]
var _sel: Array = []
var _opt_btns: Array[Button] = []
var _toggles := {} # chiave -> Button
var _enabled := true


func setup(p: PendingAction, _st: GameState) -> bool:
	_p = p
	for v in p.string_options:
		if v != null:
			_strings.append(str(v))
	for o in DecisionOverlays.card_options(p):
		var id := Card.to_int(o.get("id"), -9999)
		if id != -9999:
			_cards.append({"id": id, "name": Card.to_str(o.get("name")) if o.get("name") != null else "#%d" % id})
	if p.raw.get("modeOptions") is Array:
		for o in p.raw["modeOptions"]:
			if o is Dictionary and Card.to_int(o.get("index"), -1) >= 0:
				_modes.append({"index": Card.to_int(o["index"]), "description": Card.to_str(o.get("description"))})
	add_theme_constant_override("separation", 8)
	if not _strings.is_empty():
		add_child(_flow_of(_strings.map(func(s: String) -> Array: return [s, s]), "string"))
	if p.type == "PRIORITY":
		var playable: Array = []
		for c in _cards:
			playable.append([tr("Play %s") % c["name"], c["id"]])
		if not playable.is_empty():
			add_child(_flow_of(playable, "play"))
	elif not _cards.is_empty() and not BOARD_TYPES.has(p.type):
		add_child(_flow_of(_cards.map(func(c: Dictionary) -> Array: return [c["name"], c["id"]]), "card"))
	elif not _modes.is_empty() and not BOARD_TYPES.has(p.type):
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 6)
		for m in _modes:
			var b := DecisionBar._option_button(m["description"] if m["description"] != "" else "#%d" % m["index"], true, false)
			var idx: int = m["index"]
			b.pressed.connect(func() -> void: toggle_mode(idx))
			col.add_child(b)
			_opt_btns.append(b)
			_toggles["m%d" % idx] = b
		add_child(col)
	return true


## [[etichetta, valore], …] → riga di bottoni.
func _flow_of(entries: Array, what: String) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	for e in entries:
		var b := DecisionBar._option_button(str(e[0]), what == "card", true)
		var val: Variant = e[1]
		match what:
			"string":
				b.pressed.connect(func() -> void: _send({"type": _p.type, "stringValue": str(val)}))
			"play":
				b.pressed.connect(func() -> void: _send(GameActions.play_card(int(val))))
			"card":
				b.pressed.connect(func() -> void: toggle_card(int(val)))
				_toggles["c%d" % int(val)] = b
		flow.add_child(b)
		_opt_btns.append(b)
	return flow


func _send(action: Dictionary) -> void:
	if _enabled:
		host.submit(self, action)


func _confirmable() -> bool:
	return _p.type != "PRIORITY" and not BOARD_TYPES.has(_p.type) \
		and (not _cards.is_empty() or not _modes.is_empty())


func _choices() -> int:
	return _cards.size() if not _cards.is_empty() else _modes.size()


## Rinuncia secondaria: DECLINE per i tipi noti, NO per gli sconosciuti.
func _escape() -> Dictionary:
	var act := GameActions.decline() if KNOWN_TYPES.has(_p.type) else GameActions.no()
	return {"label": tr("Decline") if act["type"] == "DECLINE" else tr("No"),
		"action": func() -> void: _send(act)}


func _max() -> int:
	var n := _cards.size() if not _cards.is_empty() else _modes.size()
	return _p.max_count if _p.max_count > 0 else n


func toggle_card(id: int) -> void:
	_toggle("c", id)


func toggle_mode(index: int) -> void:
	_toggle("m", index)


func _toggle(prefix: String, key: int) -> void:
	if not _toggles.has(prefix + str(key)):
		return
	if _sel.has(key):
		_sel.erase(key)
	elif _sel.size() < _max():
		_sel.append(key)
	elif _max() == 1:
		_sel = [key]
	for k in _toggles:
		(_toggles[k] as Button).set_pressed_no_signal(_sel.has(int(str(k).substr(1))))
	host.refresh()


func set_enabled(on: bool) -> void:
	_enabled = on
	for b in _opt_btns:
		if is_instance_valid(b):
			b.disabled = not on


func selection() -> Array:
	return _sel.duplicate()


func title() -> String:
	return tr("Decision")


## Bottoni e testo: una finestra media.
func preferred_width() -> float:
	return 640.0


func subtitle() -> String:
	var t := DecisionOverlays.with_source(_p.message, _p)
	return t if t != "" else tr("The game asks for a decision.")


func info() -> String:
	if _confirmable():
		return tr("%d selected") % _sel.size()
	if _p.type != "PRIORITY" and _strings.is_empty():
		return tr("This client can't handle this decision yet (%s).") % (_p.type if _p.type != "" else tr("no type"))
	return ""


func buttons() -> Array:
	match _p.type:
		"DECLARE_ATTACKERS":
			return [{"label": tr("No attack"), "primary": true,
				"action": func() -> void: _send(GameActions.declare_attackers([]))}]
		"DECLARE_BLOCKERS":
			return [{"label": tr("No blocks"), "primary": true,
				"action": func() -> void: _send(GameActions.declare_blockers({}))}]
		"PAY_MANA":
			return [{"label": tr("Don't Pay"), "action": func() -> void: _send(GameActions.decline())},
				{"label": tr("Auto Pay"), "primary": true,
					"action": func() -> void: _send(GameActions.auto_pay())}]
	if not _confirmable():
		if _p.type != "PRIORITY" and not _strings.is_empty():
			return [_escape()] # si risponde con uno dei valori; "OK" sarebbe ambiguo
		if _p.type != "PRIORITY" and not KNOWN_TYPES.has(_p.type):
			# Come il sito per le richieste sconosciute: Accept (YES) e Decline (NO). Un solo
			# DECLINE poteva essere respinto e lasciare la partita ferma.
			return [{"label": tr("Decline"), "action": func() -> void: _send(GameActions.no())},
				{"label": tr("Accept"), "primary": true, "action": func() -> void: _send(GameActions.yes())}]
		var act := GameActions.pass_priority() if _p.type == "PRIORITY" else GameActions.decline()
		return [{"label": tr("OK"), "primary": true, "action": func() -> void: _send(act)}]
	var out: Array = []
	var reachable := _choices() >= _p.min_count and _p.min_count <= _max()
	if _p.min_count == 0 or _p.raw.get("mandatory") == false or not reachable:
		out.append(_escape())
	var ids := _sel.duplicate()
	var act: Dictionary
	if _p.type == "CHOOSE_TARGETS" and not _cards.is_empty():
		act = GameActions.choose_targets(ids)
	else:
		act = GameActions.ordered_cards(_p.type, ids)
	var n := ids.size()
	out.append({"label": tr("CONFIRM"), "primary": true, "disabled": n < _p.min_count or n > _max(),
		"action": func() -> void: _send(act)})
	return out
