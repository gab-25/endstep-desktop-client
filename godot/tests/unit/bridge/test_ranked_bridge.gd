extends GutTest
## `RankedCore`: regole della pagina Limited sulle fixture e chiamate contro un server finto.

const FIX := "res://tests/fixtures/ranked/"
const JSON_H := ["Content-Type: application/json"]

var http: FakeHttpServer
var api: ApiClient


func before_each() -> void:
	http = FakeHttpServer.new()
	add_child_autofree(http)
	http.start()
	api = ApiClient.new()
	api.base_url = http.url()
	add_child_autofree(api)


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _reqs(path: String) -> Array:
	return http.requests.filter(func(r): return r["path"].split("?")[0] == path)


func test_stato_e_vista() -> void:
	assert_eq(RankedCore.page_state(_fx("hub_run_looking_bundle")), "looking")
	assert_eq(RankedCore.page_view(_fx("hub_guest")), "closed")
	assert_eq(RankedCore.poll_seconds(_fx("hub_pod_bundle")), 3)


func test_avviso() -> void:
	var n: Dictionary = RankedCore.entry_notice(_fx("hub_guest"))
	assert_eq(n["title"], "Ranked isn’t open to you yet")
	assert_true(n["settings"])
	assert_eq(RankedCore.entry_notice(_fx("hub_recent_bundle")), {})


func test_run_e_slot() -> void:
	var run: Dictionary = _fx("hub_run_playing_bundle")["run"]
	assert_eq(RankedCore.live_slot(run), {"index": 1, "match_id": "m-1111", "db_id": "4242"})
	assert_eq(RankedCore.live_slot(_fx("hub_run_ready_bundle")["run"]), {})
	assert_eq(RankedCore.record(_fx("hub_recent_bundle")["recent"][0]), {"won": 2, "lost": 1, "drawn": 0})
	assert_eq(RankedCore.leave_text(run), "Leaving now costs 24 rating")
	var h: Dictionary = RankedCore.apply_run(_fx("hub_guest"), run)
	assert_eq(h["run"]["id"], run["id"])


func test_tempo_e_conferma() -> void:
	var before := 1798804800000
	assert_eq(RankedCore.ms_until("2027-01-01T12:01:00.000Z", before), 60000)
	assert_null(RankedCore.ms_until("x", before))
	var h: Dictionary = _fx("hub_pod_ready_bundle")
	assert_eq(RankedCore.open_ready_check(h, before)["kind"], "pod")
	assert_eq(RankedCore.open_ready_check(h, before + 120000), {})


func test_hub_dal_server() -> void:
	http.set_route("/api/ranked-draft", 200, JSON.stringify(_fx("hub_guest")), JSON_H)
	var r: Dictionary = await RankedCore.hub(api)
	assert_true(r["ok"])
	assert_eq(r["data"]["rules"]["podSeats"], 8)


func test_errore_con_codice() -> void:
	http.set_route("/api/ranked-draft/pod-queue", 409, '{"code":"pod_cooldown","error":"Wait a moment"}', JSON_H)
	var r: Dictionary = await RankedCore.join_pod(api, "p1")
	assert_false(r["ok"])
	assert_eq(r["data"]["code"], "pod_cooldown")
	assert_eq(r["error"], "Wait a moment")
	assert_eq(JSON.parse_string(_reqs("/api/ranked-draft/pod-queue")[0]["body"]), {"productId": "p1"})


func test_errore_senza_testo() -> void:
	http.set_route("/api/ranked-draft/ready", 500, '{}', JSON_H)
	var r: Dictionary = await RankedCore.confirm(api)
	assert_false(r["ok"])
	assert_eq(r["error"], "Could not confirm. Try again.")


func test_ricerca_con_banda() -> void:
	var run := JSON.stringify(_fx("run_active_bundle"))
	http.set_route("/api/ranked-draft/run/queue", 200, run, JSON_H)
	var r: Dictionary = await RankedCore.find_match(api, 200)
	assert_true(r["ok"])
	assert_eq(r["data"]["status"], "active")
	r = await RankedCore.find_match(api, null)
	var bodies := _reqs("/api/ranked-draft/run/queue").map(func(q): return JSON.parse_string(q["body"]))
	assert_eq(bodies, [{"ratingRange": 200.0}, {"ratingRange": null}])


func test_partita_da_db_id() -> void:
	http.set_route("/api/matches/active", 200, '[{"id":"m1","dbId":41},{"id":"m2","dbId":42}]', JSON_H)
	var r: Dictionary = await RankedCore.match_id_for(api, "42")
	assert_eq(r["data"], "m2")
