extends Node
## Autoload `CardCatalog`: metadati delle carte (API batch di Endstep) e immagini di Scryfall con
## cache su disco. Le immagini si scaricano con HTTPRequest dedicati, senza cookie di Endstep.
## Dopo un errore (nome o immagine) non si riprova prima di `retry_secs`.

signal texture_ready(card_name: String, size: String)
signal info_ready(card_name: String)

const HIDDEN := "Hidden card"
const BATCH_SIZE := 40
const MAX_DOWNLOADS := 4
const SIZES := ["small", "normal", "large", "artCrop"]
const CARD_W := 488
const CARD_H := 680

## Iniettabili (test).
var api: ApiClient = null
var cache_dir: String = "user://cache/cards"
var max_bytes: int = 1073741824
var retry_secs: float = 60.0
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0

var _info: Dictionary = {} # nome -> card
var _queue: Array = [] # nomi da chiedere
var _queued: Dictionary = {}
var _name_fail: Dictionary = {} # nome -> istante dell'errore
var _in_flight := false
var _wanted: Dictionary = {} # "nome\nsize" -> true (texture chiesta prima delle info)
var _tex: Dictionary = {} # chiave file -> Texture2D
var _img_fail: Dictionary = {} # chiave file -> istante
var _downloading: Dictionary = {} # chiave file -> [{name, size}]
var _dl_queue: Array = [] # {key, url}
var _dl_active := 0
var _index: Dictionary = {} # nome file -> numero d'uso
var _use_seq := 0
var _index_loaded := false
var _index_dirty := false
var _placeholder: Texture2D
var _back: Texture2D


func _exit_tree() -> void:
	_save_index()


func request(names: Array) -> void:
	var now := _now()
	for n in names:
		var nm := str(n)
		if nm == "" or nm == HIDDEN or _info.has(nm) or _queued.has(nm):
			continue
		if _name_fail.has(nm) and now - float(_name_fail[nm]) < retry_secs:
			continue
		_queued[nm] = true
		_queue.append(nm)
	_pump()


func info(card_name: String) -> Dictionary:
	return _info.get(card_name, {})


func placeholder() -> Texture2D:
	if _placeholder == null:
		_placeholder = _make_tex(Color("#2a2218"), Color("#a99a82"))
	return _placeholder


func card_back() -> Texture2D:
	if _back == null:
		_back = _make_tex(Color("#1a1209"), Color("#e0a84a"))
	return _back


func texture(card_name: String, size: String = "normal") -> Texture2D:
	if card_name == HIDDEN:
		return card_back()
	if not _info.has(card_name):
		_wanted[card_name + "\n" + size] = true
		request([card_name])
		return placeholder()
	var key := _key(card_name, size)
	if key == "":
		return placeholder()
	if _tex.has(key):
		_touch(key + ".jpg")
		return _tex[key]
	_ensure_index()
	var path := cache_dir.path_join(key + ".jpg")
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			_tex[key] = ImageTexture.create_from_image(img)
			_touch(key + ".jpg")
			return _tex[key]
		DirAccess.remove_absolute(path)
	_start_download(card_name, size, key)
	return placeholder()


func _now() -> float:
	return float(clock.call())


func _key(card_name: String, size: String) -> String:
	var c: Dictionary = _info.get(card_name, {})
	var id := str(c.get("scryfallId", ""))
	if id == "" or not SIZES.has(size) or str(c.get(size, "")) == "" or not id.is_valid_filename():
		return ""
	return "%s-%s" % [id, size]


func _api() -> ApiClient:
	if api != null:
		return api
	var s := get_node_or_null("/root/Session")
	return s.api if s != null else null


# --- metadati -------------------------------------------------------------------------------

func _pump() -> void:
	if _in_flight or _queue.is_empty():
		return
	_in_flight = true
	while not _queue.is_empty():
		var batch: Array = _queue.slice(0, BATCH_SIZE)
		_queue = _queue.slice(batch.size())
		await _fetch(batch)
		for n in batch:
			_queued.erase(n)
	_in_flight = false


func _fetch(batch: Array) -> void:
	var client := _api()
	var parts := PackedStringArray()
	for n in batch:
		parts.append("name=" + str(n).uri_encode())
	var r: ApiResult = null
	if client != null:
		r = await client.request(HTTPClient.METHOD_GET, "/api/public/v1/cards/batch?" + "&".join(parts))
	var now := _now()
	var found := {}
	if r != null and r.ok and r.data is Dictionary and r.data.get("cards") is Array:
		for e in r.data["cards"]:
			if not (e is Dictionary and e.get("card") is Dictionary):
				continue
			var nm := str(e.get("name", e["card"].get("name", "")))
			_info[nm] = e["card"]
			found[nm] = true
	elif r != null and r.ok:
		Log.warn("risposta del catalogo carte inattesa")
	for n in batch:
		if found.has(n):
			info_ready.emit(n)
			_resume_wanted(n)
		else:
			_name_fail[n] = now
			if not _info.has(n):
				_drop_wanted(n)


func _resume_wanted(card_name: String) -> void:
	for s in SIZES:
		if _wanted.erase(card_name + "\n" + s):
			var key := _key(card_name, s)
			if key != "":
				texture(card_name, s)


func _drop_wanted(card_name: String) -> void:
	for s in SIZES:
		_wanted.erase(card_name + "\n" + s)


# --- immagini ---------------------------------------------------------------------------------

func _start_download(card_name: String, size: String, key: String) -> void:
	if _img_fail.has(key) and _now() - float(_img_fail[key]) < retry_secs:
		return
	if _downloading.has(key):
		_downloading[key].append({"name": card_name, "size": size})
		return
	_downloading[key] = [{"name": card_name, "size": size}]
	_dl_queue.append({"key": key, "url": str(_info[card_name][size])})
	_pump_downloads()


func _pump_downloads() -> void:
	while _dl_active < MAX_DOWNLOADS and not _dl_queue.is_empty():
		var job: Dictionary = _dl_queue.pop_front()
		_dl_active += 1
		_download(job["key"], job["url"])


func _download(key: String, url: String) -> void:
	var http := HTTPRequest.new()
	http.timeout = 30.0
	add_child(http)
	var ok := false
	var body := PackedByteArray()
	if http.request(url, PackedStringArray(["User-Agent: EndstepDesktop"])) == OK:
		var res: Array = await http.request_completed
		if res[0] == HTTPRequest.RESULT_SUCCESS and res[1] == 200:
			body = res[3]
			ok = true
	http.queue_free()
	var img: Image = null
	if ok:
		img = _decode(body)
	var waiters: Array = _downloading.get(key, [])
	_downloading.erase(key)
	_dl_active -= 1
	if img == null:
		_img_fail[key] = _now()
		Log.warn("immagine carta non scaricata", {"key": key})
	else:
		_img_fail.erase(key)
		_tex[key] = ImageTexture.create_from_image(img)
		_store(key + ".jpg", body)
		for w in waiters:
			texture_ready.emit(w["name"], w["size"])
	_pump_downloads()


static func _decode(body: PackedByteArray) -> Image:
	if body.size() < 4:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if body[0] == 0xFF and body[1] == 0xD8:
		err = img.load_jpg_from_buffer(body)
	elif body[0] == 0x89 and body[1] == 0x50:
		err = img.load_png_from_buffer(body)
	elif body[0] == 0x52 and body[1] == 0x49:
		err = img.load_webp_from_buffer(body)
	if err != OK or img.is_empty():
		return null
	return img


# --- cache su disco ------------------------------------------------------------------------

func _ensure_index() -> void:
	if _index_loaded:
		return
	_index_loaded = true
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(cache_dir))
	var f := FileAccess.open(cache_dir.path_join("index.json"), FileAccess.READ)
	if f != null:
		var d = JsonUtil.parse(f.get_as_text())
		if d is Dictionary:
			for k in d:
				_index[str(k)] = int(d[k])
				_use_seq = maxi(_use_seq, int(d[k]))


func _touch(file: String) -> void:
	_ensure_index()
	_use_seq += 1
	_index[file] = _use_seq
	_index_dirty = true


func _store(file: String, body: PackedByteArray) -> void:
	_ensure_index()
	var f := FileAccess.open(cache_dir.path_join(file), FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(body)
	f.close()
	_touch(file)
	_evict()
	_save_index()


func _evict() -> void:
	var d := DirAccess.open(cache_dir)
	if d == null:
		return
	var sizes := {}
	var total := 0
	for name in d.get_files():
		if not name.ends_with(".jpg"):
			continue
		var s := FileAccess.get_file_as_bytes(cache_dir.path_join(name)).size()
		sizes[name] = s
		total += s
	for k in _index.keys():
		if not sizes.has(k):
			_index.erase(k)
	var names: Array = sizes.keys()
	names.sort_custom(func(a, b): return int(_index.get(a, 0)) < int(_index.get(b, 0)))
	for name in names:
		if total <= max_bytes:
			break
		DirAccess.remove_absolute(cache_dir.path_join(name))
		total -= sizes[name]
		_index.erase(name)
		_tex.erase(String(name).get_basename())
		_index_dirty = true


func _save_index() -> void:
	if not _index_dirty:
		return
	var f := FileAccess.open(cache_dir.path_join("index.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_index))
		_index_dirty = false


# --- immagini procedurali ----------------------------------------------------------------------

static func _make_tex(fill: Color, border: Color) -> Texture2D:
	var img := Image.create(CARD_W, CARD_H, false, Image.FORMAT_RGBA8)
	img.fill(border)
	img.fill_rect(Rect2i(12, 12, CARD_W - 24, CARD_H - 24), fill)
	return ImageTexture.create_from_image(img)
