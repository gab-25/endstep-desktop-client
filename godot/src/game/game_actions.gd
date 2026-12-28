class_name GameActions
extends RefCounted
## Costruttori dei payload delle azioni di gioco (GAME_ACTION.payload), secondo la tabella
## "Azioni di gioco e decisioni" della mappa API. Senza matchId né promptVersion: li aggiunge chi invia.


static func _ints(values: Array) -> Array:
	var out: Array = []
	for v in values:
		out.append(int(v))
	return out


static func _int_map(values: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in values:
		out[str(int(k))] = int(values[k])
	return out


# Priorità e pagamento

static func pass_priority() -> Dictionary:
	return {"type": "PASS_PRIORITY"}


static func play_card(card_id: int, ability_index: int = -1, auto_pass: bool = true) -> Dictionary:
	var payload := {"type": "PLAY_CARD", "cardId": card_id, "autoPassAfter": auto_pass}
	if ability_index >= 0:
		payload["abilityIndex"] = ability_index
	return payload


static func undo() -> Dictionary:
	return {"type": "UNDO"}


static func auto_pay() -> Dictionary:
	return {"type": "AUTO_PAY"}


static func tap_mana(card_id: int) -> Dictionary:
	return {"type": "TAP_MANA", "cardId": card_id}


static func use_floating_mana(value: String) -> Dictionary:
	return {"type": "USE_FLOATING_MANA", "stringValue": value}


static func cancel() -> Dictionary:
	return {"type": "CANCEL"}


static func decline() -> Dictionary:
	return {"type": "DECLINE"}


# Risposte

static func yes(value: String = "") -> Dictionary:
	var payload := {"type": "YES"}
	if value != "":
		payload["stringValue"] = value
	return payload


static func no() -> Dictionary:
	return {"type": "NO"}


static func keep_hand() -> Dictionary:
	return {"type": "KEEP_HAND", "keepHand": true}


static func mulligan() -> Dictionary:
	return {"type": "MULLIGAN", "keepHand": false}


static func mulligan_special(value: String) -> Dictionary:
	return {"type": "MULLIGAN_SPECIAL", "stringValue": value}


# Combattimento e bersagli

## defenders: null (un solo difensore, campo assente) oppure {idAttaccante: index del difensore
## in modeOptions}, che il sito manda nel campo `blockers`.
static func declare_attackers(ids: Array, defenders: Variant = null) -> Dictionary:
	var payload := {"type": "DECLARE_ATTACKERS", "attackers": _ints(ids)}
	if defenders is Dictionary:
		payload["blockers"] = _int_map(defenders)
	return payload


## blocks: {idBloccante: idAttaccante}. assignments: null (campo assente) oppure
## {idBloccante: [idAttaccante, ...]}. Un Dictionary anche vuoto produce il campo, come nel sito.
static func declare_blockers(blocks: Dictionary, assignments: Variant = null) -> Dictionary:
	var payload := {"type": "DECLARE_BLOCKERS", "blockers": _int_map(blocks)}
	if assignments != null:
		var converted: Dictionary = {}
		for k in assignments:
			converted[str(int(k))] = _ints(assignments[k])
		payload["blockerAssignments"] = converted
	return payload


static func choose_targets(ids: Array) -> Dictionary:
	return {"type": "CHOOSE_TARGETS", "targets": _ints(ids)}


# Scelte

static func ordered_cards(type: String, ids: Array) -> Dictionary:
	return {"type": type, "orderedCards": _ints(ids)}


## ASSIGN_DAMAGE e DIVIDE_SHIELD: quantità per ciascuna cardOption, nello stesso ordine.
static func assign_damage(amounts: Array) -> Dictionary:
	return {"type": "CHOOSE_CARDS", "orderedCards": _ints(amounts)}


static func number(type: String, n: int) -> Dictionary:
	return {"type": type, "numberValue": n}


static func string_choice(type: String, value: String) -> Dictionary:
	return {"type": type, "stringValue": value}


static func choose_modes(indices: Array) -> Dictionary:
	return {"type": "CHOOSE_MODE", "orderedCards": _ints(indices)}


## Annulla la scelta (come il sito): orderedCards vuoto e cancel.
static func cancel_modes() -> Dictionary:
	return {"type": "CHOOSE_MODE", "orderedCards": [], "cancel": true}


## Rinuncia senza annullare (ammessa con min 0).
static func skip_modes() -> Dictionary:
	return {"type": "CHOOSE_MODE", "orderedCards": []}


## CHOOSE_ABILITY con max > 1: più abilità, nell'ordine di scelta.
static func choose_ability_multi(indices: Array) -> Dictionary:
	return {"type": "CHOOSE_ABILITY", "orderedCards": _ints(indices)}


# Sideboard e abbandono

static func sideboard_submit(indices: Array) -> Dictionary:
	return {"type": "SIDEBOARD_SUBMIT", "orderedCards": _ints(indices)}


static func sideboard_withdraw() -> Dictionary:
	return {"type": "SIDEBOARD_WITHDRAW"}


## game_number: numero della gara da abbandonare.
static func concede(game_number: int) -> Dictionary:
	return {"type": "CONCEDE", "numberValue": game_number}


static func concede_match() -> Dictionary:
	return {"type": "CONCEDE_MATCH"}
