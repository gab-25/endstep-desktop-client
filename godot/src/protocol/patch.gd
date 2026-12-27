class_name Patch
extends RefCounted
## Applicazione delle patch dei replay. Replica la funzione `j` di useWebSocket-*.js del sito.
##
## Forme della patch:
##   {"s": valore}                   sostituisce il valore
##   {"o": {...}, "d": [chiavi]}     unisce le chiavi in un Dictionary, poi rimuove "d"
##   {"a": [voci]}                   ricostruisce un Array; ogni voce è {"v": valore}
##                                   oppure {"id": id, "p": patch} (riusa l'elemento con quell'id)

static func apply(prev: Variant, p: Dictionary) -> Variant:
	if p.has("s"):
		return p["s"]
	if p.has("o"):
		var n: Dictionary = (prev as Dictionary).duplicate(false) if prev is Dictionary else {}
		var ops: Dictionary = p["o"]
		for k in ops:
			n[k] = apply(n.get(k), ops[k])
		for k in p.get("d", []):
			n.erase(k)
		return n
	var by_id := {}
	if prev is Array:
		for e in prev:
			if e is Dictionary and e.has("id") and (e["id"] is String or e["id"] is int):
				by_id[e["id"]] = e
	var out := []
	for e in p["a"]:
		if e.has("v"):
			out.append(e["v"])
		else:
			var old = by_id.get(e["id"])
			out.append(apply(old, e["p"]) if e.has("p") else old)
	return out
