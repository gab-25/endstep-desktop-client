class_name ReplayFile
extends RefCounted
## Lettore di replay (gzip di JSON Lines). Prima riga: header; poi frame {t, k, ...}.

var header: Dictionary = {}
var frames: Array[Dictionary] = []


static func load(path: String) -> ReplayFile:
	return from_bytes(FileAccess.get_file_as_bytes(path))


static func from_bytes(bytes: PackedByteArray) -> ReplayFile:
	if bytes.size() < 2 or bytes[0] != 0x1f or bytes[1] != 0x8b:
		return null
	var raw := bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	if raw.is_empty():
		return null
	var text := raw.get_string_from_utf8()
	var r := ReplayFile.new()
	var first := true
	for line in text.split("\n", false):
		var v: Variant = JsonUtil.parse(line)
		if not (v is Dictionary):
			return null
		if first:
			if v.get("format") != "endstep-replay":
				return null
			r.header = v
			first = false
		else:
			r.frames.append(v)
	return null if first else r


## Uno stato per ogni frame `key` o `diff`, in ordine.
func states() -> Array[GameState]:
	var out: Array[GameState] = []
	var current: Variant = null
	for f in frames:
		match f.get("k"):
			"key":
				if f.get("state") is Dictionary:
					current = f["state"]
				else:
					continue
			"diff":
				if current == null or not (f.get("patch") is Dictionary):
					continue
				current = Patch.apply(current, f["patch"])
			_:
				continue
		if current is Dictionary:
			var g := GameState.from_dict(current)
			if g != null:
				out.append(g)
	return out


func chapters() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in frames:
		if f.get("k") == "chapter":
			out.append(f)
	return out
