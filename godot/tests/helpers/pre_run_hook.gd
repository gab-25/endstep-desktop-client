extends GutHookScript
## Prima della suite: il catalogo locale non scarica mai da Scryfall e non usa la cache vera.


func run() -> void:
	var lc: Node = Engine.get_main_loop().root.get_node_or_null("LocalCatalog")
	if lc != null:
		lc.offline = true
		lc.dir = "user://test_catalog_absent"
