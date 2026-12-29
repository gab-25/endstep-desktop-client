class_name TableChat
extends PanelContainer
## Chat del tavolo, "Table talk" come sul sito (U20; TableView `Bt` con "Table talk messages",
## "Message the table", "No table talk yet."). I messaggi stanno in `TableService.chat_log`; il
## testo resta come arriva.
##
## Invio una sola volta (`TableService.send_chat`), mai ripetuto. Come il sito, il messaggio in
## attesa dell'eco si mostra come gli altri e `CHAT_REFUSED` lo toglie in silenzio (`xe` di
## TableView, già nel servizio). Socket assente (`send_chat` false): "Chat is offline." (testo del
## sito), il testo resta nel campo.

const FONT := 13

var service: TableService = null
## Utenti con l'identità nascosta (tavoli della coda classificata): nella chat sono "Opponent".
var hidden_ids: Array = []

var _list: VBoxContainer
var _scroll: ScrollContainer
var _empty: Label
var _hello: Label
var _input: LineEdit
var _status: Label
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
	_hello = Label.new()
	_hello.text = tr("Say hello")
	_hello.add_theme_font_size_override("font_size", FONT)
	_hello.add_theme_color_override("font_color", Color(PlayScreen.DIM, 0.8))
	_list.add_child(_hello)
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
	return true


## Righe mostrate, in testo: "nome: messaggio" (test e accessibilità).
func lines() -> Array[String]:
	var out: Array[String] = []
	for c in _list.get_children():
		if c is RichTextLabel:
			out.append((c as RichTextLabel).get_parsed_text())
	return out


## Aggiorna gli utenti nascosti (dai posti del tavolo) e ridisegna se cambiano.
func set_hidden(ids: Array) -> void:
	if ids != hidden_ids:
		hidden_ids = ids
		_render()


func _render() -> void:
	if service == null:
		return
	for c in _list.get_children():
		if c != _empty and c != _hello:
			_list.remove_child(c)
			c.queue_free()
	for e in service.chat_log:
		_list.add_child(_line(e))
	_empty.visible = service.chat_log.is_empty()
	_hello.visible = _empty.visible
	_scroll_end.call_deferred()


func _scroll_end() -> void:
	if _scroll.is_inside_tree():
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)


func _line(e: Dictionary) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_theme_font_size_override("normal_font_size", FONT)
	r.add_theme_font_size_override("bold_font_size", FONT)
	r.add_theme_font_override("bold_font", PlayScreen.inter(700))
	r.add_theme_color_override("default_color", PlayScreen.INK)
	var who := str(e.get("username", ""))
	if e.get("mine") == true:
		who = tr("You")
	elif who == "" or str(e.get("user_id", "")) in hidden_ids:
		who = tr("Opponent")
	var gold := PlayScreen.GOLD2.to_html(false)
	var text := "[b][color=#%s]%s[/color][/b]: %s" % [gold, _esc(who), _esc(str(e.get("message", "")))]
	r.text = text
	return r


func _set_status(t: String) -> void:
	_status_text = t
	_status.text = t
	_status.visible = t != ""


static func _esc(t: String) -> String:
	return t.replace("[", "[lb]")
