extends SceneTree
## Prova reale del catalogo locale: scarica il bulk "Oracle Cards" da Scryfall in una cartella
## vuota, lo converte, lo carica e cerca le creature verdi a costo 1 legali in Modern.
##
## Uso: bash scripts/godot.sh --headless -s res://tools/smoke_catalog.gd  (esce con 0 se va bene)

const DIR := "user://smoke_catalog"


func _initialize() -> void:
	var abs := ProjectSettings.globalize_path(DIR)
	if DirAccess.dir_exists_absolute(abs):
		for f in DirAccess.get_files_at(abs):
			DirAccess.remove_absolute(abs.path_join(f))
	DirAccess.make_dir_recursive_absolute(abs)
	var t0 := Time.get_ticks_msec()
	var st: String = await LocalCatalogCore.start_open(abs, true)
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	var t1 := Time.get_ticks_usec()
	var r: Dictionary = LocalCatalogCore.search({"kind": "creature", "costs": [1], "colors": ["G"], "format": "modern"})
	var search_ms := (Time.get_ticks_usec() - t1) / 1000.0
	var all: Dictionary = LocalCatalogCore.search({"costs": [0, 1, 2, 3, 4, 5, 6, 7]})
	print("smoke_catalog: stato %s in %.1f s; carte %d; creature verdi a 1 in Modern: %d (%.1f ms); esempi %s" % [
		st, secs, all["total"], r["total"], search_ms, Array(r["names"]).slice(0, 5)])
	quit(0 if st == "ready" and int(r["total"]) > 50 else 1)
