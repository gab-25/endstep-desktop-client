class_name GameChat
extends PanelContainer
## Chat della partita: pannello comprimibile con i messaggi (backlog e nuovi) e il campo di
## invio. Il campo di testo consuma da solo i tasti: Spazio e lettere non arrivano ai tasti di
## gioco. Non parla con la rete: emette `send_requested(text)` e riceve i messaggi da fuori.
## Formato (vedi mappa API, "Chat della partita"): {messageId, userId, username, message, ts}.

signal send_requested(text: String)

const GOLD := Color("#e0a84a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const MAX_MESSAGES := 200
const MAX_LENGTH := 500

var _toggle: Button
var _body: VBoxContainer
var _scroll: ScrollContainer
var _list: VBoxContainer
var _input: LineEdit
var _notice: Label
var _items: Array = [] # {id, text}
var _ids: Dictionary = {}
var _unread := 0
var _local_user_id := ""


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.06, 0.04, 0.92)
	sb.border_color = Color("#5a4a2a")
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(6)
	add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	add_child(col)
	_toggle = Button.new()
	_toggle.text = tr("Chat")
	_toggle.flat = true
	_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_toggle.pressed.connect(func() -> void: set_open(not is_open()))
	col.add_child(_toggle)
	_body = VBoxContainer.new()
	_body.visible = false
	_body.custom_minimum_size = Vector2(300, 0)
	_body.add_theme_constant_override("separation", 4)
	col.add_child(_body)
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(300, 170)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_body.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)
	_notice = Label.new()
	_notice.add_theme_font_size_override("font_size", 12)
	_notice.add_theme_color_override("font_color", Color("#ff6a5a"))
	_notice.visible = false
	_body.add_child(_notice)
	_input = LineEdit.new()
	_input.placeholder_text = tr("Message the table")
	_input.max_length = MAX_LENGTH
	_input.text_submitted.connect(func(t: String) -> void:
		submit(t)
		_input.release_focus())
	_body.add_child(_input)


func set_local_user_id(id: String) -> void:
	_local_user_id = id


func is_open() -> bool:
	return _body.visible


func set_open(open: bool) -> void:
	_body.visible = open
	if open:
		_unread = 0
		_scroll_down.call_deferred()
	_update_toggle()


func _update_toggle() -> void:
	_toggle.text = tr("Chat") if (is_open() or _unread == 0) else tr("Chat (%d)") % _unread


func _scroll_down() -> void:
	await get_tree().process_frame
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)


## Sostituisce/aggiunge i messaggi del backlog (senza doppioni per messageId).
func set_backlog(items: Array) -> void:
	for it in items:
		if it is Dictionary:
			_add(it, false)


## Messaggio nuovo (da CHAT). Segna come non letto se il pannello è chiuso.
func add_message(it: Dictionary) -> void:
	_add(it, true)


func _add(it: Dictionary, live: bool) -> void:
	var text := str(it.get("message", ""))
	if text == "":
		return
	var id := str(it.get("messageId", ""))
	if id != "":
		if _ids.has(id):
			return
		_ids[id] = true
	var who := str(it.get("username", "")) if not it.get("identityHidden", false) else tr("Opponent")
	var line := ("%s: %s" % [who, text]) if who != "" else text
	var ts: float = float(it["ts"]) if (it.get("ts") is float or it.get("ts") is int) else INF
	var pos := _items.size()
	while pos > 0 and float(_items[pos - 1]["ts"]) > ts:
		pos -= 1
	_items.insert(pos, {"id": id, "text": line, "ts": ts})
	var l := Label.new()
	l.text = line
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 14)
	var mine := _local_user_id != "" and str(it.get("userId", "")) == _local_user_id
	l.add_theme_color_override("font_color", GOLD if mine else INK)
	_list.add_child(l)
	_list.move_child(l, pos)
	while _items.size() > MAX_MESSAGES:
		_items.pop_front()
		_list.get_child(0).queue_free()
		_list.remove_child(_list.get_child(0))
	if live and not is_open() and not mine:
		_unread += 1
		_update_toggle()
	elif is_open() and is_inside_tree():
		_scroll_down.call_deferred()


func message_texts() -> Array:
	var r := []
	for i in _items:
		r.append(i["text"])
	return r


func unread_count() -> int:
	return _unread


## Invia il testo (tagliato, al massimo 500 caratteri); i messaggi vuoti si scartano.
func submit(text: String) -> void:
	var t := text.strip_edges().substr(0, MAX_LENGTH)
	if t == "":
		return
	_input.text = ""
	_notice.visible = false
	send_requested.emit(t)


func show_notice(text: String) -> void:
	_notice.text = text
	_notice.visible = text != ""


func notice_text() -> String:
	return _notice.text if _notice.visible else ""


func input_field() -> LineEdit:
	return _input


func toggle_button() -> Button:
	return _toggle
