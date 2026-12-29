extends SceneTree
## Partita headless dell'ospite contro il bot, per raccogliere replay di test.
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s tools/play_bot_game.gd -- \
##        [--turns=8] [--deck=mix|forest] [--mulligan] [--bo3] [--chat] [--spectate] [--reconnect]
##
## Solo account ospite (cookie in user://bot_game/guest.jar, scartato se non è un ospite) e
## tavolo privato contro bot (BotMatch). La partita passa da MatchService, come nel client.
## Politica semplice: tiene la mano (o un mulligan con --mulligan), gioca terre e magie in
## `cardOptions`, attacca con tutto, non blocca, sceglie le prime opzioni valide. Dopo `--turns`
## turni abbandona: con --bo3 abbandona la gara 1 (CONCEDE), fa il sideboard e abbandona il match
## nella gara 2; altrimenti CONCEDE_MATCH subito. Poi scarica il replay (GET /api/me/replays,
## GET /api/replays/{id}/file) in user://bot_game/replays/. L'anonimizzazione si fa a parte con
## scripts/anonymize-replay.py.
##
## Verifiche facoltative: --chat (un messaggio in chat: eco e formato di ts), --spectate (un secondo
## ospite fa POST /api/matches/{id}/spectate sulla propria partita), --reconnect (chiude il socket
## principale a metà e conta i GAME_STATE sul principale dopo la riconnessione).
## Senza partita: --fetch-replays scarica i replay dell'ospite che mancano; --cleanup abbandona le
## partite ancora attive dell'ospite (GET /api/matches/active).
## Il payload di GAME_STATE non si stampa mai: solo tipi, chiavi e contatori.

const JAR_PATH := "user://bot_game/guest.jar"
const SPECTATOR_JAR := "user://bot_game/spectator.jar"
const OUT_DIR := "user://bot_game/replays"
const TOTAL_TIMEOUT := 900.0
const ACTION_DELAY := 0.6 # mai più veloce di un giocatore che clicca
const MIX_DECK := [
	["Forest", 10], ["Mountain", 10], ["Evolving Wilds", 4],
	["Llanowar Elves", 4], ["Garruk's Companion", 4], ["Grizzly Bears", 4],
	["Lightning Bolt", 4], ["Magma Jet", 4], ["Abrade", 4], ["Burst Lightning", 4],
	["Rampant Growth", 4], ["Fireball", 2], ["Rabid Bite", 2],
]

var _turns := 8
var _deck_kind := "mix"
var _mulligan := false
var _bo3 := false
var _chat := false
var _spectate := false
var _reconnect := false
var _fetch_only := false
var _cleanup_only := false
var _match_over := false
var _concede_match_sent := false
var _last_progress := 0.0

var _api: ApiClient
var _sock: EndstepSocket
var _ms: MatchService
var _elapsed := 0.0
var _done := false
var _deck_id := ""
var _match_id := ""
var _user: Dictionary = {}

var _main_counts: Dictionary = {} # tipo -> numero, solo messaggi del socket principale con il nostro matchId
var _main_any: Dictionary = {} # tipo -> numero, tutti i messaggi del principale
var _game_counts: Dictionary = {} # stati/eventi dal socket di partita
var _main_after_reconnect: Dictionary = {}
var _reconnected := false
var _attach_sent_after_reconnect := 0
var _replay_ready: Array = []
var _chat_echo: Array = []
var _chat_refused: Array = []
var _game_overs: Array = [] # {where, keys, matchScore, winner-like fields}
var _outcomes: Array = [] # eventi GAME_OUTCOME (chiavi e valori non segreti)
var _types_seen: Dictionary = {} # tipo di pendingAction -> numero
var _actions_sent: Dictionary = {} # tipo di azione -> numero
var _mulliganed := false
var _conceded_game := false
var _conceded_game_no := 0 # il gameId è lo stesso in tutte le gare: si usa matchScore.gameNumber
var _conceded_match := false
var _tried: Dictionary = {} # "turno:carta" già provata
var _last_action := ""
var _acting := false
var _rejections := 0
var _retries: Dictionary = {} # promptVersion -> tentativi dopo un rifiuto
var _last_sent: Dictionary = {}
var _stops := PhaseStopsPolicy.new()
## Gara -> numero di PRIORITY ricevute nelle fasi principali del proprio turno (verifica degli stop).
var _main_priority: Dictionary = {}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--turns="):
			_turns = maxi(1, int(a.substr(8)))
		elif a.begins_with("--deck="):
			_deck_kind = a.substr(7)
		elif a == "--mulligan":
			_mulligan = true
		elif a == "--bo3":
			_bo3 = true
		elif a == "--chat":
			_chat = true
		elif a == "--spectate":
			_spectate = true
		elif a == "--reconnect":
			_reconnect = true
		elif a == "--fetch-replays":
			_fetch_only = true
		elif a == "--cleanup":
			_cleanup_only = true
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if not _done and _elapsed >= TOTAL_TIMEOUT:
		print("TIMEOUT complessivo: pulizia (il replay si scarica poi con --fetch-replays)")
		_done = true
		_cleanup_and_quit(1)
	return false


func _run() -> void:
	var cfg := ClientConfig.load_config()
	_api = ApiClient.from_config(cfg)
	root.add_child(_api)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	if not await _guest(_api, JAR_PATH):
		_abort("accesso ospite non riuscito")
		return
	if _fetch_only:
		await _fetch_all_replays()
		_done = true
		_cleanup_and_quit(0)
		return
	if not _cleanup_only and not await _make_deck():
		_abort("deck non creato")
		return
	_sock = EndstepSocket.new()
	root.add_child(_sock)
	_sock.envelope_received.connect(_on_main_envelope)
	_sock.connect_gateway(_api.jar)
	if not await _wait(func() -> bool: return _sock.state == "ready", 20.0):
		_abort("socket principale non pronto (%s)" % _sock.state)
		return
	print("OK socket principale pronto")
	if _cleanup_only:
		await _concede_active()
		_done = true
		_cleanup_and_quit(0)
		return

	_match_id = await BotMatch.start({"id": _deck_id, "format": "constructed"}, _api, _sock)
	if _match_id != "" and BotMatch.resumed:
		print("partita precedente ancora aperta: CONCEDE_MATCH e nuovo tavolo")
		_sock.send("GAME_ACTION", Messages.game_action(_match_id, GameActions.concede_match())["payload"])
		await _wait(func() -> bool: return false, 3.0)
		_match_id = await BotMatch.start({"id": _deck_id, "format": "constructed"}, _api, _sock)
	if _match_id == "" or BotMatch.resumed:
		_abort("tavolo non avviato: " + BotMatch.last_error)
		return
	print("OK tavolo privato contro bot avviato")

	_ms = MatchService.new()
	_ms.jar = _api.jar
	_ms.user_name = str(_user.get("username", ""))
	_ms.configure(_sock, func() -> GameSocket:
		var g := GameSocket.new()
		g.jar = _api.jar
		g.state_received.connect(func(_s): _bump(_game_counts, "GAME_STATE"))
		g.event_received.connect(func(_e): _bump(_game_counts, "GAME_EVENT"))
		g.game_over.connect(func(p): _record_over("partita", p))
		g.action_error.connect(func(p): print("ACTION_ERROR (socket di partita): %s" % JSON.stringify(Redact.value(p))))
		g.attached.connect(func(info): print("ATTACHED: acts %s, audience %s, chiavi %s" % [info.get("acts"), info.get("audience"), info.keys()]))
		g.refreshed.connect(func(a): print("REFRESHED: acts %s" % a))
		return g)
	root.add_child(_ms)
	_ms.prompt_changed.connect(func(_p): _on_prompt())
	_ms.state_changed.connect(func(_s) -> void:
		if _stops.on_state(_ms.state):
			_send_stops()
		_on_state())
	_ms.event_received.connect(_on_event)
	_ms.action_rejected.connect(_on_rejected)
	_ms.game_over.connect(func(info): _record_over("MatchService.game_over", info))
	_ms.connection_changed.connect(func(s: String) -> void:
		print("MatchService: %s" % s)
		if s == "live":
			_on_prompt())
	_ms.attach(_match_id)
	if not await _wait(func() -> bool: return _ms.status == "live", 30.0):
		_abort("partita non agganciata (%s)" % _ms.status)
		return
	print("OK agganciato: posto %d, acts %s" % [_ms.local_seat, _ms.acts])

	if _chat:
		_verify_chat()
	if _spectate:
		_verify_spectate()

	var reconnect_done := false
	_last_progress = _elapsed
	var last_acts := _ms.acts
	var last_game_no := -1
	while not _done and _ms.status != "ended":
		await process_frame
		if _ms.acts != last_acts:
			last_acts = _ms.acts
			print("acts -> %s (turno %d)" % [last_acts, _ms.state.turn_number if _ms.state != null else -1])
		var gn := Card.to_int(_ms.state.raw["matchScore"].get("gameNumber"), -1) \
				if _ms.state != null and _ms.state.raw.get("matchScore") is Dictionary else -1
		if gn != last_game_no:
			last_game_no = gn
			print("gara %d: stato con turno %d, acts %s" % [gn, _ms.state.turn_number if _ms.state != null else -1, _ms.acts])
		if _elapsed - _last_progress > 120.0 and not _conceded_match:
			var pr := _ms.prompt
			print("BLOCCO: nessuno stato da 120 s. MatchService status %s, acts %s, main_only %s, last_seq %d, prompt %s pv %d, can_act %s, principale %s, partita %s" % [
				_ms.status, _ms.acts, _ms._main_only, _ms._last_seq, pr.type if pr != null else "-",
				pr.prompt_version if pr != null else -1, _ms.can_act, JSON.stringify(_main_counts),
				JSON.stringify(_game_counts)])
			_conceded_match = true
			_concede_match_sent = _ms.concede_match()
		if _reconnect and not reconnect_done and _ms.state != null and _ms.state.turn_number >= 3:
			reconnect_done = true
			await _verify_reconnect()
	if _done:
		return
	print("partita finita: %s" % ("errore: " + _ms.end_reason if _ms.end_reason != "" else "normale"))
	await _wait(func() -> bool: return not _replay_ready.is_empty(), 15.0)
	await _download_replay()
	_report()
	_done = true
	_cleanup_and_quit(0)


## Come DecisionController (stessa PhaseStopsPolicy): senza stop di fase il server passa da solo
## le fasi principali.
func _send_stops() -> void:
	_ms.set_phase_stops(DecisionController.DEFAULT_STOPS_MY.duplicate(),
		DecisionController.DEFAULT_STOPS_OPP.duplicate())
	print("SET_PHASE_STOPS inviato (gara %d)" % PhaseStopsPolicy.game_number(_ms.state))


# --- politica ---------------------------------------------------------------------------------

func _on_state() -> void:
	_last_progress = _elapsed
	var st := _ms.state
	if st == null or _conceded_match:
		return
	if st.turn_number > _turns and not _acting:
		var game_no := Card.to_int(st.raw["matchScore"].get("gameNumber"), 1) \
				if st.raw.get("matchScore") is Dictionary else 1
		if _bo3 and not _conceded_game:
			_conceded_game = true
			_conceded_game_no = game_no
			print("turno %d: CONCEDE gara %d (MatchService.concede_game, acts %s)" % [st.turn_number, game_no, _ms.acts])
			var outcomes := _outcomes.size()
			print("CONCEDE inviato: %s" % _ms.concede_game())
			_check_concede(outcomes, game_no)
		elif not _bo3 or game_no > _conceded_game_no:
			_conceded_match = true
			print("turno %d: CONCEDE_MATCH (gara %d)" % [st.turn_number, game_no])
			_concede_match_sent = _ms.concede_match()


## Solo controllo: la gara deve finire entro 5 s. CONCEDE non si reinvia mai.
func _check_concede(outcomes: int, _game_no: int) -> void:
	var done := await _wait(func() -> bool: return _outcomes.size() > outcomes, 5.0)
	print("CONCEDE via MatchService: gara finita %s" % done)


func _on_prompt() -> void:
	var p := _ms.prompt
	if p == null or not _ms.can_act or _conceded_match:
		return
	_bump(_types_seen, p.type + ("/" + str(p.raw.get("contextType")) if p.raw.get("contextType") != null else ""))
	var st := _ms.state
	if p.type == "PRIORITY" and st != null and st.active_player_id == str(_ms.local_seat) \
			and (st.phase in ["MAIN1", "MAIN2"] or st.step in ["MAIN1", "MAIN2"]):
		var gk := "gara %d" % PhaseStopsPolicy.game_number(st)
		if not _main_priority.has(gk):
			print("PRIORITY in %s del proprio turno %d (%s)" % [st.phase, st.turn_number, gk])
		_bump(_main_priority, gk)
	var pv := p.prompt_version
	_acting = true
	await _wait(func() -> bool: return false, ACTION_DELAY)
	_acting = false
	if _ms.prompt == null or _ms.prompt.prompt_version != pv or not _ms.can_act or _conceded_match:
		return
	var action := _choose(p)
	if action.is_empty():
		return
	if _ms.send_action(action):
		_last_action = str(action["type"])
		_last_sent = action
		_bump(_actions_sent, _last_action)
	elif _ms.can_act and _ms.prompt != null and _ms.prompt.prompt_version == pv:
		# Non partita (principale in riconnessione): come un giocatore che riclicca, si riprova
		# dopo 1 s. Non è un reinvio: il server non l'ha mai ricevuta.
		print("azione %s non inviata (socket non pronto): nuovo tentativo tra 1 s" % action["type"])
		await _wait(func() -> bool: return false, 1.0)
		_on_prompt()
		return
	_on_state()


## Dopo un rifiuto si ripiega una volta sulla scelta più semplice (_fallback), mai sulla stessa
## azione; dopo un SIDEBOARD_SUBMIT o un abbandono respinto non si invia nulla.
func _on_rejected(msg: String) -> void:
	_rejections += 1
	print("ACTION_ERROR: %s" % Redact.text(msg))
	var p := _ms.prompt
	if p == null or not _ms.can_act or _rejections > 15:
		return
	var pv := p.prompt_version
	var tries := int(_retries.get(pv, 0))
	_retries[pv] = tries + 1
	if tries >= 1:
		return
	await _wait(func() -> bool: return false, ACTION_DELAY)
	if _ms.prompt == null or _ms.prompt.prompt_version != pv or not _ms.can_act:
		return
	if str(_last_sent.get("type", "")) in ["SIDEBOARD_SUBMIT", "SIDEBOARD_WITHDRAW", "CONCEDE", "CONCEDE_MATCH"]:
		return
	var a := _fallback(p)
	if a == _last_sent:
		return
	if _ms.send_action(a):
		_last_action = str(a["type"])
		_last_sent = a
		_bump(_actions_sent, _last_action)


func _fallback(p: PendingAction) -> Dictionary:
	match p.type:
		"PRIORITY":
			return GameActions.pass_priority()
		"PAY_MANA":
			return GameActions.cancel()
		"CHOOSE_TARGETS", "CHOOSE_CARDS":
			return GameActions.decline()
	return GameActions.no()


func _choose(p: PendingAction) -> Dictionary:
	var st := _ms.state
	var opts: Array = p.raw["cardOptions"] if p.raw.get("cardOptions") is Array else []
	var modes: Array = p.raw["modeOptions"] if p.raw.get("modeOptions") is Array else []
	var turn := st.turn_number if st != null else 0
	match p.type:
		"MULLIGAN":
			if _mulligan and not _mulliganed:
				_mulliganed = true
				return GameActions.mulligan()
			return GameActions.keep_hand()
		"PRIORITY":
			# Prima le terre in mano, poi le magie in mano, poi le abilità sul campo (non di mana).
			for pass_ in 3:
				for o in opts:
					var id := Card.to_int(o.get("id"), -1)
					var zone := str(o.get("zone", ""))
					var types: Array = o["types"] if o.get("types") is Array else []
					var land := types.has("Land")
					var ok := (pass_ == 0 and zone == "Hand" and land) \
						or (pass_ == 1 and zone == "Hand" and not land) \
						or (pass_ == 2 and zone == "Battlefield" and str(o.get("name")) == "Evolving Wilds")
					var key := "%d:%d" % [turn, id]
					if ok and id >= 0 and not _tried.has(key):
						_tried[key] = true
						var abil: Array = o["playableAbilities"] if o.get("playableAbilities") is Array else []
						var idx := Card.to_int(abil[0].get("index"), 0) if abil.size() > 1 else -1
						return GameActions.play_card(id, idx)
			return GameActions.pass_priority()
		"PAY_MANA":
			# Non pagabile in automatico (`canAutoPay` false: il server offre anche magie che non si
			# possono pagare) o AUTO_PAY non è bastato: si annulla.
			if _last_action == "AUTO_PAY" or p.raw.get("canAutoPay") == false:
				return GameActions.cancel() # sempre CANCEL, come il sito (anche con cancelIsDecline)
			return GameActions.auto_pay()
		"DECLARE_ATTACKERS":
			var ids := []
			for o in opts:
				ids.append(Card.to_int(o.get("id")))
			if modes.size() > 1:
				var to := {}
				for id in ids:
					to[id] = Card.to_int(modes[0].get("index"))
				return GameActions.declare_attackers(ids, to)
			return GameActions.declare_attackers(ids)
		"DECLARE_BLOCKERS":
			return GameActions.declare_blockers({}, {} if p.raw.get("blockerMaxAssignments") is Dictionary else null)
		"CHOOSE_TARGETS":
			var n := clampi(maxi(p.min_count, 1), 0, maxi(p.max_count, 1))
			return GameActions.choose_targets(_first_ids(_opponent_first(opts), n))
		"CHOOSE_CARDS":
			if str(p.raw.get("contextType")) == "sideboard":
				var sbs: Variant = p.raw.get("sideboardState")
				print("sideboard: min %d max %d opzioni %d sideboardState %s" % [p.min_count, p.max_count,
					opts.size(), JSON.stringify(sbs) if sbs is Dictionary else "assente"])
				return GameActions.sideboard_submit(_sideboard_main(p, opts))
			var n := clampi(maxi(p.min_count, 1), 0, p.max_count if p.max_count > 0 else opts.size())
			return GameActions.ordered_cards("CHOOSE_CARDS", _first_ids(opts, n))
		"ASSIGN_DAMAGE", "DIVIDE_SHIELD":
			return GameActions.assign_damage(_auto_damage(p, opts))
		"ARRANGE_CARDS":
			var ids := []
			if opts.is_empty():
				for i in p.string_options.size():
					ids.append(i)
			else:
				ids = _first_ids(opts, opts.size())
			return GameActions.ordered_cards("ARRANGE_CARDS", ids)
		"ORDER_BLOCKERS", "ORDER_ATTACKERS", "ORDER_ABILITIES":
			return GameActions.ordered_cards(p.type, _first_ids(opts, opts.size()))
		"YES_NO":
			return GameActions.yes(str(p.string_options[0])) if not p.string_options.is_empty() else GameActions.yes()
		"CHOOSE_NUMBER":
			return GameActions.number("CHOOSE_NUMBER", p.min_count)
		"CHOOSE_MODE":
			var idx := []
			for i in mini(maxi(p.min_count, 1), modes.size()):
				idx.append(Card.to_int(modes[i].get("index"), i))
			return GameActions.choose_modes(idx)
		"CHOOSE_ABILITY":
			var first := Card.to_int(modes[0].get("index"), 0) if not modes.is_empty() else 0
			return GameActions.choose_ability_multi([first]) if p.max_count > 1 else GameActions.number("CHOOSE_ABILITY", first)
		"CHOOSE_COLOR", "CHOOSE_TYPE", "CHOOSE_MANA", "CHOOSE_PILE":
			if not p.string_options.is_empty():
				return GameActions.string_choice(p.type, str(p.string_options[0]))
			if p.type == "CHOOSE_PILE" and p.raw.get("piles") is Array and not p.raw["piles"].is_empty():
				return GameActions.string_choice(p.type, str(p.raw["piles"][0].get("id", "")))
			return GameActions.no()
		"CHOOSE_CARD_NAME":
			var v := str(p.string_options[0]) if not p.string_options.is_empty() else "Forest"
			return GameActions.string_choice(p.type, v)
	print("richiesta non gestita dalla politica: %s (%s)" % [p.type, p.raw.keys()])
	return GameActions.no() if p.string_options.is_empty() else GameActions.yes(str(p.string_options[0]))


## Prima i bersagli dell'avversario (giocatore o sue carte), poi gli altri.
func _opponent_first(opts: Array) -> Array:
	var me := str(_user.get("username", ""))
	var mine_player := -(_ms.local_seat + 1)
	var theirs := []
	var rest := []
	for o in opts:
		if not (o is Dictionary):
			continue
		var id := Card.to_int(o.get("id"), 0)
		var own := str(o.get("ownerName", o.get("controllerName", "")))
		if id == mine_player or (own != "" and own == me):
			rest.append(o)
		elif id < 0 or own != "":
			theirs.append(o)
		else:
			rest.append(o)
	return theirs + rest


static func _first_ids(opts: Array, n: int) -> Array:
	var out := []
	for o in opts:
		if out.size() >= n:
			break
		if o is Dictionary and o.get("id") != null:
			out.append(Card.to_int(o["id"]))
	return out


## Mazzo iniziale del sideboard: submittedMainIds, altrimenti i primi mainCount indici (o min).
static func _sideboard_main(p: PendingAction, opts: Array) -> Array:
	var sb: Dictionary = p.raw.get("sideboardState") if p.raw.get("sideboardState") is Dictionary else {}
	if sb.get("submittedMainIds") is Array and not sb["submittedMainIds"].is_empty():
		return sb["submittedMainIds"]
	var n := Card.to_int(sb.get("mainCount"), p.min_count)
	var out := []
	for i in mini(n, opts.size()):
		out.append(i)
	return out


## Come l'automatico del sito: in ordine, a ognuno min(letale, resto), l'avanzo all'ultimo toccato.
static func _auto_damage(p: PendingAction, opts: Array) -> Array:
	var total := Card.to_int(p.raw.get("maxValue"), 0)
	var out := []
	var rest := total
	var last := -1
	for i in opts.size():
		var lethal: Variant = opts[i].get("lethalDamage") if opts[i] is Dictionary else null
		var give := rest if lethal == null else mini(Card.to_int(lethal), rest)
		out.append(give)
		rest -= give
		if give > 0:
			last = i
	if rest > 0 and not out.is_empty():
		out[maxi(last, 0)] += rest
	return out


# --- osservazione -----------------------------------------------------------------------------

func _on_main_envelope(msg: Dictionary) -> void:
	var type := str(msg.get("type", ""))
	var p: Dictionary = msg.get("payload") if msg.get("payload") is Dictionary else {}
	_bump(_main_any, type)
	var id := str(msg.get("matchId", p.get("matchId", "")))
	if _match_id != "" and id == _match_id:
		_bump(_main_counts, type)
		if _reconnected:
			_bump(_main_after_reconnect, type)
	if _reconnected and type == "GAME_ATTACH_TICKET":
		_attach_sent_after_reconnect += 1
	if type in ["ERROR", "ACTION_ERROR", "ACTION_REFUSED"]:
		print("principale %s: %s" % [type, JSON.stringify(Redact.value(p))])
	match type:
		"REPLAY_READY":
			_replay_ready.append(p)
			print("REPLAY_READY: chiavi %s" % [p.keys()])
		"GAME_OVER":
			if p.get("matchScore") is Dictionary and p["matchScore"].get("isMatchOver") == true:
				_match_over = true
			_record_over("principale", p)
		"CHAT":
			if id == _match_id:
				_chat_echo.append({"payload_keys": p.keys(), "timestamp": msg.get("timestamp"),
					"timestamp_type": type_string(typeof(msg.get("timestamp"))),
					"clientMessageId": p.has("clientMessageId"), "senderRole": p.get("senderRole")})
		"CHAT_REFUSED":
			_chat_refused.append(Redact.value(p))


func _on_event(e: Dictionary) -> void:
	if _stops.on_event(e, _ms.state):
		_send_stops.call_deferred()
	if e.get("type") == "GAME_OUTCOME":
		var safe := {}
		for k in e:
			if not (e[k] is Dictionary or e[k] is Array):
				safe[k] = e[k]
			else:
				safe[k] = "<%s>" % type_string(typeof(e[k]))
		_outcomes.append(safe)
		print("GAME_OUTCOME: %s" % [JSON.stringify(Redact.value(safe))])


func _record_over(where: String, p: Dictionary) -> void:
	var info := {"where": where, "keys": p.keys()}
	for k in ["winner", "winnerId", "winnerIndex", "winnerSeat", "winnerName", "reason", "result",
			"gameNumber", "isDraw", "loser", "loserId"]:
		if p.has(k):
			info[k] = p[k]
	if p.get("matchScore") is Dictionary:
		info["matchScore"] = p["matchScore"]
	var seat := _ms.local_seat if _ms != null else -1
	var players: Array = _ms.state.players if _ms != null and _ms.state != null else []
	info["outcome_for"] = GameOverPanel.outcome_for(p, seat, -1, players.size(), players)
	_game_overs.append(info)
	print("GAME_OVER (%s): %s" % [where, JSON.stringify(Redact.value(info))])


func _verify_chat() -> void:
	var cid := GameScreen._uuid()
	var ok := _sock.send("CHAT", {"message": "gl hf", "matchId": _match_id, "clientMessageId": cid})
	print("CHAT inviato: %s" % ok)
	await _wait(func() -> bool: return not _chat_echo.is_empty() or not _chat_refused.is_empty(), 8.0)
	print("CHAT eco: %s, rifiuti: %s" % [JSON.stringify(_chat_echo), JSON.stringify(_chat_refused)])
	var r := await _api.request(HTTPClient.METHOD_GET, "/api/matches/%s/backlog" % _match_id)
	print("backlog sull'origine principale: status %d %s" % [r.status,
		str(r.data.get("code", "")) if r.data is Dictionary else ""])
	r = await _api.request(HTTPClient.METHOD_GET, _sock.cell_origin.trim_suffix("/")
		+ "/api/matches/%s/backlog" % _match_id, null, _sock.cell_bearer)
	print("backlog sulla cell (Bearer): status %d, chiavi %s" % [r.status,
		(r.data as Dictionary).keys() if r.data is Dictionary else type_string(typeof(r.data))])
	if r.ok and r.data is Dictionary and r.data.get("chat") is Array and not r.data["chat"].is_empty():
		var c: Dictionary = r.data["chat"][0]
		print("backlog chat: chiavi %s, ts %s (%s)" % [c.keys(), c.get("ts"), type_string(typeof(c.get("ts")))])


## Secondo ospite che guarda la propria partita contro il bot.
func _verify_spectate() -> void:
	var api2 := ApiClient.from_config(ClientConfig.load_config())
	root.add_child(api2)
	if not await _guest(api2, SPECTATOR_JAR):
		print("spectate: secondo ospite non creato, verifica saltata")
		return
	var sock2 := EndstepSocket.new()
	root.add_child(sock2)
	var seen := {}
	sock2.envelope_received.connect(func(m: Dictionary) -> void:
		var p: Dictionary = m.get("payload") if m.get("payload") is Dictionary else {}
		if str(m.get("matchId", p.get("matchId", ""))) == _match_id:
			_bump(seen, str(m.get("type", ""))))
	sock2.connect_gateway(api2.jar)
	if not await _wait(func() -> bool: return sock2.state == "ready", 20.0):
		print("spectate: socket del secondo ospite non pronto")
		sock2.close()
		return
	var r := await api2.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate" % _match_id)
	var shape := {}
	if r.data is Dictionary:
		for k in r.data:
			shape[k] = type_string(typeof(r.data[k]))
	print("spectate POST: status %d, chiavi %s" % [r.status, JSON.stringify(shape)])
	if r.ok and r.data is Dictionary and r.data.get("state") is Dictionary:
		var st: Dictionary = r.data["state"]
		print("spectate state: players %d, pendingAction %s, stateSeq %s" % [
			(st.get("players", []) as Array).size(), st.get("pendingAction") != null, st.get("stateSeq")])
	await _wait(func() -> bool: return false, 12.0)
	print("spectate: messaggi sul socket del secondo ospite (nostro matchId): %s" % JSON.stringify(seen))
	var l := await api2.request(HTTPClient.METHOD_POST, "/api/matches/%s/spectate/leave" % _match_id)
	print("spectate leave: status %d" % l.status)
	sock2.close()
	await api2.request(HTTPClient.METHOD_POST, "/api/auth/logout", {})


## Chiude il socket principale come una caduta di rete e conta cosa arriva dopo la riconnessione.
func _verify_reconnect() -> void:
	print("reconnect: chiudo il socket principale (turno %d)" % _ms.state.turn_number)
	var before := _main_counts.duplicate()
	_sock._schedule_retry(0.5)
	await _wait(func() -> bool: return _sock.state == "ready", 20.0)
	_reconnected = true
	print("reconnect: principale di nuovo pronto (%s); stato MatchService %s" % [_sock.state, _ms.status])
	await _wait(func() -> bool: return false, 15.0)
	print("reconnect: prima %s, dopo %s, GAME_ATTACH_TICKET dopo: %d" % [
		JSON.stringify(before), JSON.stringify(_main_after_reconnect), _attach_sent_after_reconnect])


# --- deck, ospite, replay ------------------------------------------------------------------------

func _guest(api: ApiClient, jar_path: String) -> bool:
	var jar := CookieJar.load(jar_path)
	if not jar.is_empty():
		api.jar = jar
		var me := await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
		if me.status == 200 and me.data is Dictionary and me.data.get("user") is Dictionary \
				and BotMatch.is_guest(me.data["user"]):
			if jar_path == JAR_PATH:
				_user = me.data["user"]
			print("OK ospite riusato")
			return true
		DirAccess.remove_absolute(ProjectSettings.globalize_path(jar_path))
	api.jar = CookieJar.new()
	var r := await api.request(HTTPClient.METHOD_POST, "/api/auth/guest", "{}")
	if not r.ok or api.jar.is_empty():
		print("POST /api/auth/guest: status %d" % r.status)
		return false
	var me2 := await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
	if not (me2.data is Dictionary and me2.data.get("user") is Dictionary and BotMatch.is_guest(me2.data["user"])):
		print("l'account creato non risulta un ospite: stop")
		return false
	if jar_path == JAR_PATH:
		_user = me2.data["user"]
	api.jar.save(jar_path)
	print("OK ospite creato")
	return true


func _make_deck() -> bool:
	var cards := []
	if _deck_kind == "forest":
		cards = [{"name": "Forest", "quantity": 60}]
	else:
		for c in MIX_DECK:
			cards.append({"name": c[0], "quantity": c[1]})
	var r := await _api.request(HTTPClient.METHOD_POST, "/api/decks", {"name": "bot-game",
		"format": "constructed", "cards": cards, "sideboard": [{"name": "Naturalize", "quantity": 2}]})
	if not r.ok or not (r.data is Dictionary) or str(r.data.get("id", "")) == "":
		print("POST /api/decks: status %d %s" % [r.status, JSON.stringify(Redact.value(r.data))])
		return false
	_deck_id = str(r.data["id"])
	var l := await _api.request(HTTPClient.METHOD_GET, "/api/decks")
	var shape: Variant = type_string(typeof(l.data))
	if l.data is Array and not l.data.is_empty() and l.data[0] is Dictionary:
		shape = ["Array", (l.data[0] as Dictionary).keys()]
	elif l.data is Dictionary:
		shape = ["Dictionary", (l.data as Dictionary).keys()]
	print("OK deck creato (%s); GET /api/decks: %d, forma %s, BotMatch.parse_decks %d" % [
		_deck_kind, l.status, JSON.stringify(shape), BotMatch.parse_decks(l.data).size()])
	return true


func _download_replay() -> void:
	var id := ""
	for p in _replay_ready:
		for k in ["replayId", "id"]:
			if str(p.get(k, "")) != "":
				id = str(p[k])
	var r := await _api.request(HTTPClient.METHOD_GET, "/api/me/replays?limit=5")
	var list: Variant = r.data
	if list is Dictionary:
		for k in ["replays", "data", "items"]:
			if list.get(k) is Array:
				list = list[k]
				break
	if list is Array and not list.is_empty() and list[0] is Dictionary:
		print("GET /api/me/replays: chiavi %s" % [(list[0] as Dictionary).keys()])
		for e in list:
			if str(e.get("matchId", e.get("match_id", ""))) == _match_id:
				id = str(e.get("id", e.get("replayId", id)))
				break
		if id == "":
			id = str(list[0].get("id", ""))
	else:
		print("GET /api/me/replays: status %d, %s" % [r.status, type_string(typeof(r.data))])
	if id == "":
		print("replay non trovato")
		return
	var f := await _api.request(HTTPClient.METHOD_GET, "/api/replays/%s/file" % id.uri_encode())
	if not f.ok or f.raw.size() < 2:
		print("download del replay: status %d" % f.status)
		return
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	var path := "%s/bot_%s.esreplay" % [OUT_DIR, stamp]
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_buffer(f.raw)
	fa.close()
	print("REPLAY salvato: %s (%d byte)" % [ProjectSettings.globalize_path(path), f.raw.size()])


## Abbandona le partite ancora attive dell'ospite (GET /api/matches/active), senza giocarne.
func _concede_active() -> void:
	var r := await _api.request(HTTPClient.METHOD_GET, "/api/matches/active")
	var list: Variant = r.data
	if list is Dictionary:
		for k in ["matches", "data", "items"]:
			if list.get(k) is Array:
				list = list[k]
	print("GET /api/matches/active: status %d, %s" % [r.status, JSON.stringify(Redact.value(list)) if list is Array and list.size() < 5 else type_string(typeof(list))])
	if not (list is Array):
		return
	for m in list:
		var id := str(m.get("matchId", m.get("id", ""))) if m is Dictionary else str(m)
		if id == "":
			continue
		_match_id = id
		_match_over = false
		var ok := _sock.send("GAME_ACTION", Messages.game_action(id, GameActions.concede_match())["payload"])
		var done := await _wait(func() -> bool: return _match_over, 10.0, true)
		print("CONCEDE_MATCH %s: inviato %s, fine match %s" % [id, ok, done])
	_match_id = ""
	var after := await _api.request(HTTPClient.METHOD_GET, "/api/matches/active")
	print("dopo: GET /api/matches/active -> %d %s" % [after.status, JSON.stringify(Redact.value(after.data))])


## Scarica tutti i replay dell'ospite che mancano in OUT_DIR (nessuna partita).
func _fetch_all_replays() -> void:
	var r := await _api.request(HTTPClient.METHOD_GET, "/api/me/replays?limit=20")
	var list: Variant = r.data
	if list is Dictionary:
		print("GET /api/me/replays: oggetto con chiavi %s" % [(list as Dictionary).keys()])
		for k in ["replays", "data", "items"]:
			if list.get(k) is Array:
				list = list[k]
				break
	if not (list is Array):
		print("GET /api/me/replays: status %d" % r.status)
		return
	for e in list:
		var id := str(e.get("id", ""))
		var path := "%s/replay_%s.esreplay" % [OUT_DIR, id]
		if id == "" or FileAccess.file_exists(path):
			continue
		await _wait(func() -> bool: return false, 1.0)
		var f := await _api.request(HTTPClient.METHOD_GET, "/api/replays/%s/file" % id.uri_encode())
		if f.ok and f.raw.size() > 2:
			var fa := FileAccess.open(path, FileAccess.WRITE)
			fa.store_buffer(f.raw)
			fa.close()
		print("replay %s (%s, gare %s, completo %s): %d byte, status %d" % [id, e.get("result"),
			e.get("games"), e.get("complete"), f.raw.size(), f.status])


func _report() -> void:
	print("--- riepilogo ---")
	print("richieste viste: %s" % JSON.stringify(_types_seen))
	print("azioni inviate: %s" % JSON.stringify(_actions_sent))
	print("principale (nostro matchId): %s" % JSON.stringify(_main_counts))
	print("socket di partita: %s" % JSON.stringify(_game_counts))
	print("GAME_OVER: %d, GAME_OUTCOME: %d, rifiuti: %d" % [_game_overs.size(), _outcomes.size(), _rejections])
	print("PRIORITY nelle fasi principali del proprio turno: %s" % JSON.stringify(_main_priority))


# --- supporto ---------------------------------------------------------------------------------

func _abort(why: String) -> void:
	print("FAIL " + Redact.text(why))
	_done = true
	_cleanup_and_quit(1)


func _cleanup_and_quit(code: int) -> void:
	# CONCEDE_MATCH una volta sola: se è già partito non si rimanda.
	if _match_id != "" and _sock != null and not _match_over and not _concede_match_sent:
		var ok := _sock.send("GAME_ACTION", Messages.game_action(_match_id, GameActions.concede_match())["payload"])
		print("pulizia: CONCEDE_MATCH inviato %s" % ok)
		await _wait(func() -> bool: return _match_over, 8.0, true)
	if _deck_id != "":
		var r := await _api.request(HTTPClient.METHOD_DELETE, "/api/decks/" + _deck_id)
		print("pulizia: DELETE deck -> %d" % r.status)
	if _ms != null:
		_ms.queue_free()
	if _sock != null:
		_sock.close()
	if _api != null and not _api.jar.is_empty():
		_api.jar.save(JAR_PATH)
	quit(code)


func _wait(cond: Callable, timeout: float, ignore_done := false) -> bool:
	var limit := _elapsed + timeout
	while _elapsed < limit and (ignore_done or not _done):
		if cond.call():
			return true
		await process_frame
	return cond.call()


static func _bump(d: Dictionary, k: String) -> void:
	d[k] = int(d.get(k, 0)) + 1
