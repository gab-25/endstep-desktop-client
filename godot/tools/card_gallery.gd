extends Control
## Scena di prova (usa e getta): 6 carte in stati diversi per la verifica visiva.

const CARD_VIEW := preload("res://scenes/game/card_view.tscn")


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = Color("#0a0806")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var defs := [
		[{"id": 1, "name": "Llanowar Elves", "manaCost": "{G}", "types": ["Creature"], "power": 1, "toughness": 1}, "", false],
		[{"id": 2, "name": "Grizzly Bears", "manaCost": "{1}{G}", "types": ["Creature"], "power": 2, "toughness": 2, "tapped": true}, "", false],
		[{"id": 3, "name": "Serra Angel", "manaCost": "{3}{W}{W}", "types": ["Creature"], "power": 4, "toughness": 4}, "attacking", false],
		[{"id": 4, "name": "Giant Growth", "manaCost": "{G}", "types": ["Instant"]}, "playable", false],
		[{"id": 5, "name": "Hidden card"}, "", false],
		[{"id": 6, "name": "Hill Giant", "manaCost": "{3}{R}", "types": ["Creature"], "power": 3, "toughness": 3, "damage": 2, "counters": {"+1/+1": 2}}, "target", true],
	]
	var x := 80.0
	for d in defs:
		var v: CardView = CARD_VIEW.instantiate()
		v.position = Vector2(x, 40)
		add_child(v)
		v.bind(Card.from_dict(d[0]))
		v.highlight = d[1]
		v.summoning_sick = d[2]
		x += 170.0
	var pv: CardPreview = load("res://scenes/game/card_preview.tscn").instantiate()
	pv.position = Vector2(80, 250)
	add_child(pv)
	pv.show_card(Card.from_dict({"id": 6, "name": "Hill Giant", "types": ["Creature"], "subtypes": ["Giant"], "oracleText": "Testo di prova della carta, abbastanza lungo da andare a capo nel pannello."}))
