extends SceneTree
## Uso: bash scripts/godot.sh -s tools/decision_snapshot.gd -- [--kind=blockers|attackers|targets|priority|yesno|number|ability|type|mode|name|mulligan|library|scry|damage|sideboard|generic|commander4p|commander4p_focus|commander3p] [--wait=ms] [--ladder] [--hold] [--auto=end_turn|before_my_turn|action]
## commander4p/commander3p: tavolo a più giocatori dalla fixture reale `game_state_4p.json`
## (con qualche creatura in più, sintetica) e una dichiarazione di attacco con più difensori.
## Tavolo con uno stato sintetico e una decisione sul tavolo (come il mockup "Sul tavolo:
## bloccanti" di `mockup-decisioni-9c34.html`), guidata dal DecisionController; mulligan,
## library, scry, damage, sideboard e generic sono le finestre sopra il tavolo. Salva
## user://screenshots/decision_<kind>.png (con --ladder la scala delle fasi è aperta, come con il
## tasto L: decision_<kind>_ladder.png). Serve un display, non --headless.


class SnapFeed:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		prompt = state.pending_action
		can_act = true
		state_changed.emit(state)
		prompt_changed.emit(prompt)
	func send_action(_a: Dictionary) -> bool:
		return false
	## Come MatchService: con questo metodo la scala delle fasi mostra gli stop e accetta clic.
	func set_phase_stops(_my: Array, _opp: Array, _apu: Dictionary = {}) -> void:
		pass


static func _card(id: int, name: String, extra := {}) -> Dictionary:
	var d := {"id": id, "name": name, "types": ["Creature"], "tapped": false, "zone": "Battlefield"}
	d.merge(extra, true)
	return d


static func _land(id: int, name: String, tapped := false) -> Dictionary:
	return _card(id, name, {"types": ["Land"], "tapped": tapped})


static func _state(kind: String) -> Dictionary:
	var opp_bf: Array = [_land(40, "Swamp", true), _land(41, "Swamp", true), _land(42, "Swamp", true),
		_land(43, "Swamp"), _card(44, "Baleful Strix", {"types": ["Artifact", "Creature"], "power": 1, "toughness": 1})]
	var my_bf: Array = [_land(1, "Forest"), _land(2, "Forest"), _land(3, "Forest"), _land(4, "Forest"),
		_card(10, "Generous Ent", {"power": 5, "toughness": 7}),
		_card(12, "Llanowar Elves", {"power": 1, "toughness": 1}),
		_card(11, "Avenging Hunter", {"power": 5, "toughness": 5})]
	var hand: Array = [_card(60, "Elvish Visionary", {"zone": "Hand"}), _card(61, "Forest", {"zone": "Hand", "types": ["Land"]})]
	var pending := {}
	var extra := {}
	match kind:
		"blockers":
			opp_bf.append(_card(20, "Chittering Rats", {"isAttacking": true, "tapped": true, "power": 2, "toughness": 2}))
			opp_bf.append(_card(21, "Troll of Khazad-dûm", {"isAttacking": true, "tapped": true, "power": 6, "toughness": 5}))
			pending = {"type": "DECLARE_BLOCKERS", "message": "Declare blockers", "cardOptions": [
				{"id": 10, "name": "Generous Ent", "zone": "Battlefield"},
				{"id": 11, "name": "Avenging Hunter", "zone": "Battlefield"},
				{"id": 12, "name": "Llanowar Elves", "zone": "Battlefield"}],
				"min": 0, "max": 3, "contextType": "combat", "promptVersion": 50}
			extra = {"activePlayerId": "0", "phase": "DECLARE_BLOCKERS", "step": "COMBAT_DECLARE_BLOCKERS"}
		"attackers":
			pending = {"type": "DECLARE_ATTACKERS", "message": "Declare attackers", "cardOptions": [
				{"id": 10, "name": "Generous Ent", "zone": "Battlefield"},
				{"id": 11, "name": "Avenging Hunter", "zone": "Battlefield"},
				{"id": 12, "name": "Llanowar Elves", "zone": "Battlefield"}],
				"min": 0, "max": 3, "contextType": "combat", "promptVersion": 50}
			extra = {"phase": "DECLARE_ATTACKERS", "step": "COMBAT_DECLARE_ATTACKERS"}
		"targets":
			pending = {"type": "CHOOSE_TARGETS",
				"message": "Choose target artifact or enchantment an opponent controls.",
				"cardOptions": [{"id": 44, "name": "Baleful Strix", "zone": "Battlefield"}],
				"min": 1, "max": 1, "sourceCardName": "Masked Vandal", "promptVersion": 373}
		"yesno":
			pending = {"type": "YES_NO", "message": "Play first or draw first?",
				"stringOptions": ["Play first", "Draw first"], "promptVersion": 5}
		"number":
			pending = {"type": "CHOOSE_NUMBER", "message": "Choose a number", "sourceCardName": "Fireball",
				"min": 0, "max": 7, "promptVersion": 6}
		"ability":
			pending = {"type": "CHOOSE_ABILITY", "message": "Choose an ability", "sourceCardName": "Cryptic Coat",
				"modeOptions": [{"index": 0, "description": "{1}: Draw a card"},
					{"index": 1, "description": "{2}{U}: Return Cryptic Coat to its owner's hand"}], "promptVersion": 7}
		"type":
			pending = {"type": "CHOOSE_TYPE", "message": "Choose a creature type", "sourceCardName": "Cavern of Souls",
				"stringOptions": ["Creature", "Land", "Elf", "Goblin", "Human"], "promptVersion": 8}
		"mode":
			pending = {"type": "CHOOSE_MODE", "message": "Choose two", "sourceCardName": "Cryptic Command",
				"min": 2, "max": 2, "cancellable": true, "modeOptions": [
					{"index": 0, "description": "Counter target spell"}, {"index": 1, "description": "Return target permanent to its owner's hand"},
					{"index": 2, "description": "Tap all creatures your opponents control"}, {"index": 3, "description": "Draw a card"}],
				"promptVersion": 9}
		"name":
			pending = {"type": "CHOOSE_CARD_NAME", "message": "Choose a card name", "sourceCardName": "Pithing Needle",
				"promptVersion": 10}
		"mulligan":
			hand = []
			for nm in ["Forest", "Llanowar Elves", "Quirion Ranger", "Forest", "Timberwatch Elf",
					"Lead the Stampede", "Avenging Hunter"]:
				var t: Array = ["Land"] if nm == "Forest" else (["Sorcery"] if nm == "Lead the Stampede" else ["Creature"])
				# Come il server: power/toughness 0 anche per terre e stregonerie.
				hand.append(_card(60 + hand.size(), nm, {"zone": "Hand", "types": t, "power": 0 if t != ["Creature"] else 2,
					"toughness": 0 if t != ["Creature"] else 2}))
			pending = {"type": "MULLIGAN", "message": "Keep this 7-card hand, or mulligan?",
				"stringOptions": ["Keep 7", "Mulligan"], "promptVersion": 3}
			extra = {"turnNumber": 1, "phase": "BEGINNING", "step": "UPKEEP"}
		"library":
			var opts: Array = []
			for nm in ["Forest", "Forest", "Forest", "Elvish Mystic", "Priest of Titania", "Generous Ent",
					"Winding Way", "Lead the Stampede", "Timberwatch Elf", "Quirion Ranger"]:
				var t: Array = ["Land"] if nm == "Forest" else (["Sorcery"] if nm in ["Winding Way", "Lead the Stampede"] else ["Creature"])
				opts.append({"id": 200 + opts.size(), "name": nm, "zone": "Library", "types": t})
			pending = {"type": "CHOOSE_CARDS", "message": "Search your library for a Forest card",
				"cardOptions": opts, "min": 0, "max": 1, "sourceCardName": "Land Grant", "promptVersion": 90}
		"scry":
			pending = {"type": "ARRANGE_CARDS", "message": "Arrange cards for Scry",
				"cardOptions": [{"id": 134, "name": "Winding Way", "zone": "Library", "types": ["Sorcery"]},
					{"id": 76, "name": "Generous Ent", "zone": "Library", "types": ["Creature"]}],
				"min": 0, "max": 2, "sourceCardName": "Undercity", "contextType": "scry", "promptVersion": 423}
		"damage":
			pending = {"type": "ASSIGN_DAMAGE",
				"message": "Avenging Hunter deals 11 damage — divide it among the blockers; assign lethal to each before it tramples over.",
				"cardOptions": [
					{"id": 21, "name": "Troll of Khazad-dûm", "zone": "Battlefield", "types": ["Creature"],
						"power": "6", "toughness": "5", "lethalDamage": 6},
					{"id": 20, "name": "Chittering Rats", "zone": "Battlefield", "types": ["Creature"],
						"power": "2", "toughness": "2", "lethalDamage": 2},
					{"id": -1, "name": "Opponent (defender)", "zone": "Defender", "types": ["Player"]}],
				"min": 3, "max": 3, "maxValue": 11, "sourceCardName": "Avenging Hunter",
				"contextType": "combat_damage", "promptVersion": 409}
			extra = {"phase": "COMBAT_DAMAGE", "step": "COMBAT_DAMAGE"}
		"sideboard":
			var deck := {"Forest": 16, "Llanowar Elves": 4, "Elvish Mystic": 4, "Quirion Ranger": 4,
				"Timberwatch Elf": 4, "Avenging Hunter": 4, "Generous Ent": 4, "Lead the Stampede": 4,
				"Winding Way": 4, "Priest of Titania": 4, "Land Grant": 4, "Masked Vandal": 4}
			var side := {"Lignify": 3, "Faerie Macabre": 4, "Gleeful Sabotage": 4, "Moment's Peace": 4}
			var cards: Array = []
			for group in [deck, side]:
				for nm in group:
					for i in group[nm]:
						cards.append({"id": cards.size(), "name": nm, "zone": "Sideboard", "types": ["Creature"]})
			pending = {"type": "CHOOSE_CARDS", "message": "Sideboard for You", "cardOptions": cards,
				"min": 60, "max": 75, "contextType": "sideboard", "promptVersion": 441,
				"sideboardState": {"self": "EDITING", "opponent": "SUBMITTED", "sealed": false,
					"deadlineMs": 1798380000000 + 87000, "mainCount": 60, "mode": "SIDEBOARD"}}
			extra = {"sideboarding": true, "clock": {"serverNowMs": 1798380000000},
				"matchScore": {"gamesPlayed": 1, "gameNumber": 2}}
		"generic":
			pending = {"type": "VOTE", "message": "Will of the council — vote for grace or condemnation.",
				"stringOptions": ["Grace", "Condemnation"], "sourceCardName": "Council's Judgment", "promptVersion": 11}
		_:
			pending = {"type": "PRIORITY", "message": "Choose a spell or ability to play, or pass priority",
				"cardOptions": [{"id": 60, "name": "Elvish Visionary", "zone": "Hand"},
					{"id": 61, "name": "Forest", "zone": "Hand"}],
				"min": 0, "max": 0, "canUndo": true, "promptVersion": 60}
	var d := {
		"gameId": "snap", "phase": "MAIN1", "step": "MAIN1", "turnNumber": 7, "sequenceNumber": 1,
		"activePlayerId": "1", "priorityPlayerId": "1",
		"players": [
			{"id": "0", "name": "Opponent", "life": 14, "librarySize": 38, "handSize": 3,
				"battlefield": opp_bf, "graveyard": [], "exile": []},
			{"id": "1", "name": "You", "life": 17, "librarySize": 40, "handSize": hand.size(),
				"hand": hand, "battlefield": my_bf, "graveyard": [], "exile": []},
		],
		"stack": [], "pendingAction": pending,
	}
	d.merge(extra, true)
	return d


## Stato reale a 4 giocatori (fixture) con qualche permanente in più per riempire il tavolo.
static func _multiplayer_state(kind: String) -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/game_state_4p.json"))
	var players: Array = d["players"]
	if kind == "commander3p":
		players.pop_back()
	var me: Dictionary = players[0]
	me["battlefield"] = [_land(1, "Forest"), _land(2, "Forest", true), _land(3, "Forest", true),
		_card(10, "Generous Ent", {"power": 5, "toughness": 7}),
		_card(11, "Avenging Hunter", {"power": 5, "toughness": 5}),
		_card(12, "Llanowar Elves", {"power": 1, "toughness": 1})]
	me["commanderDamage"] = [{"fromCommanderCardId": 36, "fromCommanderName": "Marwyn, the Nurturer", "amount": 6}]
	players[1]["battlefield"].append_array([_land(30, "Forest"), _card(31, "Elvish Mystic", {"power": 1, "toughness": 1})])
	players[2]["battlefield"].append_array([_land(32, "Forest", true), _land(33, "Forest", true),
		_card(34, "Craterhoof Behemoth", {"power": 5, "toughness": 5}), _card(35, "Eternal Witness", {"power": 2, "toughness": 1}),
		_card(36, "Marwyn, the Nurturer", {"power": 3, "toughness": 3, "isCommander": true})])
	players[2]["commandZone"] = [players[2]["commandZone"][1]]
	d["activePlayerId"] = "0"
	d["turnNumber"] = 7
	d["phase"] = "COMBAT_DECLARE_ATTACKERS"
	d["step"] = "COMBAT_DECLARE_ATTACKERS"
	var defenders: Array = []
	for i in range(1, players.size()):
		defenders.append({"index": i - 1, "description": "%s (Player)" % players[i]["name"]})
	d["pendingAction"] = null if kind == "commander4p_focus" else {"type": "DECLARE_ATTACKERS",
		"message": "Declare attackers", "cardOptions": [
			{"id": 10, "name": "Generous Ent", "zone": "Battlefield"},
			{"id": 11, "name": "Avenging Hunter", "zone": "Battlefield"},
			{"id": 12, "name": "Llanowar Elves", "zone": "Battlefield"}],
		"modeOptions": defenders, "min": 0, "max": 3, "contextType": "combat", "promptVersion": 50}
	return d


func _init() -> void:
	var kind := "blockers"
	var wait_ms := 4000
	var ladder := false
	var hold := false
	var auto := ""
	for a in OS.get_cmdline_user_args():
		if a == "--ladder":
			ladder = true
		if a == "--hold":
			hold = true
		if a.begins_with("--auto="):
			auto = a.substr(7)
		if a.begins_with("--kind="):
			kind = a.substr(7)
		elif a.begins_with("--wait="):
			wait_ms = a.substr(7).to_int()
	await process_frame # gli autoload sono pronti solo dopo il primo frame
	var feed := SnapFeed.new()
	feed.local_seat = 1
	root.add_child(feed)
	var table: Table = load("res://scenes/game/table.tscn").instantiate()
	root.add_child(table)
	table.set_feed(feed)
	var ctl := DecisionController.new()
	root.add_child(ctl)
	ctl.bind(feed, table)
	if kind.begins_with("commander"):
		feed.local_seat = 0
		feed.push(_multiplayer_state(kind))
	else:
		feed.push(_state(kind))
	await process_frame
	await process_frame
	match kind:
		"commander4p", "commander3p":
			table.card_clicked.emit(10, MOUSE_BUTTON_LEFT) # contro Player B
			table.player_clicked.emit(2, MOUSE_BUTTON_LEFT) # poi contro Player C
			table.card_clicked.emit(11, MOUSE_BUTTON_LEFT)
		"commander4p_focus":
			table.toggle_focus(2)
		"blockers": # come il mockup: Ent su Rats, Hunter su Troll, Elves non blocca
			table.card_clicked.emit(10, MOUSE_BUTTON_LEFT)
			table.card_clicked.emit(20, MOUSE_BUTTON_LEFT)
			table.card_clicked.emit(11, MOUSE_BUTTON_LEFT)
			table.card_clicked.emit(21, MOUSE_BUTTON_LEFT)
		"attackers":
			table.card_clicked.emit(10, MOUSE_BUTTON_LEFT)
			table.card_clicked.emit(11, MOUSE_BUTTON_LEFT)
		"number":
			for i in 4:
				ctl.decision_bar().step_number(1)
		"mode":
			ctl.decision_bar().button("Counter target spell").set_pressed(true)
			ctl.decision_bar().button("Draw a card").set_pressed(true)
		"library":
			ctl.overlays.body().toggle(203)
		"scry":
			ctl.overlays.body().toggle(76)
		"sideboard":
			ctl.overlays.body().swap(60) # Lignify dentro
			ctl.overlays.body().swap(16) # Llanowar Elves fuori
		"name":
			ctl.decision_bar().type_name("Lightning B")
			ctl.decision_bar()._show_suggestions(["Lightning Bolt", "Lightning Helix", "Lightning Greaves"])
	if ladder:
		table.phase_ladder().pinned = true
	if hold:
		ctl.hold = true # senza salvare nelle impostazioni
	if auto != "":
		ctl.auto_pass_until = auto # solo l'evidenziazione, senza passare
	var suffix := ("_ladder" if ladder else "") + ("_hold" if hold else "") + ("_" + auto if auto != "" else "")
	if DisplayServer.window_get_size().y < 900:
		suffix += "_%d" % DisplayServer.window_get_size().y
	var deadline := Time.get_ticks_msec() + wait_ms
	while Time.get_ticks_msec() < deadline:
		await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/decision_%s%s.png" % [kind, suffix]
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)
