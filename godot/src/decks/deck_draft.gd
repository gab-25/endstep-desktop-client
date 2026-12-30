class_name DeckDraft
extends RefCounted
## Copia modificabile di un `Deck` per l'editor (Task 17): carte di main e sideboard, attributi
## del deck, pile e statistiche. Classe pura, senza scena né rete: i dati delle carte (costo, tipo,
## colori e rarità, mappa API U7) arrivano da `info`, di solito `CardCatalog.info`.
##
## Ogni modifica vera emette `changed()` e mette `dirty` a true; chi salva lo rimette a false.
## La copertina fa eccezione: passa da `PATCH` (`Decks.set_cover`), non dal `PUT`, e non rende il
## deck da salvare.
##
## Raggruppamenti come `DeckList` del sito: `cost` (o `cmc`, "Mana value": terre prima, poi 0…4 e
## 5+), `type`, `color` (o `colour`), `rarity`, `none`; le carte senza dati vanno in
## "Loading" (chiave `unresolved`), in fondo. Dentro un gruppo: per costo, poi per nome. Solo i gruppi non vuoti.

signal changed()

const ZONES := ["main", "sideboard"]
const COST_KEYS := ["land", "0", "1", "2", "3", "4", "5+"]
## Titoli dei gruppi come `k` di `DeckList` del sito: "Lands", "N mana", "5+ mana"; per colore
## "Multicolour", "Colourless", "Lands"; senza gruppi "All cards"; senza dati "Loading".
const COST_LABELS := {"land": "Lands", "5+": "5+ mana"}
## Chiavi ed etichette dei gruppi del sito (`DeckList`, U7).
const TYPE_GROUPS := [["creature", "Creatures"], ["planeswalker", "Planeswalkers"], ["instant", "Instants"],
	["sorcery", "Sorceries"], ["artifact", "Artifacts"], ["enchantment", "Enchantments"],
	["battle", "Battles"], ["land", "Lands"], ["other", "Other"]]
const COLOR_GROUPS := [["W", "White"], ["U", "Blue"], ["B", "Black"], ["R", "Red"], ["G", "Green"],
	["multi", "Multicolour"], ["colorless", "Colourless"], ["land", "Lands"]]
const RARITY_GROUPS := [["mythic", "Mythic"], ["rare", "Rare"], ["uncommon", "Uncommon"],
	["common", "Common"], ["other", "Other"]]
const UNRESOLVED := ["unresolved", "Loading"]
## Raggruppamenti accettati da `groups` (con i sinonimi).
const GROUP_BY := ["cost", "cmc", "type", "color", "colour", "rarity", "none"]

## true dopo una modifica da salvare.
var dirty := false
## Callable(nome) -> Dictionary con i dati della carta (vuoto se non ancora noti).
var info: Callable

var _deck: Deck


func _init(deck: Deck = null, info_fn: Callable = Callable()) -> void:
	_deck = copy_deck(deck) if deck != null else Deck.new()
	_deck.complete = true
	info = info_fn


## Copia profonda (le carte sono oggetti nuovi): l'originale non cambia con la bozza.
static func copy_deck(d: Deck) -> Deck:
	var k := Deck.new()
	for p in ["id", "name", "format", "format_id", "folder_id", "cover", "cover_set_code",
			"cover_collector_number", "cover_chosen", "updated_at", "companion", "complete"]:
		k.set(p, d.get(p))
	k.raw = d.raw
	k.commanders = d.commanders.duplicate()
	for c in d.main:
		k.main.append(_copy_card(c))
	for c in d.sideboard:
		k.sideboard.append(_copy_card(c))
	k.card_count = k.count("main") + k.commanders.size()
	return k


static func _copy_card(c: DeckCard) -> DeckCard:
	var n := DeckCard.new()
	n.name = c.name
	n.count = c.count
	n.set_code = c.set_code
	n.collector_number = c.collector_number
	n.raw = c.raw
	return n


## Copie totali di un elenco di carte.
static func total(cards: Array) -> int:
	var n := 0
	for c in cards:
		n += (c as DeckCard).count
	return n


# --- lettura ---

var id: String:
	get:
		return _deck.id

var name: String:
	get:
		return _deck.name


func deck() -> Deck:
	return _deck


func cards(zone: String) -> Array[DeckCard]:
	return _list(zone)


func count(zone: String) -> int:
	return total(_list(zone))


## Copie di `card_name` nella zona.
func copies(card_name: String, zone: String = "main") -> int:
	var n := 0
	for c in _list(zone):
		if c.name == card_name:
			n += c.count
	return n


func to_deck() -> Deck:
	return copy_deck(_deck)


## Sostituisce tutto il contenuto con una copia di `deck` (la versione del server dopo un errore,
## o le modifiche riapplicate da "Try again"). Non rende il deck da salvare.
func replace(deck: Deck) -> void:
	_deck = copy_deck(deck)
	_deck.complete = true
	dirty = false
	changed.emit()


# --- carte ---

func add(card_name: String, zone: String = "main", n: int = 1, printing: String = "") -> void:
	if card_name == "" or n <= 0 or not zone in ZONES:
		return
	_add(card_name, zone, n, printing)
	_touch()


func remove(card_name: String, zone: String = "main", n: int = 1) -> void:
	if n <= 0 or _take(card_name, zone, n).is_empty():
		return
	_touch()


## Sposta fino a `n` copie da una zona all'altra; la stampa scelta viaggia con la carta.
func move(card_name: String, from_zone: String, to_zone: String, n: int = 1) -> void:
	if from_zone == to_zone or not to_zone in ZONES or n <= 0:
		return
	var taken := _take(card_name, from_zone, n)
	if taken.is_empty():
		return
	for t in taken:
		_add(card_name, to_zone, t[0], t[1])
	_touch()


# --- attributi del deck (Task 18) ---

func set_name(deck_name: String) -> void:
	if deck_name == _deck.name:
		return
	_deck.name = deck_name
	_touch()


## Stampa `"set:numero"` ("" = nessuna) per tutte le copie di `card_name`.
func set_printing(card_name: String, printing: String) -> void:
	var any := false
	for z in ZONES:
		for c in _list(z):
			if c.name == card_name and c.printing != printing:
				c.printing = printing
				any = true
	if any:
		_touch()


## Comandante sì o no, come il sito: diventando comandante una copia esce dal main; tornando
## carta normale rientra nel main.
func set_commander(card_name: String, on: bool) -> void:
	if card_name == "" or on == _deck.commanders.has(card_name):
		return
	if on:
		_deck.commanders.append(card_name)
		_take(card_name, "main", 1)
	else:
		_deck.commanders.erase(card_name)
		_add(card_name, "main", 1, "")
	_touch()


## Compagno ("" = nessuno).
func set_companion(card_name: String) -> void:
	if card_name == _deck.companion:
		return
	_deck.companion = card_name
	_touch()


## Copertina scelta ("" = automatica). Non rende il deck da salvare (passa da `PATCH`).
func set_cover(card_name: String) -> void:
	if card_name == _deck.cover and _deck.cover_chosen == (card_name != ""):
		return
	_deck.cover = card_name
	_deck.cover_chosen = card_name != ""
	_deck.cover_set_code = ""
	_deck.cover_collector_number = ""
	changed.emit()


## Sostituisce le carte (import nell'editor, Task 18): main, sideboard, comandanti e compagno
## come arrivano da `DeckText.parse`. Il deck diventa da salvare.
func set_cards(main: Array, sideboard: Array, commanders: Array, companion: String) -> void:
	_deck.main.clear()
	for c in main:
		_deck.main.append(_copy_card(c))
	_deck.sideboard.clear()
	for c in sideboard:
		_deck.sideboard.append(_copy_card(c))
	_deck.commanders.clear()
	for n in commanders:
		_deck.commanders.append(str(n))
	_deck.companion = companion
	_touch()


## Bucket ("constructed", "commander"…) e formato ("" = nessuno).
func set_format(bucket: String, format_id: String) -> void:
	if bucket == _deck.format and format_id == _deck.format_id:
		return
	_deck.format = bucket
	_deck.format_id = format_id
	_touch()


# --- pile e statistiche ---

## Gruppi del main: `[{key, label, cards: Array[DeckCard]}]`, solo quelli non vuoti.
func groups(by: String) -> Array:
	var kind := _group_kind(by)
	var order: Array = []
	match kind:
		"cost":
			for k in COST_KEYS:
				order.append([k, COST_LABELS.get(k, k + " mana")])
		"type":
			order = TYPE_GROUPS
		"color":
			order = COLOR_GROUPS
		"rarity":
			order = RARITY_GROUPS
		_:
			order = [["all", "All cards"]]
	var buckets := {}
	for c in _deck.main:
		var k := "all" if kind == "none" else group_key(_info(c.name), kind)
		if not buckets.has(k):
			buckets[k] = [] as Array[DeckCard]
		buckets[k].append(c)
	var out: Array = []
	for o in order + [UNRESOLVED]:
		if not buckets.has(o[0]):
			continue
		var list: Array[DeckCard] = buckets[o[0]]
		list.sort_custom(_by_cost_then_name)
		out.append({"key": o[0], "label": o[1], "cards": list})
	return out


## Chiave del gruppo di una carta (`kind` già normalizzato); "unresolved" senza dati.
static func group_key(card: Dictionary, kind: String) -> String:
	if card.is_empty():
		return UNRESOLVED[0]
	var t := str(card.get("typeLine", ""))
	match kind:
		"cost":
			if is_land(card):
				return "land"
			var mv := int(floor(float(card.get("cmc", 0) if card.get("cmc") != null else 0)))
			return "5+" if mv >= 5 else str(maxi(0, mv))
		"type":
			for pair in [["Creature", "creature"], ["Planeswalker", "planeswalker"]]:
				if pair[0] in t:
					return pair[1]
			if is_land(card):
				return "land"
			for pair in [["Instant", "instant"], ["Sorcery", "sorcery"], ["Battle", "battle"],
					["Artifact", "artifact"], ["Enchantment", "enchantment"]]:
				if pair[0] in t:
					return pair[1]
			return "other"
		"color":
			if is_land(card):
				return "land"
			var cols: Array = card.get("colors") if card.get("colors") is Array else []
			return "multi" if cols.size() > 1 else ("colorless" if cols.is_empty() else str(cols[0]))
		"rarity":
			var r := str(card.get("rarity", "")).to_lower()
			return r if r in ["mythic", "rare", "uncommon", "common"] else "other"
	return "all"


static func is_land(card: Dictionary) -> bool:
	return RegEx.create_from_string("\\bLand\\b").search(str(card.get("typeLine", ""))) != null


## Raggruppamento normalizzato ("cost", "type", "color", "rarity", "none").
static func _group_kind(by: String) -> String:
	match by:
		"cost", "cmc":
			return "cost"
		"color", "colour":
			return "color"
		"type", "rarity":
			return by
	return "none"


## Curva di mana del main senza le terre: `{"0", "1", "2", "3", "4", "5+"}` -> copie.
func curve() -> Dictionary:
	var out := {"0": 0, "1": 0, "2": 0, "3": 0, "4": 0, "5+": 0}
	for c in _deck.main:
		var k := group_key(_info(c.name), "cost")
		if out.has(k):
			out[k] += c.count
	return out


## Copie del main per tipo: `{Creatures, Spells, Lands}` (Spells = le altre magie). Le carte
## senza dati non si contano.
func type_counts() -> Dictionary:
	var out := {"Creatures": 0, "Spells": 0, "Lands": 0}
	for c in _deck.main:
		var i := _info(c.name)
		if i.is_empty():
			continue
		if "Creature" in str(i.get("typeLine", "")):
			out["Creatures"] += c.count
		elif is_land(i):
			out["Lands"] += c.count
		else:
			out["Spells"] += c.count
	return out


# --- interni ---

func _info(card_name: String) -> Dictionary:
	if not info.is_valid():
		return {}
	var v: Variant = info.call(card_name)
	return v if v is Dictionary else {}


func _by_cost_then_name(a: DeckCard, b: DeckCard) -> bool:
	var ca := float(_info(a.name).get("cmc", 0) if _info(a.name).get("cmc") != null else 0)
	var cb := float(_info(b.name).get("cmc", 0) if _info(b.name).get("cmc") != null else 0)
	if ca != cb:
		return ca < cb
	return a.name.naturalnocasecmp_to(b.name) < 0


func _list(zone: String) -> Array[DeckCard]:
	match zone:
		"main":
			return _deck.main
		"sideboard":
			return _deck.sideboard
	return [] as Array[DeckCard]


func _add(card_name: String, zone: String, n: int, printing: String) -> void:
	var list := _list(zone)
	for c in list:
		if c.name == card_name and (printing == "" or c.printing == printing):
			c.count += n
			return
	var c := DeckCard.new()
	c.name = card_name
	c.count = n
	c.printing = printing
	list.append(c)


## Toglie fino a `n` copie; restituisce `[[copie, stampa], …]` di ciò che ha tolto.
func _take(card_name: String, zone: String, n: int) -> Array:
	var list := _list(zone)
	var out: Array = []
	var left := n
	var i := 0
	while i < list.size() and left > 0:
		var c := list[i]
		if c.name != card_name:
			i += 1
			continue
		var k := mini(left, c.count)
		out.append([k, c.printing])
		c.count -= k
		left -= k
		if c.count <= 0:
			list.remove_at(i)
		else:
			i += 1
	return out


func _touch() -> void:
	_deck.card_count = _deck.count("main") + _deck.commanders.size()
	dirty = true
	changed.emit()
