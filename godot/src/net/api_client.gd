class_name ApiClient
extends Node
## Client HTTP di Endstep. Con `bearer` manda `Authorization: Bearer` e nessun cookie, come il
## sito. La risposta è JSON solo se `content-type` contiene `json`.

signal protocol_error(where: String, detail: String)

const TIMEOUT_MS := 30000

var base_url: String = "https://endstep.cc"
var user_agent: String = "EndstepDesktop/0"
var jar: CookieJar = CookieJar.new()
## Richieste partite e senza esito.
var in_flight := 0


static func from_config(cfg: ClientConfig) -> ApiClient:
	var c := ApiClient.new()
	c.base_url = cfg.base_url
	c.user_agent = cfg.user_agent
	return c


func request(method: int, path: String, body: Variant = null, bearer: String = "") -> ApiResult:
	in_flight += 1
	var r := await _request(method, path, body, bearer)
	in_flight -= 1
	return r


func _request(method: int, path: String, body: Variant, bearer: String) -> ApiResult:
	var url := path if path.contains("://") else base_url.trim_suffix("/") + "/" + path.trim_prefix("/")
	var u := CookieJar.parse_url(url)
	var headers := PackedStringArray(["User-Agent: " + user_agent, "Accept: application/json"])
	if bearer != "":
		headers.append("Authorization: Bearer " + bearer)
	else:
		var cookie := jar.header_for(url)
		if cookie != "":
			headers.append("Cookie: " + cookie)
	var payload := ""
	if body != null:
		payload = body if body is String else JSON.stringify(body)
		headers.append("Content-Type: application/json")

	var http := HTTPClient.new()
	var tls: TLSOptions = TLSOptions.client() if u["scheme"] == "https" else null
	if http.connect_to_host("%s://%s" % [u["scheme"], u["host"]], u["port"], tls) != OK:
		return _fail("network", 0)
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while true:
		http.poll()
		var st := http.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			break
		if st != HTTPClient.STATUS_CONNECTING and st != HTTPClient.STATUS_RESOLVING:
			return _fail("network", 0)
		if Time.get_ticks_msec() > deadline:
			return _fail("network", 0)
		await get_tree().process_frame

	var target: String = u["path"]
	var qi := url.find("?")
	if qi >= 0:
		target += url.substr(qi)
	if http.request(method, target, headers, payload) != OK:
		return _fail("network", 0)
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		if Time.get_ticks_msec() > deadline:
			return _fail("network", 0)
		await get_tree().process_frame
	if not http.has_response():
		return _fail("network", 0)

	var code := http.get_response_code()
	var resp_headers := http.get_response_headers()
	var raw := PackedByteArray()
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		if http.get_status() != HTTPClient.STATUS_BODY:
			break
		var chunk := http.read_response_body_chunk()
		if chunk.size() > 0:
			raw.append_array(chunk)
		elif Time.get_ticks_msec() > deadline:
			return _fail("network", code)
		else:
			await get_tree().process_frame
	# Il server può chiudere subito dopo una risposta senza corpo: è un errore solo se il corpo è troncato.
	var expected := http.get_response_body_length()
	if http.get_status() == HTTPClient.STATUS_BODY or (expected > 0 and raw.size() < expected):
		return _fail("network", code)

	if bearer == "":
		jar.store_from_headers(url, resp_headers)
	var textual := true
	for h in resp_headers:
		var hl := h.to_lower()
		if hl.begins_with("content-type:"):
			textual = hl.contains("json") or hl.contains("text/")
	var res := _build_result(path, code, resp_headers, raw.get_string_from_utf8() if textual else "")
	res.raw = raw
	return res


func _build_result(path: String, code: int, resp_headers: PackedStringArray, text: String) -> ApiResult:
	var r := ApiResult.new()
	r.status = code
	var is_json := false
	for h in resp_headers:
		if h.to_lower().begins_with("content-type:") and h.to_lower().contains("json"):
			is_json = true
	if is_json and text.strip_edges() == "":
		r.data = null
	elif is_json:
		var parsed = JsonUtil.parse(text)
		if parsed == null and text.strip_edges() != "null":
			r.ok = false
			r.error = "bad_json"
			Log.warn("risposta JSON non valida", {"path": Redact.url(path), "status": code})
			protocol_error.emit(Redact.url(path), "JSON non valido (status %d)" % code)
			return r
		r.data = parsed
	else:
		r.data = text
	r.ok = code >= 200 and code < 300
	if not r.ok:
		r.error = "http"
		Log.warn("richiesta HTTP fallita", {"path": Redact.url(path), "status": code})
	return r


func _fail(error: String, code: int) -> ApiResult:
	var r := ApiResult.new()
	r.ok = false
	r.status = code
	r.error = error
	Log.warn("errore di rete", {"error": error})
	return r
