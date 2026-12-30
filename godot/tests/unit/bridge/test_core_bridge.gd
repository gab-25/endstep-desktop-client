extends GutTest
## Strato gdext di `JsonUtil` e `Redact`: tipi `Variant` e casi che richiedono il motore.
## I casi di contenuto sono in rust/crates/endstep-core/tests/{json_util,redact}.rs.


func test_integral_floats_become_int() -> void:
	var d = JsonUtil.parse('{"id": 1000000006, "x": [1, 2.5]}')
	assert_eq(typeof(d["id"]), TYPE_INT)
	assert_eq(d["id"], 1000000006)
	assert_eq(typeof(d["x"][0]), TYPE_INT)
	assert_eq(typeof(d["x"][1]), TYPE_FLOAT)
	assert_eq(d["x"][1], 2.5)


func test_invalid_returns_null() -> void:
	assert_null(JsonUtil.parse('{"a":'))


func test_redact_mark() -> void:
	assert_eq(Redact.mark(), "<redacted>")
	assert_true(Redact.secret_keys().has("ticket"))


func test_redacts_nested_dictionary() -> void:
	var out = Redact.value({"cellCredential": {"bearer": "ecb1.x.y", "expiresAt": 123}, "n": 3})
	assert_eq(out["cellCredential"]["bearer"], "<redacted>")
	assert_eq(out["cellCredential"]["expiresAt"], 123)
	assert_eq(typeof(out["n"]), TYPE_INT)


func test_redacts_header_lines() -> void:
	var out = Redact.value(PackedStringArray(["Cookie: sid=abc", "User-Agent: X"]))
	assert_true(out is PackedStringArray)
	assert_eq(out, PackedStringArray(["Cookie: <redacted>", "User-Agent: X"]))


func test_does_not_mutate_input() -> void:
	var data := {"ticket": "est1.abc.def", "nested": {"bearer": "ecb1.x.y"}, "list": ["ecb1.a.b"]}
	Redact.value(data)
	assert_eq(data["ticket"], "est1.abc.def")
	assert_eq(data["nested"]["bearer"], "ecb1.x.y")
	assert_eq(data["list"][0], "ecb1.a.b")


func test_keeps_non_string_values() -> void:
	var v := Vector2(1, 2)
	var out = Redact.value({"pos": v, "list": [v]})
	assert_eq(out["pos"], v)
	assert_eq(out["list"][0], v)


func test_text_and_url() -> void:
	assert_eq(Redact.text("Bearer ecb1.x.y"), "Bearer <redacted>")
	assert_eq(Redact.url("wss://c1.endstep.cc/ws?mv=1&ticket=abc&gw=c1"), "wss://c1.endstep.cc/ws?mv=1&ticket=…&gw=c1")
