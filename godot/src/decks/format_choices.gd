class_name FormatChoices
extends RefCounted
## Formati che si possono dare a un deck ("Set format…" dell'elenco e dell'editor), come `Ee` di
## `deckFormats` del sito: l'elenco statico (`Formats.DECK_FORMATS`, `p` di `gameFormats`) più i
## formati del catalogo del server (`GET /api/forge/formats`, mappa API U8) che non sono già lì né
## tra quelli con un tavolo proprio. Ogni voce ha il gruppo e la descrizione del sito
## (`formatChoices`, `we`). Classe pura: il catalogo arriva da chi la usa (`Decks.format_catalog`).

## Descrizioni del sito (`formatChoices` `e`).
const DESCRIPTIONS := {
	"casual": "Any cards, no ban list",
	"Standard": "The most recent sets",
	"Pioneer": "Return to Ravnica onward",
	"Modern": "Eighth Edition onward",
	"Legacy": "Every set, with a ban list",
	"Vintage": "Every set, with a restricted list",
	"Pauper": "Commons only",
	"Commander": "100 cards, one commander",
	"canadian-highlander": "100 singletons and a points list",
	"duel-commander": "Commander for two",
	"forgetful-fish": "One shared deck and graveyard",
}
## formatId sempre nel gruppo "Other games" (`formatChoices` `t`).
const OTHER_IDS := ["canadian-highlander", "forgetful-fish", "momir-basic"]
## formatId con un tavolo proprio, esclusi dal catalogo (`gameFormats` `a`).
const TABLE_IDS := ["Commander", "canadian-highlander", "duel-commander", "momir-basic", "forgetful-fish"]
## Profili commander del server (`policyProfiles` `n`).
const COMMANDER_PROFILES := ["commander", "duel-commander", "pauper-commander", "oathbreaker", "brawl",
	"tiny-leaders"]
const GROUP_CONSTRUCTED := "Constructed"
const GROUP_COMMANDER := "Commander and variants"
const GROUP_OTHER := "Other games"
## Gruppi fissi del sito per draft, sealed e freeplay (`Ce` di `deckFormats`).
const FIXED := {"draft": ["Limited", "A deck from a draft"], "sealed": ["Limited", "A deck from a sealed pool"],
	"freeplay": ["Casual", "Any cards, no deck rules"]}
## Formati recenti mostrati in cima al selettore (`Ue` del sito).
const RECENT_MAX := 3


## Voci `{label, bucket, format_id, group, desc}` nell'ordine del sito. `server`: le voci del
## catalogo `{id, displayName, managed, policyProfileId, …}` ([] se non ancora arrivato).
static func choices(server: Array) -> Array:
	var out: Array = []
	var ids := {}
	for f in Formats.DECK_FORMATS:
		out.append(_entry(f["label"], f["bucket"], f["format_id"]))
		ids[f["format_id"]] = true
	for e in server:
		if not e is Dictionary:
			continue
		var id := str(e.get("id", ""))
		if id == "" or ids.has(id) or id in TABLE_IDS:
			continue
		ids[id] = true
		var bucket := "commander" if is_commander(e) else "constructed"
		var label := str(e.get("displayName", "")) if str(e.get("displayName", "")) != "" else id
		out.append(_entry(label, bucket, id))
	return out


static func _entry(label: String, bucket: String, format_id: String) -> Dictionary:
	var group := GROUP_CONSTRUCTED
	var desc: String = DESCRIPTIONS.get(format_id, "")
	if format_id == Formats.CASUAL and FIXED.has(bucket):
		group = FIXED[bucket][0]
		desc = FIXED[bucket][1]
	elif format_id in OTHER_IDS:
		group = GROUP_OTHER
	elif bucket == "commander":
		group = GROUP_COMMANDER
	return {"label": label, "bucket": bucket, "format_id": format_id, "group": group, "desc": desc}


## true per un formato commander del catalogo (`a` di `policyProfiles`).
static func is_commander(entry: Dictionary) -> bool:
	return entry.get("managed") == true and str(entry.get("policyProfileId", "")) in COMMANDER_PROFILES


## Voce con l'etichetta `label`, {} se non c'è (`ft` / `De` del sito).
static func find(list: Array, label: String) -> Dictionary:
	for c in list:
		if c["label"] == label:
			return c
	return {}


## Etichetta del formato di un deck (`h` di `gameFormats`): "" senza formatId; un formatId che il
## sito non conosce prende il `displayName` del catalogo, altrimenti resta com'è.
static func deck_label(bucket: String, format_id: String, server: Array = []) -> String:
	if format_id == "":
		return ""
	var l := Formats.label(bucket, format_id)
	if l != format_id:
		return l
	for e in server:
		if e is Dictionary and str(e.get("id", "")) == format_id and str(e.get("displayName", "")) != "":
			return str(e["displayName"])
	return format_id


## true se il formatId è nell'elenco statico del sito (il suo nome non serve dal catalogo).
static func is_static(format_id: String) -> bool:
	return Formats.ALL.any(func(f: Dictionary) -> bool: return f["format_id"] == format_id)


## Voce del catalogo per `format_id`, {} se manca.
static func catalog_entry(server: Array, format_id: String) -> Dictionary:
	for e in server:
		if e is Dictionary and str(e.get("id", "")) == format_id:
			return e
	return {}


## true se il formato ha il compagno (`qe` dell'editor del sito: formato gestito o a punti).
static func has_companion(server: Array, format_id: String) -> bool:
	var e := catalog_entry(server, format_id)
	return e.get("managed") == true or e.get("pointsEnabled") == true


## Formati degli ultimi deck modificati, al massimo `RECENT_MAX` e senza doppioni (`Ue` del sito).
static func recent(decks: Array, server: Array = []) -> Array:
	var list: Array = decks.filter(func(d: Variant) -> bool: return d is Deck)
	list.sort_custom(func(a: Deck, b: Deck) -> bool: return a.updated_at > b.updated_at)
	var out: Array = []
	for d in list:
		var l := deck_label(d.format, d.format_id, server)
		if l != "" and not out.has(l):
			out.append(l)
		if out.size() == RECENT_MAX:
			break
	return out


## Voci che contengono `q` nell'etichetta o nella descrizione (minuscole), come il filtro del
## selettore del sito.
static func filter(list: Array, q: String) -> Array:
	var t := q.strip_edges().to_lower()
	if t == "":
		return list.duplicate()
	return list.filter(func(c: Dictionary) -> bool:
		return str(c["label"]).to_lower().contains(t) or str(c.get("desc", "")).to_lower().contains(t))
