class_name Formats
extends RefCounted
## Formati e tipi di tavolo del sito (bundle `gameFormats-*.js` e `main` `_w`/`AC`; mappa API,
## "Config del tavolo contro il bot" e U14). Le etichette sono i testi inglesi del sito: chi le
## mostra le passa da `tr()`.

## Formati scelti da deck e tavoli `{bucket, format_id, label}`, nell'ordine del sito (`p` di
## `gameFormats`); Momir Basic (che il sito tiene fuori dall'elenco dei deck) prima di Forgetful Fish.
const ALL: Array = [
	{"bucket": "constructed", "format_id": "casual", "label": "Casual / no banlist"},
	{"bucket": "constructed", "format_id": "Standard", "label": "Standard"},
	{"bucket": "constructed", "format_id": "Pioneer", "label": "Pioneer"},
	{"bucket": "constructed", "format_id": "Modern", "label": "Modern"},
	{"bucket": "constructed", "format_id": "Legacy", "label": "Legacy"},
	{"bucket": "constructed", "format_id": "Vintage", "label": "Vintage"},
	{"bucket": "constructed", "format_id": "Pauper", "label": "Pauper"},
	{"bucket": "commander", "format_id": "Commander", "label": "Commander"},
	{"bucket": "constructed", "format_id": "canadian-highlander", "label": "Canadian Highlander"},
	{"bucket": "commander", "format_id": "duel-commander", "label": "Duel Commander"},
	{"bucket": "constructed", "format_id": "momir-basic", "label": "Momir Basic"},
	{"bucket": "constructed", "format_id": "forgetful-fish", "label": "Forgetful Fish"},
	{"bucket": "draft", "format_id": "casual", "label": "Draft"},
	{"bucket": "sealed", "format_id": "casual", "label": "Sealed"},
	{"bucket": "freeplay", "format_id": "casual", "label": "Freeplay"},
]

## Formati di un deck ("Set format…" dell'elenco, `p` di `gameFormats` del sito): `ALL` senza
## Momir Basic, che non usa il deck del giocatore.
static var DECK_FORMATS: Array = ALL.filter(func(f: Dictionary) -> bool: return f["format_id"] != "momir-basic")

const CASUAL := "casual"
## formatId dei tavoli che non usano il deck del giocatore (gameFormats `n`): ogni deck va bene.
const NO_DECK_FORMAT_IDS := ["momir-basic"]
## formatId dei deck Commander che hanno un tavolo proprio.
const COMMANDER_FORMAT_IDS := ["Commander", "duel-commander"]

const TABLE_KINDS := ["constructed", "vs_bot", "commander", "draft", "sealed", "momir",
	"forgetful_fish", "freeplay"]

## Config iniziali del sito per tipo di tavolo (`_w` senza config ricordata), U14.
const _TABLE_CONFIGS := {
	"constructed": {"podSize": 2, "formatId": "casual", "format": "constructed"},
	"vs_bot": {"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1,
		"vsBot": true, "aiOpponent": true},
	"commander": {"podSize": 2, "formatId": "Commander", "format": "commander"},
	"draft": {"podSize": 8, "formatId": "casual", "format": "booster", "draftTournament": false,
		"deckBuildMinutes": 30, "packsPerPlayer": 3, "cardsPerPack": 15, "pickTimerSeconds": 60},
	"sealed": {"podSize": 8, "formatId": "casual", "format": "sealed", "draftTournament": false},
	"momir": {"podSize": 2, "formatId": "momir-basic", "format": "constructed", "gamesPerMatch": 1},
	"forgetful_fish": {"podSize": 2, "formatId": "forgetful-fish", "format": "constructed",
		"gamesPerMatch": 1},
	"freeplay": {"podSize": 2, "formatId": "casual", "format": "freeplay"},
}


## Etichetta inglese del formato (come `h` di `gameFormats`): se il par non è noto, il formatId
## stesso (per esempio i formati di `formatOptions` della coda). formatId vuoto vale `casual`;
## il bucket `booster` dei tavoli draft vale `draft`.
static func label(bucket: String, format_id: String) -> String:
	var fid := format_id if format_id != "" else CASUAL
	# I tavoli draft hanno `config.format: "booster"` (`_w`, U14): il sito li chiama "Draft".
	var b := "draft" if bucket == "booster" else bucket
	for f in ALL:
		if f["bucket"] == b and f["format_id"] == fid:
			return f["label"]
	return format_id


## Etichetta del formato di un deck nell'elenco (`h` di `gameFormats`): "" senza formatId (il sito
## mostra "No format"), altrimenti come `label`.
static func deck_label(bucket: String, format_id: String) -> String:
	return "" if format_id == "" else label(bucket, format_id)


## true se il deck si può scegliere a un tavolo `{bucket, format_id}` (`AC` del sito): freeplay e
## Momir accettano tutto; altrimenti stesso bucket e (formatId uguali, oppure uno dei due è
## `casual` o mancante).
static func deck_fits_table(deck: Deck, bucket: String, format_id: String) -> bool:
	if bucket == "freeplay" or format_id in NO_DECK_FORMAT_IDS:
		return true
	if deck == null or deck.format != bucket:
		return false
	return deck.format_id == "" or format_id == "" or deck.format_id == CASUAL \
		or format_id == CASUAL or deck.format_id == format_id


## Config di `POST /lobbies` per un tipo di `TABLE_KINDS` (copia, modificabile). `format_id`
## sceglie il formato di constructed e commander (Commander o Duel Commander); {} se il tipo
## non esiste.
static func table_config(kind: String, format_id: String = "") -> Dictionary:
	if not _TABLE_CONFIGS.has(kind):
		return {}
	var c: Dictionary = _TABLE_CONFIGS[kind].duplicate(true)
	if kind == "constructed" and format_id != "":
		c["formatId"] = format_id
	elif kind == "commander" and format_id in COMMANDER_FORMAT_IDS:
		c["formatId"] = format_id
	return c
