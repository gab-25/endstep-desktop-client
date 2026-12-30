class_name Log
extends RefCounted
## Log su file in `user://logs/endstep-YYYY-MM-DD.log` (data locale). Facciata del nucleo Rust
## `LogCore`: resta GDScript solo perché i default `Variant` (`data = null`) non si possono
## dichiarare in gdext. Il dato allegato passa sempre dall'oscuramento dei segreti. Le funzioni
## non lanciano mai errori: se il file non si apre, il messaggio viene perso in silenzio.

const DIR := "user://logs"
const MAX_AGE_DAYS := 14

## I messaggi `debug` si scrivono solo se attivo (`--endstep-debug` sulla riga di comando).
static var debug_enabled: bool:
	get:
		return LogCore.is_debug_enabled()
	set(value):
		LogCore.set_debug_enabled(value)


static func debug(msg: String, data: Variant = null) -> void:
	LogCore.write("DEBUG", msg, data)


## Cancella i log `endstep-YYYY-MM-DD.log` più vecchi di `max_age_days` giorni.
static func rotate(dir: String = DIR, max_age_days: int = MAX_AGE_DAYS) -> int:
	return LogCore.rotate(dir, max_age_days)


static func info(msg: String, data: Variant = null) -> void:
	LogCore.write("INFO", msg, data)


static func warn(msg: String, data: Variant = null) -> void:
	LogCore.write("WARN", msg, data)


static func error(msg: String, data: Variant = null) -> void:
	LogCore.write("ERROR", msg, data)
