extends Node
## Autoload `LocalCatalog`: catalogo carte locale (tappa 2). Il catalogo, il suo stato e la
## ricerca sono nel core Rust (`LocalCatalogCore`, condiviso nel processo); qui c'è il segnale per
## la UI. Stati: "absent", "loading", "ready", "unavailable".
##
## `ensure()` si chiama all'apertura del deck editor: carica il catalogo da `dir` e, online,
## controlla se Scryfall ne ha uno nuovo (al più ogni 7 giorni). Con un catalogo già pronto il
## controllo avviene in silenzio, senza passare da "loading".

signal state_changed(state: String)

## Iniettabili (test). `offline`: niente rete, solo il file già su disco.
var dir := "user://cache/catalog"
var offline := false

var _opening := false


func state() -> String:
	return LocalCatalogCore.state()


func is_ready() -> bool:
	return state() == "ready"


func ensure() -> void:
	if _opening:
		return
	var was := state()
	if was == "ready" and offline:
		return
	DirAccess.make_dir_recursive_absolute(dir)
	_opening = true
	if was != "ready":
		state_changed.emit("loading")
	var st: String = await LocalCatalogCore.start_open(ProjectSettings.globalize_path(dir), not offline)
	_opening = false
	if st != was or was != "ready":
		state_changed.emit(st)


## `{names: PackedStringArray, total: int}` per i filtri `{name, colors, kind, costs, text, format}`.
func search(filters: Dictionary) -> Dictionary:
	return LocalCatalogCore.search(filters)
