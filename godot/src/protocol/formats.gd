class_name Formats
extends RefCounted
## Formati e tipi di tavolo del sito. Facciata del nucleo Rust `FormatsCore`: resta GDScript per
## le costanti (`Formats.ALL`, `Formats.CASUAL`, …), lette dal core senza duplicare i dati. Le
## etichette sono i testi inglesi del sito: chi le mostra le passa da `tr()`.

## Formati scelti da deck e tavoli `{bucket, format_id, label}`, nell'ordine del sito.
static var ALL: Array = FormatsCore.all()
## Formati di un deck ("Set format…"): `ALL` senza Momir Basic.
static var DECK_FORMATS: Array = FormatsCore.deck_formats()
static var CASUAL: String = FormatsCore.casual()
## formatId dei tavoli che non usano il deck del giocatore: ogni deck va bene.
static var NO_DECK_FORMAT_IDS: Array = FormatsCore.no_deck_format_ids()
## formatId dei deck Commander che hanno un tavolo proprio.
static var COMMANDER_FORMAT_IDS: Array = FormatsCore.commander_format_ids()
static var TABLE_KINDS: Array = FormatsCore.table_kinds()


## Etichetta inglese del formato; se il par non è noto, il formatId stesso.
static func label(bucket: String, format_id: String) -> String:
	return FormatsCore.label(bucket, format_id)


## Etichetta del formato di un deck nell'elenco: "" senza formatId.
static func deck_label(bucket: String, format_id: String) -> String:
	return FormatsCore.deck_label(bucket, format_id)


## true se il deck si può scegliere a un tavolo `{bucket, format_id}`.
static func deck_fits_table(deck: Deck, bucket: String, format_id: String) -> bool:
	return FormatsCore.deck_fits_table(deck, bucket, format_id)


## Config di `POST /lobbies` per un tipo di `TABLE_KINDS` (copia, modificabile); {} se il tipo
## non esiste.
static func table_config(kind: String, format_id: String = "") -> Dictionary:
	return FormatsCore.table_config(kind, format_id)
