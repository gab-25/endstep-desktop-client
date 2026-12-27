extends GutTest


func test_redacts_move_ticket() -> void:
	var move := {"type": "MOVE", "ticket": "est1.abc.def", "host": "c1.endstep.cc"}
	var out = Redact.value(move)
	assert_eq(out["ticket"], "<redacted>")
	assert_eq(out["host"], "c1.endstep.cc")


func test_redacts_nested_bearer() -> void:
	var data := {"cellCredential": {"bearer": "ecb1.x.y"}}
	var out = Redact.value(data)
	assert_eq(out["cellCredential"]["bearer"], "<redacted>")


func test_redacts_token_strings_anywhere() -> void:
	var out = Redact.value(["ecb1.a.b"])
	assert_eq(out[0], "<redacted>")


func test_redacts_url_ticket() -> void:
	var out := Redact.url("wss://c1.endstep.cc/ws?mv=1&ticket=abc&gw=c1")
	assert_eq(out, "wss://c1.endstep.cc/ws?mv=1&ticket=…&gw=c1")


func test_keeps_normal_values() -> void:
	var data := {"name": "Mario", "count": 3, "tags": ["a", "b"]}
	var out = Redact.value(data)
	assert_eq_deep(out, {"name": "Mario", "count": 3, "tags": ["a", "b"]})


func test_redacts_all_secret_keys() -> void:
	var keys := ["ticket", "bearer", "socketTicket", "password", "turnstileToken", "cookie", "Cookie", "Set-Cookie", "Authorization"]
	for k in keys:
		var out = Redact.value({k: "valore"})
		assert_eq(out[k], "<redacted>", "chiave %s" % k)


func test_does_not_mutate_input() -> void:
	var data := {"ticket": "est1.abc.def", "nested": {"bearer": "ecb1.x.y"}, "list": ["ecb1.a.b"]}
	Redact.value(data)
	assert_eq(data["ticket"], "est1.abc.def")
	assert_eq(data["nested"]["bearer"], "ecb1.x.y")
	assert_eq(data["list"][0], "ecb1.a.b")
