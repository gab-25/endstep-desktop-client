extends VBoxContainer
## Finestra generica: richiesta di tipo sconosciuto, o a cui mancano i campi che servono alla
## finestra dedicata (Review Focus 4). Mostra `message` e le opzioni disponibili:
## - `stringOptions`: un bottone per valore, invia {type, stringValue} col valore originale;
## - `cardOptions` (con id): si scelgono da `min` a `max` e "CONFERMA" invia CHOOSE_TARGETS
##   {targets} o {type, orderedCards}; per PRIORITY ogni carta è un "Gioca …" (PLAY_CARD);
## - `modeOptions` (senza carte): si scelgono e "CONFERMA" invia {type, orderedCards: indici}.
## Senza carte né modalità da confermare, "OK" invia PASS_PRIORITY per PRIORITY e DECLINE negli
## altri casi (con `stringOptions` niente "OK": si risponde con un valore); con una scelta da
## confermare, "Rinuncia" (DECLINE) se `min` è 0.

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
			playable.append(["Gioca %s" % c["name"], c["id"]])
		if not playable.is_empty():
			add_child(_flow_of(playable, "play"))
	elif not _cards.is_empty():
		add_child(_flow_of(_cards.map(func(c: Dictionary) -> Array: return [c["name"], c["id"]]), "card"))
	elif not _modes.is_empty():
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
	return _p.type != "PRIORITY" and (not _cards.is_empty() or not _modes.is_empty())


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
	return "Decisione"


func subtitle() -> String:
	var t := DecisionOverlays.with_source(_p.message, _p)
	return t if t != "" else "Il server chiede una decisione."


func info() -> String:
	if _confirmable():
		return "%d selezionat%s" % [_sel.size(), "a" if _sel.size() == 1 else "e"]
	if _p.type != "PRIORITY" and _strings.is_empty():
		return "Decisione non ancora gestita in questo client (%s)." % (_p.type if _p.type != "" else "senza tipo")
	return ""


func buttons() -> Array:
	if not _confirmable():
		if _p.type != "PRIORITY" and not _strings.is_empty():
			return [] # si risponde con uno dei valori: un "OK" che rinuncia sarebbe ambiguo
		var act := GameActions.pass_priority() if _p.type == "PRIORITY" else GameActions.decline()
		return [{"label": "OK", "primary": true, "action": func() -> void: _send(act)}]
	var out: Array = []
	if _p.min_count == 0 or _p.raw.get("mandatory") == false:
		out.append({"label": "Rinuncia", "action": func() -> void: _send(GameActions.decline())})
	var ids := _sel.duplicate()
	var act: Dictionary
	if _p.type == "CHOOSE_TARGETS" and not _cards.is_empty():
		act = GameActions.choose_targets(ids)
	else:
		act = GameActions.ordered_cards(_p.type, ids)
	var n := ids.size()
	out.append({"label": "CONFERMA", "primary": true, "disabled": n < _p.min_count or n > _max(),
		"action": func() -> void: _send(act)})
	return out
