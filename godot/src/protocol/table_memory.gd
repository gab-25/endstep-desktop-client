class_name TableMemory
extends RefCounted
## Config ricordata per tipo di tavolo, come `localStorage["endstep:table-memory:<gioco>"]` del sito
## (main: `yC`, `SC`, `EC`, `CC`, `wC`, `xC`; TableView: `Fe`; Gioca: `_w`). Si salva in
## `Settings`, sezione `table_memory`, chiave = gioco del sito ("constructed", "vsBot",
## "commander", "duelCommander", "canadianHighlander", "momir", "fish", "freeplay", "draft",
## "sealed"), valore = lo stesso dizionario del sito. La scrive la lobby del tavolo (solo l'host,
## alla partita avviata); la leggono le caselle di "Open a table" per creare il tavolo.

const SECTION := "table_memory"
## Tipo di `Formats.TABLE_KINDS` -> gioco del sito (chiave della memoria).
const KIND_KEYS := {"constructed": "constructed", "vs_bot": "vsBot", "commander": "commander",
	"draft": "draft", "sealed": "sealed", "momir": "momir", "forgetful_fish": "fish",
	"freeplay": "freeplay"}
## formatId dei giochi che hanno un formato proprio (gameFormats `n`, in quell'ordine).
const SPECIAL_GAMES := {"Commander": "commander", "canadian-highlander": "canadianHighlander",
	"duel-commander": "duelCommander", "momir-basic": "momir", "forgetful-fish": "fish"}
const BUCKET_GAMES := ["constructed", "commander", "draft", "sealed", "freeplay"]
## Campi accettati alla lettura e il loro tipo (`CC`).
const TYPES := {"startingLife": "number", "commanderDamageToLose": "number",
	"freeMulligans": "number", "formatId": "string", "formatLabel": "string",
	"gamesPerMatch": "number", "rollbackEnabled": "boolean", "podSize": "number",
	"variant": "string", "packSource": "string", "cubeId": "string", "cubeName": "string",
	"pickTimerSeconds": "number", "deckBuildMinutes": "number", "packsPerPlayer": "number",
	"cardsPerPack": "number", "nativeBoosterSize": "boolean", "timeBankSeconds": "number",
	"aiOpponent": "boolean", "aiProfile": "string", "dandanMulligan": "boolean",
	"picksPerPass": "number", "allowUndo": "boolean", "packSets": "string[]",
	"sealedPackSets": "string[]", "chaosTheme": "string|null", "draftTournament": "boolean"}
## Campi della config del tavolo che `Fe` ricorda (oltre a formatId, formatLabel e variant).
const REMEMBERED := ["gamesPerMatch", "rollbackEnabled", "podSize", "packSource", "cubeId",
	"pickTimerSeconds", "deckBuildMinutes", "packsPerPlayer", "cardsPerPack", "nativeBoosterSize",
	"timeBankSeconds", "startingLife", "commanderDamageToLose", "freeMulligans", "aiOpponent",
	"aiProfile", "dandanMulligan", "picksPerPass", "allowUndo", "packSets", "sealedPackSets",
	"chaosTheme", "draftTournament"]


## Bucket del formato del tavolo (`fi`/`Me` del sito): booster, winston e richman sono "draft";
## vuoto vale "constructed".
static func bucket_of(format: String) -> String:
	if format in ["booster", "winston", "richman"]:
		return "draft"
	return format if format != "" else "constructed"


## Gioco del sito per `{bucket, formatId}` (`l` di gameFormats).
static func game_key(bucket: String, format_id: String) -> String:
	if SPECIAL_GAMES.has(format_id):
		return SPECIAL_GAMES[format_id]
	return bucket if bucket in BUCKET_GAMES else "constructed"


## Chiave della memoria per la config di un tavolo (`xC`).
static func key_of(config: Dictionary) -> String:
	if config.get("vsBot") == true:
		return "vsBot"
	return game_key(bucket_of(_s(config.get("format"))), _s(config.get("formatId")))


## Dizionario che il sito ricorda per la config del tavolo (`Fe`, senza i campi assenti).
static func from_config(config: Dictionary) -> Dictionary:
	var fid := _s(config.get("formatId"))
	if fid == "":
		fid = Formats.CASUAL
	var bucket := bucket_of(_s(config.get("format")))
	var out := {"formatId": fid,
		"formatLabel": "Casual" if fid == Formats.CASUAL else Formats.label(bucket, fid)}
	if bucket == "draft":
		var f := _s(config.get("format"))
		out["variant"] = f if f in ["winston", "richman"] else "booster"
	for k in REMEMBERED:
		var v: Variant = config.get(k)
		if v == null and k != "chaosTheme":
			continue
		if v == null and not config.has(k):
			continue
		out[k] = _num(v)
	return clean(out)


## Solo i campi noti, del tipo giusto e nei limiti del sito (`EC` con `TC`/`wC`).
static func clean(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for k in raw:
		if not (k is String) or not TYPES.has(k):
			continue
		var v: Variant = _num(raw[k])
		if _type_ok(TYPES[k], v) and _valid(k, v):
			out[k] = v
	return out


## Config di `POST /lobbies` per il tipo `kind` con la memoria `memory` (`_w`; fasi 3: draft e
## sealed restano quelle iniziali di `Formats.table_config`).
static func config_for(kind: String, memory: Dictionary) -> Dictionary:
	var key: String = KIND_KEYS.get(kind, "")
	if key == "" or key in ["draft", "sealed"]:
		return Formats.table_config(kind)
	var a := clean(memory)
	var o := {"podSize": 2, "formatId": Formats.CASUAL, "format": "constructed"}
	match key:
		"constructed":
			o["formatId"] = a.get("formatId", Formats.CASUAL)
			o["podSize"] = a.get("podSize", 2)
			if int(a.get("gamesPerMatch", 0)) != 0:
				o["gamesPerMatch"] = a["gamesPerMatch"]
		"vsBot":
			o["gamesPerMatch"] = 1
			o["vsBot"] = true
			o["aiOpponent"] = a.get("aiOpponent", true)
			if _s(a.get("aiProfile")) != "":
				o["aiProfile"] = a["aiProfile"]
		"commander":
			o["format"] = "commander"
			o["formatId"] = "Commander"
			o["podSize"] = a.get("podSize", 2)
			if a.has("freeMulligans"):
				o["freeMulligans"] = a["freeMulligans"]
		"momir":
			o["formatId"] = "momir-basic"
			o["gamesPerMatch"] = 1
		"fish":
			o["formatId"] = "forgetful-fish"
			o["gamesPerMatch"] = 1
			if a.has("dandanMulligan"):
				o["dandanMulligan"] = a["dandanMulligan"]
		"freeplay":
			o["format"] = "freeplay"
			o["podSize"] = a.get("podSize", 2)
			for k in ["gamesPerMatch", "startingLife", "commanderDamageToLose", "freeMulligans"]:
				if a.has(k):
					o[k] = a[k]
	if key != "vsBot" and int(a.get("timeBankSeconds", 0)) != 0:
		o["timeBankSeconds"] = a["timeBankSeconds"]
	if a.has("rollbackEnabled"):
		o["rollbackEnabled"] = a["rollbackEnabled"]
	return o


## Memoria del tipo `kind` letta da `settings` (`get_value`); {} se manca o senza settings.
static func read(settings: Object, kind: String) -> Dictionary:
	var key: String = KIND_KEYS.get(kind, "")
	if settings == null or key == "" or not settings.has_method("get_value"):
		return {}
	return clean(settings.get_value(SECTION, key))


## Ricorda la config del tavolo (`Fe` + `SC`).
static func remember(settings: Object, config: Dictionary) -> void:
	if settings == null or not settings.has_method("set_value"):
		return
	settings.set_value(SECTION, key_of(config), from_config(config))


static func _type_ok(t: String, v: Variant) -> bool:
	match t:
		"number":
			return v is int or v is float
		"string":
			return v is String
		"boolean":
			return v is bool
		"string[]":
			return v is Array and (v as Array).all(func(x: Variant) -> bool: return x is String)
		"string|null":
			return v == null or v is String
	return false


static func _valid(k: String, v: Variant) -> bool:
	var whole: bool = (v is int) or (v is float and v == floorf(v))
	match k:
		"startingLife", "commanderDamageToLose":
			return whole and v >= 1 and v <= 999
		"freeMulligans":
			return whole and v >= 0 and v <= 10
		"gamesPerMatch":
			return v == 1 or v == 3
		"packsPerPlayer":
			return whole and v >= 1 and v <= 12
		"cardsPerPack", "picksPerPass":
			return whole and v >= 1 and v <= 30
		"variant":
			return v in ["booster", "winston", "richman"]
		"packSource":
			return v in ["cube", "set", "chaos"]
		"podSize":
			return v in [2, 3, 4, 6, 8]
		"pickTimerSeconds", "timeBankSeconds":
			return whole and v >= 0
		"deckBuildMinutes":
			return whole and v >= 5 and v <= 120
	return true


## I numeri interi del JSON (float in Godot) tornano int.
static func _num(v: Variant) -> Variant:
	if v is float and v == floorf(v) and absf(v) < 1e15:
		return int(v)
	if v is Array:
		return (v as Array).duplicate()
	return v


static func _s(v: Variant) -> String:
	return v if v is String else ""
