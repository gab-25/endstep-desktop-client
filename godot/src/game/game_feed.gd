class_name GameFeed
extends Node
## Interfaccia comune della partita per la scena del tavolo: stato, eventi, richiesta corrente
## e invio azioni. Implementazioni: MatchService (dal vivo) e ReplayFeed (da file).

signal state_changed(state: GameState)
signal event_received(event: Dictionary)
## `prompt` è null se non c'è nessuna richiesta.
signal prompt_changed(prompt: PendingAction)
signal action_rejected(message: String)
signal game_over(info: Dictionary)
## "connecting", "live", "reconnecting", "ended"
signal connection_changed(status: String)

var state: GameState = null
var prompt: PendingAction = null
var local_seat: int = -1
var can_act: bool = false
## Vero solo durante un `prompt_changed` che riapre la stessa richiesta (stesso promptVersion)
## perché la risposta è andata persa con la connessione: chi ascolta torna ad accettare una scelta.
var prompt_reopened: bool = false
var is_replay: bool = false
## Vuota per la fine normale del match, altrimenti il testo dell'errore. Impostata prima di
## connection_changed("ended").
var end_reason: String = ""


## Invia un'azione (senza involucro). false se non è stata inviata.
func send_action(_action: Dictionary) -> bool:
	return false
