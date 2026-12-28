extends GutTest
## Pila del mockup a7: miniatura della carta (46 px, angoli arrotondati) e riga "tipo · controllore".

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	var normal: Texture2D = CardCatalog._make_tex(Color.YELLOW, Color.WHITE)
	var ready_normal: Dictionary = {}
	func texture(n: String, _s: String = "normal") -> Texture2D:
		return normal if ready_normal.has(n) else ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph


var cat: FakeCatalog


func before_each() -> void:
	cat = FakeCatalog.new()
	add_child_autofree(cat)


func test_stack_entries_have_thumbnails_and_type_line() -> void:
	cat.ready_normal["Lead the Stampede"] = true
	var stack := [
		{"sourceCard": {"id": 50, "name": "Lead the Stampede", "types": ["Sorcery"], "controllerId": "1"},
			"abilityDescription": "Lead the Stampede", "controllerId": "1"},
		{"sourceCard": {"id": 51, "name": "Fyndhorn Elves", "types": ["Creature"], "power": 1,
			"toughness": 1, "controllerId": "0"}, "controllerId": "0"},
		{"sourceCard": {"id": 52, "name": "Priest of Titania", "types": ["Creature"]},
			"isAbility": true, "abilityDescription": "{T}: Add {G}", "controllerId": "0"},
	]
	var sp := StackPanel.new()
	sp.catalog = cat
	add_child_autofree(sp)
	sp.set_stack(stack, {"1": "Gab25", "0": "Forge AI"})
	var thumbs := sp.thumbnails()
	assert_eq(thumbs.size(), 3)
	var t0: TextureRect = thumbs[0]
	assert_eq(t0.texture, cat.normal, "miniatura con l'immagine della carta")
	assert_eq(thumbs[1].texture, cat.ph, "segnaposto finché l'immagine non c'è")
	assert_almost_eq(t0.get_parent().custom_minimum_size.x, 46.0, 0.01, "46 px")
	assert_eq(t0.material, CardView.rounded_material(), "angoli arrotondati")
	var items := sp.items()
	assert_eq(StackPanel.detail_line(items[0]), "Sorcery · Gab25")
	assert_eq(StackPanel.detail_line(items[1]), "Creature 1/1 · Forge AI")
	assert_eq(StackPanel.detail_line(items[2]), "{T}: Add {G} · Forge AI", "le abilità tengono la descrizione")
	cat.ready_normal["Fyndhorn Elves"] = true
	cat.texture_ready.emit("Fyndhorn Elves", "normal")
	assert_eq(thumbs[1].texture, cat.normal, "l'immagine arrivata sostituisce il segnaposto")
