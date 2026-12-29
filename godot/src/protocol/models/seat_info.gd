class_name SeatInfo
extends RefCounted
## Posto di un tavolo: voce di `seats` `{seat_number, user_id, username, identityHidden?}`
## (mappa API, U15). `is_host` e `deck_id` li completa `TableInfo` (da `host_user_id` e
## `config.seatDecks`); i bot dei pod vengono da `config.botSeats` `{id, deckId}`. Il server non
## manda il nome del deck: `deck_name` lo riempie chi conosce i deck.

var index: int = 0
var user_id: String = ""
var username: String = ""
var is_bot: bool = false
var deck_id: String = ""
var deck_name: String = ""
var is_host: bool = false
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> SeatInfo:
	var s := SeatInfo.new()
	s.raw = d
	s.index = Card.to_int(d.get("seat_number"))
	s.user_id = Card.to_str(d.get("user_id"))
	s.username = Card.to_str(d.get("username"))
	return s
