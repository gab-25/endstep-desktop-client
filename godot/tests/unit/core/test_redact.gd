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


func test_redacts_session_tokens() -> void:
	var out: Dictionary = Redact.value({"access_token": "a", "refresh_token": "b", "token": "c",
			"accessToken": "d", "refreshToken": "e", "ok": "f"})
	for k in ["access_token", "refresh_token", "token", "accessToken", "refreshToken"]:
		assert_eq(out[k], Redact.MARK)
	assert_eq(out["ok"], "f")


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


func test_redacts_keys_case_insensitive() -> void:
	var data := {"Ticket": "x", "BEARER": "y", "Set-Cookie": "z", "authorization": "w"}
	var out = Redact.value(data)
	assert_eq(out["Ticket"], "<redacted>")
	assert_eq(out["BEARER"], "<redacted>")
	assert_eq(out["Set-Cookie"], "<redacted>")
	assert_eq(out["authorization"], "<redacted>")


func test_redacts_token_inside_string() -> void:
	assert_eq(Redact.value("Bearer ecb1.x.y"), "Bearer <redacted>")


func test_redacts_header_lines() -> void:
	var out = Redact.value(PackedStringArray(["Cookie: sid=abc", "User-Agent: X"]))
	assert_true(out is PackedStringArray)
	assert_eq(out, PackedStringArray(["Cookie: <redacted>", "User-Agent: X"]))


func test_redacts_reauth_ok_payload() -> void:
	var payload := {"type": "REAUTH_OK", "cellCredential": {"bearer": "ecb1.x.y", "expiresAt": 123}}
	var out = Redact.value(payload)
	assert_eq(out["type"], "REAUTH_OK")
	assert_eq(out["cellCredential"]["bearer"], "<redacted>")
	assert_eq(out["cellCredential"]["expiresAt"], 123)


func test_log_writes_redacted_line() -> void:
	var path := "user://logs/endstep-%s.log" % Time.get_date_string_from_system()
	var before := FileAccess.get_file_as_string(path)
	Log.info("move ecb1.a.b", {"ticket": "est1.abc.def"})
	var content := FileAccess.get_file_as_string(path).substr(before.length())
	assert_false(content.contains("est1.abc.def"))
	assert_false(content.contains("ecb1.a.b"))
	assert_true(content.contains("<redacted>"))


func test_redacts_invite_code_keys() -> void:
	var out: Dictionary = Redact.value({"invite_code": "9D8E0GAT", "inviteCode": "ABCD1234", "name": "Recon"})
	assert_eq(out["invite_code"], Redact.MARK)
	assert_eq(out["inviteCode"], Redact.MARK)
	assert_eq(out["name"], "Recon")


func test_redacts_by_code_path_segment() -> void:
	assert_eq(Redact.text("POST cell:/api/lobbies/by-code/9D8E0GAT/join -> 200"),
		"POST cell:/api/lobbies/by-code/" + Redact.MARK + "/join -> 200")
	assert_eq(Redact.url("https://c1.endstep.cc/api/lobbies/by-code/ABCD1234/join"),
		"https://c1.endstep.cc/api/lobbies/by-code/" + Redact.MARK + "/join")


func test_redacts_join_link() -> void:
	assert_eq(Redact.text("https://endstep.cc/join/ABCD1234"), "https://endstep.cc/join/" + Redact.MARK)
