class_name DecisionController
extends Node
## Decisioni del giocatore locale. Sceglie per ogni richiesta la famiglia:
## - "board": PRIORITY, PAY_MANA, DECLARE_ATTACKERS, DECLARE_BLOCKERS e CHOOSE_TARGETS con tutte
##   le opzioni sul campo, sulla pila o giocatori. Si sceglie sul tavolo (carte evidenziate, frecce)
##   e la DecisionBar mostra messaggio e bottoni;
## - "bar": i tipi che DecisionBar.show_prompt accetta (Task 13);
## - "overlay": il resto (mulligan, scelte da zone nascoste, scry, ordini, danno, sideboard,
##   richieste sconosciute), nelle finestre di DecisionOverlays sopra il tavolo.
##
## Tasti (sezione `keys` di Settings, es. "Space", "C", "Ctrl+Z", "F3"):
## - pass (Spazio): preme il bottone principale (passa, conferma, attacca…);
## - undo (Ctrl+Z): UNDO, solo se la richiesta ha `canUndo`;
## - A (fisso): durante la dichiarazione degli attaccanti seleziona tutte le creature;
## - passaggi automatici locali, `auto_pass_until` (lo stesso tasto li spegne). Finché valgono,
##   ogni PRIORITY riceve subito PASS_PRIORITY; le altre richieste si mostrano normalmente:
##   - pass_until_combat (C) "combat": fino al combattimento del tuo turno;
##   - pass_until_end_turn (E) "end_turn": fino alla sottofase finale (o al turno successivo);
##   - pass_until_my_turn (T) "my_turn": fino all'inizio del tuo prossimo turno;
##   - pass_until_before_my_turn (B) "before_my_turn": fino alla sottofase finale del turno
##     dell'avversario, prima del tuo;
##   - pass_until_action (R) "action": finché l'avversario non mette qualcosa in pila, o fino alla
##     sottofase finale;
##   I tre modi del sito (E, B, R) hanno anche i bottoni del riquadro Auto-pass del tavolo
##   (AutoPassPanel): stesso giro, un clic sul modo attivo lo spegne. Tasti e bottoni valgono per il
##   giocatore dal vivo anche senza una richiesta in corso (si armano per le prossime priorità);
## - cessioni locali (niente invio al server):
##   - yield_to_stack (F3): passa finché la pila non è vuota e in cima non c'è un tuo oggetto;
##     vale per una sola pila, si spegne quando la pila si svuota;
##   - yield_turn (F4): passa ogni priorità fino alla fine del turno in corso;
##   - yield_always (F6): come F3 ma resta attivo finché non lo si spegne;
## - HOLD (Ctrl+Shift, o il bottone del riquadro), come "Hold priority" del sito: le carte giocate
##   mandano `autoPassAfter: false` (si tiene la priorità dopo aver lanciato; anche tenendo Ctrl
##   durante il clic, come il sito), le cessioni sulla pila (F3, F6) sono in pausa e al server va
##   SET_AUTO_YIELDS nel formato del sito (`autoYieldsDisabled`, `alwaysOrderGraveyard`). Lo stato
##   resta in Settings (`gameplay.hold_priority`, il sito lo tiene nel browser);
## - tasti 1…9: premono l'opzione con quel numero (sì/no, scelte, modi, mulligan), non mentre si
##   scrive (chat o nome di carta); dopo l'invio i bottoni sono spenti, quindi niente doppioni.
##
## Stop di fase: dal vivo invia MatchService.set_phase_stops con `gameplay.stops_my_turn` e
## `gameplay.stops_opp_turn` di Settings al primo stato e a ogni GAME_STARTED di una gara nuova
## (PhaseStopsPolicy: il gameId resta lo stesso in tutte le gare di un Bo3). Un clic su un'icona
## della scala delle fasi (Table.phase_stops_set: chiavi e nuovo stato tuo/avversario) aggiorna le
## due liste, le salva in Settings e invia una volta SET_PHASE_STOPS (senza promptVersion).
## Spettatori e replay: scala in sola lettura, senza puntini.
##
## Priorità: il bottone principale è NEXT, con sotto dove porta il passaggio (`next_hint`, dalla
## fase successiva del turno, non dagli stop). Niente ▶▶ (il sito non lo ha): la cessione del
## turno resta su F4, citato nel suggerimento di NEXT.

const DECISION_BAR := preload("res://scenes/game/decision_bar.tscn")
const BOARD_TYPES := ["PRIORITY", "PAY_MANA", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "CHOOSE_TARGETS"]
const END_STEPS := ["END_OF_TURN", "END_STEP"]
const COMBAT_STEPS := ["COMBAT_BEGIN", "BEGIN_COMBAT", "COMBAT_DECLARE_ATTACKERS", "DECLARE_ATTACKERS"]
const DEFAULT_STOPS_MY := ["MAIN1", "DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "MAIN2", "END_STEP"]
const DEFAULT_STOPS_OPP := ["DECLARE_ATTACKERS", "DECLARE_BLOCKERS", "END_STEP"]
const AUTO_KEYS := {
	"pass_until_combat": "combat", "pass_until_end_turn": "end_turn",
	"pass_until_my_turn": "my_turn", "pass_until_before_my_turn": "before_my_turn",
	"pass_until_action": "action",
}
## Testi del passaggio automatico (si traducono con tr() quando si usano).
const AUTO_LABELS := {
	"combat": "until combat", "end_turn": "until end of turn",
	"my_turn": "until your next turn", "before_my_turn": "until the end of your opponent's turn",
	"action": "until an opponent acts",
}
const RED := Color("#ff6a5a")
const BLUE := Color("#5fb4ff")

## Iniettabile (test); di default l'autoload Settings.
var settings: Node = null
## Finestre sopra il tavolo; le crea `bind`.
var overlays: DecisionOverlays = null
var feed: GameFeed = null
var table: Table = null
## Passaggio automatico locale in corso: "" oppure una chiave di AUTO_LABELS.
var auto_pass_until := ""
var yield_stack := false
var yield_turn := false
var yield_always := false
## HOLD acceso (priorità tenuta dopo il lancio, cessioni sulla pila in pausa).
var hold := false

var _bar: DecisionBar
var _menu: AbilityMenu
var _arrows: Arrows
var _prompt: PendingAction = null
var _family := ""
var _sent := false
var _note := ""
var _attackers: Array = []
var _attack_to: Dictionary = {} # id attaccante -> index del difensore in modeOptions (più difensori)
var _defender_idx := 0 # difensore corrente per i nuovi attaccanti
var _confirm_empty := false
var _blocks: Dictionary = {} # id bloccante -> [id attaccante, …]
var _pending_blocker := -1
var _dragging := -1
var _targets: Array = []
var _auto_start := {}
var _yield_turn_number := -1
var _yield_stack_seen := false # F3: la pila è stata vista non vuota da quando è attivo
var _stops := PhaseStopsPolicy.new()
var _local_stops: Dictionary = {} # "stops_my_turn"/"stops_opp_turn" -> Array, se Settings manca
var _auto_sending := false
var _last_auto := false # l'ultima azione inviata era un passaggio automatico


func _ready() -> void:
	if settings == null:
		settings = get_node_or_null("/root/Settings")


func bind(f: GameFeed, t: Table) -> void:
	if feed != null:
		for pair in [[feed.prompt_changed, _on_prompt], [feed.state_changed, _on_state],
				[feed.action_rejected, _on_rejected], [feed.game_over, _on_game_over],
				[feed.connection_changed, _on_connection], [feed.event_received, _on_feed_event]]:
			if (pair[0] as Signal).is_connected(pair[1]):
				(pair[0] as Signal).disconnect(pair[1])
	if table != null and table != t:
		for pair in [[table.card_clicked, _on_card_clicked], [table.card_drag_started, _on_drag_started],
				[table.player_clicked, _on_player_clicked], [table.phase_stops_set, _on_stops_set],
				[table.auto_pass_panel().mode_pressed, toggle_auto_pass],
				[table.auto_pass_panel().hold_pressed, toggle_hold]]:
			if (pair[0] as Signal).is_connected(pair[1]):
				(pair[0] as Signal).disconnect(pair[1])
		_free_ui()
	feed = f
	_stops.reset()
	if table != t:
		table = t
		table.card_clicked.connect(_on_card_clicked)
		table.card_drag_started.connect(_on_drag_started)
		table.player_clicked.connect(_on_player_clicked)
		table.phase_stops_set.connect(_on_stops_set)
		table.auto_pass_panel().mode_pressed.connect(toggle_auto_pass)
		table.auto_pass_panel().hold_pressed.connect(toggle_hold)
		_bar = DECISION_BAR.instantiate()
		_bar.send = _send
		table.decision_anchor().add_child(_bar)
		_menu = AbilityMenu.new()
		_menu.chosen.connect(_on_ability_chosen)
		table.overlay_layer().add_child(_menu)
		_arrows = Arrows.new()
		_arrows.table = table
		table.overlay_layer().add_child(_arrows)
		overlays = DecisionOverlays.new()
		overlays.send = _send
		overlays.catalog = table.catalog
		table.overlay_layer().add_child(overlays)
	if overlays != null:
		overlays.local_seat = f.local_seat
	feed.prompt_changed.connect(_on_prompt)
	feed.state_changed.connect(_on_state)
	feed.action_rejected.connect(_on_rejected)
	feed.game_over.connect(_on_game_over)
	feed.connection_changed.connect(_on_connection)
	feed.event_received.connect(_on_feed_event)
	hold = _setting("gameplay", "hold_priority", false) == true
	_show_stops()
	if feed.state != null:
		_on_state(feed.state)
	_on_prompt(feed.prompt)


func _free_ui() -> void:
	for n in [_bar, _menu, _arrows, overlays]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_bar = null
	_menu = null
	_arrows = null
	overlays = null


# --- accesso per test e altre scene -------------------------------------------------------------

func decision_bar() -> DecisionBar:
	return _bar


func ability_menu() -> AbilityMenu:
	return _menu


func attack_selection() -> Array:
	return _attackers.duplicate()


## id bloccante -> [id attaccante, …]
func block_map() -> Dictionary:
	return _blocks.duplicate(true)


func target_selection() -> Array:
	return _targets.duplicate()


## Frecce mostrate: [{from, to_id, to_seat, color}]
func arrows() -> Array:
	return _arrows.items.duplicate() if _arrows != null else []


## [inizio, fine] globali della freccia `i` (vedi arrows()).
func arrow_endpoints(i: int) -> Array:
	if _arrows == null or i < 0 or i >= _arrows.items.size():
		return []
	return _arrows.endpoints(_arrows.items[i])


## "board", "bar" o "overlay".
func family(p: PendingAction) -> String:
	if p == null:
		return ""
	if BOARD_TYPES.has(p.type) and _all_options_have_ids(p) \
			and (p.type != "CHOOSE_TARGETS" or _targets_on_board(p)):
		return "board"
	if _bar != null and _bar.accepts(p):
		return "bar"
	return "overlay"


# --- flusso -------------------------------------------------------------------------------------

func _active() -> bool:
	return feed != null and _prompt != null and feed.local_seat >= 0 and not feed.is_replay


## Giocatore dal vivo (non spettatore né replay), con o senza una richiesta in corso.
func _live_player() -> bool:
	return feed != null and feed.local_seat >= 0 and not feed.is_replay \
		and not (feed.get("spectating") == true)


## Il client aspetta una decisione del giocatore locale (richiesta mostrata, risposta non inviata).
func awaiting_decision() -> bool:
	return _active() and not _sent and feed.can_act


func _process(_delta: float) -> void:
	_sync_controls()


## Riquadro Auto-pass (visibile solo dal vivo, modo e HOLD correnti) e "YOUR MOVE" del tavolo.
func _sync_controls() -> void:
	if table == null or not is_instance_valid(table):
		return
	var ap := table.auto_pass_panel()
	var live := _live_player() and table.phase_ladder().visible
	if ap.visible != live:
		ap.visible = live
	if live:
		var keys := {}
		for m in AutoPassPanel.MODES:
			keys[m[2]] = _key_spec(m[2])
		ap.set_keys(keys)
		ap.set_state(auto_pass_until, hold)
	table.set_your_move(awaiting_decision())


func _on_state(st: GameState) -> void:
	if st == null:
		return
	_send_phase_stops(st)
	_show_stops()
	# Stato nuovo con la stessa richiesta (stesso tipo e promptVersion, nessun prompt_changed):
	# si tengono le scelte in corso e si aggiornano solo i dati della richiesta.
	var p := feed.prompt
	if p != null and _prompt != null and p != _prompt and p.type == _prompt.type \
			and p.prompt_version == _prompt.prompt_version:
		_prompt = p
	if _active() and _family == "board" and _prompt == feed.prompt:
		_render()
	elif _active() and _prompt == feed.prompt and _overlay_shown():
		overlays.update_prompt(_prompt, st)


func _on_prompt(p: PendingAction) -> void:
	# Stessa richiesta (tipo e promptVersion uguali): si tengono scelte e stato dell'invio.
	if p != null and _prompt != null and p.type == _prompt.type \
			and p.prompt_version == _prompt.prompt_version and _active():
		_prompt = p
		if _sent and feed.can_act and feed.prompt_reopened:
			# Risposta persa con la connessione (MatchService riapre la stessa richiesta): la
			# richiesta torna attiva, niente reinvio automatico.
			_sent = false
			_last_auto = false
			if _overlay_shown():
				overlays.set_enabled(true)
				overlays.restore()
			elif _bar != null and _family == "bar":
				_bar.set_enabled(true)
		if _family == "board":
			_render()
		return
	_prompt = p
	_sent = false
	_note = ""
	_attackers = []
	_attack_to = {}
	var defs := _defenders(p)
	_defender_idx = Card.to_int(defs[0].get("index"), 0) if not defs.is_empty() else 0
	_blocks = {}
	_targets = []
	_pending_blocker = -1
	_dragging = -1
	_confirm_empty = false
	if _menu != null:
		_menu.visible = false
	if not _active():
		_family = ""
		_clear_board()
		if _bar != null:
			_bar.clear()
		_clear_overlays()
		return
	if p.type == "PRIORITY" and feed.can_act and _should_auto_pass():
		_family = "board"
		_clear_board()
		_clear_overlays()
		_send_auto(GameActions.pass_priority())
		return
	_family = family(p)
	if _family != "overlay":
		_clear_overlays()
	match _family:
		"board":
			_render()
		"bar":
			_clear_board()
			if not _bar.show_prompt(p):
				_family = "overlay"
				_show_fallback(p)
		_:
			_clear_board()
			_show_fallback(p)


## Richiesta per le finestre sopra il tavolo; quelle sconosciute o con campi mancanti finiscono
## nella finestra generica (message, opzioni, "OK" che passa o rinuncia).
func _show_fallback(p: PendingAction) -> void:
	if _bar != null:
		_bar.clear()
	if overlays == null or not is_instance_valid(overlays):
		return
	overlays.local_seat = feed.local_seat
	overlays.show_prompt(p, feed.state)
	overlays.set_enabled(not _sent)


func _on_game_over(_info: Dictionary) -> void:
	_clear_overlays()


func _on_connection(status: String) -> void:
	if status == "ended":
		_clear_overlays()


func _clear_overlays() -> void:
	if overlays != null and is_instance_valid(overlays):
		overlays.clear()


func _overlay_shown() -> bool:
	return _family == "overlay" and overlays != null and is_instance_valid(overlays) \
		and overlays.is_open()


func _on_rejected(msg: String) -> void:
	if not _active():
		return
	_sent = false
	# Passaggio automatico respinto perché il socket di partita ha perso il diritto di agire: non è
	# una scelta dell'utente. Gli automatismi restano, nessun messaggio; la richiesta torna attiva.
	if _last_auto and msg == tr(MatchService.MSG_RETRY_ON_MAIN):
		_last_auto = false
		_note = ""
		if _family == "board":
			_render()
		return
	_note = msg
	# Niente passaggi a raffica dopo un rifiuto.
	auto_pass_until = ""
	yield_stack = false
	yield_turn = false
	yield_always = false
	if _family == "board":
		_render()
	elif _overlay_shown():
		overlays.set_enabled(true)
		overlays.show_note(msg)
		overlays.restore()
	elif _bar != null:
		_bar.set_enabled(true)
		_bar.show_note(msg)


## Invio di un passaggio automatico (auto-pass, cessioni): come _send, ma segnato come tale.
func _send_auto(action: Dictionary) -> bool:
	_auto_sending = true
	var ok := _send(action)
	_auto_sending = false
	return ok


func _send(action: Dictionary) -> bool:
	if _sent or feed == null:
		return false
	var ok := feed.send_action(action)
	if not ok:
		_note = tr("Connecting, try again")
		if _family == "board":
			_render()
		elif _overlay_shown():
			overlays.show_note(_note)
		elif _bar != null:
			_bar.show_note(_note)
		return false
	if ok:
		_sent = true
		_last_auto = _auto_sending
		_note = ""
		_pending_blocker = -1
		if _menu != null:
			_menu.visible = false
		if _family == "board":
			_render()
		elif _overlay_shown():
			overlays.set_enabled(false)
		elif _bar != null:
			_bar.set_enabled(false)
	return ok


func _clear_board() -> void:
	if table != null:
		table.set_decision_highlights({})
		table.set_player_highlights({})
	if _arrows != null:
		_arrows.set_items([])
		_arrows.drag_from = -1


# --- opzioni ------------------------------------------------------------------------------------

func _options(p: PendingAction = _prompt) -> Array:
	var out: Array = []
	if p != null and p.raw.get("cardOptions") is Array:
		for o in p.raw["cardOptions"]:
			if o is Dictionary:
				out.append(o)
	return out


func _option(id: int) -> Dictionary:
	for o in _options():
		if not _is_player_option(o) and _has_id(o) and Card.to_int(o.get("id"), -1) == id:
			return o
	return {}


## Id delle opzioni carta (senza giocatori né opzioni senza id valido).
func _option_ids() -> Array:
	var out: Array = []
	for o in _options():
		if not _is_player_option(o) and _has_id(o):
			out.append(Card.to_int(o.get("id"), -1))
	return out


## Un'opzione senza `id` (o con id negativo) non si può mandare al server dal tavolo.
static func _has_id(o: Dictionary) -> bool:
	return o.has("id") and Card.to_int(o["id"], -1) >= 0


func _all_options_have_ids(p: PendingAction) -> bool:
	for o in _options(p):
		if not _has_id(o):
			return false
	return true


static func _is_player_option(o: Dictionary) -> bool:
	var types: Variant = o.get("types")
	return o.has("playerIndex") or str(o.get("zone", "")) in ["Player", "Defender"] \
		or (types is Array and (types as Array).has("Player"))


## Posto del giocatore indicato da un'opzione, -1 se non si capisce.
func _player_seat(o: Dictionary) -> int:
	var st := feed.state if feed != null else null
	if o.has("playerIndex"):
		return Card.to_int(o["playerIndex"], -1)
	if st == null:
		return -1
	var nm := Card.to_str(o.get("name")).trim_suffix(" (defender)")
	for i in st.players.size():
		var p: PlayerState = st.players[i]
		if p.name != "" and p.name == nm:
			return i
		if o.has("playerId") and Card.to_str(o["playerId"]) == p.id:
			return i
	return -1


## Id delle carte sul campo (anche attaccate) e degli oggetti in pila.
func _board_ids() -> Dictionary:
	var ids := {}
	var st := feed.state if feed != null else null
	if st == null:
		return ids
	for p in st.players:
		for c in p.battlefield:
			ids[c.id] = true
			var a: Variant = c.raw.get("attachedCards")
			if a is Array:
				for e in a:
					if e is Dictionary and e.has("id"):
						ids[Card.to_int(e["id"])] = true
	var stack: Variant = st.raw.get("stack")
	if stack is Array:
		for e in stack:
			if e is Dictionary:
				var src: Variant = e.get("sourceCard")
				if src is Dictionary and src.has("id"):
					ids[Card.to_int(src["id"])] = true
				elif e.has("id"):
					ids[Card.to_int(e["id"])] = true
	return ids


func _targets_on_board(p: PendingAction) -> bool:
	var opts := _options(p)
	if opts.is_empty():
		return false
	var ids := _board_ids()
	for o in opts:
		if _is_player_option(o):
			if _player_seat(o) < 0:
				return false
		elif not ids.has(Card.to_int(o.get("id"), -1)):
			return false
	return true


func _attacking_ids() -> Array:
	var out: Array = []
	var st := feed.state if feed != null else null
	if st == null:
		return out
	for i in st.players.size():
		if i == feed.local_seat:
			continue
		for c in st.players[i].battlefield:
			if c.raw.get("isAttacking") == true:
				out.append(c.id)
	return out


func _local_player_id() -> String:
	var st := feed.state if feed != null else null
	if st == null or feed.local_seat < 0 or feed.local_seat >= st.players.size():
		return ""
	return st.players[feed.local_seat].id


## Difensore quando la richiesta non elenca i difensori (uno solo possibile): l'avversario.
func _defender_seat() -> int:
	return table.default_defender(feed.local_seat if feed != null else -1) if table != null else -1


## Difensori possibili di DECLARE_ATTACKERS: `modeOptions` [{index, description, cardId?}] quando
## sono più di uno (come il sito). Giocatori: description "<nome> (Player)"; planeswalker e
## battaglie: cardId. Con un solo difensore la richiesta non serve sceglierlo.
func _defenders(p: PendingAction = _prompt) -> Array:
	if p == null or p.type != "DECLARE_ATTACKERS" or not (p.raw.get("modeOptions") is Array):
		return []
	var out: Array = []
	for o in p.raw["modeOptions"]:
		if o is Dictionary:
			out.append(o)
	return out if out.size() > 1 else []


func _defender_option(index: int) -> Dictionary:
	for o in _defenders():
		if Card.to_int(o.get("index"), -1) == index:
			return o
	return {}


## Posto del giocatore difensore, -1 se il difensore è una carta o non si riconosce.
func _defender_option_seat(o: Dictionary) -> int:
	if o.is_empty() or o.get("cardId") != null:
		return -1
	var nm := Card.to_str(o.get("description")).trim_suffix(" (Player)").strip_edges()
	var st := feed.state if feed != null else null
	if st != null:
		for i in st.players.size():
			if st.players[i].name == nm:
				return i
	return -1


func _defender_index_for_seat(seat: int) -> int:
	for o in _defenders():
		if _defender_option_seat(o) == seat:
			return Card.to_int(o.get("index"), -1)
	return -1


func _defender_index_for_card(id: int) -> int:
	for o in _defenders():
		if o.get("cardId") != null and Card.to_int(o["cardId"], -2) == id:
			return Card.to_int(o.get("index"), -1)
	return -1


## Freccia verso il difensore di un attaccante: {to_id, to_seat}. Con un solo difensore in
## `modeOptions` la freccia va a quello (la risposta resta senza `blockers`).
func _attack_arrow_end(attacker: int) -> Dictionary:
	if _defenders().is_empty():
		var only: Variant = _prompt.raw.get("modeOptions") if _prompt != null else null
		if only is Array and (only as Array).size() == 1 and only[0] is Dictionary:
			var o: Dictionary = only[0]
			if o.get("cardId") != null:
				return {"to_id": Card.to_int(o["cardId"], -1), "to_seat": -1}
			var one := _defender_option_seat(o)
			if one >= 0:
				return {"to_id": -1, "to_seat": one}
		return {"to_id": -1, "to_seat": _defender_seat()}
	var o := _defender_option(Card.to_int(_attack_to.get(attacker, _defender_idx), -1))
	if o.get("cardId") != null:
		return {"to_id": Card.to_int(o["cardId"], -1), "to_seat": -1}
	var seat := _defender_option_seat(o)
	return {"to_id": -1, "to_seat": seat if seat >= 0 else _defender_seat()}


# --- disegno della decisione --------------------------------------------------------------------

func _render() -> void:
	if not _active() or _bar == null:
		return
	var hl := {}
	var players := {}
	var arrows: Array = []
	var msg := ""
	var sub := ""
	var buttons: Array = []
	match _prompt.type:
		"PRIORITY":
			# Dopo l'invio (anche automatico) niente evidenziazioni: "" copre anche quelle di base.
			for id in _option_ids():
				hl[id] = "" if _sent else "playable"
			var has_stack: bool = feed.state != null and not feed.state.stack.is_empty()
			msg = tr("Respond to the stack") if has_stack else tr("You have priority")
			sub = tr("Click a highlighted card to play it, Space to pass.")
			if _prompt.raw.get("canUndo") == true:
				buttons.append({"label": tr("Undo (Ctrl+Z)"), "action": func() -> void: _send(GameActions.undo())})
			for o in _options():
				var id := Card.to_int(o.get("id"), -1)
				if table.view_for(id) == null and not _is_player_option(o):
					var zone := Card.to_str(o.get("zone"))
					buttons.append({"label": tr("Play %s%s") % [Card.to_str(o.get("name")),
							" (%s)" % _zone_name(zone) if zone != "" else ""],
						"action": func() -> void: _play(id)})
			# Niente ▶▶: il sito non ha il bottone, la cessione del turno resta su F4.
			buttons.append({"label": tr("NEXT"), "primary": true, "hint": _next_hint(has_stack),
				"tooltip": tr("Space: pass priority · F4: pass until end of turn"),
				"action": func() -> void: _send(GameActions.pass_priority())})
		"PAY_MANA":
			for id in _option_ids():
				hl[id] = "playable"
			msg = _prompt.message if _prompt.message != "" else tr("Pay mana")
			sub = tr("Pay mana — tap lands or use Auto Pay.")
			if _prompt.raw.get("cancellable") != false:
				buttons.append({"label": tr("Don't Pay") if _prompt.raw.get("cancelIsDecline") == true else tr("Cancel"),
					"action": _cancel_payment})
			# Come il sito (`autoPayRefused`): con canAutoPay false il pagamento automatico non c'è.
			buttons.append({"label": tr("Auto Pay"), "primary": true,
				"disabled": _prompt.raw.get("canAutoPay") == false,
				"action": func() -> void: _send(GameActions.auto_pay())})
		"DECLARE_ATTACKERS":
			for id in _option_ids():
				hl[id] = "attacking" if _attackers.has(id) else "playable"
			for id in _attackers:
				var end := _attack_arrow_end(id)
				arrows.append({"from": id, "to_id": end["to_id"], "to_seat": end["to_seat"], "color": RED})
			var defs := _defenders()
			for o in defs:
				var on := Card.to_int(o.get("index"), -1) == _defender_idx
				var dseat := _defender_option_seat(o)
				if o.get("cardId") != null:
					hl[Card.to_int(o["cardId"], -1)] = "selected" if on else "target"
				elif dseat >= 0:
					players[dseat] = "selected" if on else "target"
			if _confirm_empty:
				msg = tr("Attack with none?")
				buttons.append({"label": tr("Back"), "action": _back_from_confirm})
				buttons.append({"label": tr("Confirm"), "primary": true,
					"action": func() -> void: _send(GameActions.declare_attackers([]))})
			else:
				msg = tr("Declare attackers · %d selected") % _attackers.size()
				sub = tr("Click your creatures to attack. Press A for alpha strike.")
				if not defs.is_empty():
					var cur := Card.to_str(_defender_option(_defender_idx).get("description")).trim_suffix(" (Player)")
					msg += tr(" · vs %s") % cur
					sub = tr("Click an opponent (portrait) or a planeswalker to choose what to attack, then your creatures. Press A for alpha strike.")
				buttons.append({"label": tr("No attack"), "action": _no_attack})
				buttons.append({"label": tr("ATTACK"), "primary": true, "disabled": _attackers.is_empty(),
					"action": _confirm_attack})
		"DECLARE_BLOCKERS":
			var n := 0
			for id in _option_ids():
				if id == _pending_blocker:
					hl[id] = "selected"
				elif not _blocks.get(id, []).is_empty():
					hl[id] = "blocking"
				else:
					hl[id] = "playable"
			for b in _blocks:
				n += 1
				for a in _blocks[b]:
					arrows.append({"from": b, "to_id": a, "to_seat": -1, "color": BLUE})
			msg = tr("Declare blockers") + (tr(" · %d blocking") % n if n > 0 else "")
			sub = tr("Drag one of your creatures onto an attacker. Right-click to cancel.")
			var most := _most_assignments()
			if most > 1:
				sub += tr(" Each blocker can block up to %d attackers.") % most
			buttons.append({"label": tr("No blocks"), "action": _no_block})
			buttons.append({"label": tr("CONFIRM"), "primary": true, "action": _confirm_blocks})
		"CHOOSE_TARGETS":
			for o in _options():
				if _is_player_option(o):
					var seat := _player_seat(o)
					players[seat] = "selected" if _targets.has(_target_key(o)) else "target"
				else:
					var id := Card.to_int(o.get("id"), -1)
					hl[id] = "selected" if _targets.has(id) else "target"
			msg = _prompt.message if _prompt.message != "" else tr("Choose targets")
			var mx := _max_targets()
			var mn := _prompt.min_count
			var src := Card.to_str(_prompt.raw.get("sourceCardName"))
			var range_text := (tr("choose %d") % mn) if mn == mx else (tr("%d to %d") % [mn, mx])
			sub = (src + " · " if src != "" else "") + range_text + tr(" · %d selected") % _targets.size()
			if mn == 0:
				buttons.append({"label": tr("Decline"), "action": func() -> void: _send(GameActions.no())})
			var n := _targets.size()
			buttons.append({"label": tr("CONFIRM"), "primary": true, "disabled": n < maxi(mn, 1) or n > mx,
				"action": func() -> void: _send(GameActions.choose_targets(_targets))})
	table.set_decision_highlights(hl)
	table.set_player_highlights(players)
	_arrows.set_items(arrows)
	_arrows.drag_from = _dragging
	_bar.show_message(msg, sub)
	_bar.show_note(_note)
	_bar.set_enabled(not _sent)
	_bar.set_buttons(buttons)
	if _sent and _prompt.type == "PRIORITY":
		_show_auto_status()


static func _zone_name(zone: String) -> String:
	match zone:
		"Hand":
			return TranslationServer.translate("hand")
		"Graveyard":
			return TranslationServer.translate("graveyard")
		"Exile":
			return TranslationServer.translate("exile")
		"Library":
			return TranslationServer.translate("library")
		"Command":
			return TranslationServer.translate("command zone")
		"Battlefield":
			return TranslationServer.translate("battlefield")
	return zone


# --- PRIORITY e PAY_MANA ------------------------------------------------------------------------

## Sempre CANCEL, come il sito (`onCancel: {type: "CANCEL"}` in GameView; `cancelIsDecline` cambia
## solo il senso, "Didn't pay"). Confermato dal replay pauper (pv 263).
func _cancel_payment() -> void:
	_send(GameActions.cancel())


func _play(id: int) -> void:
	var o := _option(id)
	if o.is_empty() or _sent:
		return
	var abilities: Variant = o.get("playableAbilities")
	if abilities is Array and (abilities as Array).size() > 1:
		var v := table.view_for(id)
		var r := v.global_bounds() if v != null else Rect2(_bar.get_global_rect().position, Vector2.ZERO)
		_menu.set_meta("card_id", id)
		_menu.open(Card.to_str(o.get("name")), abilities, r)
		return
	_send(GameActions.play_card(id, -1, _auto_pass_after()))


## `autoPassAfter` di PLAY_CARD come il sito: false con HOLD acceso o con Ctrl tenuto premuto.
func _auto_pass_after() -> bool:
	return not hold and not Input.is_key_pressed(KEY_CTRL) and not Input.is_key_pressed(KEY_META)


func _on_ability_chosen(index: int) -> void:
	var id: int = _menu.get_meta("card_id", -1)
	if id >= 0 and _active() and _prompt.type == "PRIORITY":
		_send(GameActions.play_card(id, index, _auto_pass_after()))


# --- attaccanti ---------------------------------------------------------------------------------

## Clic su un attaccante possibile. Con più difensori: se attacca già un altro difensore passa a
## quello corrente, altrimenti si toglie.
func _toggle_attacker(id: int) -> void:
	var multi := not _defenders().is_empty()
	if _attackers.has(id):
		if multi and Card.to_int(_attack_to.get(id, -1), -1) != _defender_idx:
			_attack_to[id] = _defender_idx
		else:
			_attackers.erase(id)
			_attack_to.erase(id)
	elif _option_ids().has(id):
		_attackers.append(id)
		if multi:
			_attack_to[id] = _defender_idx
	_confirm_empty = false
	_render()


func _remove_attacker(id: int) -> void:
	_attackers.erase(id)
	_attack_to.erase(id)
	_render()


func _choose_defender(index: int) -> void:
	_defender_idx = index
	_render()


## Tutti all'attacco. Come il sito, il difensore corrente va solo a chi non ne ha già uno.
func _alpha_strike() -> void:
	for id in _option_ids():
		if not _attackers.has(id):
			_attackers.append(id)
	if not _defenders().is_empty():
		for id in _attackers:
			if not _attack_to.has(id):
				_attack_to[id] = _defender_idx
	_confirm_empty = false
	_render()


func _confirm_attack() -> void:
	if _defenders().is_empty():
		_send(GameActions.declare_attackers(_attackers))
	else:
		_send(GameActions.declare_attackers(_attackers, _attack_to))


func _back_from_confirm() -> void:
	_confirm_empty = false
	_render()


func _no_attack() -> void:
	if _setting("gameplay", "confirm_empty_attack", false) == true and not _confirm_empty:
		_confirm_empty = true
		_render()
		return
	_send(GameActions.declare_attackers([]))


# --- bloccanti ----------------------------------------------------------------------------------

## `blockerMaxAssignments` della richiesta ({"<idBloccante>": massimo}), come il sito; null se manca.
## Con la mappa presente si invia sempre `blockerAssignments`, anche vuoto.
func _assign_limits() -> Variant:
	var m: Variant = _prompt.raw.get("blockerMaxAssignments") if _prompt != null else null
	return m if m is Dictionary else null


## Massimo di attaccanti per `blocker` (1 se la mappa non lo nomina), null senza mappa.
func _max_assign(blocker: int) -> Variant:
	var m: Variant = _assign_limits()
	return null if m == null else maxi(Card.to_int(m.get(str(blocker)), 1), 1)


func _most_assignments() -> int:
	var m: Variant = _assign_limits()
	var most := 1
	if m != null:
		for k in m:
			most = maxi(most, Card.to_int(m[k], 1))
	return most


func _assign(blocker: int, attacker: int) -> void:
	var list: Array = _blocks.get(blocker, []).duplicate()
	var mx: Variant = _max_assign(blocker)
	if list.has(attacker):
		list.erase(attacker)
	elif mx == null or int(mx) <= 1:
		list = [attacker]
	elif list.size() < int(mx):
		list.append(attacker)
	if list.is_empty():
		_blocks.erase(blocker)
	else:
		_blocks[blocker] = list


func _assignments_or_null(blocks: Dictionary) -> Variant:
	if _assign_limits() == null:
		return null
	return blocks


func _no_block() -> void:
	_send(GameActions.declare_blockers({}, _assignments_or_null({})))


func _confirm_blocks() -> void:
	var first := {}
	for b in _blocks:
		if not _blocks[b].is_empty():
			first[b] = _blocks[b][0]
	var all := {}
	for b in _blocks:
		all[b] = _blocks[b].duplicate()
	_send(GameActions.declare_blockers(first, _assignments_or_null(all)))


func _block_click(id: int, button: int) -> void:
	var blockers := _option_ids()
	if button == MOUSE_BUTTON_RIGHT:
		if blockers.has(id):
			_blocks.erase(id)
		_pending_blocker = -1
	elif blockers.has(id):
		_pending_blocker = -1 if _pending_blocker == id else id
	elif _pending_blocker >= 0 and _attacking_ids().has(id):
		_assign(_pending_blocker, id)
		_pending_blocker = -1
	_render()


func _on_drag_started(id: int) -> void:
	if not _active() or _sent or _prompt.type != "DECLARE_BLOCKERS" or not _option_ids().has(id):
		return
	_dragging = id
	_pending_blocker = id
	_render()


## Rilascio di un trascinamento nel punto globale `pos`. true se ha assegnato un blocco.
func drop_at(pos: Vector2) -> bool:
	var blocker := _dragging if _dragging >= 0 else _pending_blocker
	_dragging = -1
	if _arrows != null:
		_arrows.drag_from = -1
	if not _active() or blocker < 0 or _prompt.type != "DECLARE_BLOCKERS":
		return false
	var target := table.card_at(pos)
	if target < 0 or not _attacking_ids().has(target):
		_render() # resta selezionato: si può completare col clic
		return false
	_assign(blocker, target)
	_pending_blocker = -1
	_render()
	return true


func _input(ev: InputEvent) -> void:
	if _dragging >= 0 and ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT \
			and not ev.pressed:
		drop_at(ev.global_position)


# --- bersagli -----------------------------------------------------------------------------------

func _max_targets() -> int:
	var mx := _prompt.max_count
	return mx if mx > 0 else _options().size()


## Chiave di selezione di un'opzione: id della carta, o per i giocatori l'id dell'opzione.
func _target_key(o: Dictionary) -> int:
	return Card.to_int(o.get("id"), -1)


func _toggle_target(key: int) -> void:
	if _targets.has(key):
		_targets.erase(key)
	else:
		var mx := _max_targets()
		if _targets.size() < mx:
			_targets.append(key)
		elif mx == 1:
			_targets = [key]
	_render()


func _on_player_clicked(seat: int, button: int) -> void:
	if not _active() or _sent or _family != "board" or button != MOUSE_BUTTON_LEFT:
		return
	if _prompt.type == "CHOOSE_TARGETS":
		for o in _options():
			if _is_player_option(o) and _player_seat(o) == seat:
				_toggle_target(_target_key(o))
				return
	elif _prompt.type == "DECLARE_ATTACKERS":
		var idx := _defender_index_for_seat(seat)
		if idx >= 0:
			_choose_defender(idx)


# --- clic sulle carte ---------------------------------------------------------------------------

func _on_card_clicked(id: int, button: int) -> void:
	if not _active() or _sent or _family != "board":
		return
	match _prompt.type:
		"PRIORITY":
			if button == MOUSE_BUTTON_LEFT and _option_ids().has(id):
				_play(id)
		"PAY_MANA":
			if button == MOUSE_BUTTON_LEFT and _option_ids().has(id):
				_send(GameActions.tap_mana(id))
		"DECLARE_ATTACKERS":
			var def_idx := _defender_index_for_card(id)
			if button == MOUSE_BUTTON_LEFT and def_idx >= 0 and not _option_ids().has(id):
				_choose_defender(def_idx)
			elif button == MOUSE_BUTTON_LEFT:
				_toggle_attacker(id)
			elif button == MOUSE_BUTTON_RIGHT and _attackers.has(id):
				_remove_attacker(id)
		"DECLARE_BLOCKERS":
			_block_click(id, button)
		"CHOOSE_TARGETS":
			if button == MOUSE_BUTTON_LEFT and _option_ids().has(id):
				_toggle_target(id)


# --- tastiera -----------------------------------------------------------------------------------

func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventKey and handle_key(ev):
		get_viewport().set_input_as_handled()
	elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT \
			and _pending_blocker >= 0:
		_pending_blocker = -1
		_render()


## Gestisce un tasto. true se è servito.
func handle_key(ev: InputEventKey) -> bool:
	if not ev.pressed or ev.echo:
		return false
	if _matches(ev, _key_spec("pass")):
		if not _active():
			return false
		# Spazio senza attaccanti scelti vale "Nessun attacco" (con l'eventuale conferma).
		if _family == "board" and _prompt.type == "DECLARE_ATTACKERS" and _attackers.is_empty() \
				and not _confirm_empty and not _sent:
			_no_attack()
			return true
		if _overlay_shown():
			return overlays.press_primary()
		return _bar.press_primary()
	if _matches(ev, _key_spec("undo")):
		if _active() and _prompt.raw.get("canUndo") == true:
			_send(GameActions.undo())
			return true
		return false
	if is_hold_key(ev):
		if not _live_player() or _typing():
			return false
		toggle_hold()
		return true
	if _live_player():
		for k in AUTO_KEYS:
			if _matches(ev, _key_spec(k)):
				_set_auto_pass(AUTO_KEYS[k])
				return true
	if not _active():
		return false
	var digit := digit_of(ev)
	if digit > 0:
		if _typing():
			return false
		if _overlay_shown():
			return overlays.press_key(digit)
		if _family == "bar" and _bar != null:
			return _bar.press_key(digit)
		return false
	if _matches(ev, _key_spec("yield_to_stack")):
		yield_stack = not yield_stack
		_yield_stack_seen = false
		_retry_auto_pass()
		return true
	if _matches(ev, _key_spec("yield_turn")):
		yield_turn = not yield_turn
		_yield_turn_number = feed.state.turn_number if feed != null and feed.state != null else -1
		_retry_auto_pass()
		return true
	if _matches(ev, _key_spec("yield_always")):
		yield_always = not yield_always
		_retry_auto_pass()
		return true
	if _active() and _family == "board" and not _sent:
		if _prompt.type == "DECLARE_ATTACKERS" and _matches(ev, "A"):
			_alpha_strike()
			return true
		if ev.keycode == KEY_ESCAPE and (_pending_blocker >= 0 or _confirm_empty):
			_pending_blocker = -1
			_confirm_empty = false
			_render()
			return true
	return false


func _key_spec(name: String) -> String:
	return str(_setting("keys", name, ""))


## Si sta scrivendo (chat, nome di carta): i tasti numerici e HOLD restano al campo di testo.
func _typing() -> bool:
	var vp := get_viewport()
	var focus := vp.gui_get_focus_owner() if vp != null else null
	return focus is LineEdit or focus is TextEdit


## 1…9 senza modificatori (riga dei numeri o tastierino), 0 se non è un tasto numerico.
static func digit_of(ev: InputEventKey) -> int:
	if ev.ctrl_pressed or ev.alt_pressed or ev.shift_pressed or ev.meta_pressed:
		return 0
	var kc := ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode
	if kc >= KEY_1 and kc <= KEY_9:
		return kc - KEY_0
	if kc >= KEY_KP_1 and kc <= KEY_KP_9:
		return kc - KEY_KP_0
	return 0


## Ctrl+Shift come sul sito: si preme Shift con Ctrl tenuto, o Ctrl con Shift tenuto.
static func is_hold_key(ev: InputEventKey) -> bool:
	if not ev.pressed or ev.echo or ev.alt_pressed:
		return false
	var kc := ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode
	return (kc == KEY_SHIFT and (ev.ctrl_pressed or ev.meta_pressed)) \
		or ((kc == KEY_CTRL or kc == KEY_META) and ev.shift_pressed)


## `spec` come "Space", "C", "Ctrl+Z", "Shift+F3". I modificatori devono coincidere.
static func _matches(ev: InputEventKey, spec: String) -> bool:
	if spec == "":
		return false
	var parts := spec.split("+")
	var code := OS.find_keycode_from_string(parts[parts.size() - 1].strip_edges())
	if code == KEY_NONE:
		return false
	var mods: Array = []
	for i in parts.size() - 1:
		mods.append(parts[i].strip_edges().to_lower())
	var kc := ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode
	return kc == code and ev.ctrl_pressed == (mods.has("ctrl") or mods.has("control")) \
		and ev.shift_pressed == mods.has("shift") and ev.alt_pressed == mods.has("alt")


# --- passaggi automatici ------------------------------------------------------------------------

## Bottone del riquadro Auto-pass: come il tasto del modo (un altro clic lo spegne).
func toggle_auto_pass(mode: String) -> void:
	if _live_player() and AUTO_LABELS.has(mode):
		_set_auto_pass(mode)


## HOLD acceso o spento: si salva e si manda una volta SET_AUTO_YIELDS come il sito.
func toggle_hold() -> void:
	if not _live_player():
		return
	hold = not hold
	if settings != null and is_instance_valid(settings) and settings.has_method("set_value"):
		settings.set_value("gameplay", "hold_priority", hold)
	_send_auto_yields()
	_sync_controls()


## SET_AUTO_YIELDS nel formato del sito (`_O` in GameView): niente chiavi di cessione (il client
## non ne ha), `autoYieldsDisabled` = HOLD, `alwaysOrderGraveyard` solo con HOLD acceso.
func _send_auto_yields() -> void:
	if feed != null and _stops_live() and feed.has_method("set_auto_yields"):
		feed.set_auto_yields(hold, hold)


func _set_auto_pass(mode: String) -> void:
	if auto_pass_until == mode:
		auto_pass_until = ""
		if _bar != null and _active() and _sent and _prompt.type == "PRIORITY" and not yield_turn \
				and not yield_stack and not yield_always:
			_bar.set_buttons([])
			_bar.show_message(tr("Auto-pass stopped"), "")
		else:
			_show_auto_status()
		return
	auto_pass_until = mode
	var st := feed.state if feed != null else null
	_auto_start = {
		"turn": st.turn_number if st != null else -1,
		"step": st.step if st != null else "",
		"stack": st.stack.size() if st != null else 0,
	}
	# Il tasto passa subito la priorità in corso: la condizione si guarda dalle prossime.
	if _active() and _prompt.type == "PRIORITY" and feed.can_act and not _sent:
		_send_auto(GameActions.pass_priority())
	_show_auto_status()


## Dove porta NEXT: la fase successiva del turno (non gli stop, che possono saltarla).
func _next_hint(has_stack: bool) -> String:
	var st := feed.state if feed != null else null
	if st == null:
		return ""
	var mine := st.active_player_id != "" and st.active_player_id == _local_player_id()
	var active := -1
	for i in st.players.size():
		if st.players[i].id == st.active_player_id:
			active = i
	var n := st.players.size()
	var next_mine := n == 2 or (active >= 0 and n > 0 and (active + 1) % n == feed.local_seat)
	return next_hint(PhaseLadder.step_index(st.phase, st.step), mine, has_stack, next_mine)


## Sottotitolo di NEXT per il passaggio `step` (indice di PhaseLadder): la pila non vuota si
## risolve; altrimenti si va alla fase successiva, e dalla fine al turno dopo.
static func next_hint(step: int, my_turn: bool, has_stack: bool, next_is_mine: bool) -> String:
	if has_stack:
		return TranslationServer.translate("Resolve")
	match PhaseLadder.group_of(step):
		0:
			return TranslationServer.translate("To Main 1")
		1:
			return TranslationServer.translate("To Combat")
		2:
			return TranslationServer.translate("To Main 2")
		3:
			return TranslationServer.translate("To End Step")
		4:
			if my_turn:
				return TranslationServer.translate("To Opponent's Turn")
			return TranslationServer.translate("To Your Turn") if next_is_mine \
				else TranslationServer.translate("To Next Turn")
	return ""


func _retry_auto_pass() -> void:
	if _active() and _prompt.type == "PRIORITY" and feed.can_act and not _sent and _should_auto_pass():
		_send_auto(GameActions.pass_priority())
	_show_auto_status()


## Dopo un invio automatico la barra dice cosa sta succedendo e permette di fermarlo.
func _show_auto_status() -> void:
	if _bar == null or not _sent or not _active() or _prompt.type != "PRIORITY":
		return
	var what := ""
	if auto_pass_until != "":
		what = tr(AUTO_LABELS.get(auto_pass_until, auto_pass_until))
	elif yield_turn:
		what = tr("for the rest of the turn")
	elif yield_stack or yield_always:
		what = tr("while the top of the stack is an opponent's")
	if what == "":
		return
	_bar.show_message(tr("Auto-passing"), what)
	_bar.set_enabled(true)
	_bar.set_buttons([{"label": tr("Stop"), "primary": true, "action": _stop_auto}])


func _stop_auto() -> void:
	auto_pass_until = ""
	yield_stack = false
	yield_turn = false
	yield_always = false
	if _bar != null:
		_bar.set_buttons([])
		_bar.show_message(tr("Auto-pass stopped"), "")


func _top_of_stack_is_opponent(st: GameState) -> bool:
	var stack: Variant = st.raw.get("stack")
	if not (stack is Array) or (stack as Array).is_empty() or not (stack[0] is Dictionary):
		return false
	var e: Dictionary = stack[0]
	var src: Dictionary = e.get("sourceCard") if e.get("sourceCard") is Dictionary else {}
	var ctrl := Card.to_str(e.get("controllerId", src.get("controllerId", "")))
	return ctrl != "" and ctrl != _local_player_id()


func _should_auto_pass() -> bool:
	var st := feed.state if feed != null else null
	if st == null:
		return false
	# Difensivo: si passa solo una priorità che è davvero nostra.
	if st.priority_player_id != "" and _local_player_id() != "" and st.priority_player_id != _local_player_id():
		return false
	var stack_empty := not (st.raw.get("stack") is Array and not (st.raw["stack"] as Array).is_empty())
	var opp_top := _top_of_stack_is_opponent(st)
	var do_pass := false
	# HOLD mette in pausa le cessioni sulla pila (le "auto-yields" del sito).
	if yield_stack and not hold:
		if stack_empty:
			if _yield_stack_seen:
				yield_stack = false
		else:
			_yield_stack_seen = true
			if opp_top:
				do_pass = true
	if yield_always and opp_top and not hold:
		do_pass = true
	if yield_turn:
		if st.turn_number != _yield_turn_number:
			yield_turn = false
		else:
			do_pass = true
	if auto_pass_until != "":
		if _auto_reached(st, opp_top):
			auto_pass_until = ""
		else:
			do_pass = true
	return do_pass


func _auto_reached(st: GameState, opp_top: bool) -> bool:
	var turn: int = _auto_start.get("turn", -1)
	var moved: bool = st.turn_number != turn or st.step != str(_auto_start.get("step", ""))
	var new_turn := st.turn_number != turn
	var mine := st.active_player_id != "" and st.active_player_id == _local_player_id()
	var at_end := END_STEPS.has(st.step) or END_STEPS.has(st.phase)
	var at_combat := COMBAT_STEPS.has(st.step) or COMBAT_STEPS.has(st.phase)
	match auto_pass_until:
		"combat":
			return moved and mine and at_combat
		"end_turn":
			return new_turn or (moved and at_end)
		"my_turn":
			return new_turn and (mine or st.turn_number >= turn + 2)
		"before_my_turn":
			return (moved and at_end and not mine) or (new_turn and mine)
		"action":
			var grew: bool = st.stack.size() > int(_auto_start.get("stack", 0))
			return (grew and opp_top) or (moved and at_end) or new_turn
	return true


# --- stop di fase -------------------------------------------------------------------------------

func _send_phase_stops(st: GameState) -> void:
	if _stops_live() and _stops.on_state(st):
		_do_send_stops()


func _on_feed_event(e: Dictionary) -> void:
	if _stops_live() and _stops.on_event(e, feed.state):
		_do_send_stops()


func _stops_live() -> bool:
	return feed != null and not feed.is_replay and feed.local_seat >= 0 and feed.has_method("set_phase_stops")


func _do_send_stops() -> void:
	var lists := _stop_lists()
	feed.set_phase_stops(lists[0], lists[1])
	# Con HOLD acceso il server lo deve sapere anche in una gara nuova (il sito lo rimanda a ogni
	# aggancio); spento vale il default del server, quindi niente invio.
	if hold:
		_send_auto_yields()


## [stop del tuo turno, stop dei turni avversari] da Settings (o, senza Settings scrivibile, dalle
## modifiche fatte in questa partita).
func _stop_lists() -> Array:
	var my: Variant = _local_stops.get("stops_my_turn", _setting("gameplay", "stops_my_turn", DEFAULT_STOPS_MY))
	var opp: Variant = _local_stops.get("stops_opp_turn", _setting("gameplay", "stops_opp_turn", DEFAULT_STOPS_OPP))
	return [(my if my is Array else DEFAULT_STOPS_MY).duplicate(),
		(opp if opp is Array else DEFAULT_STOPS_OPP).duplicate()]


## Puntini degli stop e clic sulle file: solo per il giocatore dal vivo.
func _show_stops() -> void:
	if table == null or not is_instance_valid(table):
		return
	if _stops_live():
		var lists := _stop_lists()
		table.set_phase_stops(lists[0], lists[1], true)
	else:
		table.set_phase_stops([], [], false)


## Clic sulla scala: le chiavi `keys` entrano o escono dalla lista del tuo turno (`my_turn`) e da
## quella dei turni avversari (`opp_turn`), in ordine di turno. Le liste cambiate si salvano;
## un solo SET_PHASE_STOPS con tutte e due.
func _on_stops_set(keys: Array, my_turn: bool, opp_turn: bool) -> void:
	var valid: Array = []
	for k in keys:
		if PhaseLadder.stoppable(PhaseLadder.KEYS.find(k)):
			valid.append(k)
	if not _stops_live() or valid.is_empty():
		return
	var lists := _stop_lists()
	var names := ["stops_my_turn", "stops_opp_turn"]
	var on := [my_turn, opp_turn]
	for j in 2:
		var ordered: Array = []
		for k in PhaseLadder.KEYS:
			if (on[j] and valid.has(k)) or (not valid.has(k) and (lists[j] as Array).has(k)):
				ordered.append(k)
		if ordered == lists[j]:
			continue
		lists[j] = ordered
		if settings != null and is_instance_valid(settings) and settings.has_method("set_value"):
			settings.set_value("gameplay", names[j], ordered.duplicate())
		else:
			_local_stops[names[j]] = ordered.duplicate()
	feed.set_phase_stops(lists[0].duplicate(), lists[1].duplicate())
	table.set_phase_stops(lists[0], lists[1], true)


func _setting(section: String, key: String, def: Variant) -> Variant:
	if settings == null or not is_instance_valid(settings) or not settings.has_method("get_value"):
		return def
	var v: Variant = settings.get_value(section, key)
	return def if v == null else v


## Frecce delle scelte (attacchi e blocchi) sopra il tavolo; seguono le carte a ogni frame.
class Arrows:
	extends Control

	var table: Table
	## [{from: id carta, to_id: id carta o -1, to_seat: posto o -1, color}]
	var items: Array = []
	## Bloccante trascinato: freccia fino al mouse.
	var drag_from := -1

	func _init() -> void:
		name = "DecisionArrows"
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)

	func set_items(a: Array) -> void:
		items = a
		queue_redraw()

	func _process(_delta: float) -> void:
		if not items.is_empty() or drag_from >= 0:
			queue_redraw()

	func _draw() -> void:
		if table == null or not is_instance_valid(table):
			return
		for it: Dictionary in items:
			var ends := endpoints(it)
			if not ends.is_empty():
				_arrow(ends[0], ends[1], it["color"])
		if drag_from >= 0:
			var v := table.view_for(drag_from)
			if v != null:
				_arrow(v.global_center(), get_global_mouse_position(), Color("#5fb4ff"))

	## [inizio, fine] di una freccia in coordinate globali, [] se una carta manca. Usa il
	## rettangolo visibile (rotazione inclusa): dal bordo della carta di partenza al bordo di
	## quella d'arrivo, dal lato rivolto verso l'altra.
	func endpoints(it: Dictionary) -> Array:
		if table == null or not is_instance_valid(table):
			return []
		var from := table.view_for(it["from"])
		if from == null:
			return []
		var fr := from.global_bounds()
		var fc := from.global_center()
		var b: Vector2
		if it["to_id"] >= 0:
			var to := table.view_for(it["to_id"])
			if to == null:
				return []
			var r := to.global_bounds()
			var tc := to.global_center()
			b = tc + Vector2(0, r.size.y * (0.42 if fc.y > tc.y else -0.42))
		else:
			b = table.arrow_point(it["to_seat"], fc)
		var a := fc + Vector2(0, fr.size.y * (-0.42 if b.y < fc.y else 0.42))
		return [a, b]

	func _arrow(a: Vector2, b: Vector2, col: Color) -> void:
		var d := b - a
		if d.length() < 20.0:
			return
		var n := Vector2(-d.y, d.x).normalized()
		var ctrl := (a + b) / 2.0 + n * d.length() * 0.12
		var pts := PackedVector2Array()
		for i in 21:
			var t := i / 20.0
			pts.append(a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t))
		var dir := (pts[20] - pts[18]).normalized()
		var tip := b
		var base := tip - dir * 18.0
		pts[20] = base
		draw_polyline(pts, Color(0, 0, 0, 0.45), 9.0, true)
		draw_polyline(pts, col, 5.0, true)
		var side := Vector2(-dir.y, dir.x) * 11.0
		draw_colored_polygon(PackedVector2Array([tip, base + side, base - side]), col)
