class_name Redact
extends RefCounted
## Oscuramento dei segreti prima di scrivere su log o stampare. Non modifica mai l'input:
## restituisce copie.
##
## Chiavi oscurate: ticket, bearer, socketTicket, password, turnstileToken, cookie, Cookie,
## Set-Cookie, Authorization. Stringhe che iniziano con `est1.` o `ecb1.` (token) vengono oscurate.

const MARK := "<redacted>"
const SECRET_KEYS := [
	"ticket", "bearer", "socketTicket", "password", "turnstileToken",
	"cookie", "Cookie", "Set-Cookie", "Authorization",
]
const TOKEN_PREFIXES := ["est1.", "ecb1."]


static func value(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = MARK if SECRET_KEYS.has(str(k)) else value(v[k])
		return out
	if v is Array:
		var out_arr := []
		for e in v:
			out_arr.append(value(e))
		return out_arr
	if v is String and _is_token(v):
		return MARK
	return v


static func url(u: String) -> String:
	var re := RegEx.new()
	re.compile("ticket=[^&#]*")
	return re.sub(u, "ticket=…", true)


static func _is_token(s: String) -> bool:
	for p in TOKEN_PREFIXES:
		if s.begins_with(p):
			return true
	return false
