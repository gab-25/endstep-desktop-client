class_name TableInfo
extends RefCounted
## Tavolo (lobby) come lo mandano `POST /lobbies`, `GET /lobbies/{id}`, `join` e il payload di
## `LOBBY_UPDATE` (mappa API, U14–U16): `{id, name, host_user_id, status ("waiting"|"playing"|
## "drafting"), is_private, visibility, invite_code, seats, ready, config, deckFormat, matchId?,
## cellSocket?:{cell, host, ticket}}`. Il codice d'invito è un segreto: mai nei log.

var id: String = ""
var name: String = ""
var status: String = ""
var is_private: bool = false
var invite_code: String = ""
var host_user_id: String = ""
var config: Dictionary = {}
var seats: Array[SeatInfo] = []
## Cell del tavolo (`cellSocket.cell`, per esempio "c1") da create e join; "" altrove.
var cell: String = ""
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> TableInfo:
	var t := TableInfo.new()
	t.raw = d
	t.id = Card.to_str(d.get("id"))
	t.name = Card.to_str(d.get("name"))
	t.status = Card.to_str(d.get("status"))
	t.is_private = d.get("is_private") == true
	t.invite_code = Card.to_str(d.get("invite_code"))
	t.host_user_id = Card.to_str(d.get("host_user_id"))
	if d.get("config") is Dictionary:
		t.config = d["config"]
	if d.get("cellSocket") is Dictionary:
		t.cell = Card.to_str(d["cellSocket"].get("cell"))
	var decks: Dictionary = t.config["seatDecks"] if t.config.get("seatDecks") is Dictionary else {}
	if d.get("seats") is Array:
		for e in d["seats"]:
			if e is Dictionary:
				var s := SeatInfo.from_dict(e)
				s.is_host = s.user_id != "" and s.user_id == t.host_user_id
				s.deck_id = Card.to_str(decks.get(s.user_id))
				t.seats.append(s)
	if t.config.get("botSeats") is Array:
		var next := 0
		for s in t.seats:
			next = maxi(next, s.index + 1)
		for b in t.config["botSeats"]:
			if b is Dictionary:
				var s := SeatInfo.new()
				s.raw = b
				s.index = next
				next += 1
				s.is_bot = true
				s.user_id = Card.to_str(b.get("id"))
				s.deck_id = Card.to_str(b.get("deckId"))
				t.seats.append(s)
	return t


func is_host(user_id: String) -> bool:
	return user_id != "" and user_id == host_user_id
