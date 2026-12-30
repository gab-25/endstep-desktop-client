extends GutTest

const CardCatalogScript := preload("res://src/services/card_catalog.gd")
const JSON_H := ["Content-Type: application/json"]
const CACHE := "user://test_cards_cache"

var server: FakeHttpServer
var client: ApiClient
var cat: Node
var now := 100.0
var _cats: Array = []


func before_each() -> void:
	_rm_cache()
	now = 100.0
	server = FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	client = ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	cat = _make_catalog()


func after_each() -> void:
	for c in _cats:
		if is_instance_valid(c):
			c.free()
	_cats.clear()
	_rm_cache()


func _make_catalog(open_whitelist := true) -> Node:
	var c: Node = CardCatalogScript.new()
	c.api = client
	c.cache_dir = CACHE
	c.clock = func() -> float: return now
	c.use_session_api = false
	if open_whitelist:
		c.require_https = false
		c.allowed_hosts = ["127.0.0.1:%d" % server.port]
	add_child(c)
	_cats.append(c)
	return c


func _rm_cache() -> void:
	var d := DirAccess.open(CACHE)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(CACHE)


func _jpeg() -> PackedByteArray:
	var img := Image.create(8, 8, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	return img.save_jpg_to_buffer()


func _entry(n: String, id: String) -> Dictionary:
	var u := server.url("/img/%s" % id)
	return {"name": n, "card": {"name": n, "scryfallId": id, "small": u + "-s.jpg", "normal": u + "-n.jpg", "large": u + "-l.jpg", "artCrop": u + "-a.jpg", "faces": null, "cmc": 2}}


func _serve_cards(entries: Array) -> void:
	server.set_route("/api/public/v1/cards/batch", 200, JSON.stringify({"cards": entries}), JSON_H)


## Il fake server serve solo testo: per le immagini lo si estende con un corpo binario.
func _serve_image(path: String) -> void:
	server.set_route_bin(path, 200, _jpeg(), ["Content-Type: image/jpeg"])


func _count(prefix: String) -> int:
	var n := 0
	for r in server.requests:
		if str(r["path"]).begins_with(prefix):
			n += 1
	return n


func test_batches_names() -> void:
	_serve_cards([])
	var names := []
	for i in 90:
		names.append("Card %d" % i)
	cat.request(names)
	cat.request(names)
	await wait_until(func(): return _count("/api/public/v1/cards/batch") >= 3 and not cat._in_flight, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 3)
	var first: String = server.requests[0]["path"]
	assert_eq(first.count("name="), 40)
	assert_eq(server.requests[2]["path"].count("name="), 10)


## Il server rifiuta (400 non_canonical_query) le liste non ordinate o con encoding diverso da
## encodeURIComponent (con ' come %27).
func test_batch_query_is_canonical() -> void:
	_serve_cards([])
	cat.request(["Troll of Khazad-dûm", "Duress", "Gaea's Gift", "Fling!", "Duress"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") >= 1 and not cat._in_flight, 5)
	assert_eq(server.requests[0]["path"], "/api/public/v1/cards/batch?name=Duress&name=Fling!"
			+ "&name=Gaea%27s%20Gift&name=Troll%20of%20Khazad-d%C3%BBm")


func test_texture_placeholder_then_ready() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	var t: Texture2D = cat.texture("Elvish Mystic")
	assert_eq(t, cat.placeholder())
	await wait_for_signal(cat.texture_ready, 5)
	assert_signal_emitted_with_parameters(cat, "texture_ready", ["Elvish Mystic", "normal"])
	assert_ne(cat.texture("Elvish Mystic"), cat.placeholder())
	assert_eq(cat.info("Elvish Mystic")["cmc"], 2)
	assert_true(FileAccess.file_exists(CACHE + "/abc-1-normal.jpg"))
	assert_eq(cat.info("Nope"), {})


func test_disk_cache_hit_no_request() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	cat.texture("Elvish Mystic")
	await wait_for_signal(cat.texture_ready, 5)
	var cat2 := _make_catalog()
	cat2.request(["Elvish Mystic"])
	await wait_until(func(): return cat2.info("Elvish Mystic") != {}, 5)
	server.requests.clear()
	var t: Texture2D = cat2.texture("Elvish Mystic")
	assert_ne(t, cat2.placeholder())
	await wait_physics_frames(5)
	assert_eq(_count("/img/"), 0)


func test_404_image_placeholder_and_backoff() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	cat.texture("Elvish Mystic")
	await wait_until(func(): return _count("/img/") >= 1 and cat._dl_active == 0, 5)
	assert_eq(_count("/img/"), 1)
	now += 30.0
	assert_eq(cat.texture("Elvish Mystic"), cat.placeholder())
	await wait_physics_frames(10)
	assert_eq(_count("/img/"), 1)
	now += 31.0
	cat.texture("Elvish Mystic")
	await wait_until(func(): return _count("/img/") >= 2 and cat._dl_active == 0, 5)
	assert_eq(_count("/img/"), 2)


## M4: un nome che il server dice di non conoscere (token, "Commander Effect") non si richiede più
## per tutta la sessione.
func test_unknown_name_remembered_as_absent() -> void:
	_serve_cards([])
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 1 and not cat._in_flight, 5)
	cat.request(["Ghost"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 1)
	now += 61.0
	cat.request(["Ghost"])
	await wait_physics_frames(10)
	assert_eq(_count("/api/public/v1/cards/batch"), 1, "assente per la sessione")


## Errore del server (non una risposta "nome sconosciuto"): nuovo tentativo dopo retry_secs.
func test_name_error_backoff() -> void:
	server.set_route("/api/public/v1/cards/batch", 500, "{}", JSON_H)
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 1 and not cat._in_flight, 5)
	cat.request(["Ghost"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 1)
	now += 61.0
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2)


## M4: un redirect non si segue (aggirerebbe la lista degli host ammessi).
func test_image_redirect_not_followed() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	server.set_route_bin("/img/abc-1-n.jpg", 302, PackedByteArray(),
		["Location: %s" % server.url("/img/evil.jpg")])
	_serve_image("/img/evil.jpg")
	var t: Texture2D = cat.texture("Elvish Mystic")
	await wait_until(func(): return _count("/img/") >= 1 and cat._dl_active == 0, 5)
	await wait_physics_frames(10)
	assert_eq(_count("/img/evil"), 0)
	assert_eq(cat.texture("Elvish Mystic"), cat.placeholder())
	assert_eq(t, cat.placeholder())


func test_hidden_card_never_requested() -> void:
	cat.request(["Hidden card"])
	var t: Texture2D = cat.texture("Hidden card")
	await wait_physics_frames(5)
	assert_eq(t, cat.card_back())
	assert_eq(server.requests.size(), 0)


func test_cache_eviction_over_limit() -> void:
	var entries := []
	for i in 4:
		entries.append(_entry("C%d" % i, "id-%d" % i))
		_serve_image("/img/id-%d-n.jpg" % i)
	_serve_cards(entries)
	cat.max_bytes = _jpeg().size() * 3
	for i in 4:
		cat.texture("C%d" % i)
		await wait_for_signal(cat.texture_ready, 5)
		await wait_physics_frames(2)
	var files := []
	for f in DirAccess.get_files_at(CACHE):
		if f.ends_with(".jpg"):
			files.append(f)
	assert_eq(files.size(), 3)
	assert_false(FileAccess.file_exists(CACHE + "/id-0-normal.jpg"))
	assert_true(FileAccess.file_exists(CACHE + "/id-3-normal.jpg"))


func _load_one(c: Node, n: String) -> void:
	c.texture(n)
	await wait_for_signal(c.texture_ready, 5)
	await wait_physics_frames(2)


func test_texture_ready_when_cached_before_info() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	await _load_one(cat, "Elvish Mystic")
	# Immagine su disco ma metadati non salvati (o scaduti): la texture arriva dopo il batch.
	DirAccess.remove_absolute(CACHE + "/" + CardCatalogScript.INFO_FILE)
	var cat2 := _make_catalog()
	server.requests.clear()
	watch_signals(cat2)
	assert_eq(cat2.texture("Elvish Mystic"), cat2.placeholder())
	await wait_for_signal(cat2.texture_ready, 5)
	assert_signal_emitted_with_parameters(cat2, "texture_ready", ["Elvish Mystic", "normal"])
	assert_eq(_count("/img/"), 0)


func test_memory_lru_reloads_from_disk() -> void:
	var entries := []
	for i in 3:
		entries.append(_entry("C%d" % i, "id-%d" % i))
		_serve_image("/img/id-%d-n.jpg" % i)
	_serve_cards(entries)
	cat.max_textures = 2
	for i in 3:
		await _load_one(cat, "C%d" % i)
	assert_eq(cat._tex.size(), 2)
	assert_false(cat._tex.has("id-0-normal"))
	server.requests.clear()
	assert_ne(cat.texture("C0"), cat.placeholder())
	assert_eq(_count("/img/"), 0)
	assert_eq(cat._tex.size(), 2)


func test_real_lru_eviction() -> void:
	var entries := []
	for i in 4:
		entries.append(_entry("C%d" % i, "id-%d" % i))
		_serve_image("/img/id-%d-n.jpg" % i)
	_serve_cards(entries)
	cat.max_bytes = _jpeg().size() * 3
	for i in 3:
		await _load_one(cat, "C%d" % i)
	cat.texture("C0") # tocca la più vecchia
	await _load_one(cat, "C3")
	assert_true(FileAccess.file_exists(CACHE + "/id-0-normal.jpg"))
	assert_false(FileAccess.file_exists(CACHE + "/id-1-normal.jpg"))
	assert_true(FileAccess.file_exists(CACHE + "/id-3-normal.jpg"))


func test_duplicate_waiters_single_signal() -> void:
	_serve_cards([_entry("A", "id-a")])
	_serve_image("/img/id-a-n.jpg")
	cat.request(["A"])
	await wait_until(func(): return cat.info("A") != {}, 5)
	watch_signals(cat)
	cat.texture("A")
	cat.texture("A")
	await wait_for_signal(cat.texture_ready, 5)
	await wait_physics_frames(5)
	assert_signal_emit_count(cat, "texture_ready", 1)
	assert_eq(_count("/img/"), 1)


func test_no_api_requeues_without_failure() -> void:
	var c := _make_catalog()
	c.api = null
	c.api_retry_secs = 0.1
	_serve_cards([_entry("A", "id-a")])
	c.request(["A"])
	await wait_physics_frames(5)
	assert_eq(server.requests.size(), 0)
	c.api = client
	await wait_until(func(): return c.info("A") != {}, 5)
	assert_ne(c.info("A"), {})


func test_disallowed_url_placeholder_no_request() -> void:
	var c := _make_catalog(false)
	_serve_cards([_entry("A", "id-a")])
	_serve_image("/img/id-a-n.jpg")
	c.request(["A"])
	await wait_until(func(): return c.info("A") != {}, 5)
	assert_eq(c.texture("A"), c.placeholder())
	await wait_physics_frames(10)
	assert_eq(_count("/img/"), 0)


func test_invalid_scryfall_id_writes_nothing() -> void:
	_serve_cards([_entry("Bad", "../x")])
	cat.request(["Bad"])
	await wait_until(func(): return cat.info("Bad") != {}, 5)
	assert_eq(cat.texture("Bad"), cat.placeholder())
	await wait_physics_frames(10)
	assert_eq(_count("/img/"), 0)
	assert_false(FileAccess.file_exists("user://cache/x-normal.jpg"))
	assert_false(FileAccess.file_exists(CACHE + "/../x-normal.jpg"))


## I metadati del batch restano su disco accanto alle immagini: al riavvio la carta in cache si
## mostra subito, senza aspettare l'API.
func test_info_persisted_between_instances() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	cat.wall_clock = func() -> float: return 1000000.0
	await _load_one(cat, "Elvish Mystic")
	assert_true(FileAccess.file_exists(CACHE + "/" + CardCatalogScript.INFO_FILE))
	server.requests.clear()
	var cat2 := _make_catalog()
	cat2.wall_clock = func() -> float: return 1000000.0 + 3 * 86400.0
	assert_eq(cat2.info("Elvish Mystic").get("cmc"), 2, "metadati letti dal disco")
	assert_ne(cat2.texture("Elvish Mystic"), cat2.placeholder(), "immagine subito, senza batch")
	cat2.request(["Elvish Mystic"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 0)
	assert_eq(_count("/img/"), 0)


func test_info_expires_after_ttl() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	cat.wall_clock = func() -> float: return 1000000.0
	await _load_one(cat, "Elvish Mystic")
	server.requests.clear()
	var cat2 := _make_catalog()
	cat2.wall_clock = func() -> float: return 1000000.0 + cat2.info_ttl_secs + 1.0
	assert_eq(cat2.info("Elvish Mystic"), {}, "più vecchi di 7 giorni: si richiedono")
	cat2.request(["Elvish Mystic"])
	await wait_until(func(): return cat2.info("Elvish Mystic") != {}, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 1)
	assert_almost_eq(cat2.info_ttl_secs, 7 * 86400.0, 1.0)


## I nomi sconosciuti al server restano assenti solo per la sessione, come prima; un file
## rovinato si ignora.
func test_absent_names_not_persisted_and_bad_file_ignored() -> void:
	_serve_cards([])
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 1 and not cat._in_flight, 5)
	var cat2 := _make_catalog()
	cat2.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2 and not cat2._in_flight, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2, "nuova sessione: si richiede")
	DirAccess.make_dir_recursive_absolute(CACHE)
	var f := FileAccess.open(CACHE + "/" + CardCatalogScript.INFO_FILE, FileAccess.WRITE)
	f.store_string("{non json")
	f.close()
	var cat3 := _make_catalog()
	assert_eq(cat3.info("Ghost"), {})


func test_index_persists_between_instances() -> void:
	_serve_cards([_entry("A", "id-a")])
	_serve_image("/img/id-a-n.jpg")
	await _load_one(cat, "A")
	var cat2 := _make_catalog()
	cat2._ensure_index()
	assert_false(cat2._disk.disk_entry("id-a-normal.jpg").is_empty())
	assert_eq(cat2._disk.disk_total(), _jpeg().size())
	assert_gt(int(cat2._disk.disk_entry("id-a-normal.jpg")["u"]), 0)


func test_download_cap_of_four() -> void:
	var entries := []
	for i in 8:
		entries.append(_entry("C%d" % i, "id-%d" % i))
		_serve_image("/img/id-%d-n.jpg" % i)
		server.held["/img/id-%d-n.jpg" % i] = true
	_serve_cards(entries)
	for i in 8:
		cat.texture("C%d" % i)
	await wait_until(func(): return _count("/img/") >= 4, 5)
	await wait_physics_frames(20)
	assert_eq(_count("/img/"), 4)
	assert_eq(cat._dl_active, 4)
	for i in 8:
		server.release("/img/id-%d-n.jpg" % i)
	await wait_until(func(): return cat._dl_active == 0 and cat._dl_queue.is_empty(), 10)
	assert_eq(_count("/img/"), 8)


## Le immagini scaricate e quelle lette dal disco hanno le mipmap (filtro LINEAR_WITH_MIPMAPS).
func test_textures_have_mipmaps() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	_serve_image("/img/abc-1-n.jpg")
	cat.texture("Elvish Mystic")
	await wait_for_signal(cat.texture_ready, 5)
	var t: Texture2D = cat.texture("Elvish Mystic")
	assert_true(t.get_image().has_mipmaps(), "scaricata")
	cat.max_textures = 1
	cat._tex.clear()
	var t2: Texture2D = cat.texture("Elvish Mystic")
	assert_ne(t2, cat.placeholder())
	assert_true(t2.get_image().has_mipmaps(), "letta dal disco")
	assert_true(cat.placeholder().get_image().has_mipmaps(), "segnaposto")


## Nome doppio "A // B" sconosciuto: si chiede una volta la sola faccia "A" e il risultato vale
## per il nome doppio.
func test_split_name_falls_back_to_front_face() -> void:
	server.set_route_seq("/api/public/v1/cards/batch", [
		{"status": 200, "headers": JSON_H, "body": JSON.stringify({"cards": []})},
		{"status": 200, "headers": JSON_H, "body": JSON.stringify({"cards": [_entry("Fire", "fire-1")]})}])
	var ready := []
	cat.info_ready.connect(func(n: String): ready.append(n))
	cat.request(["Fire // Ice"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2 and not cat._in_flight, 5)
	assert_eq(server.requests[0]["path"], "/api/public/v1/cards/batch?name=Fire%20%2F%2F%20Ice")
	assert_eq(server.requests[1]["path"], "/api/public/v1/cards/batch?name=Fire")
	assert_eq(cat.info("Fire // Ice").get("scryfallId"), "fire-1")
	assert_has(ready, "Fire // Ice")
	cat.request(["Fire // Ice"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2, "già noto")


func test_split_name_front_face_absent_tried_once() -> void:
	_serve_cards([])
	cat.request(["Foo // Bar"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2 and not cat._in_flight, 5)
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2, "nome intero e poi la sola faccia, una volta")
	cat.request(["Foo // Bar"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2)
	assert_eq(cat.info("Foo // Bar"), {})


func test_absent_expires_after_ttl() -> void:
	_serve_cards([])
	assert_eq(cat.absent_ttl_secs, 3600.0)
	cat.absent_ttl_secs = 300.0
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 1 and not cat._in_flight, 5)
	now += 299.0
	cat.request(["Ghost"])
	await wait_physics_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 1, "ancora assente")
	now += 2.0
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2, "scaduto: richiesto di nuovo")
