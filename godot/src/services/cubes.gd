extends "res://src/services/decks.gd"
## Autoload `Cubes` (fase 4, progetto C): lo stesso servizio dei deck con `kind = "cube"`
## (`/api/cubes`, `/api/cube-folders`, salvataggio con `PATCH` e i soli campi dei cube). Formato,
## legalità, copertina e duplicazione non valgono per i cube.
##
## Alla chiusura dell'app non esce da sé: avvisa l'editor (`closing`) e manda le eliminazioni in
## attesa; l'unica uscita è quella di `Decks`, che aspetta anche i salvataggi dei cube.


func _init() -> void:
	kind = "cube"


func _on_close_request() -> void:
	if _closing:
		return
	_closing = true
	closing.emit()
	flush_pending_deletes()
