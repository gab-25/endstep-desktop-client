class_name DeckCard
extends RefCounted
## Carta di un deck: `{name, quantity, setCode?, collectorNumber?}` di `GET /api/decks/{id}`
## (mappa API, U2 e U3). La stampa scelta sta nella carta stessa (`setCode` + `collectorNumber`).

var name: String = ""
var count: int = 1
var set_code: String = ""
var collector_number: String = ""
## Stampa scelta come `"<set>:<numero>"` (set minuscolo), "" se il deck non ne sceglie una.
## Assegnarla aggiorna `set_code` e `collector_number`.
var printing: String:
	get:
		return "" if set_code == "" or collector_number == "" else "%s:%s" % [set_code, collector_number]
	set(value):
		var i := value.find(":")
		if i <= 0 or i == value.length() - 1:
			set_code = ""
			collector_number = ""
		else:
			set_code = value.substr(0, i).to_lower()
			collector_number = value.substr(i + 1)
var raw: Dictionary = {}


static func from_dict(d: Dictionary) -> DeckCard:
	var c := DeckCard.new()
	c.raw = d
	c.name = Card.to_str(d.get("name"))
	c.count = Card.to_int(d.get("quantity"), 1) if d.has("quantity") else 1
	c.set_code = Card.to_str(d.get("setCode")).to_lower()
	c.collector_number = Card.to_str(d.get("collectorNumber"))
	return c


## Elenco da un array di carte del server; voci non dizionario o senza nome scartate.
static func list_from(v: Variant) -> Array[DeckCard]:
	var out: Array[DeckCard] = []
	if v is Array:
		for e in v:
			if e is Dictionary:
				var c := from_dict(e)
				if c.name != "":
					out.append(c)
	return out


## Forma del server per `POST`/`PUT`: la stampa solo se scelta.
func to_dict() -> Dictionary:
	var d := {"name": name, "quantity": count}
	if printing != "":
		d["setCode"] = set_code
		d["collectorNumber"] = collector_number
	return d
