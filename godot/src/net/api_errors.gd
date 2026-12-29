class_name ApiErrors
extends RefCounted
## Testo degli errori delle chiamate REST per la riga di stato.


## Messaggio per la riga di stato. Il testo del server (`error`, oppure `message`) arriva com'è,
## con i problemi del deck (`issues: [{cardName, message}]`, come il sito); senza testo resta lo
## stato HTTP con il `code`.
static func describe(what: String, r: ApiResult) -> String:
	if r.error == "network":
		return what + TranslationServer.translate(": can't reach Endstep.")
	var d: Dictionary = r.data if r.data is Dictionary else {}
	var text := _text(d.get("error")) if d.get("error") is String else ""
	if text == "" and d.get("message") is String:
		text = d["message"]
	if text != "":
		var issues := []
		if d.get("issues") is Array:
			for i in d["issues"]:
				if i is Dictionary and _text(i.get("message")) != "":
					var card := _text(i.get("cardName"))
					issues.append((card + " " if card != "" else "") + _text(i["message"]))
		if not issues.is_empty():
			text += " (" + "; ".join(issues) + ")"
		return TranslationServer.translate("%s: %s") % [what, text]
	var code := _text(d.get("code"))
	return TranslationServer.translate("%s (error %d%s).") % [what, r.status, (": " + code) if code != "" else ""]


static func _text(v: Variant) -> String:
	return "" if v == null else str(v)
