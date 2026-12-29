class_name Deck
extends RefCounted
## Deck dell'utente (mappa API, U2). Voce di `GET /api/decks`
## `{id, name, format, formatId, cardCount, commanders:[{name, quantity}], companion, folderId,
## updatedAt, cover}` oppure deck completo di `GET /api/decks/{id}`, che ha anche
## `cards`, `sideboard` e `createdAt` (e niente `cardCount`).

var id: String = ""
var name: String = ""
## Bucket del formato: "constructed", "commander", "draft", "sealed", "freeplay".
var format: String = ""
var format_id: String = ""
var folder_id: String = ""
## Carta di copertina (`cover.cardName`), "" se il deck non ne ha.
var cover: String = ""
var cover_set_code: String = ""
var cover_collector_number: String = ""
## true se la copertina l'ha scelta l'utente, false se è quella automatica.
var cover_chosen: bool = false
var updated_at: String = ""
var card_count: int = 0
var main: Array[DeckCard] = []
var sideboard: Array[DeckCard] = []
var commanders: Array[String] = []
var companion: String = ""
## false per le voci dell'elenco, true per il deck completo (ha le carte).
var complete: bool = false
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> Deck:
	var k := Deck.new()
	k.raw = d
	k.id = Card.to_str(d.get("id"))
	k.name = Card.to_str(d.get("name"))
	k.format = Card.to_str(d.get("format"))
	k.format_id = Card.to_str(d.get("formatId"))
	k.folder_id = Card.to_str(d.get("folderId"))
	k.updated_at = Card.to_str(d.get("updatedAt"))
	k.companion = Card.to_str(d.get("companion"))
	var cov: Variant = d.get("cover")
	if cov is Dictionary:
		k.cover = Card.to_str(cov.get("cardName"))
		k.cover_set_code = Card.to_str(cov.get("setCode"))
		k.cover_collector_number = Card.to_str(cov.get("collectorNumber"))
		k.cover_chosen = cov.get("chosen") == true
	if d.get("commanders") is Array:
		for c in d["commanders"]:
			if c is Dictionary and Card.to_str(c.get("name")) != "":
				k.commanders.append(Card.to_str(c.get("name")))
	k.complete = d.has("cards")
	k.main = DeckCard.list_from(d.get("cards"))
	k.sideboard = DeckCard.list_from(d.get("sideboard"))
	if d.has("cardCount"):
		k.card_count = Card.to_int(d.get("cardCount"))
	else:
		k.card_count = k.count("main") + k.commanders.size()
	return k


## Copie nella zona `"main"` o `"sideboard"` (0 per le altre).
func count(zone: String) -> int:
	var list: Array[DeckCard] = []
	match zone:
		"main":
			list = main
		"sideboard":
			list = sideboard
	var n := 0
	for c in list:
		n += c.count
	return n


## Corpo completo di `POST /api/decks` e `PUT /api/decks/{id}` (U2): `{name, format, formatId?,
## cards, sideboard, commanders, companion, folderId?}`. Il `PUT` del sito manda solo i campi
## cambiati: chi salva sceglie le chiavi da qui. `folderId` solo se il deck è in una cartella.
func to_payload() -> Dictionary:
	var cards := []
	for c in main:
		cards.append(c.to_dict())
	var side := []
	for c in sideboard:
		side.append(c.to_dict())
	var cmd := []
	for n in commanders:
		cmd.append({"name": n, "quantity": 1})
	var p := {"name": name, "format": format, "cards": cards, "sideboard": side,
		"commanders": cmd, "companion": companion if companion != "" else null}
	if format_id != "":
		p["formatId"] = format_id
	if folder_id != "":
		p["folderId"] = folder_id
	return p
