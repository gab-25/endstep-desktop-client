extends SceneTree
## Uso: bash scripts/godot.sh -s tools/game_screen_snapshot.gd -- [--kind=over|lose|menu|confirm|chat|reconnect|hover|hover_chat|hover_text|hand|hover_hand|stack|anim_cast|anim_damage|anim_death|anim_draw|anim_attack|anim_tap] [--wait=ms] [--at=ms]
## hover: anteprima di Avenging Hunter (immagine); hover_chat: con la chat aperta; hover_text:
## riquadro di testo di ripiego (anteprima senza catalogo).
## hand: mano di 7 carte a ventaglio; hover_hand: la stessa con il mouse sulla quarta carta;
## stack: due oggetti nella pila con la miniatura. anim_*: un fotogramma a metà animazione,
## `--at` millisecondi dopo l'evento (di base a metà della sua durata), contati in fotogrammi a
## 60 al secondo: per un tempo esatto lanciare con `--fixed-fps 60 --disable-vsync` (una finestra
## coperta riceve pochi fotogrammi e le animazioni restano indietro).
## GameScreen con uno stato sintetico (quello di decision_snapshot) e un feed finto. Salva
## user://screenshots/game_screen_<kind>.png. Serve un display, non --headless.

const Snap := preload("res://tools/decision_snapshot.gd")


class FeedStub:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		prompt = state.pending_action
		state_changed.emit(state)
		prompt_changed.emit(prompt)
	## Come MatchService: con questo metodo le file delle fasi mostrano gli stop e accettano clic.
	func set_phase_stops(_my: Array, _opp: Array, _apu: Dictionary = {}) -> void:
		pass


func _init() -> void:
	var kind := "over"
	var wait_ms := 0
	var at_ms := -1
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--kind="):
			kind = a.substr(7)
		elif a.begins_with("--wait="):
			wait_ms = a.substr(7).to_int()
		elif a.begins_with("--at="):
			at_ms = a.substr(5).to_int()
	await process_frame
	var feed := FeedStub.new()
	feed.local_seat = 1
	root.add_child(feed)
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.match_id = "m1"
	root.add_child(screen)
	screen.open_feed(feed)
	var st := Snap._state("priority")
	if kind in ["hand", "hover_hand"] or kind.begins_with("anim_"):
		_big_hand(st)
	if kind == "stack":
		st["stack"] = [
			{"sourceCard": {"id": 70, "name": "Lead the Stampede", "types": ["Sorcery"], "controllerId": "1"},
				"abilityDescription": "Lead the Stampede", "controllerId": "1"},
			{"sourceCard": {"id": 71, "name": "Fyndhorn Elves", "types": ["Creature"], "power": 1,
				"toughness": 1, "controllerId": "0"}, "abilityDescription": "Fyndhorn Elves", "controllerId": "0"}]
	feed.push(st)
	await process_frame
	await process_frame
	match kind:
		"over":
			feed.game_over.emit({"matchScore": {"isMatchOver": true, "gamesPerMatch": 3, "player0Wins": 1, "player1Wins": 2}})
		"lose":
			feed.game_over.emit({"matchScore": {"isMatchOver": true, "gamesPerMatch": 3, "player0Wins": 2, "player1Wins": 1}})
		"menu":
			screen.menu().toggle_button().pressed.emit()
		"confirm":
			screen.menu().match_button().pressed.emit()
		"chat":
			screen.chat().set_open(true)
			screen.apply_backlog({"chat": [
				{"messageId": "a", "username": "Player A", "message": "Good luck, have fun", "userId": "0"},
				{"messageId": "b", "username": "Player B", "message": "You too, gl hf", "userId": "1"}]})
		"reconnect":
			feed.connection_changed.emit("reconnecting")
	match kind:
		"hover", "hover_chat", "hover_text":
			if kind == "hover_chat":
				screen.chat().set_open(true)
				await process_frame
			if kind == "hover_text":
				screen.table().preview().catalog = null
			screen.table().view_for(11).hovered.emit(11, true)
	var deadline := Time.get_ticks_msec() + wait_ms
	while Time.get_ticks_msec() < deadline:
		await process_frame
	if kind.begins_with("anim_"):
		await _animate(screen, feed, st, kind, at_ms)
		_save(kind)
		return
	if kind == "hover_hand":
		# La carta sale in 0,22 s: si aspetta la fine del movimento.
		screen.table().view_for(63).hovered.emit(63, true)
		var until := Time.get_ticks_msec() + 400
		while Time.get_ticks_msec() < until:
			await process_frame
	if kind.begins_with("hover") and kind != "hover_hand":
		# Il mouse vero sulla finestra può aver spostato o chiuso l'anteprima nel frattempo.
		screen.table().view_for(11).hovered.emit(11, true)
	for i in 10:
		await process_frame
	_save(kind)


func _save(kind: String) -> void:
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/game_screen_%s.png" % kind
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)


## Mano di 7 carte (immagini già in cache), quattro giocabili.
static func _big_hand(st: Dictionary) -> void:
	var names := ["Forest", "Elvish Mystic", "Timberwatch Elf", "Avenging Hunter", "Lead the Stampede",
		"Elvish Visionary", "Generous Ent"]
	var hand: Array = []
	var opts: Array = []
	for i in names.size():
		var types: Array = ["Land"] if names[i] == "Forest" else (["Sorcery"] if names[i] == "Lead the Stampede" else ["Creature"])
		hand.append(Snap._card(60 + i, names[i], {"zone": "Hand", "types": types}))
		if i in [0, 1, 3, 5]:
			opts.append({"id": 60 + i, "name": names[i], "zone": "Hand"})
	st["players"][1]["hand"] = hand
	st["players"][1]["handSize"] = hand.size()
	if st.get("pendingAction") is Dictionary:
		st["pendingAction"]["cardOptions"] = opts


## Avvia l'animazione `kind` e aspetta `at_ms` (di base metà della durata dell'evento).
func _animate(screen: GameScreen, feed: FeedStub, st: Dictionary, kind: String, at_ms: int) -> void:
	var t := screen.table()
	var an := t.event_animator()
	var ev := {}
	match kind:
		"anim_cast":
			ev = {"type": "SPELL_CAST", "cardId": 63, "cardName": "Avenging Hunter", "playerIndex": "1"}
		"anim_damage":
			ev = {"type": "CARD_DAMAGED", "targetCardId": 10, "amount": 5, "cardName": "Baleful Strix"}
		"anim_death":
			ev = {"type": "CARD_ZONE_CHANGE", "cardId": 12, "cardName": "Llanowar Elves",
				"fromZone": "Battlefield", "toZone": "Graveyard", "zoneOwnerIndex": "1"}
		"anim_draw":
			ev = {"type": "CARD_ZONE_CHANGE", "fromZone": "Library", "toZone": "Hand", "zoneOwnerIndex": "1"}
		"anim_attack":
			ev = {"type": "ATTACKERS_DECLARED", "attackerIds": [11], "amount": 1, "playerIndex": "1"}
	# Stato nuovo (come dal server): non si modifica quello già mostrato.
	st = st.duplicate(true)
	if kind == "anim_tap":
		for c in st["players"][1]["battlefield"]:
			if c.get("name") == "Forest":
				c["tapped"] = true
		feed.push(st)
		if at_ms < 0:
			at_ms = int(EventAnimator.TAP_TIME * 1000.0 * 0.35)
	else:
		ev["sequenceNumber"] = 1
		an.enqueue(ev)
		if kind == "anim_death":
			st["players"][1]["battlefield"] = st["players"][1]["battlefield"].filter(
					func(c: Dictionary) -> bool: return c.get("id") != 12)
			feed.push(st)
		if kind == "anim_draw":
			st["players"][1]["hand"].append(Snap._card(67, "Fyndhorn Elves", {"zone": "Hand"}))
			st["players"][1]["handSize"] = st["players"][1]["hand"].size()
			feed.push(st)
		if kind == "anim_attack":
			for c in st["players"][1]["battlefield"]:
				if c.get("id") == 11:
					c["isAttacking"] = true
					c["tapped"] = true
			feed.push(st)
		if at_ms < 0:
			at_ms = int(an.duration_for(ev) * 500.0)
	for i in int(ceil(at_ms * 60.0 / 1000.0)):
		await process_frame
