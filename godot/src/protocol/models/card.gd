class_name Card
extends RefCounted
## Carta di una zona. Gli id numerici possono arrivare come stringa: si convertono a int.

var id: int = 0
var name: String = ""
var zone: String = ""
var owner_id: String = ""
var controller_id: String = ""
var tapped: bool = false
var face_down: bool = false
var is_token: bool = false
var power: int = 0
var toughness: int = 0
var damage: int = 0
var types: Array = []
var subtypes: Array = []
var counters: Variant = {}
var mana_cost: String = ""
var oracle_text: String = ""
var set_code: String = ""
var collector_number: String = ""
var summoning_sick: bool = false
var raw: Dictionary = {}


static func to_int(v: Variant, default: int = 0) -> int:
	match typeof(v):
		TYPE_INT:
			return v
		TYPE_FLOAT:
			return int(v)
		TYPE_STRING:
			var s: String = v
			return s.to_int() if s.is_valid_int() else default
	return default


static func to_str(v: Variant) -> String:
	return "" if v == null else str(v)


static func from_dict(d: Dictionary) -> Card:
	var c := Card.new()
	c.raw = d
	c.id = to_int(d.get("id"))
	c.name = to_str(d.get("name"))
	c.zone = to_str(d.get("zone"))
	c.owner_id = to_str(d.get("ownerId"))
	c.controller_id = to_str(d.get("controllerId"))
	c.tapped = d.get("tapped") == true
	c.face_down = d.get("faceDown") == true
	c.is_token = d.get("isToken") == true
	c.power = to_int(d.get("power"))
	c.toughness = to_int(d.get("toughness"))
	c.damage = to_int(d.get("damage"))
	c.types = d["types"] if d.get("types") is Array else []
	c.subtypes = d["subtypes"] if d.get("subtypes") is Array else []
	c.counters = d["counters"] if d.get("counters") is Dictionary or d.get("counters") is Array else {}
	c.mana_cost = to_str(d.get("manaCost"))
	c.oracle_text = to_str(d.get("oracleText"))
	c.summoning_sick = d.get("hasSummoningSickness") == true
	c.set_code = to_str(d.get("selectedSetCode"))
	c.collector_number = to_str(d.get("selectedCollectorNumber"))
	return c


static func list_from(v: Variant) -> Array[Card]:
	var out: Array[Card] = []
	if v is Array:
		for e in v:
			if e is Dictionary:
				out.append(from_dict(e))
	return out


func is_hidden() -> bool:
	return name == "Hidden card" or (face_down and name == "")
