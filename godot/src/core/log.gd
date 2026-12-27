class_name Log
extends RefCounted
## Log su file in `user://logs/endstep-YYYY-MM-DD.log` (data locale). Il dato allegato passa
## sempre da Redact.value. Le funzioni non lanciano mai errori: se la cartella o il file non
## si possono aprire, il messaggio viene perso in silenzio.

const DIR := "user://logs"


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
