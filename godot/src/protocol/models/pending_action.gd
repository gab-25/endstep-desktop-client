class_name PendingAction
extends RefCounted
## Ciò che il server chiede al giocatore.

var type: String = ""
var message: String = ""
var min_count: int = 0
var max_count: int = 0
var string_options: Array = []
var prompt_version: int = 0
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> PendingAction:
	var p := PendingAction.new()
	p.raw = d
	p.type = Card.to_str(d.get("type"))
	p.message = Card.to_str(d.get("message"))
	p.min_count = Card.to_int(d.get("min"))
	p.max_count = Card.to_int(d.get("max"))
	p.string_options = d["stringOptions"] if d.get("stringOptions") is Array else []
	p.prompt_version = Card.to_int(d.get("promptVersion"))
	return p
