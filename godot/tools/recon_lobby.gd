extends SceneTree
## Ricognizione di lobby, tavoli, deck e chat del tavolo (fase 3, Task 3).
##
## Uso: bash scripts/godot.sh --headless --audio-driver Dummy -s tools/recon_lobby.gd [-- --lifecycle]
##
## Con --lifecycle fa solo la prova del ciclo di vita del tavolo contro il bot: avvio, lettura del
## tavolo e di `lobbies/mine` durante la partita, abbandono, lettura e chiusura dopo la fine
## (file `lifecycle_*.json`).
##
## Solo account ospite: due ospiti creati da questo strumento (l'host e un secondo giocatore),
## con cookie jar propri in tools/recon_lobby/ (mai tools/xdg). Solo tavoli privati
## (`isPrivate: true`, visibilità mai cambiata in pubblica). Mai la coda pubblica: solo
## `GET /api/queue` e `GET /api/queue/activity` in lettura, nessun `POST /api/queue`.
## Ogni tavolo aperto si chiude, ogni partita si abbandona (CONCEDE_MATCH), ogni deck, cartella e
## stampa preferita creati si eliminano. Le richieste sono in sequenza, con una pausa tra l'una e
## l'altra (mai più veloci del sito).
##
## Le risposte grezze (già senza ticket e bearer, via Redact) vanno in tools/sitebundle/live/,
## un file JSON per chiamata, più ws_host.jsonl e ws_guest2.jsonl con i messaggi WebSocket
## ricevuti (payload di partita ridotti a tipo e chiavi). L'anonimizzazione per le fixture si
## fa a parte. Esce con 0 se alla fine `GET /api/lobbies/mine` è vuoto per entrambi.

const OUT_DIR := "res://../tools/sitebundle/live"
const JAR_DIR := "res://../tools/recon_lobby"
const TOTAL_TIMEOUT := 600.0
const PAUSE := 0.7 # secondi tra due richieste
const GAME_TYPES := ["GAME_STATE", "GAME_DELTA", "GAME_EVENT", "ATTACH", "ATTACHED"]
const DECK := [
	["Forest", 18], ["Mountain", 18], ["Lightning Bolt", 4], ["Grizzly Bears", 4],
	["Llanowar Elves", 4], ["Rampant Growth", 4], ["Burst Lightning", 4], ["Fireball", 4],
]

var _elapsed := 0.0
var _out := ""
var _host := {} # {api, sock, user, ws_file, decks:[], lobbies:{}}
var _g2 := {}
var _folders: Array = []
var _pref_names: Array = []
var _match_over := {} # matchId -> true
var _match_started := {} # matchId -> true
var _failed := false
var _cleaning := false


func _initialize() -> void:
	_run.call_deferred()


func _process(delta: float) -> bool:
	_elapsed += delta
	if _elapsed >= TOTAL_TIMEOUT and not _failed:
		_failed = true
		print("TIMEOUT complessivo: pulizia")
		_cleanup_and_quit.call_deferred()
	return false


func _run() -> void:
	_out = ProjectSettings.globalize_path(OUT_DIR).simplify_path()
	DirAccess.make_dir_recursive_absolute(_out)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(JAR_DIR).simplify_path())
	_host = await _player("host")
	if _host.is_empty():
		await _abort("ospite host non pronto")
		return
	if "--lifecycle" in OS.get_cmdline_user_args():
		await _lifecycle()
		await _cleanup_and_quit()
		return
	await _reads()
	await _decks()
	await _tables()
	await _cleanup_and_quit()


func _lifecycle() -> void:
	var h := _host
	var d := await _call(h, HTTPClient.METHOD_POST, "/api/decks", {"name": "Recon lifecycle",
		"format": "constructed", "cards": [{"name": "Forest", "quantity": 60}], "sideboard": []}, "")
	if _id(d) == "":
		return
	(h["decks"] as Array).append(_id(d))
	var t := await _cell(h, HTTPClient.METHOD_POST, "/lobbies", {"name": "Recon lifecycle",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1,
		"vsBot": true, "aiOpponent": true}, "isPrivate": true}, "")
	var id := _id(t)
	if id == "":
		return
	h["lobbies"][id] = true
	var b := "/lobbies/" + id
	await _cell(h, HTTPClient.METHOD_PUT, b + "/seats/me/deck", {"deckId": _id(d)}, "")
	await _rget(h, "/api/lobbies/mine", "lifecycle_mine_before")
	var l := await _cell(h, HTTPClient.METHOD_POST, b + "/launch", null, "")
	var mid := str(l.data.get("matchId", "")) if l.data is Dictionary else ""
	if mid == "":
		return
	await _cell(h, HTTPClient.METHOD_GET, b, null, "lifecycle_lobby_right_after_launch")
	await _wait(func() -> bool: return _match_started.has(mid), 10.0)
	await _sleep(3.0)
	await _cell(h, HTTPClient.METHOD_GET, b, null, "lifecycle_lobby_playing")
	await _rget(h, "/api/lobbies/mine", "lifecycle_mine_playing")
	await _concede(h, mid)
	await _cell(h, HTTPClient.METHOD_GET, b, null, "lifecycle_lobby_after_over")
	await _sleep(3.0)
	await _cell(h, HTTPClient.METHOD_GET, b, null, "lifecycle_lobby_after_over_3s")
	await _cell(h, HTTPClient.METHOD_DELETE, b, null, "lifecycle_lobby_delete")
	h["lobbies"].erase(id)


# --- ospiti e socket ---------------------------------------------------------------------------

func _player(tag: String) -> Dictionary:
	var cfg := ClientConfig.load_config()
	var api := ApiClient.from_config(cfg)
	root.add_child(api)
	var jar_path := ProjectSettings.globalize_path(JAR_DIR + "/" + tag + ".jar").simplify_path()
	var jar := CookieJar.load(jar_path)
	var user := {}
	if not jar.is_empty():
		api.jar = jar
		var me := await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
		if me.status == 200 and me.data is Dictionary and me.data.get("user") is Dictionary \
				and BotMatch.is_guest(me.data["user"]):
			user = me.data["user"]
	if user.is_empty():
		api.jar = CookieJar.new()
		var r := await api.request(HTTPClient.METHOD_POST, "/api/auth/guest", "{}")
		if not r.ok or api.jar.is_empty():
			print("%s: POST /api/auth/guest -> %d" % [tag, r.status])
			return {}
		var me2 := await api.request(HTTPClient.METHOD_GET, "/api/auth/me")
		if not (me2.data is Dictionary and me2.data.get("user") is Dictionary \
				and BotMatch.is_guest(me2.data["user"])):
			print("%s: l'account non risulta un ospite: stop" % tag)
			return {}
		user = me2.data["user"]
	api.jar.save(jar_path)
	var sock := EndstepSocket.new()
	root.add_child(sock)
	var p := {"tag": tag, "api": api, "sock": sock, "user": user, "jar": jar_path,
		"ws": FileAccess.open(_out + "/ws_" + tag + ".jsonl", FileAccess.WRITE), "decks": [],
		"lobbies": {}, "inbox": []}
	sock.envelope_received.connect(_on_envelope.bind(p))
	sock.connect_gateway(api.jar)
	if not await _wait(func() -> bool: return sock.state == "ready", 25.0):
		print("%s: socket non pronto (%s)" % [tag, sock.state])
		return {}
	print("OK %s pronto" % tag)
	return p


func _on_envelope(msg: Dictionary, p: Dictionary) -> void:
	var type := str(msg.get("type", ""))
	var payload: Variant = msg.get("payload")
	var rec := {"t": snappedf(_elapsed, 0.01), "type": type}
	for k in msg:
		if k not in ["type", "payload"]:
			rec[k] = msg[k]
	if type in GAME_TYPES and payload is Dictionary:
		rec["payload_keys"] = payload.keys()
	else:
		rec["payload"] = payload
	var f: FileAccess = p["ws"]
	if f != null:
		f.store_line(JSON.stringify(Redact.value(rec)))
		f.flush()
	(p["inbox"] as Array).append({"type": type, "payload": payload if payload is Dictionary else {},
		"env": msg})
	var mid := str(msg.get("matchId", (payload as Dictionary).get("matchId", "") if payload is Dictionary else ""))
	if type == "MATCH_STATUS" and mid != "":
		_match_started[mid] = true
	if type == "GAME_OVER" and mid != "" and payload is Dictionary \
			and payload.get("matchScore") is Dictionary and payload["matchScore"].get("isMatchOver") == true:
		_match_over[mid] = true
	if type == "REPLAY_READY" and mid != "":
		_match_over[mid] = true


# --- letture ----------------------------------------------------------------------------------

func _reads() -> void:
	var p := _host
	p["sock"].send("LISTS_INTEREST", {"lists": ["lobbies", "lobbiesMine", "spectatable",
		"activeMatches", "activeDrafts", "queue"]})
	await _rget(p, "/api/live/figures", "live_figures")
	await _rget(p, "/api/me/live", "me_live")
	await _rget(p, "/api/lobbies", "lobbies_get")
	await _rget(p, "/api/lobbies/mine", "lobbies_mine_start")
	await _rget(p, "/api/matches/live", "matches_live")
	await _rget(p, "/api/matches/active", "matches_active")
	await _rget(p, "/api/drafts/active", "drafts_active")
	await _rget(p, "/api/queue", "queue_get")
	await _rget(p, "/api/queue/activity?formats=Pauper&stakes=either&length=any", "queue_activity")
	await _rget(p, "/api/me/format-pins", "format_pins_get")
	await _rget(p, "/api/me/reports", "me_reports")
	await _rget(p, "/api/me/last-decks", "me_last_decks")
	await _rget(p, "/api/forge/formats", "forge_formats")
	await _rget(p, "/api/ranked/queues", "ranked_queues")
	await _rget(p, "/api/cards/autocomplete?q=" + "light".uri_encode(), "cards_autocomplete")
	await _rget(p, "/api/cards?name=" + "Lightning Bolt".uri_encode(), "cards_get")
	await _rget(p, "/api/cards/printings?name=" + "Lightning Bolt".uri_encode(), "printings")
	await _rget(p, "/api/cards/printings?name=" + "Lightning Bolt".uri_encode() + "&page=2", "printings_page2")
	await _rget(p, "/api/public/v1/cards/batch?name=" + "Fireball".uri_encode() + "&name="
		+ "Lightning Bolt".uri_encode(), "cards_batch")
	await _rget(p, "/api/me/preferred-printings", "preferred_printings_get")


# --- deck e cartelle --------------------------------------------------------------------------

func _decks() -> void:
	var p := _host
	await _rget(p, "/api/decks", "decks_get_empty")
	await _rget(p, "/api/folders", "folders_get_empty")
	var f := await _call(p, HTTPClient.METHOD_POST, "/api/folders", {"name": "Recon folder", "parentId": null}, "folder_create")
	var folder_id := _id(f)
	if folder_id != "":
		_folders.append(folder_id)
		await _call(p, HTTPClient.METHOD_PATCH, "/api/folders/" + folder_id, {"name": "Recon folder 2"}, "folder_rename")
		var sub := await _call(p, HTTPClient.METHOD_POST, "/api/folders", {"name": "Recon sub", "parentId": folder_id}, "folder_create_child")
		if _id(sub) != "":
			_folders.push_front(_id(sub))
			await _call(p, HTTPClient.METHOD_PATCH, "/api/folders/" + _id(sub), {"parentId": null}, "folder_move")
	var cards := []
	for c in DECK:
		cards.append({"name": c[0], "quantity": c[1]})
	var body := {"name": "Recon deck", "format": "constructed", "formatId": "Pauper", "cards": cards,
		"sideboard": [{"name": "Naturalize", "quantity": 2}]}
	if folder_id != "":
		body["folderId"] = folder_id
	var d := await _call(p, HTTPClient.METHOD_POST, "/api/decks", body, "deck_create")
	var deck_id := _id(d)
	if deck_id == "":
		return
	(p["decks"] as Array).append(deck_id)
	var base := "/api/decks/" + deck_id
	await _rget(p, base, "deck_detail")
	await _rget(p, "/api/decks", "decks_get")
	await _rget(p, "/api/folders", "folders_get")
	# Stampa scelta: la seconda stampa di Lightning Bolt da /cards/printings.
	var pr := await _rget(p, "/api/cards/printings?name=" + "Lightning Bolt".uri_encode(), "")
	var set_code := ""
	var number := ""
	if pr.data is Dictionary and pr.data.get("printings") is Array and pr.data["printings"].size() > 1:
		var pp: Dictionary = pr.data["printings"][1]
		set_code = str(pp.get("setCode", pp.get("set", "")))
		number = str(pp.get("collectorNumber", pp.get("number", "")))
	var cards2 := cards.duplicate(true)
	for c in cards2:
		if c["name"] == "Lightning Bolt" and set_code != "":
			c["setCode"] = set_code
			c["collectorNumber"] = number
	await _call(p, HTTPClient.METHOD_PUT, base, {"cards": cards2}, "deck_put_cards")
	await _call(p, HTTPClient.METHOD_PUT, base, {"name": "Recon deck renamed"}, "deck_put_name")
	await _call(p, HTTPClient.METHOD_PUT, base, {"format": "constructed", "formatId": "Standard"}, "deck_put_format")
	await _call(p, HTTPClient.METHOD_PUT, base, {"format": "constructed", "formatId": "Pauper"}, "")
	await _call(p, HTTPClient.METHOD_PUT, base, {"sideboard": [{"name": "Naturalize", "quantity": 3}]}, "deck_put_sideboard")
	await _call(p, HTTPClient.METHOD_PATCH, base, {"cover": {"cardName": "Lightning Bolt",
		"setCode": set_code if set_code != "" else null, "collectorNumber": number if number != "" else null}}, "deck_patch_cover")
	await _call(p, HTTPClient.METHOD_PATCH, base, {"folderId": null}, "deck_patch_folder")
	await _rget(p, base, "deck_detail_after")
	await _rget(p, "/api/decks/search?q=" + "bolt".uri_encode(), "decks_search")
	await _rget(p, "/api/decks/legality", "decks_legality")
	var main := []
	for c in DECK:
		for i in int(c[1]):
			main.append(c[0])
	await _call(p, HTTPClient.METHOD_POST, "/api/forge/validate-deck", {"formats": ["Standard", "Pioneer",
		"Modern", "Legacy", "Vintage", "Pauper", "Premodern", "casual"], "mainboard": main,
		"sideboard": ["Naturalize", "Naturalize", "Naturalize"], "commanders": []}, "validate_deck")
	await _call(p, HTTPClient.METHOD_POST, "/api/decks/import-link", {"url": "https://example.com/decks/1"}, "import_link_unsupported")
	if set_code != "":
		var name := "Lightning Bolt"
		_pref_names.append(name)
		await _call(p, HTTPClient.METHOD_PUT, "/api/me/preferred-printings?name=" + name.uri_encode(),
			{"setCode": set_code, "collectorNumber": number}, "preferred_printing_put")
		await _rget(p, "/api/me/preferred-printings", "preferred_printings_after")
	# Un deck Commander per le prove dei tavoli Commander.
	var cmd := await _call(p, HTTPClient.METHOD_POST, "/api/decks", {"name": "Recon commander",
		"format": "commander", "formatId": "Commander", "cards": [{"name": "Forest", "quantity": 99}],
		"sideboard": [], "commanders": [{"name": "Azusa, Lost but Seeking", "quantity": 1}]}, "deck_create_commander")
	if _id(cmd) != "":
		(p["decks"] as Array).append(_id(cmd))
		await _rget(p, "/api/decks/" + _id(cmd), "deck_detail_commander")


# --- tavoli -----------------------------------------------------------------------------------

func _tables() -> void:
	var h := _host
	if (h["decks"] as Array).is_empty():
		return
	var deck_id: String = h["decks"][0]
	# T1: opzioni, bot, secondo ospite, chat, espulsione, chiusura.
	var t1 := await _cell(h, HTTPClient.METHOD_POST, "/lobbies", {"name": "Recon table",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed"}, "isPrivate": true}, "lobby_create")
	var id1 := _id(t1)
	if id1 == "":
		return
	h["lobbies"][id1] = true
	var b1 := "/lobbies/" + id1
	await _cell(h, HTTPClient.METHOD_GET, b1, null, "lobby_detail")
	var patches := [
		["lobby_patch_name", {"name": "Recon table 2"}],
		["lobby_patch_visibility", {"visibility": "private"}],
		["lobby_patch_bo1", {"gamesPerMatch": 1}],
		["lobby_patch_bo3", {"gamesPerMatch": 3}],
		["lobby_patch_clock", {"timeBankSeconds": 600}],
		["lobby_patch_noclock", {"timeBankSeconds": 0}],
		["lobby_patch_spectators_off", {"allowSpectators": false}],
		["lobby_patch_spectators_on", {"allowSpectators": true}],
		["lobby_patch_rewind_on", {"rollbackEnabled": true}],
		["lobby_patch_rewind_off", {"rollbackEnabled": false}],
		["lobby_patch_format_pauper", {"formatId": "Pauper"}],
		["lobby_patch_format_casual", {"formatId": "casual"}],
		["lobby_patch_bot_add", {"vsBot": true, "aiOpponent": true}],
		["lobby_patch_bot_remove", {"vsBot": false}],
		["lobby_patch_pod4", {"podSize": 4}],
		["lobby_patch_botseats", {"botSeats": [{"id": "bot-" + Messages.uuid_v4(), "deckId": deck_id}]}],
		["lobby_patch_botseats_clear", {"botSeats": []}],
		["lobby_patch_pod2", {"podSize": 2}],
		["lobby_patch_game_commander", {"format": "commander", "formatId": "Commander", "podSize": 2, "botSeats": []}],
		["lobby_patch_freemulligans", {"freeMulligans": 1}],
		["lobby_patch_game_momir", {"format": "constructed", "formatId": "momir-basic", "podSize": 2, "gamesPerMatch": 1, "botSeats": []}],
		["lobby_patch_game_fish", {"format": "constructed", "formatId": "forgetful-fish", "podSize": 2, "gamesPerMatch": 1, "botSeats": []}],
		["lobby_patch_shared_deck", {"sharedDeckId": deck_id}],
		["lobby_patch_game_freeplay", {"format": "freeplay", "podSize": 2, "botSeats": []}],
		["lobby_patch_starting_life", {"startingLife": 30}],
		["lobby_patch_game_constructed", {"format": "constructed", "formatId": "casual", "podSize": 2, "botSeats": []}],
	]
	for pt in patches:
		await _cell(h, HTTPClient.METHOD_PATCH, b1, pt[1], pt[0])
	await _cell(h, HTTPClient.METHOD_PUT, b1 + "/seats/me/deck", {"deckId": deck_id}, "lobby_seat_deck")
	var code := ""
	var det := await _cell(h, HTTPClient.METHOD_GET, b1, null, "lobby_detail_after_patches")
	if det.data is Dictionary:
		code = str(det.data.get("invite_code", ""))
	if code != "":
		await _cell(h, HTTPClient.METHOD_POST, "/lobbies/by-code/" + code.uri_encode() + "/join", null, "lobby_join_code_own")
	# Secondo ospite.
	_g2 = await _player("guest2")
	if not _g2.is_empty() and code != "":
		var g := _g2
		var gd := await _call(g, HTTPClient.METHOD_POST, "/api/decks", {"name": "Recon deck 2",
			"format": "constructed", "cards": [{"name": "Forest", "quantity": 60}], "sideboard": []}, "")
		if _id(gd) != "":
			(g["decks"] as Array).append(_id(gd))
		var j := await _cell(g, HTTPClient.METHOD_POST, "/lobbies/by-code/" + code.uri_encode() + "/join", null, "lobby_join_code")
		if j.ok:
			g["lobbies"][id1] = true
			await _sleep(1.5)
			await _cell(g, HTTPClient.METHOD_GET, b1, null, "lobby_detail_guest")
			# Chat del tavolo: un messaggio per parte, una risposta, l'indicatore "sta scrivendo".
			h["sock"].send("CHAT_TYPING", {"scope": "lobby", "id": id1, "active": true})
			await _sleep(1.0)
			h["sock"].send("CHAT", {"message": "hello table", "lobbyId": id1, "clientMessageId": Messages.uuid_v4()})
			await _sleep(1.5)
			var mid := _last_chat_id(g)
			g["sock"].send("CHAT", {"message": "hi", "lobbyId": id1, "clientMessageId": Messages.uuid_v4(),
				"replyToId": mid} if mid != "" else {"message": "hi", "lobbyId": id1, "clientMessageId": Messages.uuid_v4()})
			await _sleep(1.5)
			g["sock"].send("CHAT", {"message": "x".repeat(600), "lobbyId": id1, "clientMessageId": Messages.uuid_v4()})
			await _sleep(1.5)
			await _cell(g, HTTPClient.METHOD_GET, b1, null, "lobby_detail_chatlog")
			# Espulsione e rientro.
			var uid := str(g["user"].get("id", ""))
			await _cell(h, HTTPClient.METHOD_DELETE, b1 + "/seats/" + uid.uri_encode(), null, "lobby_kick")
			await _sleep(1.5)
			g["lobbies"].erase(id1)
			var j2 := await _cell(g, HTTPClient.METHOD_POST, "/lobbies/by-code/" + code.uri_encode() + "/join", null, "lobby_join_code_again")
			if j2.ok:
				g["lobbies"][id1] = true
				await _sleep(1.0)
				await _cell(g, HTTPClient.METHOD_DELETE, b1 + "/seats/me", null, "lobby_leave_seat")
				g["lobbies"].erase(id1)
				await _sleep(1.0)
				var j3 := await _cell(g, HTTPClient.METHOD_POST, "/lobbies/by-code/" + code.uri_encode() + "/join", null, "")
				if j3.ok:
					g["lobbies"][id1] = true
	# Chiusura di T1: il secondo ospite, se seduto, riceve la chiusura.
	await _sleep(1.0)
	await _cell(h, HTTPClient.METHOD_DELETE, b1, null, "lobby_delete")
	h["lobbies"].erase(id1)
	if not _g2.is_empty():
		_g2["lobbies"].erase(id1)
	await _sleep(2.0)
	# T2: due ospiti, avvio dall'host, il secondo vede partire la partita.
	if not _g2.is_empty() and not (_g2["decks"] as Array).is_empty():
		await _two_player_match(deck_id)
	# T3: contro il bot.
	await _bot_match(deck_id)


func _two_player_match(deck_id: String) -> void:
	var h := _host
	var g := _g2
	var t := await _cell(h, HTTPClient.METHOD_POST, "/lobbies", {"name": "Recon duel",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1}, "isPrivate": true}, "")
	var id := _id(t)
	if id == "":
		return
	h["lobbies"][id] = true
	var b := "/lobbies/" + id
	var code := str(t.data.get("invite_code", "")) if t.data is Dictionary else ""
	var j := await _cell(g, HTTPClient.METHOD_POST, "/lobbies/by-code/" + code.uri_encode() + "/join", null, "")
	if j.ok:
		g["lobbies"][id] = true
		await _cell(g, HTTPClient.METHOD_PUT, b + "/seats/me/deck", {"deckId": g["decks"][0]}, "")
		await _cell(h, HTTPClient.METHOD_PUT, b + "/seats/me/deck", {"deckId": deck_id}, "")
		await _sleep(1.0)
		await _cell(g, HTTPClient.METHOD_POST, b + "/launch", null, "lobby_launch_nonhost")
		await _sleep(1.0)
		var l := await _cell(h, HTTPClient.METHOD_POST, b + "/launch", null, "lobby_launch_duel")
		var mid := str(l.data.get("matchId", "")) if l.data is Dictionary else ""
		if mid != "":
			await _wait(func() -> bool: return _match_started.has(mid), 10.0)
			await _sleep(3.0)
			await _cell(g, HTTPClient.METHOD_GET, b, null, "lobby_detail_playing")
			await _concede(h, mid)
	await _sleep(1.0)
	await _cell(h, HTTPClient.METHOD_GET, b, null, "lobby_detail_after_match")
	await _cell(h, HTTPClient.METHOD_DELETE, b, null, "lobby_delete_after_match")
	h["lobbies"].erase(id)
	g["lobbies"].erase(id)


func _bot_match(deck_id: String) -> void:
	var h := _host
	var t := await _cell(h, HTTPClient.METHOD_POST, "/lobbies", {"name": "Recon practice",
		"config": {"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1,
		"vsBot": true, "aiOpponent": true}, "isPrivate": true}, "lobby_create_vsbot")
	var id := _id(t)
	if id == "":
		return
	h["lobbies"][id] = true
	var b := "/lobbies/" + id
	await _cell(h, HTTPClient.METHOD_PUT, b + "/seats/me/deck", {"deckId": deck_id}, "")
	var l := await _cell(h, HTTPClient.METHOD_POST, b + "/launch", null, "lobby_launch")
	var mid := str(l.data.get("matchId", "")) if l.data is Dictionary else ""
	if mid != "":
		await _wait(func() -> bool: return _match_started.has(mid), 10.0)
		await _sleep(3.0)
		await _rget(h, "/api/me/live", "me_live_playing")
		await _rget(h, "/api/matches/active", "matches_active_playing")
		await _rget(h, "/api/lobbies/mine", "lobbies_mine_playing")
		await _concede(h, mid)
	await _sleep(1.0)
	await _cell(h, HTTPClient.METHOD_DELETE, b, null, "lobby_delete_vsbot")
	h["lobbies"].erase(id)


func _concede(p: Dictionary, mid: String) -> void:
	var ok: bool = p["sock"].send("GAME_ACTION", Messages.game_action(mid, GameActions.concede_match())["payload"])
	var done := await _wait(func() -> bool: return _match_over.has(mid), 15.0)
	if not done:
		# Come visto nelle fasi precedenti: in certi casi chiude solo CONCEDE della gara.
		p["sock"].send("GAME_ACTION", Messages.game_action(mid, {"type": "CONCEDE", "numberValue": 1})["payload"])
		done = await _wait(func() -> bool: return _match_over.has(mid), 15.0)
	print("CONCEDE_MATCH %s: inviato %s, fine %s" % [mid.left(8), ok, done])


# --- pulizia ----------------------------------------------------------------------------------

func _cleanup_and_quit() -> void:
	if _cleaning:
		return
	_cleaning = true
	var leftover := 0
	for p in [_host, _g2]:
		if p.is_empty():
			continue
		# Partite rimaste aperte (abort o timeout a metà): si abbandonano prima di chiudere.
		var act := await _rget(p, "/api/matches/active", "")
		if act.data is Array:
			for m in act.data:
				var mid := str(m.get("id", m.get("matchId", ""))) if m is Dictionary else ""
				if mid != "" and not _match_over.has(mid):
					await _concede(p, mid)
		for lid in (p["lobbies"] as Dictionary).keys():
			await _cell(p, HTTPClient.METHOD_DELETE, "/lobbies/" + str(lid), null, "")
		for d in p["decks"]:
			await _call(p, HTTPClient.METHOD_DELETE, "/api/decks/" + str(d), null, "deck_delete" if p["tag"] == "host" else "")
	if not _host.is_empty():
		for n in _pref_names:
			await _call(_host, HTTPClient.METHOD_DELETE, "/api/me/preferred-printings?name=" + str(n).uri_encode(), null, "preferred_printing_delete")
		for fid in _folders:
			await _call(_host, HTTPClient.METHOD_DELETE, "/api/folders/" + str(fid), null, "folder_delete")
		await _rget(_host, "/api/folders", "folders_get_end")
		await _rget(_host, "/api/decks", "decks_get_end")
	for p in [_host, _g2]:
		if p.is_empty():
			continue
		var m := await _rget(p, "/api/lobbies/mine", "lobbies_mine_end" if p["tag"] == "host" else "")
		var n := (m.data as Array).size() if m.data is Array else -1
		print("%s: GET /api/lobbies/mine -> %d, %d tavoli" % [p["tag"], m.status, n])
		if n != 0:
			leftover += 1
		var a := await _rget(p, "/api/matches/active", "")
		print("%s: GET /api/matches/active -> %d %s" % [p["tag"], a.status, str((a.data as Array).size()) if a.data is Array else "?"])
		p["sock"].close()
		if p["ws"] != null:
			(p["ws"] as FileAccess).close()
		(p["api"] as ApiClient).jar.save(p["jar"])
	quit(1 if (leftover > 0 or _failed) else 0)


func _abort(why: String) -> void:
	print("ERRORE: " + why)
	_failed = true
	await _cleanup_and_quit()


# --- richieste --------------------------------------------------------------------------------

func _rget(p: Dictionary, path: String, name: String) -> ApiResult:
	return await _call(p, HTTPClient.METHOD_GET, path, null, name)


func _call(p: Dictionary, method: int, path: String, body: Variant, name: String) -> ApiResult:
	await _sleep(PAUSE)
	var api: ApiClient = p["api"]
	var r := await api.request(method, path, body)
	_log(p, method, path, body, r, name)
	return r


## Rotte /lobbies: alla cell del socket, con la ripetizione su 421 (BotMatch._cell).
func _cell(p: Dictionary, method: int, path: String, body: Variant, name: String) -> ApiResult:
	await _sleep(PAUSE)
	if not p.has("creds"):
		p["creds"] = {}
	var r: ApiResult = await BotMatch._cell(p["api"], p["sock"], p["creds"], method, path, body)
	_log(p, method, "cell:/api" + path, body, r, name)
	return r


func _log(p: Dictionary, method: int, path: String, body: Variant, r: ApiResult, name: String) -> void:
	var m: String = ["GET", "HEAD", "POST", "PUT", "DELETE", "OPTIONS", "TRACE", "CONNECT", "PATCH"][method]
	print("%s %s %s -> %d" % [p["tag"], m, _short(path), r.status])
	if name == "":
		return
	var rec := {"method": m, "path": path, "status": r.status, "request": body, "response": r.data}
	var f := FileAccess.open(_out + "/" + name + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify(Redact.value(rec), "  "))
	f.close()


static func _short(path: String) -> String:
	var re := RegEx.create_from_string("[0-9a-f]{8}-[0-9a-f-]{27}")
	var code := RegEx.create_from_string("by-code/[^/?#]+")
	return code.sub(re.sub(path, "{id}", true), "by-code/{code}", true)


func _id(r: ApiResult) -> String:
	if r == null or not r.ok or not (r.data is Dictionary):
		return ""
	return str(r.data.get("id", ""))


func _last_chat_id(p: Dictionary) -> String:
	var inbox: Array = p["inbox"]
	for i in range(inbox.size() - 1, -1, -1):
		if inbox[i]["type"] == "CHAT":
			return str(inbox[i]["payload"].get("messageId", ""))
	return ""


func _sleep(s: float) -> void:
	var until := _elapsed + s
	while _elapsed < until:
		await process_frame


func _wait(cond: Callable, timeout: float) -> bool:
	var limit := _elapsed + timeout
	while _elapsed < limit:
		if cond.call():
			return true
		await process_frame
	return cond.call()
