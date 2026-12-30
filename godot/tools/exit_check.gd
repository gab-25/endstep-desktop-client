extends SceneTree
## Chiusura pulita del core Rust: con oggetti Godot ancora tenuti dallo strato gdext (cache dei
## verdetti di legalità, operazioni in attesa) l'uscita non deve andare in crash.
##
## Uso: bash scripts/godot.sh --headless -s tools/exit_check.gd  (esce con 0 se tutto va bene)


func _initialize() -> void:
	DeckLegalityCore.cache_put("exit-check", {"legal": true}, 0.0)
	var runtime := root.get_node_or_null("Runtime")
	if runtime != null:
		runtime.debug_echo_async(1, 60000) # operazione ancora in attesa all'uscita
	await process_frame
	print("exit_check: uscita")
	quit(0)
