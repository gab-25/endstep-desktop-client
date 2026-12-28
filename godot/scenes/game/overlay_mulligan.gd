extends VBoxContainer
## MULLIGAN: la mano grande e i bottoni del server. Come il sito: `stringOptions[0]` tiene
## (KEEP_HAND), `[1]` fa mulligan (MULLIGAN), `[2]` se c'è è un mulligan speciale
## (MULLIGAN_SPECIAL con quel valore). Senza opzioni: "Keep" e "Mulligan".

const CARD_SIZE := Vector2(140, 196)

var host: DecisionOverlays
var _p: PendingAction
var _keep := "Keep"
var _mull := "Mulligan"
var _special := ""
var _count := 0


func setup(p: PendingAction, st: GameState) -> bool:
	_p = p
	var opts: Array = []
	for o in p.string_options:
		if o != null:
			opts.append(str(o))
	if opts.size() >= 2:
		_keep = opts[0]
		_mull = opts[1]
	if opts.size() >= 3:
		_special = opts[2]
	add_theme_constant_override("separation", 10)
	var row := HFlowContainer.new()
	row.alignment = FlowContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 12)
	add_child(row)
	var names: Array = []
	for c in _hand(st):
		row.add_child(host.card_view(c, CARD_SIZE))
		names.append(c.name)
		_count += 1
	host.request_images(names)
	return true


func _hand(st: GameState) -> Array[Card]:
	var out: Array[Card] = []
	if st == null:
		return out
	var seat := host.local_seat
	if seat >= 0 and seat < st.players.size():
		return st.players[seat].hand
	for pl in st.players: # senza posto: la prima mano visibile
		if not pl.hand.is_empty() and not pl.hand[0].is_hidden():
			return pl.hand
	return out


func card_count() -> int:
	return _count


func title() -> String:
	return "Mulligan"


func subtitle() -> String:
	return _p.message if _p.message != "" else "Tieni questa mano o fai mulligan?"


func info() -> String:
	return ""


## "Keep 7" → "TIENI 7"; le altre etichette restano come le manda il server.
static func keep_label(v: String) -> String:
	if v == "Keep":
		return "TIENI"
	if v.begins_with("Keep "):
		return "TIENI " + v.substr(5)
	return v


func buttons() -> Array:
	var out: Array = []
	if _special != "":
		var s := _special
		out.append({"label": s, "action": func() -> void: host.submit(self, GameActions.mulligan_special(s))})
	out.append({"label": _mull, "action": func() -> void: host.submit(self, GameActions.mulligan())})
	out.append({"label": keep_label(_keep), "primary": true,
		"action": func() -> void: host.submit(self, GameActions.keep_hand())})
	return out
