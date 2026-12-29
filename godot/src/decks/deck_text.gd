class_name DeckText
extends RefCounted
## Testo di import ed export dei deck (mappa API, U5), come `deckFormats` (`G`) e `deckExport` del
## sito, con una differenza voluta: nessuna riga sparisce in silenzio. Le righe che il sito
## scarterebbe o leggerebbe male ("4", "xx Forest", "0 Island") finiscono in `errors` con il loro
## numero, e chi importa le mostra prima di applicare (Review Focus 3).
##
## Lettura (`parse`):
## - XML `.dek` di MTGO, Forge `.dck` (`[Main]`/`[metadata]`), altrimenti testo;
## - righe `4 Name`, `4x Name`, `Name` (una copia), MTGA `4 Name (SET) 123` (stampa "set:numero");
## - intestazioni `Deck|Mainboard|Main Deck|Main`, `Sideboard|SB|Side`, `Commander`, `Companion`
##   (il compagno va nel sideboard, come sul sito, e in `companion`), `About` + `Name …`,
##   `// sideboard`; intestazioni di gruppo di altri siti ("Creatures (12)") ignorate;
## - senza intestazioni, una riga vuota tra due blocchi fa da sideboard MTGO (se il secondo ha al
##   massimo 15 copie e meno del primo, altrimenti tutto nel main come il sito); un blocco di 1–2
##   carte da una copia che porta il totale a 100 sono i comandanti; più di due blocchi (liste
##   raggruppate) vanno tutti nel main, come sul sito;
## - commenti `//` e `#` ignorati; `*F*` tolto; `A // B` ridotto ad `A`; apostrofi e trattini
##   tipografici normalizzati; nomi uguali sommati; BOM in testa e spazi non separabili tolti.
##
## Scrittura (`export`): uguale a `deckExport` del sito, tranne `mtga`, che aggiunge una sezione
## `Companion` (MTG Arena la accetta) perché il compagno non si perda nel giro import/export.

## Testo del sito quando non si legge nessuna carta.
const NOTHING_READ := "Nothing here reads as a card list: one card per line, like “4 Lightning Bolt”."
const KINDS := ["text", "mtga", "mtgo"]
## Senza intestazioni, il blocco dopo la riga vuota è un sideboard MTGO solo se ha al massimo
## tante copie e meno copie del primo blocco; altrimenti si somma al main, come sul sito.
const MTGO_SIDEBOARD_MAX := 15
## Dominio → sorgente. Il server legge anche MTGTop8 e Deckstats (U5).
const LINK_SOURCES := {
	"moxfield.com": "moxfield",
	"archidekt.com": "archidekt",
	"mtggoldfish.com": "mtggoldfish",
	"tappedout.net": "tappedout",
	"mtgtop8.com": "mtgtop8",
	"deckstats.net": "deckstats",
}

const _P_COUNT := "^(\\d+)[xX]?\\s+(.+?)(?:\\s+\\(([A-Za-z0-9]+)\\)(?:\\s+([^\\s()]+))?)?$"
const _P_BAD_COUNT := "^[0-9xX]+(?:\\s|$)"
const _P_FOIL := "(?:\\s+\\*[A-Za-z]{1,2}\\*)+\\s*$"
const _P_MAIN := "(?i)^(Deck|Mainboard|Main Deck|Main)(?:\\s*\\(\\d+\\))?:?$"
const _P_SIDE := "(?i)^(Sideboard|SB|Side)(?:\\s*\\(\\d+\\))?:?$"
const _P_COMMANDER := "(?i)^Commanders?(?:\\s*\\(\\d+\\))?:?$"
const _P_COMPANION := "(?i)^Companion(?:\\s*\\(\\d+\\))?:?$"
const _P_SB_PREFIX := "(?i)^SB:\\s*(.+)$"
const _P_SB_COMMENT := "(?i)^(//|#)\\s*sideboard$"
const _P_GROUP := "(?i)^(Creatures?|Planeswalkers?|Instants?|Sorcery|Sorceries|Artifacts?|Enchantments?|Battles?|Lands?|Spells?|Other)(?:\\s*\\(\\d+\\))?:?$"
const _P_DEK := "Cards\\s+CatID=\"[^\"]*\"\\s+Quantity=\"(\\d+)\"\\s+Sideboard=\"(true|false)\"\\s+Name=\"([^\"]+)\""
const _P_DCK := "^(\\d+)\\s+(.+)$"

static var _rx_cache: Dictionary = {}


static func _rx(pattern: String) -> RegEx:
	if not _rx_cache.has(pattern):
		var r := RegEx.new()
		r.compile(pattern)
		_rx_cache[pattern] = r
	return _rx_cache[pattern]


# --- lettura ------------------------------------------------------------------------------------

## `{main: Array[DeckCard], sideboard: Array[DeckCard], commanders: Array (nomi), companion: String,
## name: String, errors: Array}`; `errors` = `[{line, text}]` (riga da 1, testo com'era).
static func parse(text: String) -> Dictionary:
	var st := {"main": [], "sideboard": [], "commanders": [], "companion": "", "name": "",
		"errors": [], "saw_commander": false, "companion_card": null}
	# BOM in testa (file salvati da Windows) e spazi non separabili (copia da pagine web).
	var src := text.trim_prefix("\uFEFF").replace("\u00A0", " ")
	var t := src.strip_edges()
	if t.begins_with("<?xml") or t.begins_with("<Deck"):
		_parse_dek(src, st)
	elif t.contains("[Main]") or t.contains("[metadata]"):
		_parse_dck(src, st)
	else:
		_parse_text(src, st)
	# Il compagno sta nel sideboard (il sito lo azzera altrimenti). L'export MTGA lo elenca sia in
	# `Companion` sia in `Sideboard`: lo si aggiunge solo se il sideboard non l'ha già.
	var comp: Variant = st["companion_card"]
	if comp != null and not st["sideboard"].any(func(c): return c.name == comp.name):
		st["sideboard"].push_front(comp)
	_fold_commanders(st)
	var main: Array[DeckCard] = []
	main.assign(st["main"])
	var side: Array[DeckCard] = []
	side.assign(st["sideboard"])
	return {"main": main, "sideboard": side,
		"commanders": st["commanders"].map(func(c): return c.name),
		"companion": st["companion"], "name": st["name"], "errors": st["errors"]}


static func _lines(text: String) -> PackedStringArray:
	var out := text.split("\n")
	for i in out.size():
		out[i] = out[i].trim_suffix("\r")
	return out


static func _error(st: Dictionary, index: int, raw: String) -> void:
	st["errors"].append({"line": index + 1, "text": raw})


static func _parse_text(text: String, st: Dictionary) -> void:
	var lines := _lines(text)
	var section := "main"
	var about := false
	var header_seen := false
	var blocks: Array = [[]] # blocchi del main senza intestazioni, separati da righe vuote
	for i in lines.size():
		var raw := lines[i]
		var e := raw.strip_edges()
		if e.to_lower() == "about":
			about = true
			continue
		if about:
			var nm := _rx("(?i)^Name\\s+(.+)$").search(e)
			if nm != null:
				st["name"] = nm.get_string(1).strip_edges()
				continue
			if e == "":
				continue
			about = false
		var header := ""
		if _rx(_P_MAIN).search(e) != null:
			header = "main"
		elif _rx(_P_SIDE).search(e) != null:
			header = "sideboard"
		elif _rx(_P_COMMANDER).search(e) != null:
			header = "commander"
			st["saw_commander"] = true
		elif _rx(_P_COMPANION).search(e) != null:
			header = "companion"
		elif _rx(_P_SB_COMMENT).search(e) != null:
			header = "sideboard"
		if header != "":
			if not header_seen:
				_flush_blocks(blocks, st)
				blocks = [[]]
				header_seen = true
			section = header
			continue
		if e == "":
			if section == "main" and not header_seen and not blocks.back().is_empty():
				blocks.append([])
			continue
		if e.begins_with("//") or e.begins_with("#") or _rx(_P_GROUP).search(e) != null:
			continue
		var to_side := false
		var sb := _rx(_P_SB_PREFIX).search(e)
		if sb != null:
			to_side = true
			e = sb.get_string(1).strip_edges()
		var card := _read_line(_rx(_P_FOIL).sub(e, ""))
		if card == null:
			_error(st, i, raw)
			continue
		if to_side:
			_add(st["sideboard"], card)
		elif section == "main" and not header_seen:
			_add(blocks.back(), card)
		elif section == "main":
			_add(st["main"], card)
		elif section == "sideboard":
			_add(st["sideboard"], card)
		elif section == "commander":
			_add(st["commanders"], card)
		elif st["companion"] == "": # companion: il primo è il compagno, nel sideboard alla fine
			st["companion"] = card.name
			st["companion_card"] = card
		else:
			_add(st["sideboard"], card)
	if header_seen:
		return
	var filled := blocks.filter(func(b): return not b.is_empty())
	if filled.size() == 2:
		var a: Array = filled[0]
		var b: Array = filled[1]
		var total := _total(a) + _total(b)
		if _commander_block(b) and total == 100:
			_flush_blocks([a], st)
			st["commanders"] = b
			st["saw_commander"] = true
		elif _commander_block(a) and total == 100:
			_flush_blocks([b], st)
			st["commanders"] = a
			st["saw_commander"] = true
		elif _total(b) <= MTGO_SIDEBOARD_MAX and _total(b) < _total(a):
			_flush_blocks([a], st)
			for c in b:
				_add(st["sideboard"], c)
		else: # "20 creature, riga vuota, 24 terre": tutto nel main, come il sito
			_flush_blocks([a, b], st)
	else:
		_flush_blocks(filled, st)


## Carta di una riga, null se la riga non si legge: quantità mancante o malformata ("4", "xx Forest"),
## quantità 0, nome di un solo carattere.
static func _read_line(e: String) -> DeckCard:
	var m := _rx(_P_COUNT).search(e)
	var c := DeckCard.new()
	if m != null:
		c.count = int(m.get_string(1))
		c.name = _norm(m.get_string(2))
		var set_code := m.get_string(3)
		var number := m.get_string(4)
		if set_code != "" and number != "":
			c.printing = "%s:%s" % [set_code.to_lower(), number]
		if c.count <= 0:
			return null
	else:
		if _rx(_P_BAD_COUNT).search(e) != null or e.length() <= 1:
			return null
		c.name = _norm(e)
	return c if c.name.length() > 1 else null


static func _commander_block(b: Array) -> bool:
	return b.size() >= 1 and b.size() <= 2 and b.all(func(c): return c.count == 1)


static func _total(list: Array) -> int:
	var n := 0
	for c in list:
		n += c.count
	return n


static func _flush_blocks(blocks: Array, st: Dictionary) -> void:
	for b in blocks:
		for c in b:
			_add(st["main"], c)


## Il sito (`X`): senza sezione Commander, 1–2 voci nel sideboard che col main fanno 100 sono i
## comandanti. Non con un compagno dichiarato, che starebbe da solo nel sideboard.
static func _fold_commanders(st: Dictionary) -> void:
	if st["saw_commander"] or not st["commanders"].is_empty() or st["sideboard"].is_empty() \
			or st["companion"] != "":
		return
	var r: int = st["sideboard"].size()
	if r >= 1 and r <= 2 and _total(st["main"]) + r == 100:
		for c in st["sideboard"]:
			c.count = 1
		st["commanders"] = st["sideboard"]
		st["sideboard"] = []
		st["saw_commander"] = true


## Somma per nome; la prima stampa trovata resta (come `J` del sito).
static func _add(list: Array, card: DeckCard) -> void:
	for c in list:
		if c.name == card.name:
			c.count += card.count
			if c.printing == "" and card.printing != "":
				c.printing = card.printing
			return
	var copy := DeckCard.new()
	copy.name = card.name
	copy.count = card.count
	copy.printing = card.printing
	list.append(copy)


## Prima faccia di "A // B" e segni tipografici normalizzati (`K` e `q` del sito).
static func _norm(card_name: String) -> String:
	var s := card_name
	var i := s.find(" // ")
	if i >= 0:
		s = s.substr(0, i)
	s = s.strip_edges()
	s = _rx("[‘’ʼ′]").sub(s, "'", true)
	s = _rx("[“”]").sub(s, "\"", true)
	s = _rx("[‐‑‒–—−]").sub(s, "-", true)
	s = _rx("[꞉：]").sub(s, ":", true)
	s = _rx("\\s+").sub(s, " ", true)
	s = _rx(" ?,(?!\\d) ?").sub(s, ", ", true)
	return s.strip_edges()


static func _parse_dek(text: String, st: Dictionary) -> void:
	var lines := _lines(text)
	for i in lines.size():
		var line := lines[i]
		if not line.contains("<Cards"):
			continue
		var m := _rx(_P_DEK).search(line)
		var c := DeckCard.new()
		if m != null:
			c.count = int(m.get_string(1))
			c.name = _norm(m.get_string(3))
		if m == null or c.count <= 0 or c.name == "":
			_error(st, i, line)
			continue
		_add(st["sideboard"] if m.get_string(2) == "true" else st["main"], c)


static func _parse_dck(text: String, st: Dictionary) -> void:
	var lines := _lines(text)
	var section := "metadata"
	for i in lines.size():
		var raw := lines[i]
		var e := raw.strip_edges()
		match e:
			"[Main]":
				section = "main"
				continue
			"[Sideboard]", "[Companion]":
				section = "sideboard"
				continue
			"[Commander]":
				section = "commander"
				st["saw_commander"] = true
				continue
		if e.begins_with("Name="):
			st["name"] = e.substr(5).strip_edges()
			continue
		if e.begins_with("["):
			section = "metadata"
			continue
		if e == "" or section == "metadata":
			continue
		var m := _rx(_P_DCK).search(e)
		var c := DeckCard.new()
		if m != null:
			c.count = int(m.get_string(1))
			# "4 Lightning Bolt|2X2|1": il set di Forge non è quello del sito, resta il nome.
			c.name = _norm(m.get_string(2).get_slice("|", 0))
		if m == null or c.count <= 0 or c.name == "":
			_error(st, i, raw)
			continue
		var target: Array = st["main"]
		if section == "sideboard":
			target = st["sideboard"]
		elif section == "commander":
			target = st["commanders"]
		_add(target, c)


# --- scrittura ----------------------------------------------------------------------------------

## Testo del deck nel formato `kind` ("text", "mtga", "mtgo"), uguale a `deckExport` del sito.
## Deck senza carte: "". `kind` sconosciuto: "text".
static func export(deck: Deck, kind: String) -> String:
	var cmd: Array[DeckCard] = []
	for n in deck.commanders:
		var c := DeckCard.new()
		c.name = n
		c.count = 1
		cmd.append(c)
	if cmd.is_empty() and deck.main.is_empty() and deck.sideboard.is_empty():
		return ""
	match kind:
		"mtgo":
			return _export_mtgo(deck, cmd)
		"mtga":
			return _export_sections(deck, cmd, true, _companion_card(deck))
		_:
			return _export_sections(deck, cmd, false)


## Una copia del compagno, con la stampa della carta nel sideboard se c'è; null senza compagno.
static func _companion_card(deck: Deck) -> DeckCard:
	if deck.companion == "":
		return null
	var c := DeckCard.new()
	c.name = deck.companion
	for s in deck.sideboard:
		if s.name == deck.companion:
			c.printing = s.printing
			break
	return c


static func _line(c: DeckCard, with_printing: bool) -> String:
	var s := "%d %s" % [c.count, c.name]
	if with_printing and c.set_code != "" and c.collector_number != "":
		s += " (%s) %s" % [c.set_code.to_upper(), c.collector_number]
	return s


static func _lines_of(list: Array, with_printing: bool) -> Array:
	return list.map(func(c): return _line(c, with_printing))


static func _export_sections(deck: Deck, cmd: Array[DeckCard], deck_header: bool,
		companion: DeckCard = null) -> String:
	var blocks := PackedStringArray()
	if not cmd.is_empty():
		blocks.append("\n".join(PackedStringArray(["Commander"] + _lines_of(cmd, true))))
	if companion != null:
		blocks.append("Companion\n" + _line(companion, true))
	var header := deck_header or not cmd.is_empty()
	if not deck.main.is_empty() or header:
		var lines: Array = ["Deck"] if header else []
		blocks.append("\n".join(PackedStringArray(lines + _lines_of(deck.main, true))))
	if not deck.sideboard.is_empty():
		blocks.append("\n".join(PackedStringArray(["Sideboard"] + _lines_of(deck.sideboard, true))))
	return "\n\n".join(blocks)


static func _export_mtgo(deck: Deck, cmd: Array[DeckCard]) -> String:
	var blocks := PackedStringArray()
	if not deck.main.is_empty():
		blocks.append("\n".join(PackedStringArray(_lines_of(deck.main, false))))
	var side: Array = deck.sideboard + cmd
	if not side.is_empty():
		blocks.append("\n".join(PackedStringArray(_lines_of(side, false))))
	return "\n\n".join(blocks)


# --- link ---------------------------------------------------------------------------------------

## Sorgente di un link di deck ("moxfield", "archidekt", "mtggoldfish", "tappedout", "mtgtop8",
## "deckstats"), "" se il dominio non è uno di questi. Solo http/https o senza schema.
static func link_source(url: String) -> String:
	var u := url.strip_edges().to_lower()
	var i := u.find("://")
	if i >= 0:
		if u.substr(0, i) not in ["http", "https"]:
			return ""
		u = u.substr(i + 3)
	for sep in ["/", "?", "#"]:
		var j := u.find(sep)
		if j >= 0:
			u = u.substr(0, j)
	var at := u.rfind("@")
	if at >= 0:
		u = u.substr(at + 1)
	var host := u.get_slice(":", 0).trim_suffix(".")
	for domain in LINK_SOURCES:
		if host == domain or host.ends_with("." + domain):
			return LINK_SOURCES[domain]
	return ""
