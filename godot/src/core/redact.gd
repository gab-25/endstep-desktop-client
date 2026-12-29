class_name Redact
extends RefCounted
## Oscuramento dei segreti prima di scrivere su log o stampare. Non modifica mai l'input:
## restituisce copie.
##
## Chiavi oscurate (confronto case-insensitive): ticket, bearer, socketTicket, password,
## turnstileToken, cookie, Set-Cookie, Authorization, invite_code/inviteCode. Nelle stringhe:
## `ticket=` nelle URL, codici d'invito in `by-code/<codice>` e `/join/<codice>`, token
## `est1.`/`ecb1.` ovunque, valori delle righe header cookie/set-cookie/authorization.

const MARK := "<redacted>"
const SECRET_KEYS := [
	"ticket", "bearer", "socketticket", "password", "turnstiletoken",
	"cookie", "set-cookie", "authorization",
	"access_token", "refresh_token", "token", "accesstoken", "refreshtoken",
	"invite_code", "invitecode",
]

static var _url_re: RegEx = _compile("(?i)ticket=[^&#\\s]*")
static var _token_re: RegEx = _compile("(est1|ecb1)\\.[A-Za-z0-9._\\-]+")
## Codici d'invito nelle URL: `/lobbies/by-code/<codice>/…` e il link `/join/<codice>`.
static var _code_re: RegEx = _compile("(by-code/|/join/)[A-Za-z0-9]{4,16}(?![A-Za-z0-9])")
static var _header_re: RegEx = _compile("(?im)^([ \\t]*(?:cookie|set-cookie|authorization)[ \\t]*:)[^\\n]*")


static func value(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = MARK if SECRET_KEYS.has(str(k).to_lower()) else value(v[k])
		return out
	if v is Array:
		var out_arr := []
		for e in v:
			out_arr.append(value(e))
		return out_arr
	if v is PackedStringArray:
		var out_pa := PackedStringArray()
		for e in v:
			out_pa.append(text(e))
		return out_pa
	if v is String:
		return text(v)
	return v


static func text(s: String) -> String:
	var out := _header_re.sub(s, "$1 " + MARK, true)
	out = _url_re.sub(out, "ticket=…", true)
	out = _code_re.sub(out, "$1" + MARK, true)
	return _token_re.sub(out, MARK, true)


static func url(u: String) -> String:
	return _code_re.sub(_url_re.sub(u, "ticket=…", true), "$1" + MARK, true)


static func _compile(pattern: String) -> RegEx:
	var re := RegEx.new()
	re.compile(pattern)
	return re
