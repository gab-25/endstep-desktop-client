class_name GameActions
extends RefCounted
## Costruttori dei payload delle azioni di gioco (GAME_ACTION.payload), secondo la tabella
## "Azioni di gioco e decisioni" della mappa API. Senza matchId né promptVersion: li aggiunge chi
## invia. Facciata del nucleo Rust `GameActionsCore`: resta GDScript per i default `null`.

# Priorità e pagamento

static func pass_priority() -> Dictionary:
	return GameActionsCore.simple("PASS_PRIORITY")


static func play_card(card_id: int, ability_index: int = -1, auto_pass: bool = true) -> Dictionary:
	return GameActionsCore.play_card(card_id, ability_index, auto_pass)


static func undo() -> Dictionary:
	return GameActionsCore.simple("UNDO")


static func auto_pay() -> Dictionary:
	return GameActionsCore.simple("AUTO_PAY")


static func tap_mana(card_id: int) -> Dictionary:
	return GameActionsCore.card_action("TAP_MANA", card_id)


static func use_floating_mana(value: String) -> Dictionary:
	return GameActionsCore.string_choice("USE_FLOATING_MANA", value)


static func cancel() -> Dictionary:
	return GameActionsCore.simple("CANCEL")


static func decline() -> Dictionary:
	return GameActionsCore.simple("DECLINE")


# Risposte

static func yes(value: String = "") -> Dictionary:
	return GameActionsCore.yes(value)


static func no() -> Dictionary:
	return GameActionsCore.simple("NO")


static func keep_hand() -> Dictionary:
	return GameActionsCore.keep_hand(true)


static func mulligan() -> Dictionary:
	return GameActionsCore.keep_hand(false)


static func mulligan_special(value: String) -> Dictionary:
	return GameActionsCore.string_choice("MULLIGAN_SPECIAL", value)


# Combattimento e bersagli

## defenders: null (un solo difensore, campo assente) oppure {idAttaccante: index del difensore
## in modeOptions}, che il sito manda nel campo `blockers`.
static func declare_attackers(ids: Array, defenders: Variant = null) -> Dictionary:
	return GameActionsCore.declare_attackers(ids, defenders)


## blocks: {idBloccante: idAttaccante}. assignments: null (campo assente) oppure
## {idBloccante: [idAttaccante, ...]}. Un Dictionary anche vuoto produce il campo, come nel sito.
static func declare_blockers(blocks: Dictionary, assignments: Variant = null) -> Dictionary:
	return GameActionsCore.declare_blockers(blocks, assignments)


static func choose_targets(ids: Array) -> Dictionary:
	var p := GameActionsCore.ordered("CHOOSE_TARGETS", ids)
	return {"type": p["type"], "targets": p["orderedCards"]}


# Scelte

static func ordered_cards(type: String, ids: Array) -> Dictionary:
	return GameActionsCore.ordered(type, ids)


## ASSIGN_DAMAGE e DIVIDE_SHIELD: quantità per ciascuna cardOption, nello stesso ordine.
static func assign_damage(amounts: Array) -> Dictionary:
	return GameActionsCore.ordered("CHOOSE_CARDS", amounts)


static func number(type: String, n: int) -> Dictionary:
	return GameActionsCore.number(type, n)


static func string_choice(type: String, value: String) -> Dictionary:
	return GameActionsCore.string_choice(type, value)


static func choose_modes(indices: Array) -> Dictionary:
	return GameActionsCore.ordered("CHOOSE_MODE", indices)


## Annulla la scelta (come il sito): orderedCards vuoto e cancel.
static func cancel_modes() -> Dictionary:
	return GameActionsCore.empty_modes(true)


## Rinuncia senza annullare (ammessa con min 0).
static func skip_modes() -> Dictionary:
	return GameActionsCore.empty_modes(false)


## CHOOSE_ABILITY con max > 1: più abilità, nell'ordine di scelta.
static func choose_ability_multi(indices: Array) -> Dictionary:
	return GameActionsCore.ordered("CHOOSE_ABILITY", indices)


# Sideboard e abbandono

static func sideboard_submit(indices: Array) -> Dictionary:
	return GameActionsCore.ordered("SIDEBOARD_SUBMIT", indices)


static func sideboard_withdraw() -> Dictionary:
	return GameActionsCore.simple("SIDEBOARD_WITHDRAW")


## game_number: numero della gara da abbandonare.
static func concede(game_number: int) -> Dictionary:
	return GameActionsCore.number("CONCEDE", game_number)


static func concede_match() -> Dictionary:
	return GameActionsCore.simple("CONCEDE_MATCH")
