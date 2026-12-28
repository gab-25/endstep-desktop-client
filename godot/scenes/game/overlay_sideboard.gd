extends VBoxContainer
## Sideboard tra le gare: richiesta CHOOSE_CARDS con `contextType: "sideboard"` e
## `sideboardState` (codice del sito, SideboardViewBody). `cardOptions` sono tutte le carte
## (mazzo e sideboard); il mazzo iniziale sono `submittedMainIds` se ci sono, altrimenti i primi
## `mainCount` indici (o `min`). `stockIds` sono le terre base di scorta: fuori dal mazzo non si
## elencano, si aggiungono coi bottoni ±. Un clic su una carta ne sposta una copia dall'altra parte.
## Invii: SIDEBOARD_SUBMIT {orderedCards: indici delle carte nel mazzo, crescenti}; "Mantieni il
## mazzo" = DECLINE (con conferma se ci sono modifiche); dopo l'invio (`self: "SUBMITTED"`) "Ritira"
## = SIDEBOARD_WITHDRAW. Timer da `deadlineMs`, corretto con `clock.serverNowMs`.

var host: DecisionOverlays
var _p: PendingAction
var _names: Array[String] = []
var _main := {} # indice -> true
var _initial := {}
var _stock := {}
var _min := 0
var _max := 0
var _submitted := false
var _sb: Dictionary = {}
var _confirm_discard := false
var _enabled := true
var _deadline := -1
var _server_now := 0
var _t0 := 0
var _last_secs := -1
var _game := 0
var _others := 1
var _main_flow: HFlowContainer
var _side_flow: HFlowContainer
var _stock_box: HFlowContainer
var _main_lbl: Label
var _side_lbl: Label


func setup(p: PendingAction, st: GameState) -> bool:
	_p = p
	var raw: Variant = p.raw.get("cardOptions")
	if not (raw is Array) or (raw as Array).is_empty():
		return false
	for o in raw:
		if not (o is Dictionary):
			return false
		_names.append(Card.to_str(o.get("name")) if o.get("name") != null else "?")
	_sb = p.raw["sideboardState"] if p.raw.get("sideboardState") is Dictionary else {}
	_submitted = str(_sb.get("self", "EDITING")) == "SUBMITTED"
	_min = p.min_count
	_max = p.max_count if p.raw.get("max") != null else _names.size()
	var n := _names.size()
	if _sb.get("stockIds") is Array:
		for v in _sb["stockIds"]:
			var i := Card.to_int(v, -1)
			if i >= 0 and i < n:
				_stock[i] = true
	if _sb.get("submittedMainIds") is Array and not (_sb["submittedMainIds"] as Array).is_empty():
		for v in _sb["submittedMainIds"]:
			var i := Card.to_int(v, -1)
			if i >= 0 and i < n:
				_main[i] = true
	else:
		var count := Card.to_int(_sb.get("mainCount"), _min) if _sb.get("mainCount") != null else _min
		for i in mini(count, n):
			_main[i] = true
	_initial = _main.duplicate()
	_read_clock(st)
	if st != null:
		_others = maxi(1, st.players.size() - 1)
	_game = _game_number(st)
	_build()
	return true


## Numero della gara che sta per iniziare (0 se non si sa).
static func _game_number(st: GameState) -> int:
	if st == null or not (st.raw.get("matchScore") is Dictionary):
		return 0
	var ms: Dictionary = st.raw["matchScore"]
	if ms.get("gamesPlayed") != null:
		return Card.to_int(ms["gamesPlayed"]) + 1
	if ms.get("player0Wins") != null and ms.get("player1Wins") != null:
		return Card.to_int(ms["player0Wins"]) + Card.to_int(ms["player1Wins"]) + 1
	return 0


func _read_clock(st: GameState) -> void:
	_deadline = Card.to_int(_sb.get("deadlineMs"), -1) if _sb.get("deadlineMs") != null else -1
	_server_now = int(Time.get_unix_time_from_system() * 1000.0)
	if st != null and st.raw.get("clock") is Dictionary and st.raw["clock"].get("serverNowMs") != null:
		_server_now = Card.to_int(st.raw["clock"]["serverNowMs"], _server_now)
	_t0 = Time.get_ticks_msec()


## Stessa sessione di sideboard: stessa gara e stesse carte (nomi nello stesso ordine).
func same_session(p: PendingAction, st: GameState) -> bool:
	var raw: Variant = p.raw.get("cardOptions")
	if not (raw is Array) or (raw as Array).size() != _names.size() or _game_number(st) != _game:
		return false
	for i in _names.size():
		var o: Variant = raw[i]
		if not (o is Dictionary) or (Card.to_str(o.get("name")) if o.get("name") != null else "?") != _names[i]:
			return false
	return true


## Richiesta nuova (o stato nuovo) della stessa sessione: si aggiornano stato dei giocatori,
## timer e rifiuto. Le modifiche in corso restano; dopo l'invio il mazzo è quello inviato.
func update(p: PendingAction, st: GameState) -> void:
	_p = p
	if p.raw.get("sideboardState") is Dictionary:
		_sb = p.raw["sideboardState"]
	var was := _submitted
	_submitted = str(_sb.get("self", "EDITING")) == "SUBMITTED"
	if _submitted and _sb.get("submittedMainIds") is Array:
		_main = {}
		for v in _sb["submittedMainIds"]:
			var i := Card.to_int(v, -1)
			if i >= 0 and i < _names.size():
				_main[i] = true
	_confirm_discard = false
	_read_clock(st)
	if _submitted != was or _submitted:
		_rebuild()


func _build() -> void:
	add_theme_constant_override("separation", 10)
	var lanes := HBoxContainer.new()
	lanes.add_theme_constant_override("separation", 14)
	add_child(lanes)
	var a := _lane(tr("Main deck"))
	_main_lbl = a[0]
	_main_flow = a[1]
	lanes.add_child(a[2])
	var b := _lane(tr("Sideboard"))
	_side_lbl = b[0]
	_side_flow = b[1]
	lanes.add_child(b[2])
	if not _stock.is_empty():
		_stock_box = HFlowContainer.new()
		_stock_box.add_theme_constant_override("h_separation", 14)
		add_child(_stock_box)
	_rebuild()


## [etichetta, flow, pannello]
func _lane(_title: String) -> Array:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.03)
	sb.border_color = Color(1, 1, 1, 0.18)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	panel.add_child(col)
	var lbl := DecisionOverlays._label(12, DecisionOverlays.DIM)
	col.add_child(lbl)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 300
	col.add_child(scroll)
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	scroll.add_child(flow)
	return [lbl, flow, panel]


## Gruppi per nome: [{name, indices}] nell'ordine della prima comparsa.
func _groups(in_main: bool) -> Array:
	var order: Array = []
	var by := {}
	for i in _names.size():
		if _main.has(i) != in_main or (not in_main and _stock.has(i)):
			continue
		var nm := _names[i]
		if not by.has(nm):
			by[nm] = []
			order.append(nm)
		by[nm].append(i)
	var out: Array = []
	for nm in order:
		out.append({"name": nm, "indices": by[nm]})
	return out


func _rebuild() -> void:
	for f in [_main_flow, _side_flow]:
		for c in f.get_children():
			c.visible = false
			c.queue_free()
	for side in [true, false]:
		var flow := _main_flow if side else _side_flow
		for g in _groups(side):
			var idx: Array = g["indices"]
			var moved_in := 0
			var moved_out := 0
			for i in _names.size():
				if _names[i] != g["name"]:
					continue
				if _main.has(i) and not _initial.has(i):
					moved_in += 1
				elif not _main.has(i) and _initial.has(i):
					moved_out += 1
			var text := "%d %s" % [idx.size(), g["name"]]
			if side and moved_in > 0:
				text += " ↑"
			elif not side and moved_out > 0:
				text += " ↓"
			var b := DecisionBar._option_button(text, false, true)
			if side and moved_in > 0:
				b.add_theme_color_override("font_color", DecisionOverlays.GREEN)
			elif not side and moved_out > 0:
				b.add_theme_color_override("font_color", DecisionOverlays.RED)
			b.disabled = _submitted or not _enabled
			var last: int = idx[idx.size() - 1]
			b.pressed.connect(func() -> void: swap(last))
			flow.add_child(b)
	_main_lbl.text = tr("MAIN DECK · %d") % _main.size()
	_side_lbl.text = tr("SIDEBOARD · %d") % side_count()
	if _stock_box != null:
		for c in _stock_box.get_children():
			c.visible = false
			c.queue_free()
		var stock_names: Array = []
		for i in _stock:
			if not stock_names.has(_names[i]):
				stock_names.append(_names[i])
		for nm in stock_names:
			var ids: Array = []
			for i in _stock:
				if _names[i] == nm:
					ids.append(i)
			ids.sort()
			var inside := ids.filter(func(i: int) -> bool: return _main.has(i))
			var outside := ids.filter(func(i: int) -> bool: return not _main.has(i))
			var row := HBoxContainer.new()
			var l := DecisionOverlays._label(13, DecisionOverlays.INK)
			l.text = tr("%s: %d (%d spare)") % [nm, inside.size(), outside.size()]
			var minus := DecisionBar._round_button("−")
			minus.disabled = inside.is_empty() or _submitted or not _enabled
			if not inside.is_empty():
				var i_out: int = inside[inside.size() - 1]
				minus.pressed.connect(func() -> void: swap(i_out))
			var plus := DecisionBar._round_button("+")
			plus.disabled = outside.is_empty() or _submitted or not _enabled
			if not outside.is_empty():
				var i_in: int = outside[0]
				plus.pressed.connect(func() -> void: swap(i_in))
			row.add_child(l)
			row.add_child(minus)
			row.add_child(plus)
			_stock_box.add_child(row)


# --- API ----------------------------------------------------------------------------------------

func main_indices() -> Array:
	var out: Array = _main.keys()
	out.sort()
	return out


func side_indices() -> Array:
	var out: Array = []
	for i in _names.size():
		if not _main.has(i) and not _stock.has(i):
			out.append(i)
	return out


func side_count() -> int:
	return side_indices().size()


## Sposta la carta `index` dall'altra parte (mazzo ↔ sideboard). Dopo l'invio non cambia nulla.
func swap(index: int) -> void:
	if _submitted or not _enabled or index < 0 or index >= _names.size():
		return
	if _main.has(index):
		_main.erase(index)
	else:
		_main[index] = true
	_confirm_discard = false
	_rebuild()
	host.show_note("")
	host.refresh()


func set_enabled(on: bool) -> void:
	_enabled = on
	_rebuild()


func changed() -> bool:
	if _main.size() != _initial.size():
		return true
	for i in _main:
		if not _initial.has(i):
			return true
	return false


func remaining_secs() -> float:
	if _deadline < 0:
		return -1.0
	var now := _server_now + (Time.get_ticks_msec() - _t0)
	return maxf(0.0, (_deadline - now) / 1000.0)


func _process(_d: float) -> void:
	if _deadline < 0:
		return
	var s := int(remaining_secs())
	if s != _last_secs:
		_last_secs = s
		host.refresh()


func problem() -> String:
	var h := _main.size()
	if h < _min:
		return tr_n("Your main deck is %d card short of the minimum (%d of %d): move cards in from the sideboard.",
			"Your main deck is %d cards short of the minimum (%d of %d): move cards in from the sideboard.",
			_min - h) % [_min - h, h, _min]
	if h > _max:
		return tr_n("Your main deck is %d card over the maximum (%d of %d): move cards to the sideboard.",
			"Your main deck is %d cards over the maximum (%d of %d): move cards to the sideboard.",
			h - _max) % [h - _max, h, _max]
	return ""


func initial_note() -> String:
	return Card.to_str(_sb.get("rejection")) if _sb.get("rejection") != null else ""


func title() -> String:
	if str(_sb.get("mode", "")) == "COMMANDER_SWAP":
		return tr("Choose commanders")
	return tr("Sideboard · game %d") % _game if _game > 0 else tr("Sideboard")


func subtitle() -> String:
	if _submitted:
		return tr("Submitted. Waiting for the other players.") if _others > 1 \
			else tr("Submitted. Waiting for your opponent.")
	return tr("Click a card to move it between your main deck and sideboard, then submit.")


func info() -> String:
	var parts: Array[String] = []
	var rng := ("%d" % _min) if _min == _max else ("%d–%d" % [_min, _max])
	parts.append(tr("Main deck %d / %s") % [_main.size(), rng])
	parts.append(tr("Sideboard %d") % side_count())
	var opp := str(_sb.get("opponent", "EDITING"))
	if _others > 1:
		parts.append(tr("Other players ready") if opp == "SUBMITTED" else tr("Other players editing…"))
	else:
		parts.append(tr("Opponent ready") if opp == "SUBMITTED" else tr("Opponent editing…"))
	if _deadline >= 0:
		var s := int(remaining_secs())
		parts.append(tr("Timer %d:%02d") % [s / 60, s % 60])
	return " · ".join(parts)


func buttons() -> Array:
	if _submitted:
		return [{"label": tr("Withdraw"), "primary": true,
			"action": func() -> void: host.submit(self, GameActions.sideboard_withdraw())}]
	if _confirm_discard:
		return [
			{"label": tr("Back"), "action": func() -> void:
				_confirm_discard = false
				host.refresh()},
			{"label": tr("Discard changes"), "primary": true,
				"action": func() -> void: host.submit(self, GameActions.decline())},
		]
	return [
		{"label": tr("Keep as is"), "action": _keep_current},
		{"label": tr("SUBMIT DECK"), "primary": true, "action": _confirm},
	]


func _keep_current() -> void:
	if changed():
		_confirm_discard = true
		host.show_note(tr("Discard your changes? Your deck goes back to the registered one."))
		host.refresh()
		return
	host.submit(self, GameActions.decline())


func _confirm() -> void:
	var why := problem()
	if why != "":
		host.show_note(why)
		return
	host.submit(self, GameActions.sideboard_submit(main_indices()))
