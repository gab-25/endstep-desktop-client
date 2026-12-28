class_name GameScreen
extends Control
## Schermata di partita a tutta finestra: Table + DecisionController su un GameFeed, banner di
## riconnessione, menu di abbandono, chat e pannello di fine partita. Il tavolo, le animazioni e
## le decisioni dipendono solo dal GameFeed: `open_match` ne crea uno dal vivo (MatchService),
## `open_replay` usa un ReplayFeed (i comandi del replay vanno in `replay_anchor()`, Task 17).

signal closed()

const TABLE := preload("res://scenes/game/table.tscn")
const GOLD := Color("#e0a84a")
const INK := Color("#f3e9d6")

## Iniettabili (test); di default gli autoload.
var catalog: Node = null
var settings: Node = null
var chat_socket: Object = null
var api: ApiClient = null
## Callable() -> GameSocket; vuoto = quello predefinito di MatchService.
var game_socket_factory: Callable = Callable()
var match_id: String = ""
var feed: GameFeed = null

var _table: Table
var _ctl: DecisionController
var _layer: CanvasLayer
var _banner: PanelContainer
var _banner_label: Label
var _menu: GameMenu
var _chat: GameChat
var _over: GameOverPanel
var _replay_anchor: Control
var _last_winner := -1
var _over_shown := false
var _owns_feed := false


func _ready() -> void:
	var session := get_node_or_null("/root/Session")
	if session != null:
		if chat_socket == null:
			chat_socket = session.socket
		if api == null:
			api = session.api
	_table = TABLE.instantiate()
	_table.catalog = catalog
	_table.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_table)
	_ctl = DecisionController.new()
	_ctl.settings = settings
	add_child(_ctl)
	_build_layer()
	if chat_socket != null:
		chat_socket.envelope_received.connect(_on_envelope)
	if feed != null:
		var f := feed
		feed = null
		open_feed(f)


func _build_layer() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 20
	add_child(_layer)
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.add_child(root)

	_banner = PanelContainer.new()
	_banner.visible = false
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.offset_top = 14
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.07, 0.03, 0.95)
	sb.border_color = GOLD
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	_banner.add_theme_stylebox_override("panel", sb)
	_banner_label = Label.new()
	_banner_label.text = "Riconnessione…"
	_banner_label.add_theme_color_override("font_color", Color("#ffd88a"))
	_banner_label.add_theme_font_size_override("font_size", 18)
	_banner.add_child(_banner_label)
	root.add_child(_banner)

	_menu = GameMenu.new()
	_menu.concede_game_confirmed.connect(func() -> void: _concede("concede_game"))
	_menu.concede_match_confirmed.connect(func() -> void: _concede("concede_match"))
	root.add_child(_menu)

	_chat = GameChat.new()
	_chat.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_chat.offset_left = 12
	_chat.offset_bottom = -190
	_chat.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_chat.send_requested.connect(_send_chat)
	root.add_child(_chat)
	var session := get_node_or_null("/root/Session")
	if session != null:
		_chat.set_local_user_id(str(session.user.get("id", "")))

	_replay_anchor = Control.new()
	_replay_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_anchor.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_replay_anchor.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_replay_anchor.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(_replay_anchor)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	_over = GameOverPanel.new()
	_over.home_pressed.connect(func() -> void: closed.emit())
	center.add_child(_over)


# --- apertura ------------------------------------------------------------------------------------

## Partita dal vivo: crea il MatchService sui socket della fase 1 e si aggancia a `id`.
func open_match(id: String) -> void:
	match_id = id
	var ms := MatchService.new()
	var session := get_node_or_null("/root/Session")
	if session != null:
		ms.jar = session.api.jar
		ms.user_name = str(session.user.get("username", ""))
	ms.configure(chat_socket, game_socket_factory)
	_owns_feed = true
	add_child(ms)
	open_feed(ms)
	ms.attach(id)
	_load_backlog()


## Replay: il feed lo possiede il chiamante (Task 17 aggiunge i comandi in `replay_anchor()`).
func open_replay(replay: ReplayFeed) -> void:
	open_feed(replay)


## Collega il tavolo, le decisioni e la schermata a un feed qualunque.
func open_feed(f: GameFeed) -> void:
	if not is_node_ready():
		feed = f
		return
	_unbind()
	feed = f
	_last_winner = -1
	_over_shown = false
	_over.visible = false
	_banner.visible = false
	_menu.close_all()
	_table.set_feed(f)
	_ctl.bind(f, _table)
	f.connection_changed.connect(_on_connection)
	f.game_over.connect(_on_game_over)
	f.event_received.connect(_on_event)
	_menu.visible = not f.is_replay
	_chat.visible = not f.is_replay
	_on_connection(str(f.get("status")) if f.get("status") != null else "")


func _unbind() -> void:
	if feed == null:
		return
	for pair in [[feed.connection_changed, _on_connection], [feed.game_over, _on_game_over],
			[feed.event_received, _on_event]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])


func _exit_tree() -> void:
	_unbind()
	if chat_socket != null and chat_socket.envelope_received.is_connected(_on_envelope):
		chat_socket.envelope_received.disconnect(_on_envelope)


# --- connessione e fine partita ------------------------------------------------------------------

func _on_connection(status: String) -> void:
	if status == "reconnecting":
		_banner.visible = true
	elif status == "live" or status == "ended" or status == "connecting":
		_banner.visible = false
	if status == "ended":
		if _over_shown:
			_over.set_reason(feed.end_reason)
		else:
			_show_over({}, feed.end_reason)


func _on_event(e: Dictionary) -> void:
	if e.get("type") == "GAME_OUTCOME" and e.has("playerIndex"):
		_last_winner = Card.to_int(e["playerIndex"], -1)
	elif e.get("type") == "GAME_STARTED":
		_last_winner = -1


func _on_game_over(info: Dictionary) -> void:
	_show_over(info, feed.end_reason if feed != null else "")


func _show_over(info: Dictionary, reason: String) -> void:
	_over_shown = true
	_menu.close_all()
	_menu.visible = false
	var seat := feed.local_seat if feed != null else -1
	var players: Array = feed.state.players if feed != null and feed.state != null else []
	_over.show_result(GameOverPanel.outcome_for(info, seat, _last_winner, players),
			GameOverPanel.format_score(info, seat), reason)


# --- abbandono -----------------------------------------------------------------------------------

func _concede(method: String) -> void:
	if feed != null and feed.has_method(method):
		feed.call(method)


# --- chat ----------------------------------------------------------------------------------------

func _load_backlog() -> void:
	if api == null or match_id == "":
		return
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET, "/api/matches/%s/backlog" % match_id)
	if is_instance_valid(self) and r != null and r.ok:
		apply_backlog(r.data)


## Risposta di GET /api/matches/{id}/backlog: usa solo `chat`.
func apply_backlog(data: Variant) -> void:
	if data is Dictionary and data.get("chat") is Array:
		_chat.set_backlog(data["chat"])


func _on_envelope(msg: Dictionary) -> void:
	var type := str(msg.get("type", ""))
	var p: Dictionary = msg.get("payload") if msg.get("payload") is Dictionary else {}
	if type == "CHAT":
		var id := str(p.get("matchId", msg.get("matchId", "")))
		if id != match_id or str(p.get("message", "")) == "":
			return
		var item := p.duplicate()
		item["ts"] = msg.get("timestamp")
		_chat.add_message(item)
	elif type == "CHAT_REFUSED":
		var id2 := str(p.get("matchId", msg.get("matchId", "")))
		if id2 == "" or id2 == match_id:
			_chat.show_notice("Messaggio non inviato: " + str(p.get("reason", p.get("message", "rifiutato"))))


func _send_chat(text: String) -> void:
	if chat_socket == null or match_id == "":
		return
	var ok: bool = chat_socket.send("CHAT", {"message": text, "matchId": match_id,
			"clientMessageId": _uuid()})
	if not ok:
		_chat.show_notice("Chat non raggiungibile.")


static func _uuid() -> String:
	var c := Crypto.new().generate_random_bytes(16)
	c[6] = (c[6] & 0x0f) | 0x40
	c[8] = (c[8] & 0x3f) | 0x80
	var h := c.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


# --- accesso per i test e per Task 17 -------------------------------------------------------------

func table() -> Table:
	return _table


func decision_controller() -> DecisionController:
	return _ctl


func banner_visible() -> bool:
	return _banner.visible


func banner_text() -> String:
	return _banner_label.text


func game_over_panel() -> GameOverPanel:
	return _over


func menu() -> GameMenu:
	return _menu


func chat() -> GameChat:
	return _chat


## Slot in basso al centro per i comandi del replay.
func replay_anchor() -> Control:
	return _replay_anchor
