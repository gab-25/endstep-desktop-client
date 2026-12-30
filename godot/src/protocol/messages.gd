class_name Messages
extends RefCounted
## Codifica e decodifica dei messaggi WebSocket e builder dei messaggi in uscita. Facciata del
## nucleo Rust `MessagesCore`: resta GDScript per il default `resume = {}` di `hello`.

## Tipi il cui payload non si scrive mai per intero nel log: solo i campi che li riconoscono.
static var LOG_SUMMARY_TYPES: Array = MessagesCore.log_summary_types()
## Sempre a livello info (anche senza --endstep-debug), comunque in forma ridotta.
static var LOG_INFO_TYPES: Array = MessagesCore.log_info_types()


## Involucro sul filo: {"type": ..., "payload": {...}}.
static func encode(type: String, payload: Dictionary) -> String:
	return MessagesCore.encode(type, payload)


static func to_wire(msg: Dictionary) -> String:
	return MessagesCore.to_wire(msg)


## L'involucro {type, payload, ...}; {} se non è valido. payload mancante diventa {}.
static func decode(text: String) -> Dictionary:
	return MessagesCore.decode(text)


## Scrive nel log un messaggio ricevuto, senza mai il payload completo dei frame di gioco.
static func log_received(prefix: String, m: Dictionary, state_info := false) -> void:
	MessagesCore.log_received(prefix, m, state_info)


static func log_summary(m: Dictionary) -> Dictionary:
	return MessagesCore.log_summary(m)


static func hello(resume: Dictionary = {}) -> Dictionary:
	return MessagesCore.hello(resume)


static func game_attach(match_id: String) -> Dictionary:
	return MessagesCore.game_attach(match_id)


static func attach(ticket: String, since_seq: int = -1) -> Dictionary:
	return MessagesCore.attach(ticket, since_seq)


static func lists_interest(lists: Array) -> Dictionary:
	return MessagesCore.lists_interest(lists)


static func view(name: String) -> Dictionary:
	return MessagesCore.view(name)


## GAME_ACTION: l'azione più matchId, actionId e, se >= 0, promptVersion.
static func game_action(match_id: String, action: Dictionary, prompt_version: int = -1) -> Dictionary:
	return MessagesCore.game_action(match_id, action, prompt_version)


static func uuid_v4() -> String:
	return MessagesCore.uuid_v4()
