class_name Messages
extends RefCounted
## Codifica e decodifica dei messaggi WebSocket e builder dei messaggi in uscita.


## Involucro sul filo: {"type": ..., "payload": {...}}.
static func encode(type: String, payload: Dictionary) -> String:
	return JSON.stringify({"type": type, "payload": payload})


## Serializza il risultato di un builder.
static func to_wire(msg: Dictionary) -> String:
	return encode(msg["type"], msg["payload"])


## Ritorna l'involucro {type, payload, ...}. {} se non è un oggetto con type String o se
## payload esiste e non è un Dictionary. payload mancante diventa {}.
static func decode(text: String) -> Dictionary:
	var v: Variant = JsonUtil.parse(text)
	if not (v is Dictionary) or not ((v as Dictionary).get("type") is String):
		return {}
	var d: Dictionary = v
	if not d.has("payload"):
		d["payload"] = {}
	elif not (d["payload"] is Dictionary):
		return {}
	return d


static func _msg(type: String, payload: Dictionary) -> Dictionary:
	return {"type": type, "payload": payload}


static func hello(resume: Dictionary = {}) -> Dictionary:
	return _msg("HELLO", {"resume": resume})


static func game_attach(match_id: String) -> Dictionary:
	return _msg("GAME_ATTACH", {"matchId": match_id})


static func attach(ticket: String, since_seq: int = -1) -> Dictionary:
	var p := {"ticket": ticket}
	if since_seq >= 0:
		p["sinceSeq"] = since_seq
	return _msg("ATTACH", p)


static func lists_interest(lists: Array) -> Dictionary:
	return _msg("LISTS_INTEREST", {"lists": lists})


static func view(name: String) -> Dictionary:
	return _msg("VIEW", {"view": name})


## GAME_ACTION: il payload è l'azione (il suo "type" resta, es. PASS_PRIORITY) più
## matchId, actionId e, se >= 0, promptVersion.
static func game_action(match_id: String, action: Dictionary, prompt_version: int = -1) -> Dictionary:
	var p := action.duplicate()
	p["matchId"] = match_id
	p["actionId"] = uuid_v4()
	if prompt_version >= 0:
		p["promptVersion"] = prompt_version
	return _msg("GAME_ACTION", p)


static func uuid_v4() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]
