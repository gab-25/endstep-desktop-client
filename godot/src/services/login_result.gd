class_name LoginResult
extends RefCounted
## Esito di un tentativo di accesso. `message` è in italiano, pronto per l'utente.

var ok: bool = false
var message: String = ""


static func success() -> LoginResult:
	var r := LoginResult.new()
	r.ok = true
	return r


static func failure(msg: String) -> LoginResult:
	var r := LoginResult.new()
	r.message = msg
	return r
