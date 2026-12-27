class_name Messages
extends RefCounted
## Codifica e decodifica dei messaggi WebSocket e builder dei messaggi in uscita.


static func encode(type: String, payload: Dictionary) -> String:
	var d := payload.duplicate()
	d["type"] = type
	return JSON.stringify(d)


static func decode(text: String) -> Dictionary:
	var v: Variant = JsonUtil.parse(text)
	if v is Dictionary and (v as Dictionary).get("type") is String:
		return v
	return {}


static func hello(resume: Dictionary = {}) -> Dictionary:
	return {"type": "HELLO", "resume": resume}


static func game_attach(match_id: String) -> Dictionary:
	return {"type": "GAME_ATTACH", "matchId": match_id}


static func attach(ticket: String, since_seq: int = -1) -> Dictionary:
	var m := {"type": "ATTACH", "ticket": ticket}
	if since_seq >= 0:
		m["sinceSeq"] = since_seq
	return m


static func lists_interest(lists: Array) -> Dictionary:
	return {"type": "LISTS_INTEREST", "lists": lists}


static func view(name: String) -> Dictionary:
	return {"type": "VIEW", "view": name}


## Corpo di un GAME_ACTION: l'azione (il suo "type" resta quello dell'azione, es. PASS_PRIORITY)
## più matchId, actionId e, se >= 0, promptVersion. Va spedito come payload di "GAME_ACTION".
static func game_action(match_id: String, action: Dictionary, prompt_version: int = -1) -> Dictionary:
	var m := action.duplicate()
	m["matchId"] = match_id
	m["actionId"] = uuid_v4()
	if prompt_version >= 0:
		m["promptVersion"] = prompt_version
	return m


static func uuid_v4() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]
