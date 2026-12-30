extends RefCounted
## Ricerca e legalità finte per l'editor dei deck (Task 18): registrano le chiamate, nessuna rete.


## Come `CardSearch`: `search` e `autocomplete` registrano la richiesta; i risultati li manda il
## test (`results.emit`). Le stampe arrivano da `prints`.
class FakeSearch extends Node:
	signal suggestions(q: String, names: Array)
	signal results(q: String, names: Array)
	signal failed(q: String, message: String)
	var searches: Array = []
	var autocompletes: Array = []
	var prints: Dictionary = {}
	var more: Dictionary = {}
	var last_error := ""
	var printing_calls: Array = []
	func search(q: String, colors: Array) -> void:
		searches.append([q, colors.duplicate()])
	func autocomplete(q: String) -> void:
		autocompletes.append(q)
	func printings(card_name: String) -> Array:
		printing_calls.append(card_name)
		await get_tree().process_frame
		return (prints.get(card_name, []) as Array).duplicate(true)
	func has_more_printings(card_name: String) -> bool:
		return more.has(card_name)
	func more_printings(card_name: String) -> Array:
		await get_tree().process_frame
		var all: Array = (prints.get(card_name, []) as Array) + (more.get(card_name, []) as Array)
		prints[card_name] = all
		more.erase(card_name)
		return all.duplicate(true)


## Come `DeckLegality`: `check` registra il deck (copia) e il formato; il verdetto lo manda il test.
class FakeLegality extends Node:
	signal verdict(result: Dictionary)
	var checks: Array = []
	func check(deck: Deck, format_id: String = "") -> void:
		checks.append([DeckDraft.copy_deck(deck), format_id])
	func send(format: String, legal: Variant, issues: Array = [], by_format: Dictionary = {},
			error: String = "") -> void:
		verdict.emit({"format": format, "legal": legal, "issues": issues, "by_format": by_format,
			"error": error})


## Come `DeckImport`: nomi sconosciuti e non controllati decisi dal test, link con una risposta fissa.
class FakeImporter extends RefCounted:
	var unknown: Array = []
	var unchecked: Array = []
	var unchecked_names: Array = []
	var link_result: Dictionary = {}
	var asked: Array = []
	var links: Array = []
	## true: `unknown_names` aspetta finché il test non lo rimette a false.
	var hold := false
	func unknown_names(names: Array) -> Array:
		asked.append(names.duplicate())
		await (Engine.get_main_loop() as SceneTree).process_frame
		while hold:
			await (Engine.get_main_loop() as SceneTree).process_frame
		unchecked = names.filter(func(n: String) -> bool: return unchecked_names.has(n))
		return names.filter(func(n: String) -> bool: return unknown.has(n))
	func from_link(url: String) -> Dictionary:
		links.append(url)
		await (Engine.get_main_loop() as SceneTree).process_frame
		return link_result.duplicate(true)
