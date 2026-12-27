extends GutTest

const CardCatalogScript := preload("res://src/services/card_catalog.gd")
const JSON_H := ["Content-Type: application/json"]
const CACHE := "user://test_cards_cache"

var server: FakeHttpServer
var client: ApiClient
var cat: Node
var now := 100.0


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
	_rm_cache()


func _make_catalog() -> Node:
	var c: Node = CardCatalogScript.new()
	c.api = client
	c.cache_dir = CACHE
	c.clock = func() -> float: return now
	add_child_autofree(c)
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
	await wait_frames(5)
	assert_eq(_count("/img/"), 0)


func test_404_image_placeholder_and_backoff() -> void:
	_serve_cards([_entry("Elvish Mystic", "abc-1")])
	cat.texture("Elvish Mystic")
	await wait_until(func(): return _count("/img/") >= 1 and cat._dl_active == 0, 5)
	assert_eq(_count("/img/"), 1)
	now += 30.0
	assert_eq(cat.texture("Elvish Mystic"), cat.placeholder())
	await wait_frames(10)
	assert_eq(_count("/img/"), 1)
	now += 31.0
	cat.texture("Elvish Mystic")
	await wait_until(func(): return _count("/img/") >= 2 and cat._dl_active == 0, 5)
	assert_eq(_count("/img/"), 2)


func test_unknown_name_backoff() -> void:
	_serve_cards([])
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 1 and not cat._in_flight, 5)
	cat.request(["Ghost"])
	await wait_frames(5)
	assert_eq(_count("/api/public/v1/cards/batch"), 1)
	now += 61.0
	cat.request(["Ghost"])
	await wait_until(func(): return _count("/api/public/v1/cards/batch") == 2, 5)
	assert_eq(_count("/api/public/v1/cards/batch"), 2)


func test_hidden_card_never_requested() -> void:
	cat.request(["Hidden card"])
	var t: Texture2D = cat.texture("Hidden card")
	await wait_frames(5)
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
		await wait_frames(2)
	var files := []
	for f in DirAccess.get_files_at(CACHE):
		if f.ends_with(".jpg"):
			files.append(f)
	assert_eq(files.size(), 3)
	assert_false(FileAccess.file_exists(CACHE + "/id-0-normal.jpg"))
	assert_true(FileAccess.file_exists(CACHE + "/id-3-normal.jpg"))
