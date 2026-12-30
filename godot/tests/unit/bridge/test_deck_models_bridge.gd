extends GutTest

const DIR := "res://tests/fixtures/decks/"


func _load(name: String) -> Variant:
	return JsonUtil.parse(FileAccess.get_file_as_string(DIR + name))


func _cards(list: Array) -> Array:
	var out := []
	for c in list:
		out.append([c.name, c.count, c.printing])
	return out


func test_deck_from_list_item() -> void:
	var item: Dictionary = _load("decks_get.json")[0]
	var d := Deck.from_dict(item)
	assert_eq(d.id, "00000000-0000-4000-8000-000000000002")
	assert_eq(d.name, "Recon deck")
	assert_eq(d.format, "constructed")
	assert_eq(d.format_id, "Pauper")
	assert_eq(d.folder_id, "00000000-0000-4000-8000-000000000001")
	assert_eq(d.cover, "Lightning Bolt")
	assert_false(d.cover_chosen)
	assert_eq(d.updated_at, "2026-12-29T14:39:09.360Z")
	assert_eq(d.card_count, 60)
	assert_eq(d.main.size(), 0)
	assert_eq(d.commanders, [] as Array[String])
	assert_eq(d.companion, "")
	assert_false(d.complete, "una voce dell'elenco non ha le carte")
	assert_eq(d.raw, item)


func test_deck_from_detail() -> void:
	var d := Deck.from_dict(_load("deck_detail.json"))
	assert_true(d.complete)
	assert_eq(d.name, "Recon deck renamed")
	assert_eq(d.folder_id, "", "folderId null diventa stringa vuota")
	assert_eq(d.main.size(), 8)
	assert_eq(d.count("main"), 60)
	assert_eq(d.count("sideboard"), 3)
	assert_eq(d.count("other"), 0)
	assert_eq(d.card_count, 60, "senza cardCount si conta il main")
	var bolt: DeckCard = d.main[2]
	assert_eq(bolt.name, "Lightning Bolt")
	assert_eq(bolt.count, 4)
	assert_eq(bolt.set_code, "slc")
	assert_eq(bolt.collector_number, "114")
	assert_eq(bolt.printing, "slc:114")
	assert_eq(d.main[0].printing, "", "senza stampa: stringa vuota")
	assert_eq(d.sideboard[0].name, "Naturalize")
	assert_eq(d.cover, "Lightning Bolt")
	assert_eq(d.cover_set_code, "slc")
	assert_eq(d.cover_collector_number, "114")
	assert_true(d.cover_chosen)


func test_commander_deck_from_detail() -> void:
	var d := Deck.from_dict(_load("deck_detail_commander.json"))
	assert_eq(d.format, "commander")
	assert_eq(d.format_id, "Commander")
	assert_eq(d.commanders, ["Azusa, Lost but Seeking"] as Array[String])
	assert_eq(d.count("main"), 99)
	assert_eq(d.card_count, 100, "il comandante conta nel totale")


func test_deck_tolerates_missing_fields() -> void:
	var d := Deck.from_dict({})
	assert_eq(d.id, "")
	assert_eq(d.card_count, 0)
	assert_false(d.complete)
	var bad := Deck.from_dict({"cards": "no", "commanders": [1, {"quantity": 1}], "cover": "x",
		"companion": null})
	assert_true(bad.complete)
	assert_eq(bad.main.size(), 0)
	assert_eq(bad.commanders.size(), 0)
	assert_eq(bad.cover, "")
	var c := DeckCard.from_dict({"name": "Island"})
	assert_eq(c.count, 1, "senza quantità: una copia")
	assert_eq(c.printing, "")


func test_deck_payload_roundtrip() -> void:
	var detail: Dictionary = _load("deck_detail.json")
	var p := Deck.from_dict(detail).to_payload()
	assert_eq(p["cards"], detail["cards"])
	assert_eq(p["sideboard"], detail["sideboard"])
	assert_eq(p["commanders"], [])
	assert_eq(p["companion"], null)
	assert_eq(p["name"], "Recon deck renamed")
	assert_eq(p["format"], "constructed")
	assert_eq(p["formatId"], "Pauper")
	assert_false(p.has("folderId"), "folderId null non si manda")
	var again := Deck.from_dict(p)
	assert_eq(_cards(again.main), _cards(Deck.from_dict(detail).main))


func test_commander_payload() -> void:
	var detail: Dictionary = _load("deck_detail_commander.json")
	var p := Deck.from_dict(detail).to_payload()
	assert_eq(p["commanders"], detail["commanders"])
	assert_eq(p["cards"], detail["cards"])


func test_printing_setter() -> void:
	var c := DeckCard.from_dict({"name": "Lightning Bolt", "quantity": 2})
	c.printing = "M10:146"
	assert_eq(c.set_code, "m10")
	assert_eq(c.collector_number, "146")
	assert_eq(c.to_dict(), {"name": "Lightning Bolt", "quantity": 2, "setCode": "m10",
		"collectorNumber": "146"})
	c.printing = ""
	assert_eq(c.to_dict(), {"name": "Lightning Bolt", "quantity": 2})
