class_name Log
extends RefCounted
## Log su file in `user://logs/endstep-YYYY-MM-DD.log` (data locale). Il dato allegato passa
## sempre da Redact.value. Le funzioni non lanciano mai errori: se la cartella o il file non
## si possono aprire, il messaggio viene perso in silenzio.

const DIR := "user://logs"
const MAX_AGE_DAYS := 14

## I messaggi `debug` si scrivono solo se attivo (`--endstep-debug` sulla riga di comando).
static var debug_enabled: bool = OS.get_cmdline_args().has("--endstep-debug") or OS.get_cmdline_user_args().has("--endstep-debug")
static var _rotated := false


static func debug(msg: String, data: Variant = null) -> void:
	if debug_enabled:
		_write("DEBUG", msg, data)


## Cancella i log `endstep-YYYY-MM-DD.log` più vecchi di `max_age_days` giorni.
static func rotate(dir: String = DIR, max_age_days: int = MAX_AGE_DAYS) -> int:
	var removed := 0
	var d := DirAccess.open(dir)
	if d == null:
		return 0
	var limit := Time.get_unix_time_from_system() - max_age_days * 86400.0
	for name in d.get_files():
		if not (name.begins_with("endstep-") and name.ends_with(".log")):
			continue
		var date := name.substr(8, name.length() - 12)
		if date.length() != 10:
			continue
		var ts := Time.get_unix_time_from_datetime_string(date + "T00:00:00")
		if ts > 0 and ts < limit and d.remove(name) == OK:
			removed += 1
	return removed


static func info(msg: String, data: Variant = null) -> void:
	_write("INFO", msg, data)


static func warn(msg: String, data: Variant = null) -> void:
	_write("WARN", msg, data)


static func error(msg: String, data: Variant = null) -> void:
	_write("ERROR", msg, data)


static func _write(level: String, msg: String, data: Variant) -> void:
	var line := "%s %s [%s] %s" % [Time.get_date_string_from_system(), Time.get_time_string_from_system(), level, Redact.text(msg)]
	if data != null:
		line += " " + JSON.stringify(Redact.value(data))
	DirAccess.make_dir_recursive_absolute(DIR)
	if not _rotated:
		_rotated = true
		rotate()
	var path := "%s/endstep-%s.log" % [DIR, Time.get_date_string_from_system()]
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_line(line)
	f.close()
