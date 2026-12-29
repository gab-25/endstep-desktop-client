class_name PhaseStopsPolicy
extends RefCounted
## Quando inviare SET_PHASE_STOPS dal vivo. Senza stop il server non dà priorità nelle fasi
## principali (dal vivo, Task 18), e il gameId resta lo stesso in tutte le gare di un Bo3: gli stop
## si mandano al primo stato (aggancio a partita in corso) e a ogni GAME_STARTED di una gara nuova.
## Gara nuova = dopo l'ultimo invio c'è stato un GAME_OUTCOME, oppure è cambiato
## `matchScore.gameNumber`, oppure è cresciuto `matchScore.gamesPlayed` (GAME_OUTCOME perso e
## gameNumber assente o invariato). Così il GAME_STARTED della prima gara, che arriva dopo il primo stato,
## non produce un doppione. Usata da DecisionController e da tools/play_bot_game.gd.

var _sent_for := "" # gameId dell'ultimo invio, "*" se partito prima di ogni stato
var _sent := false
var _game_number := -1 # matchScore.gameNumber all'ultimo invio
var _games_played := -1 # matchScore.gamesPlayed all'ultimo invio, -1 se assente
var _outcome_since := false # GAME_OUTCOME arrivato dopo l'ultimo invio


func reset() -> void:
	_sent_for = ""
	_sent = false
	_game_number = -1
	_games_played = -1
	_outcome_since = false


## true se per questo stato vanno inviati gli stop (e registra l'invio).
func on_state(st: GameState) -> bool:
	if st == null or st.game_id == "" or st.game_id == _sent_for:
		return false
	var before := _sent_for
	_sent_for = st.game_id
	if before == "*":
		if _games_played < 0:
			_games_played = games_played(st) # l'invio era senza stato: base per la prossima gara
		return false # già partiti da un GAME_STARTED arrivato prima di ogni stato
	_mark(st)
	return true


## true se per questo evento vanno inviati gli stop (e registra l'invio). `st`: stato corrente.
func on_event(e: Dictionary, st: GameState) -> bool:
	match str(e.get("type", "")):
		"GAME_OUTCOME":
			_outcome_since = true
		"GAME_STARTED":
			if _sent and not _outcome_since and game_number(st) == _game_number \
					and not (_games_played >= 0 and games_played(st) > _games_played):
				return false # stessa gara dell'ultimo invio
			_sent_for = st.game_id if st != null and st.game_id != "" else "*"
			_mark(st)
			return true
	return false


static func game_number(st: GameState) -> int:
	if st == null or not (st.raw.get("matchScore") is Dictionary):
		return 1
	return Card.to_int(st.raw["matchScore"].get("gameNumber"), 1)


## `matchScore.gamesPlayed`, -1 se assente.
static func games_played(st: GameState) -> int:
	if st == null or not (st.raw.get("matchScore") is Dictionary):
		return -1
	return Card.to_int(st.raw["matchScore"].get("gamesPlayed"), -1)


func _mark(st: GameState) -> void:
	_sent = true
	_game_number = game_number(st)
	_games_played = games_played(st)
	_outcome_since = false
