class_name JsonUtil
extends RefCounted
## Parsing JSON senza errori del motore. Godot legge ogni numero come float: i float interi
## (entro ±2^53) tornano int, così id e contatori restano interi.

const MAX_SAFE := 9007199254740992.0


static func parse(text: String) -> Variant:
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return _normalize(json.data)


static func _normalize(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f: float = v
			if f == floorf(f) and absf(f) <= MAX_SAFE:
				return int(f)
			return v
		TYPE_DICTIONARY:
			var d: Dictionary = v
			for k in d.keys():
				d[k] = _normalize(d[k])
			return d
		TYPE_ARRAY:
			var a: Array = v
			for i in a.size():
				a[i] = _normalize(a[i])
			return a
	return v
