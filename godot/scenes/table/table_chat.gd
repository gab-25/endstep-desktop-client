class_name TableChat
extends PanelContainer
## Chat del tavolo, "Table talk" come sul sito (U20; TableView `Bt` con "Table talk messages",
## "Message the table", "No table talk yet."). I messaggi stanno in `TableService.chat_log`; il
## testo resta come arriva.
##
## Invio una sola volta (`TableService.send_chat`), mai ripetuto:
## - il messaggio resta "Sending…" finché non arriva l'eco del server;
## - `CHAT_REFUSED` lo toglie dal registro del servizio: qui resta, segnato "Not sent" con il motivo;
## - senza eco dopo `ECHO_SECS` resta segnato "Not delivered" (niente reinvio). Un'eco che arriva
##   dopo lo sostituisce come gli altri.
## Socket assente (`send_chat` false): "Chat is offline." (testo del sito).

const ECHO_SECS := 10.0
const FONT := 13

var service: TableService = null
## Utenti con l'identità nascosta (tavoli della coda classificata): nella chat sono "Opponent".
var hidden_ids: Array = []
## Orologio in secondi (scadenza dell'eco).
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()

var _list: VBoxContainer
var _scroll: ScrollContainer
var _empty: Label
var _input: LineEdit
var _status: Label
## Messaggi inviati da qui: client_message_id -> {entry, at, state ("pending"|"refused"|"lost"),
## reason}.
var _sent: Dictionary = {}
var _status_text := ""


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.3)
	sb.border_color = PlayScreen.LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 10
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	var head := Label.new()
	head.text = tr("Table talk").to_upper()
	head.add_theme_font_override("font", PlayScreen.inter(600))
	head.add_theme_font_size_override("font_size", 11)
	head.add_theme_color_override("font_color", PlayScreen.DIM)
	box.add_child(head)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 40)
	box.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 3)
	_scroll.add_child(_list)
	_empty = Label.new()
	_empty.text = tr("No table talk yet.")
	_empty.add_theme_font_size_override("font_size", FONT)
	_empty.add_theme_color_override("font_color", PlayScreen.DIM)
	_list.add_child(_empty)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 12)
	_status.add_theme_color_override("font_color", PlayScreen.RED)
	_status.visible = false
	box.add_child(_status)
	_input = LineEdit.new()
	_input.placeholder_text = tr("Message the table")
	_input.max_length = TableService.CHAT_MAX_CHARS
	_input.add_theme_font_size_override("font_size", FONT)
	_input.add_theme_color_override("font_color", PlayScreen.INK)
	_input.add_theme_color_override("font_placeholder_color", Color(PlayScreen.DIM, 0.8))
	_input.add_theme_color_override("caret_color", PlayScreen.GOLD2)
	for st in ["normal", "focus"]:
		var e := StyleBoxFlat.new()
		e.bg_color = Color(0, 0, 0, 0.35)
		e.border_color = Color(PlayScreen.GOLD, 0.6) if st == "focus" else PlayScreen.LINE
		e.set_border_width_all(1)
		e.set_corner_radius_all(999)
		e.content_margin_left = 12
		e.content_margin_right = 12
		e.content_margin_top = 5
		e.content_margin_bottom = 5
		_input.add_theme_stylebox_override(st, e)
	_input.text_submitted.connect(func(_t: String) -> void: send())
	box.add_child(_input)


func bind(s: TableService) -> void:
	service = s
	s.chat_changed.connect(_render)
	s.chat_refused.connect(_on_refused)
	_render()


func input() -> LineEdit:
	return _input


func status_text() -> String:
	return _status_text


## Invia il testo del campo, una volta sola. true se partito.
func send() -> bool:
	var text := _input.text.strip_edges()
	if text == "" or service == null:
		return false
	if not service.send_chat(text):
		_set_status(tr("Chat is offline."))
		return false
	_set_status("")
	_input.clear()
	if not service.chat_log.is_empty():
		var e: Dictionary = service.chat_log[-1]
		if e.get("pending") == true and str(e.get("client_message_id", "")) != "":
			_sent[e["client_message_id"]] = {"entry": e.duplicate(), "at": float(clock.call()),
				"state": "pending", "reason": ""}
	_render()
	return true


## Controllo periodico (la lobby lo chiama ogni secondo): i messaggi senza eco diventano
## "Not delivered".
func tick() -> void:
	var now: float = clock.call()
	var changed := false
	for cmid in _sent:
		var s: Dictionary = _sent[cmid]
		if s["state"] == "pending" and now - float(s["at"]) >= ECHO_SECS and _pending_in_log(cmid):
			s["state"] = "lost"
			changed = true
	if changed:
		_render()


## Righe mostrate, in testo: "nome: messaggio" più lo stato (test e accessibilità).
func lines() -> Array[String]:
	var out: Array[String] = []
	for c in _list.get_children():
		if c is RichTextLabel:
			out.append((c as RichTextLabel).get_parsed_text())
	return out


func _on_refused(reason: String) -> void:
	# Il servizio ha appena tolto dal registro il messaggio rifiutato: è quello in attesa che manca.
	for cmid in _sent:
		var s: Dictionary = _sent[cmid]
		if s["state"] in ["pending", "lost"] and not _in_log(cmid):
			s["state"] = "refused"
			s["reason"] = reason
			break
	_render()


func _in_log(cmid: String) -> bool:
	return service.chat_log.any(func(e: Dictionary) -> bool: return e.get("client_message_id") == cmid)


func _pending_in_log(cmid: String) -> bool:
	return service.chat_log.any(func(e: Dictionary) -> bool:
		return e.get("client_message_id") == cmid and e.get("pending") == true)


## Aggiorna gli utenti nascosti (dai posti del tavolo) e ridisegna se cambiano.
func set_hidden(ids: Array) -> void:
	if ids != hidden_ids:
		hidden_ids = ids
		_render()


func _render() -> void:
	if service == null:
		return
	for c in _list.get_children():
		if c != _empty:
			_list.remove_child(c)
			c.queue_free()
	var shown := 0
	for e in service.chat_log:
		var cmid := str(e.get("client_message_id", ""))
		var state := ""
		if e.get("pending") == true:
			state = "lost" if _sent.has(cmid) and _sent[cmid]["state"] == "lost" else "pending"
		elif _sent.has(cmid):
			_sent.erase(cmid) # eco arrivata
		_list.add_child(_line(e, state, ""))
		shown += 1
	# I rifiutati non sono più nel registro del servizio: restano qui, in fondo.
	for cmid in _sent:
		var s: Dictionary = _sent[cmid]
		if s["state"] == "refused":
			_list.add_child(_line(s["entry"], "refused", s["reason"]))
			shown += 1
	_empty.visible = shown == 0
	_scroll_end.call_deferred()


func _scroll_end() -> void:
	if _scroll.is_inside_tree():
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)


func _line(e: Dictionary, state: String, reason: String) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_theme_font_size_override("normal_font_size", FONT)
	r.add_theme_font_size_override("bold_font_size", FONT)
	r.add_theme_font_override("bold_font", PlayScreen.inter(700))
	r.add_theme_color_override("default_color", PlayScreen.INK if state == "" else PlayScreen.DIM)
	var who := str(e.get("username", ""))
	if e.get("mine") == true:
		who = tr("You")
	elif who == "" or str(e.get("user_id", "")) in hidden_ids:
		who = tr("Opponent")
	var gold := PlayScreen.GOLD2.to_html(false)
	var text := "[b][color=#%s]%s[/color][/b]: %s" % [gold, _esc(who), _esc(str(e.get("message", "")))]
	match state:
		"pending":
			text += " [color=#%s]· %s[/color]" % [PlayScreen.DIM.to_html(false), tr("Sending…")]
		"lost":
			text += " [color=#%s]· %s[/color]" % [PlayScreen.RED.to_html(false), tr("Not delivered")]
		"refused":
			var why := tr("Not sent") + (" (" + _esc(reason) + ")" if reason != "" else "")
			text += " [color=#%s]· %s[/color]" % [PlayScreen.RED.to_html(false), why]
	r.text = text
	return r


func _set_status(t: String) -> void:
	_status_text = t
	_status.text = t
	_status.visible = t != ""


static func _esc(t: String) -> String:
	return t.replace("[", "[lb]")
