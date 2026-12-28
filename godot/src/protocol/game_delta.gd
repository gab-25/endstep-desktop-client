class_name GameDelta
extends RefCounted
## Applicazione di GAME_DELTA allo stato corrente. Replica `Te` e `I` di useWebSocket-*.js del
## sito. Non verifica gli hash (stateHash/privHash): se l'applicazione non è possibile restituisce
## null e il chiamante chiede una risincronizzazione.

const ZONES := ["battlefield", "graveyard", "exile", "commandZone"]
const PRIV := ["hand", "libraryTop", "exilePeek", "battlefieldPeek"]


## `base_raw`: stato attuale (dizionario del GAME_STATE). `payload`: {baseSeq, hashV, patch,
## pendingAction, ...}. Ritorna il nuovo dizionario di stato, o null. `base_raw` non si modifica.
static func apply(base_raw: Dictionary, payload: Dictionary) -> Variant:
	var patch: Variant = payload.get("patch")
	var hash_v := Card.to_int(payload.get("hashV"), -1)
	if not (patch is Dictionary) or not (hash_v in [2, 3, 4]):
		return null
	var n: Dictionary = base_raw.duplicate(false)
	var st: Variant = patch.get("state")
	if st is Dictionary:
		for k in st:
			n[k] = st[k]
	if payload.has("pendingAction"):
		n["pendingAction"] = payload["pendingAction"]
	else:
		n.erase("pendingAction")
	var players: Variant = patch.get("players")
	if players is Array and not players.is_empty() and base_raw.get("players") is Array:
		var by_index := {}
		for e in players:
			if e is Dictionary and e.has("i"):
				by_index[Card.to_int(e["i"])] = e
		var out: Array = []
		var old: Array = base_raw["players"]
		for i in old.size():
			var cur: Variant = old[i]
			if by_index.has(i) and cur is Dictionary:
				var m: Dictionary = (cur as Dictionary).duplicate(false)
				for k in by_index[i]:
					if k != "i":
						m[k] = by_index[i][k]
				cur = m
			out.append(cur)
		n["players"] = out
	if hash_v >= 3:
		if not _apply_private(base_raw, n, patch):
			return null
	return n


static func _apply_private(base: Dictionary, n: Dictionary, patch: Dictionary) -> bool:
	if patch.get("stack") is Dictionary:
		var r: Variant = _patch(base.get("stack"), patch["stack"])
		if r == null:
			return false
		n["stack"] = r
	var zones := {}
	for e in (patch.get("zones") if patch.get("zones") is Array else []):
		if e is Dictionary and e.has("i"):
			zones[Card.to_int(e["i"])] = e
	var priv: Variant = patch.get("priv")
	var privs := {}
	if priv is Dictionary:
		for e in (priv.get("players") if priv.get("players") is Array else []):
			if e is Dictionary and e.has("i"):
				privs[Card.to_int(e["i"])] = e
	if (not zones.is_empty() or not privs.is_empty()) and n.get("players") is Array:
		var players: Array = (n["players"] as Array).duplicate(false)
		for i in players.size():
			if not (zones.has(i) or privs.has(i)) or not (players[i] is Dictionary):
				continue
			var m: Dictionary = (players[i] as Dictionary).duplicate(false)
			if zones.has(i):
				for z in ZONES:
					if zones[i].get(z) is Dictionary:
						var r: Variant = _patch(m.get(z), zones[i][z])
						if r == null:
							return false
						m[z] = r
			if privs.has(i):
				var s: Variant = privs[i].get("set")
				if s is Dictionary:
					for k in s:
						if k in PRIV:
							m[k] = s[k]
				var u: Variant = privs[i].get("unset")
				if u is Array:
					for k in u:
						if k in PRIV:
							m.erase(k)
			players[i] = m
		n["players"] = players
	if priv is Dictionary and priv.has("keywordReminders"):
		if priv["keywordReminders"] == null:
			n.erase("keywordReminders")
		else:
			n["keywordReminders"] = priv["keywordReminders"]
	return true


## Patch.apply senza errori di runtime su patch malformate: null se non applicabile.
static func _patch(prev: Variant, p: Dictionary) -> Variant:
	if p.has("s"):
		return p["s"]
	if p.has("o") and p["o"] is Dictionary:
		return Patch.apply(prev, p)
	if p.get("a") is Array:
		for e in p["a"]:
			if not (e is Dictionary) or not (e.has("v") or e.has("id")):
				return null
		return Patch.apply(prev, p)
	return null
