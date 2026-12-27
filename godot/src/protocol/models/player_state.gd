class_name PlayerState
extends RefCounted

var id: String = ""
var name: String = ""
var life: int = 0
var library_size: int = 0
var hand_size: int = 0
var hand: Array[Card] = []
var battlefield: Array[Card] = []
var graveyard: Array[Card] = []
var exile: Array[Card] = []
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> PlayerState:
	var p := PlayerState.new()
	p.raw = d
	p.id = Card.to_str(d.get("id"))
	p.name = Card.to_str(d.get("name"))
	p.life = Card.to_int(d.get("life"))
	p.library_size = Card.to_int(d.get("librarySize"))
	p.hand_size = Card.to_int(d.get("handSize"))
	p.hand = Card.list_from(d.get("hand"))
	p.battlefield = Card.list_from(d.get("battlefield"))
	p.graveyard = Card.list_from(d.get("graveyard"))
	p.exile = Card.list_from(d.get("exile"))
	return p
