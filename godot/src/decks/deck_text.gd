class_name DeckText
extends RefCounted
## Testo di import ed export dei deck (mappa API, U5), come `deckFormats` e `deckExport` del sito.
## Facciata del nucleo Rust `DeckTextCore` (lettura di testo, MTGA, MTGO `.dek`, Forge `.dck`,
## export e sorgente dei link): resta GDScript per le costanti lette fuori dal modulo. Nessuna
## riga sparisce in silenzio: quelle illeggibili finiscono in `errors` con il loro numero.

## Testo del sito quando non si legge nessuna carta.
static var NOTHING_READ: String = DeckTextCore.nothing_read()
static var KINDS: Array = DeckTextCore.kinds()
## Dominio → sorgente. Il server legge anche MTGTop8 e Deckstats (U5).
static var LINK_SOURCES: Dictionary = DeckTextCore.link_sources()


## `{main: Array[DeckCard], sideboard: Array[DeckCard], commanders: Array (nomi), companion: String,
## name: String, errors: Array}`; `errors` = `[{line, text}]` (riga da 1, testo com'era).
static func parse(text: String) -> Dictionary:
	return DeckTextCore.parse(text)


## Testo del deck nel formato `kind` ("text", "mtga", "mtgo"), uguale a `deckExport` del sito.
## Deck senza carte: "". `kind` sconosciuto: "text".
static func export(deck: Deck, kind: String) -> String:
	return DeckTextCore.export(deck, kind)


## Sorgente di un link di deck ("moxfield", …), "" se il dominio non è uno di quelli noti.
static func link_source(url: String) -> String:
	return DeckTextCore.link_source(url)
