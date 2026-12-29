class_name CookieJar
extends RefCounted
## Cookie jar minimale: host, dominio, path, Secure e scadenza. Si salva cifrato su file.

## Emesso da `store_from_headers` solo se un cookie è stato aggiunto, cambiato o cancellato.
signal changed()

const INVALID_DATE := -1.0e18
## Un cookie uguale con una scadenza spostata di meno di così non conta come cambiato: un
## `Max-Age` ripetuto a ogni risposta non deve riscrivere il file ogni volta.
const EXPIRY_SLACK_SECS := 60.0

# chiave "domain|path|name" -> {name, value, domain, host_only, path, secure, expires}
# expires: secondi unix, 0 = cookie di sessione
var _cookies: Dictionary = {}


static func parse_url(url: String) -> Dictionary:
	var scheme := "http"
	var rest := url
	var i := url.find("://")
	if i >= 0:
		scheme = url.substr(0, i).to_lower()
		rest = url.substr(i + 3)
	var slash := rest.find("/")
	var hostport := rest if slash < 0 else rest.substr(0, slash)
	var path := "/" if slash < 0 else rest.substr(slash)
	for sep in ["?", "#"]:
		var q := path.find(sep)
		if q >= 0:
			path = path.substr(0, q)
	var host := hostport
	var port := 443 if scheme == "https" else 80
	var colon := hostport.rfind(":")
	if colon >= 0 and not hostport.ends_with("]"):
		host = hostport.substr(0, colon)
		port = int(hostport.substr(colon + 1))
	return {"scheme": scheme, "host": host.to_lower(), "port": port, "path": path}


func store_from_headers(url: String, headers: PackedStringArray) -> void:
	var u := parse_url(url)
	var any := false
	for h in headers:
		var idx := h.find(":")
		if idx < 0 or h.substr(0, idx).strip_edges().to_lower() != "set-cookie":
			continue
		if _store_one(u, h.substr(idx + 1).strip_edges()):
			any = true
	if any:
		changed.emit()


## true se il jar è cambiato.
func _store_one(u: Dictionary, line: String) -> bool:
	var parts := line.split(";")
	var nv := parts[0]
	var eq := nv.find("=")
	if eq <= 0:
		return false
	var c := {
		"name": nv.substr(0, eq).strip_edges(),
		"value": nv.substr(eq + 1).strip_edges(),
		"domain": u["host"], "host_only": true, "secure": false, "expires": 0.0,
		"path": _default_path(u["path"]),
	}
	var max_age_set := false
	for i in range(1, parts.size()):
		var attr := parts[i].strip_edges()
		var ae := attr.find("=")
		var an := (attr if ae < 0 else attr.substr(0, ae)).strip_edges().to_lower()
		var av := "" if ae < 0 else attr.substr(ae + 1).strip_edges()
		match an:
			"domain":
				var d := av.trim_prefix(".").to_lower()
				if d != "" and (u["host"] == d or u["host"].ends_with("." + d)):
					c["domain"] = d
					c["host_only"] = false
				elif d != "":
					return false # dominio non coerente con l'host: rifiutato
			"path":
				if av.begins_with("/"):
					c["path"] = av
			"secure":
				c["secure"] = true
			"max-age":
				if av.is_valid_int():
					max_age_set = true
					c["expires"] = _now() + float(int(av)) if int(av) > 0 else -1.0
			"expires":
				if not max_age_set:
					var t := _parse_http_date(av)
					if t != INVALID_DATE:
						# data valida nel passato (anche epoch 0): cancella il cookie
						c["expires"] = t if t > _now() else -1.0
	var key := "%s|%s|%s" % [c["domain"], c["path"], c["name"]]
	if c["expires"] < 0.0 or (c["expires"] > 0.0 and c["expires"] <= _now()):
		return _cookies.erase(key)
	if _cookies.has(key) and _same(_cookies[key], c):
		return false
	_cookies[key] = c
	return true


static func _same(a: Dictionary, b: Dictionary) -> bool:
	for k in ["value", "secure", "host_only"]:
		if a[k] != b[k]:
			return false
	if (a["expires"] == 0.0) != (b["expires"] == 0.0):
		return false
	return absf(float(a["expires"]) - float(b["expires"])) < EXPIRY_SLACK_SECS


func header_for(url: String) -> String:
	var u := parse_url(url)
	var out: Array = []
	var now := _now()
	for key in _cookies.keys():
		var c: Dictionary = _cookies[key]
		if c["expires"] > 0.0 and c["expires"] <= now:
			continue
		if c["secure"] and u["scheme"] != "https":
			continue
		if c["host_only"]:
			if u["host"] != c["domain"]:
				continue
		elif u["host"] != c["domain"] and not u["host"].ends_with("." + c["domain"]):
			continue
		if not _path_match(u["path"], c["path"]):
			continue
		out.append(c)
	out.sort_custom(func(a, b): return a["path"].length() > b["path"].length())
	var pairs: PackedStringArray = []
	for c in out:
		pairs.append("%s=%s" % [c["name"], c["value"]])
	return "; ".join(pairs)


func copy() -> CookieJar:
	var j := CookieJar.new()
	j._cookies = _cookies.duplicate(true)
	return j


func clear() -> void:
	_cookies.clear()


func is_empty() -> bool:
	return _cookies.is_empty()


func save(path: String) -> void:
	var now := _now()
	var keep: Array = []
	for c in _cookies.values():
		if c["expires"] == 0.0 or c["expires"] > now:
			keep.append(c) # anche i cookie di sessione: sceglie il chiamante se salvare
	var f := FileAccess.open_encrypted_with_pass(path, FileAccess.WRITE, _pass())
	if f == null:
		Log.warn("cookie jar: salvataggio non riuscito")
		return
	f.store_string(JSON.stringify(keep))
	f.close()


static func load(path: String) -> CookieJar:
	var jar := CookieJar.new()
	if not FileAccess.file_exists(path):
		return jar
	var f: FileAccess = null
	if _has_encryption_magic(path): # evita l'errore del motore su file non cifrati
		f = FileAccess.open_encrypted_with_pass(path, FileAccess.READ, _pass())
	if f == null:
		# File illeggibile (altra macchina, corrotto): non serve più, si riparte da zero.
		Log.warn("cookie jar: file non decifrabile, eliminato")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return jar
	var data = JsonUtil.parse(f.get_as_text())
	f.close()
	if data is Array:
		for c in data:
			if c is Dictionary and c.has_all(["name", "value", "domain", "host_only", "path", "secure", "expires"]):
				jar._cookies["%s|%s|%s" % [c["domain"], c["path"], c["name"]]] = c
	return jar


static func _has_encryption_magic(path: String) -> bool:
	var raw := FileAccess.open(path, FileAccess.READ)
	return raw != null and raw.get_buffer(4) == PackedByteArray([0x47, 0x44, 0x45, 0x43])


## La chiave deriva da OS.get_unique_id(), che non è un segreto: la cifratura è solo
## offuscamento del file, non una protezione contro chi ha accesso alla macchina.
static func _pass() -> String:
	return ("endstep-cookies:" + OS.get_unique_id()).sha256_text()


static func _now() -> float:
	return Time.get_unix_time_from_system()


static func _default_path(req_path: String) -> String:
	if not req_path.begins_with("/"):
		return "/"
	var i := req_path.rfind("/")
	return "/" if i <= 0 else req_path.substr(0, i)


static func _path_match(req: String, cp: String) -> bool:
	if req == cp:
		return true
	if req.begins_with(cp):
		return cp.ends_with("/") or req.substr(cp.length(), 1) == "/"
	return false


static func _parse_http_date(s: String) -> float:
	# "Wed, 21 Oct 2015 07:28:00 GMT" oppure "Wed, 21-Oct-2015 07:28:00 GMT"
	var months := ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
	var tokens := s.replace(",", " ").split(" ", false)
	var day := ""
	var mon := ""
	var year := ""
	var time := ""
	if tokens.size() >= 3 and tokens[1].contains("-"):
		var dmy := tokens[1].split("-")
		if dmy.size() != 3:
			return INVALID_DATE
		day = dmy[0]; mon = dmy[1]; year = dmy[2]; time = tokens[2]
		if year.length() == 2:
			year = ("19" if int(year) >= 70 else "20") + year
	elif tokens.size() >= 5:
		day = tokens[1]; mon = tokens[2]; year = tokens[3]; time = tokens[4]
	else:
		return INVALID_DATE
	var m := months.find(mon.substr(0, 3).to_lower())
	var hms := time.split(":")
	if m < 0 or hms.size() != 3 or not day.is_valid_int() or not year.is_valid_int():
		return INVALID_DATE
	var dt := {"year": int(year), "month": m + 1, "day": int(day),
		"hour": int(hms[0]), "minute": int(hms[1]), "second": int(hms[2])}
	return float(Time.get_unix_time_from_datetime_dict(dt))
