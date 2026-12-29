extends GutTest
## DeckDraft (Task 17): copia modificabile di un deck, con pile, curva e conteggi per tipo. Lista
## Elves del mockup b7c2 (`elves_mockup.json`), dati delle carte iniettati.

const FIX := "res://tests/fixtures/decks/elves_mockup.json"

var fix: Dictionary
var changes := 0


func before_each() -> void:
	fix = JSON.parse_string(FileAccess.get_file_as_string(FIX))
	changes = 0


func _draft() -> DeckDraft:
	var info: Dictionary = fix["info"]
	var d := DeckDraft.new(Deck.from_dict(fix["deck"]), func(n: String) -> Dictionary: return info.get(n, {}))
	d.changed.connect(func() -> void: changes += 1)
	return d


func _names(cards: Array) -> Array:
	return cards.map(func(c: DeckCard) -> String: return c.name)


func test_add_remove_counts() -> void:
	var d := _draft()
	assert_eq(d.count("main"), 60)
	assert_eq(d.count("sideboard"), 15)
	d.add("Llanowar Elves")
	assert_eq(d.count("main"), 61)
	assert_eq(d.copies("Llanowar Elves", "main"), 4)
	d.add("Lys Alana Huntmaster", "main", 2)
	assert_eq(d.copies("Lys Alana Huntmaster", "main"), 2)
	d.remove("Lys Alana Huntmaster", "main", 2)
	assert_eq(d.copies("Lys Alana Huntmaster", "main"), 0)
	assert_false(_names(d.cards("main")).has("Lys Alana Huntmaster"), "a zero copie la carta esce")
	d.remove("Forest", "main", 99)
	assert_eq(d.count("main"), 51)
	d.add("Lignify", "sideboard")
	assert_eq(d.copies("Lignify", "sideboard"), 2)
	# Una carta che non c'è: niente cambia.
	var before := changes
	d.remove("Nope", "main")
	assert_eq(changes, before)
	# L'originale non si tocca.
	var orig := Deck.from_dict(fix["deck"])
	assert_eq(orig.count("main"), 60)


func test_move_to_sideboard() -> void:
	var d := _draft()
	d.move("Quirion Ranger", "main", "sideboard", 2)
	assert_eq(d.copies("Quirion Ranger", "main"), 2)
	assert_eq(d.copies("Quirion Ranger", "sideboard"), 2)
	assert_eq(d.count("main"), 58)
	assert_eq(d.count("sideboard"), 17)
	# Più copie di quante ce ne sono: si spostano quelle che ci sono.
	d.move("Faerie Macabre", "sideboard", "main", 10)
	assert_eq(d.copies("Faerie Macabre", "sideboard"), 0)
	assert_eq(d.copies("Faerie Macabre", "main"), 4)
	# La stampa scelta viaggia con la carta.
	d.set_printing("Forest", "mh3:318")
	d.move("Forest", "main", "sideboard")
	assert_eq(d.cards("sideboard").filter(func(c: DeckCard) -> bool: return c.name == "Forest")[0].printing, "mh3:318")
	var out := d.to_deck()
	assert_eq(out.count("main"), 61)
	assert_eq(out.id, "d1")
	assert_true(out.complete)


func test_groups_by_cost_lands_first_and_5_plus() -> void:
	var d := _draft()
	var g := d.groups("cost")
	assert_eq(g.map(func(x: Dictionary) -> String: return x["key"]), ["land", "1", "2", "3", "5+"],
			"come il mockup: niente pila vuota")
	assert_eq(g.map(func(x: Dictionary) -> String: return x["label"]),
			["Lands", "1 mana", "2 mana", "3 mana", "5+ mana"], "titoli di `k` di DeckList")
	assert_eq(g.map(func(x: Dictionary) -> int: return DeckDraft.total(x["cards"])), [10, 16, 16, 8, 10])
	assert_eq(_names(g[1]["cards"]), ["Elvish Mystic", "Fyndhorn Elves", "Llanowar Elves", "Nyxborn Hydra",
		"Quirion Ranger"])
	assert_eq(_names(g[4]["cards"]), ["Avenging Hunter", "Sagu Wildling", "Generous Ent"], "per costo, poi nome")
	assert_eq(d.groups("cmc").size(), 5, "cmc è lo stesso raggruppamento")
	var t := d.groups("type")
	assert_eq(t.map(func(x: Dictionary) -> String: return x["label"]), ["Creatures", "Sorceries", "Lands"])
	assert_eq(d.groups("color").map(func(x: Dictionary) -> String: return x["label"]), ["Green", "Lands"])
	assert_eq(d.groups("rarity").map(func(x: Dictionary) -> String: return x["label"]), ["Common"])
	var none := d.groups("none")
	assert_eq(none.size(), 1)
	assert_eq(none[0]["label"], "All cards")
	assert_eq(DeckDraft.total(none[0]["cards"]), 60)
	# Senza i dati della carta: "Unresolved", in fondo.
	d.add("Mystery Card")
	var u := d.groups("cost")
	assert_eq(u[-1]["key"], "unresolved")
	assert_eq(u[-1]["label"], "Loading")
	assert_eq(_names(u[-1]["cards"]), ["Mystery Card"])
	d.move("Rooftop Percher", "sideboard", "main")
	d.info = func(n: String) -> Dictionary:
		var i: Dictionary = fix["info"].get(n, {})
		if n == "Masked Vandal":
			i = i.duplicate()
			i["colors"] = ["G", "W"]
		return i
	assert_eq(d.groups("colour").map(func(x: Dictionary) -> String: return x["label"]),
			["Green", "Multicolour", "Colourless", "Lands", "Loading"])


func test_curve_and_type_counts() -> void:
	var d := _draft()
	assert_eq(d.curve(), {"0": 0, "1": 16, "2": 16, "3": 8, "4": 0, "5+": 10})
	assert_eq(d.type_counts(), {"Creatures": 40, "Spells": 10, "Lands": 10})
	d.move("Forest", "main", "sideboard", 4)
	assert_eq(d.type_counts()["Lands"], 6, "solo il main")


func test_dirty_and_changed() -> void:
	var d := _draft()
	assert_false(d.dirty)
	d.add("Forest")
	assert_true(d.dirty)
	assert_eq(changes, 1)
	d.dirty = false
	d.move("Forest", "main", "sideboard")
	assert_true(d.dirty)
	assert_eq(changes, 2)
	d.dirty = false
	d.set_name("Elves 2")
	d.set_format("constructed", "Modern")
	d.set_commander("Llanowar Elves", true)
	d.set_companion("Lignify")
	assert_eq(changes, 6)
	var out := d.to_deck()
	assert_eq(out.name, "Elves 2")
	assert_eq(out.format_id, "Modern")
	assert_eq(out.commanders, ["Llanowar Elves"] as Array[String])
	assert_eq(d.copies("Llanowar Elves", "main"), 2, "il comandante esce dal main")
	assert_eq(out.companion, "Lignify")
	d.set_commander("Llanowar Elves", false)
	assert_eq(d.copies("Llanowar Elves", "main"), 3)
	# La copertina passa da PATCH (Decks.set_cover), non dal PUT: non rende il deck da salvare.
	d.dirty = false
	d.set_cover("Forest")
	assert_false(d.dirty)
	assert_eq(d.to_deck().cover, "Forest")
	# Nessun cambiamento vero: niente segnale.
	var before := changes
	d.set_name("Elves 2")
	assert_eq(changes, before)
