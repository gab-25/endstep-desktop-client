class_name GameState
extends RefCounted
## Stato completo di una partita (GAME_STATE). Gli id dei giocatori sono stringhe.

var game_id: String = ""
var phase: String = ""
var step: String = ""
var turn_number: int = 0
var active_player_id: String = ""
var priority_player_id: String = ""
var players: Array[PlayerState] = []
var stack: Array[Card] = []
var pending_action: PendingAction = null
var sequence_number: int = 0
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> GameState:
	if not d.has("gameId") or not (d.get("players") is Array):
		return null
	var g := GameState.new()
	g.raw = d
	g.game_id = Card.to_str(d["gameId"])
	g.phase = Card.to_str(d.get("phase"))
	g.step = Card.to_str(d.get("step"))
	g.turn_number = Card.to_int(d.get("turnNumber"))
	g.active_player_id = Card.to_str(d.get("activePlayerId"))
	g.priority_player_id = Card.to_str(d.get("priorityPlayerId"))
	for p in d["players"]:
		if p is Dictionary:
			g.players.append(PlayerState.from_dict(p))
	g.stack = Card.list_from(d.get("stack"))
	if d.get("pendingAction") is Dictionary:
		g.pending_action = PendingAction.from_dict(d["pendingAction"])
	g.sequence_number = Card.to_int(d.get("sequenceNumber"))
	return g
