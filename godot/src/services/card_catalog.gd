extends Node
## Autoload `CardCatalog`: metadati delle carte (API batch di Endstep) e immagini di Scryfall con
## cache su disco. Le immagini si scaricano con HTTPRequest dedicati, senza cookie di Endstep.
## Dopo un errore (nome o immagine) non si riprova prima di `retry_secs`.
## I metadati del batch si salvano accanto alle immagini (INFO_FILE) e valgono `info_ttl_secs`:
## al riavvio le carte in cache si mostrano senza aspettare l'API. I nomi sconosciuti al server
## restano assenti per `absent_ttl_secs` (solo in memoria). Un nome doppio "A // B" sconosciuto si
## chiede una volta con la sola faccia "A", e il risultato vale per "A // B".

signal texture_ready(card_name: String, size: String)
signal info_ready(card_name: String)

const HIDDEN := "Hidden card"
const BATCH_SIZE := 40
const MAX_DOWNLOADS := 4
const SIZES := ["small", "normal", "large", "artCrop"]
const CARD_W := 488
const CARD_H := 680
const INFO_FILE := "cards_info.json"
const INFO_VERSION := 1

## Iniettabili (test).
var api: ApiClient = null
var cache_dir: String = "user://cache/cards"
var max_bytes: int = 1073741824
var retry_secs: float = 60.0
var max_textures: int = 256
## Solo URL https su questi host (nei test si allarga).
var allowed_hosts: Array = ["cards.scryfall.io"]
var require_https := true
var use_session_api := true
var api_retry_secs: float = 1.0
var clock: Callable = func() -> float: return Time.get_ticks_msec() / 1000.0
## Orologio reale (secondi Unix) per la scadenza dei metadati salvati.
var wall_clock: Callable = func() -> float: return Time.get_unix_time_from_system()
var info_ttl_secs: float = 7.0 * 86400.0
## Dopo quanto un nome sconosciuto al server si può chiedere di nuovo (orologio `clock`).
var absent_ttl_secs: float = 3600.0

var _info: Dictionary = {} # nome -> card
var _info_time: Dictionary = {} # nome -> secondi Unix dello scaricamento
var _info_loaded := false
var _queue: Array = [] # nomi da chiedere
var _queued: Dictionary = {}
var _name_fail: Dictionary = {} # nome -> istante dell'errore
var _absent: Dictionary = {} # nome sconosciuto al server (token, "Commander Effect") -> istante
var _split_wait: Dictionary = {} # faccia "A" chiesta al posto di "A // B" -> ["A // B", …]
var _split_pending: Dictionary = {} # "A // B" in attesa della sola faccia
var _in_flight := false
var _wanted: Dictionary = {} # "nome\nsize" -> true (texture chiesta prima delle info)
var _tex: Dictionary = {} # chiave file -> Texture2D
var _tex_use: Dictionary = {} # chiave file -> numero d'uso
var _tex_seq := 0
var _api_timer := false
var _img_fail: Dictionary = {} # chiave file -> istante
var _downloading: Dictionary = {} # chiave file -> [{name, size}]
var _dl_queue: Array = [] # {key, url}
var _dl_active := 0
## Indice delle immagini su disco (nel core Rust: uso e byte per file, le meno usate escono).
var _disk := CardCatalogCore.new()
var _index_loaded := false
var _placeholder: Texture2D
var _back: Texture2D


func _exit_tree() -> void:
	_save_index()


func request(names: Array) -> void:
	_ensure_info()
	var now := _now()
	for n in names:
		var nm := str(n)
		if nm == "" or nm == HIDDEN or _info.has(nm) or _queued.has(nm) or _split_pending.has(nm):
			continue
		if _absent.has(nm):
			if now - float(_absent[nm]) < absent_ttl_secs:
				continue
			_absent.erase(nm)
		if _name_fail.has(nm) and now - float(_name_fail[nm]) < retry_secs:
			continue
		_queued[nm] = true
		_queue.append(nm)
	_pump()


func info(card_name: String) -> Dictionary:
	_ensure_info()
	return _info.get(card_name, {})


## true finché il nome è in coda o in volo verso il batch (anche "A // B" in attesa della faccia).
func is_pending(card_name: String) -> bool:
	return _queued.has(card_name) or _split_pending.has(card_name)


## true se il batch ha risposto che il nome non esiste (entro `absent_ttl_secs`). Un batch fallito
## (rete, 5xx) non rende un nome assente.
func is_absent(card_name: String) -> bool:
	return _absent.has(card_name) and _now() - float(_absent[card_name]) < absent_ttl_secs


func placeholder() -> Texture2D:
	if _placeholder == null:
		_placeholder = _make_tex(Color("#2a2218"), Color("#a99a82"))
	return _placeholder


func card_back() -> Texture2D:
	if _back == null:
		_back = _make_back()
	return _back


func texture(card_name: String, size: String = "normal") -> Texture2D:
	if card_name == HIDDEN:
		return card_back()
	_ensure_info()
	if not _info.has(card_name):
		_wanted[card_name + "\n" + size] = true
		request([card_name])
		return placeholder()
	var key := _key(card_name, size)
	if key == "":
		return placeholder()
	if _tex.has(key):
		_touch(key + ".jpg")
		_tex_touch(key)
		return _tex[key]
	_ensure_index()
	var path := cache_dir.path_join(key + ".jpg")
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			_tex_put(key, card_texture(img))
			_touch(key + ".jpg")
			return _tex[key]
		DirAccess.remove_absolute(path)
	_start_download(card_name, size, key)
	return placeholder()


## Immagine di una stampa precisa (`printings` di `CardSearch`, U3): `id` è lo `scryfallId`, `url`
## l'immagine `normal` (o `artCrop`) della stampa. Stessa cache su disco delle carte (il file è
## `<scryfallId>-<size>.jpg`); finché non c'è, il segnaposto e poi `texture_ready(id, size)`.
func printing_texture(id: String, url: String, size: String = "normal") -> Texture2D:
	if id == "" or not id.is_valid_filename() or not SIZES.has(size):
		return placeholder()
	var key := "%s-%s" % [id, size]
	if _tex.has(key):
		_touch(key + ".jpg")
		_tex_touch(key)
		return _tex[key]
	_ensure_index()
	var path := cache_dir.path_join(key + ".jpg")
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			_tex_put(key, card_texture(img))
			_touch(key + ".jpg")
			return _tex[key]
		DirAccess.remove_absolute(path)
	_start_download_url(id, size, key, url)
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
	return s.api if s != null and use_session_api else null


func _tex_touch(key: String) -> void:
	_tex_seq += 1
	_tex_use[key] = _tex_seq


func _tex_put(key: String, t: Texture2D) -> void:
	_tex[key] = t
	_tex_touch(key)
	while _tex.size() > maxi(max_textures, 1):
		var oldest := ""
		for k in _tex:
			if k != key and (oldest == "" or _tex_use[k] < _tex_use[oldest]):
				oldest = k
		if oldest == "":
			break
		_tex.erase(oldest)
		_tex_use.erase(oldest)


# --- metadati -------------------------------------------------------------------------------

func _pump() -> void:
	if _in_flight or _queue.is_empty():
		return
	if _api() == null:
		_wait_api()
		return
	_in_flight = true
	while not _queue.is_empty():
		var batch: Array = _queue.slice(0, BATCH_SIZE)
		_queue = _queue.slice(batch.size())
		await _fetch(batch)
		for n in batch:
			_queued.erase(n)
	_in_flight = false


## Senza client i nomi restano in coda: si riprova tra poco, senza segnarli come falliti.
func _wait_api() -> void:
	if _api_timer or not is_inside_tree():
		return
	_api_timer = true
	await get_tree().create_timer(api_retry_secs).timeout
	_api_timer = false
	_pump()


func _fetch(batch: Array) -> void:
	var client := _api()
	# Forma canonica richiesta dal server (nomi ordinati e unici, ' come %27) e lettura della
	# risposta: nel core Rust.
	var r: ApiResult = await client.request(HTTPClient.METHOD_GET, CardCatalogCore.batch_path(batch))
	var now := _now()
	var found := {}
	var ans := CardCatalogCore.parse_batch(r)
	var answered: bool = ans["answered"] # risposta valida: i nomi mancanti sono sconosciuti al server
	if ans["unexpected"]:
		Log.warn("risposta del catalogo carte inattesa")
	for pair in ans["found"]:
		var nm: String = pair[0]
		_info[nm] = pair[1]
		_info_time[nm] = _wall()
		found[nm] = true
	if not found.is_empty():
		_save_info()
	for n in batch:
		if found.has(n):
			info_ready.emit(n)
			_resume_wanted(n)
		elif answered and _try_front_face(n):
			pass # risposta in arrivo con la sola faccia
		else:
			if answered:
				_absent[n] = now
			else:
				_name_fail[n] = now
			if not _info.has(n):
				_drop_wanted(n)
		_settle_split(n, found.has(n), answered, now)


## "A // B" sconosciuto: si chiede "A" una volta (nel giro di _pump in corso). false se non è un
## nome doppio, se "A" è già noto come assente o se è già stato fatto.
func _try_front_face(full: String) -> bool:
	if _split_pending.has(full):
		return false
	var front := CardCatalogCore.front_face(full)
	if front == "" or _absent.has(front):
		return false
	_split_pending[full] = true
	var waiting: Array = _split_wait.get(front, [])
	waiting.append(full)
	_split_wait[front] = waiting
	if _info.has(front):
		_settle_split(front, true, true, _now())
	elif not _queued.has(front):
		_queued[front] = true
		_queue.append(front)
	return true


## Esito della faccia `front`: lo si copia (o si segna l'errore) sui nomi doppi che la aspettavano.
func _settle_split(front: String, found: bool, answered: bool, now: float) -> void:
	if not _split_wait.has(front):
		return
	var fulls: Array = _split_wait[front]
	_split_wait.erase(front)
	for full in fulls:
		_split_pending.erase(full)
		if found:
			_info[full] = _info[front]
			_info_time[full] = _info_time.get(front, _wall())
			info_ready.emit(full)
			_resume_wanted(full)
		else:
			if answered:
				_absent[full] = now
			else:
				_name_fail[full] = now
			_drop_wanted(full)
	if found:
		_save_info()


func _resume_wanted(card_name: String) -> void:
	for s in SIZES:
		if _wanted.erase(card_name + "\n" + s):
			var key := _key(card_name, s)
			if key != "":
				var t := texture(card_name, s)
				if t != placeholder():
					texture_ready.emit(card_name, s)


func _drop_wanted(card_name: String) -> void:
	for s in SIZES:
		_wanted.erase(card_name + "\n" + s)


# --- immagini ---------------------------------------------------------------------------------

func _start_download(card_name: String, size: String, key: String) -> void:
	_start_download_url(card_name, size, key, str(_info[card_name][size]))


func _start_download_url(card_name: String, size: String, key: String, url: String) -> void:
	if _img_fail.has(key) and _now() - float(_img_fail[key]) < retry_secs:
		return
	if _downloading.has(key):
		var ws: Array = _downloading[key]
		for w in ws:
			if w["name"] == card_name and w["size"] == size:
				return
		ws.append({"name": card_name, "size": size})
		return
	if not _url_allowed(url):
		_img_fail[key] = _now()
		Log.warn("URL immagine non ammesso", {"name": card_name})
		return
	_downloading[key] = [{"name": card_name, "size": size}]
	_dl_queue.append({"key": key, "url": url})
	_pump_downloads()


func _url_allowed(url: String) -> bool:
	return CardCatalogCore.url_allowed(url, allowed_hosts, require_https)


func _pump_downloads() -> void:
	while _dl_active < MAX_DOWNLOADS and not _dl_queue.is_empty():
		var job: Dictionary = _dl_queue.pop_front()
		_dl_active += 1
		_download(job["key"], job["url"])


func _download(key: String, url: String) -> void:
	# Nel core Rust: niente redirect (aggirerebbero allowed_hosts), 30 s, al massimo 8 MiB.
	var got: Variant = await CardCatalogCore.start_download(url)
	var body: PackedByteArray = got if got is PackedByteArray else PackedByteArray()
	var img: Image = null
	if got != null:
		img = _decode(body)
	var waiters: Array = _downloading.get(key, [])
	_downloading.erase(key)
	_dl_active -= 1
	if img == null:
		_img_fail[key] = _now()
		Log.warn("immagine carta non scaricata", {"key": key})
	else:
		_img_fail.erase(key)
		_tex_put(key, card_texture(img))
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


# --- metadati su disco -------------------------------------------------------------------------

func _wall() -> float:
	return float(wall_clock.call())


## Prima lettura dei metadati salvati: solo le voci valide e più giovani di `info_ttl_secs`.
func _ensure_info() -> void:
	if _info_loaded:
		return
	_info_loaded = true
	for e in CardCatalogCore.load_info(cache_dir.path_join(INFO_FILE), _wall(), info_ttl_secs):
		if not _info.has(e[0]):
			_info[e[0]] = e[1]
			_info_time[e[0]] = e[2]


## Riscrive il file con le voci non scadute (scrittura su file temporaneo e rinomina).
func _save_info() -> void:
	var now := _wall()
	var entries: Array = []
	for nm in _info:
		entries.append([nm, _info[nm], float(_info_time.get(nm, now))])
	CardCatalogCore.save_info(cache_dir.path_join(INFO_FILE), entries, now, info_ttl_secs)


# --- cache su disco (indice nel core Rust) ---------------------------------------------------

func _ensure_index() -> void:
	if _index_loaded:
		return
	_index_loaded = true
	_disk.open_disk(cache_dir)


func _touch(file: String) -> void:
	_ensure_index()
	_disk.disk_touch(file)


func _store(file: String, body: PackedByteArray) -> void:
	_ensure_index()
	_disk.disk_store(file, body, max_bytes)


func _save_index() -> void:
	_disk.disk_save()


# --- immagini procedurali ----------------------------------------------------------------------

## Texture di una carta con le mipmap: le immagini si disegnano molto più piccole dell'originale
## e senza mipmap il testo sfarfalla e i bordi si seghettano (filtro LINEAR_WITH_MIPMAPS).
static func card_texture(img: Image) -> ImageTexture:
	if not img.has_mipmaps():
		img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _make_tex(fill: Color, border: Color) -> Texture2D:
	var img := Image.create(CARD_W, CARD_H, false, Image.FORMAT_RGBA8)
	img.fill(border)
	img.fill_rect(Rect2i(12, 12, CARD_W - 24, CARD_H - 24), fill)
	return card_texture(img)


## Dorso a strisce diagonali, come nel mockup.
static func _make_back() -> Texture2D:
	var a := Color("#4a2f18")
	var b := Color("#3a2413")
	var edge := Color("#c79446")
	var img := Image.create(CARD_W, CARD_H, false, Image.FORMAT_RGBA8)
	for y in CARD_H:
		for x in CARD_W:
			var stripe := ((x + y) / 24) % 2 == 0
			var border := x < 12 or y < 12 or x >= CARD_W - 12 or y >= CARD_H - 12
			img.set_pixel(x, y, edge if border else (a if stripe else b))
	return card_texture(img)
