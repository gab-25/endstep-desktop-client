class_name MatchListing
extends RefCounted
## Partita in un elenco (mappa API, U10): voce di `GET /api/matches/live` `{matchId, format,
## formatId, participants:[{username}], player1, player2, spectatorCount, watchable, …}` oppure
## di `GET /api/matches/active` `{id, format, formatId, myPlayerIndex, opponentUsername, started}`
## (per le proprie partite `players` ha solo l'avversario). Numero di gara, punteggio e posta non
## arrivano in nessuno dei due: restano ai valori vuoti se il server non li manda.

var match_id: String = ""
var players: Array[String] = []
var format_label: String = ""
var game_number: int = 0
var score: String = ""
var stakes: String = ""
var watchable: bool = false
var spectator_count: int = 0
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> MatchListing:
	var m := MatchListing.new()
	m.raw = d
	m.match_id = Card.to_str(d.get("matchId", d.get("id")))
	if d.get("participants") is Array:
		for p in d["participants"]:
			if p is Dictionary and Card.to_str(p.get("username")) != "":
				m.players.append(Card.to_str(p.get("username")))
	else:
		for k in ["player1", "player2"]:
			if d.get(k) is Dictionary and Card.to_str(d[k].get("username")) != "":
				m.players.append(Card.to_str(d[k].get("username")))
	if m.players.is_empty() and Card.to_str(d.get("opponentUsername")) != "":
		m.players.append(Card.to_str(d.get("opponentUsername")))
	# `participants` può ripetere un giocatore (visto dal vivo in Commander): un nome una volta.
	var seen: Array[String] = []
	for p in m.players:
		if not seen.has(p):
			seen.append(p)
	m.players = seen
	m.format_label = Formats.label(Card.to_str(d.get("format")), Card.to_str(d.get("formatId")))
	m.game_number = Card.to_int(d.get("gameNumber"))
	m.score = Card.to_str(d.get("score"))
	m.stakes = Card.to_str(d.get("stakes"))
	m.watchable = d.get("watchable") == true
	m.spectator_count = Card.to_int(d.get("spectatorCount"))
	return m
