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
## Margine minimo dai bordi della finestra per la chat (come i riquadri dei giocatori).
const EDGE_MARGIN := 24.0

## Iniettabili (test); di default gli autoload.
var catalog: Node = null
var settings: Node = null
var chat_socket: Object = null
var api: ApiClient = null
## Callable() -> GameSocket; vuoto = quello predefinito di MatchService.
var game_socket_factory: Callable = Callable()
var match_id: String = ""
var feed: GameFeed = null
## Cartella di "Scarica .esreplay"; vuota = Download dell'utente (test: iniettare).
var download_dir: String = ""

var _table: Table
var _ctl: DecisionController
var _layer: CanvasLayer
var _banner: PanelContainer
var _banner_label: Label
var _menu: GameMenu
var _chat: GameChat
var _over: GameOverPanel
## Partita di una run classificata: niente rivincita, a fine partita "Return to Limited".
var ranked_run := false:
	set(v):
		ranked_run = v
		if _over != null:
			_over.set_home_text(tr("Return to Limited") if v else tr("Return to Home"))
var _replay_anchor: Control
var _last_winner := -1
var _over_shown := false
var _owned_feed: MatchService = null
var _conceded_match := false
var _game_id := ""
var _was_reconnecting := false
var _controls: ReplayControls = null
var _leave: Button = null
var _owned_replay: ReplayFeed = null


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
	_connect_socket()
	if feed != null:
		var f := feed
		feed = null
		open_feed(f)


func _enter_tree() -> void:
	_connect_socket()


func _connect_socket() -> void:
	if chat_socket != null and chat_socket.has_signal("envelope_received") \
			and not chat_socket.envelope_received.is_connected(_on_envelope):
		chat_socket.envelope_received.connect(_on_envelope)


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
	_banner_label.text = tr("Reconnecting…")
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
	_chat.offset_left = EDGE_MARGIN
	_chat.offset_right = EDGE_MARGIN
	_chat.offset_top = -190
	_chat.offset_bottom = -190
	_chat.grow_horizontal = Control.GROW_DIRECTION_END
	_chat.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_chat.send_requested.connect(_send_chat)
	root.add_child(_chat)
	# L'anteprima delle carte del tavolo non copre la chat, aperta o chiusa.
	_table.preview_obstacles = [_chat]
	# Aperta o chiusa, con qualunque finestra: la chat resta tutta dentro.
	_chat.resized.connect(_fit_chat)
	root.resized.connect(_fit_chat)
	var session := get_node_or_null("/root/Session")
	if session != null:
		_chat.set_local_user_id(str(session.user.get("id", "")))

	_leave = Button.new()
	_leave.text = tr("✕ Stop spectating")
	_leave.visible = false
	_leave.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_leave.offset_left = -190
	_leave.offset_right = -12
	_leave.offset_top = 12
	_leave.offset_bottom = 48
	_leave.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_leave.pressed.connect(func() -> void: closed.emit())
	root.add_child(_leave)

	_replay_anchor = Control.new()
	_replay_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_replay_anchor.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(_replay_anchor)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	_over = GameOverPanel.new()
	_over.home_pressed.connect(func() -> void: closed.emit())
	if ranked_run:
		_over.set_home_text(tr("Return to Limited"))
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
	add_child(ms)
	open_feed(ms)
	_owned_feed = ms
	ms.attach(id)
	_load_backlog()


## Spettatore: si guarda la partita `id` senza giocarla (nessuna decisione, nessun abbandono).
func open_spectate(id: String) -> void:
	match_id = id
	var ms := MatchService.new()
	ms.api = api
	ms.configure(chat_socket, game_socket_factory)
	add_child(ms)
	open_feed(ms)
	_owned_feed = ms
	ms.spectate(id)


## Replay: comandi in `replay_anchor()`. `source_bytes` è il file originale (per "Scarica"); se
## vuoto il bottone non compare. Il feed senza genitore passa a questa schermata.
func open_replay(replay: ReplayFeed, source_bytes: PackedByteArray = PackedByteArray()) -> void:
	if not is_node_ready():
		await ready
	if replay.get_parent() == null:
		add_child(replay)
		_owned_replay = replay
	open_feed(replay)
	_clear_controls()
	_controls = ReplayControls.new()
	_controls.download_dir = download_dir
	_controls.close_requested.connect(func() -> void: closed.emit())
	_replay_anchor.add_child(_controls)
	_controls.bind(replay, source_bytes)
	# Il tavolo finisce dove comincia la barra in basso, alta quanto il suo contenuto (può
	# superare BOTTOM_HEIGHT).
	var bottom := _controls.bottom_bar()
	bottom.resized.connect(_fit_replay_table.bind(bottom))
	_fit_replay_table(bottom)
	if not replay.position_changed.is_connected(_on_replay_position):
		replay.position_changed.connect(_on_replay_position)


func _fit_replay_table(bottom: Control) -> void:
	if feed != null and feed.is_replay and is_instance_valid(bottom):
		_table.offset_bottom = -maxf(ReplayControls.BOTTOM_HEIGHT, bottom.get_combined_minimum_size().y)


## Replay da file locale. false se il file non è un replay valido.
func open_replay_file(path: String) -> bool:
	var bytes := FileAccess.get_file_as_bytes(path)
	return _open_replay_bytes(bytes)


## Replay dal server: GET /api/replays/{id}/file. false se non scaricato o non valido.
func open_replay_id(replay_id: String) -> bool:
	if api == null:
		return false
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET,
			"/api/replays/%s/file" % replay_id.uri_encode())
	if not is_instance_valid(self) or r == null or not r.ok:
		return false
	return _open_replay_bytes(r.raw)


func _open_replay_bytes(bytes: PackedByteArray) -> bool:
	var rf := ReplayFeed.new()
	if not rf.load_bytes(bytes):
		rf.free()
		return false
	open_replay(rf, bytes)
	return true


func _clear_controls() -> void:
	if _controls != null:
		_controls.queue_free()
		_controls = null


func replay_controls() -> ReplayControls:
	return _controls


## Tornando indietro dopo la fine, il pannello di fine partita sparisce.
func _on_replay_position(_game: int, _turn: int, _frame: int) -> void:
	if _over_shown and feed is ReplayFeed and not (feed as ReplayFeed).is_ended():
		_over_shown = false
		_over.visible = false


## Collega il tavolo, le decisioni e la schermata a un feed qualunque.
func open_feed(f: GameFeed) -> void:
	if not is_node_ready():
		feed = f
		return
	_unbind()
	if _owned_replay != null and _owned_replay != f:
		_owned_replay.queue_free()
		_owned_replay = null
	if _owned_feed != null and _owned_feed != f:
		_owned_feed.queue_free()
		_owned_feed = null
	feed = f
	_last_winner = -1
	_conceded_match = false
	_game_id = ""
	_was_reconnecting = false
	_menu.set_game_enabled(true)
	_menu.set_match_enabled(true)
	_menu.show_notice("")
	_over_shown = false
	_over.visible = false
	_banner.visible = false
	_menu.close_all()
	_table.set_feed(f)
	_ctl.bind(f, _table)
	f.connection_changed.connect(_on_connection)
	f.game_over.connect(_on_game_over)
	f.event_received.connect(_on_event)
	f.state_changed.connect(_on_state)
	# Nei replay le barre dei comandi occupano il bordo alto e basso: il tavolo sta in mezzo.
	_table.offset_top = ReplayControls.TOP_HEIGHT if f.is_replay else 0.0
	_table.offset_bottom = -ReplayControls.BOTTOM_HEIGHT if f.is_replay else 0.0
	_table.clip_contents = f.is_replay
	var spectating: bool = f.get("spectating") == true
	_chat.visible = not f.is_replay and not spectating
	_leave.visible = spectating
	if not f.is_replay:
		_clear_controls()
	_refresh_menu()
	_on_connection(str(f.get("status")) if f.get("status") != null else "")


func _unbind() -> void:
	if feed == null or not is_instance_valid(feed):
		return
	for pair in [[feed.connection_changed, _on_connection], [feed.game_over, _on_game_over],
			[feed.event_received, _on_event], [feed.state_changed, _on_state]]:
		if (pair[0] as Signal).is_connected(pair[1]):
			(pair[0] as Signal).disconnect(pair[1])


func _exit_tree() -> void:
	_unbind()
	# Logout o chiusura fatale: il socket principale può essere già liberato.
	if chat_socket != null and is_instance_valid(chat_socket) and chat_socket.has_signal("envelope_received") \
			and chat_socket.envelope_received.is_connected(_on_envelope):
		chat_socket.envelope_received.disconnect(_on_envelope)


# --- connessione e fine partita ------------------------------------------------------------------

func _on_connection(status: String) -> void:
	if status == "reconnecting":
		_banner.visible = true
		_was_reconnecting = true
	elif status == "live" or status == "ended" or status == "connecting":
		_banner.visible = false
	if status == "live" and _was_reconnecting:
		_was_reconnecting = false
		if feed != null and not feed.is_replay:
			_load_backlog()
	if status == "ended" and feed != null:
		if _over_shown:
			if _over.reason_text() == "" and feed.end_reason != "":
				_over.set_reason(feed.end_reason)
		else:
			_show_over(null, feed.end_reason)


func _on_state(s: GameState) -> void:
	if s != null and s.game_id != _game_id:
		if _game_id != "":
			_last_winner = -1
			_menu.set_game_enabled(true)
		_game_id = s.game_id
	_refresh_menu()


func _refresh_menu() -> void:
	_menu.visible = feed != null and not feed.is_replay and feed.local_seat >= 0 and not _over_shown
	if not _menu.visible:
		_menu.close_all()


func _on_event(e: Dictionary) -> void:
	if e.get("type") == "GAME_OUTCOME" and e.has("playerIndex"):
		_last_winner = Card.to_int(e["playerIndex"], -1)
	elif e.get("type") == "GAME_STARTED":
		_last_winner = -1
		_menu.set_game_enabled(true)


func _on_game_over(info: Dictionary) -> void:
	_show_over(info, feed.end_reason if feed != null else "")


## `info` null: fine per errore, senza game_over (esito neutro "Game aborted").
func _show_over(info: Variant, reason: String) -> void:
	_over_shown = true
	_refresh_menu()
	var seat := feed.local_seat if feed != null else -1
	var players: Array = feed.state.players if feed != null and feed.state != null else []
	if _conceded_match:
		_over.show_result("lose", GameOverPanel.format_score(info if info is Dictionary else {}, seat, players.size()),
				tr("You conceded the match"))
	elif info == null:
		_over.show_result("aborted", "", reason)
	else:
		_over.show_result(GameOverPanel.outcome_for(info, seat, _last_winner, players.size(), players),
				GameOverPanel.format_score(info, seat, players.size()), reason)


# --- abbandono -----------------------------------------------------------------------------------

func _concede(method: String) -> void:
	if feed == null or not feed.has_method(method):
		return
	var ok: bool = feed.call(method)
	if not ok:
		_menu.show_notice(tr("Connecting, try again"))
		return
	_menu.show_notice("")
	_menu.set_game_enabled(false)
	if method == "concede_match":
		_conceded_match = true
		_menu.set_match_enabled(false)


# --- chat ----------------------------------------------------------------------------------------

func _load_backlog() -> void:
	if api == null or match_id == "":
		return
	# Come le rotte /lobbies: va alla cell del socket con il suo Bearer (dal vivo, Task 18:
	# sull'origine principale 421 CELL_MISDIRECTED).
	var path := "/api/matches/%s/backlog" % match_id.uri_encode()
	var origin := str(chat_socket.get("cell_origin")) if chat_socket != null else ""
	var bearer := str(chat_socket.get("cell_bearer")) if chat_socket != null else ""
	# Senza credenziali della cell niente richiesta: l'origine principale risponde 421.
	if origin in ["", "<null>"] or bearer in ["", "<null>"]:
		return
	var r: ApiResult = await api.request(HTTPClient.METHOD_GET, origin.trim_suffix("/") + path, null, bearer)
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
			_chat.show_notice(refusal_text(str(p.get("reason", ""))))
	elif type == "CHAT_MUTE":
		var m: Variant = p.get("mute")
		if m is Dictionary and not m.is_empty() and Card.to_int(m.get("remainingMs"), 1) > 0:
			_chat.show_notice(tr("Muted for this match"))
		else:
			_chat.show_notice("")


## Motivi noti di CHAT_REFUSED (dal bundle del sito); gli altri: testo generico.
static func refusal_text(reason: String) -> String:
	match reason:
		"quick_replies_only":
			return TranslationServer.translate("You can only send quick replies.")
		"quick_reply_too_soon":
			return TranslationServer.translate("Quick reply sent too soon. Wait a moment.")
		"quick_reply_repeat":
			return TranslationServer.translate("Quick reply already sent.")
		"spectator_muted":
			return TranslationServer.translate("Spectators can't chat in this game.")
		"unknown_quick_reply":
			return TranslationServer.translate("Unknown quick reply.")
	return TranslationServer.translate("Message not sent.")


func _send_chat(text: String) -> void:
	if chat_socket == null or not is_instance_valid(chat_socket) or match_id == "":
		return
	var ok: bool = chat_socket.send("CHAT", {"message": text, "matchId": match_id,
			"clientMessageId": _uuid()})
	if not ok:
		_chat.show_notice(tr("Chat unavailable."))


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


## Tiene la chat dentro la finestra: a sinistra almeno EDGE_MARGIN, in alto e in basso dentro.
func _fit_chat() -> void:
	if _chat == null or not _chat.is_inside_tree():
		return
	var vp := _chat.get_viewport_rect().size
	var p := _chat.position
	p.x = maxf(EDGE_MARGIN, minf(p.x, vp.x - _chat.size.x - EDGE_MARGIN))
	p.y = clampf(p.y, 0.0, maxf(0.0, vp.y - _chat.size.y))
	if p != _chat.position:
		_chat.position = p


func chat() -> GameChat:
	return _chat


## Slot in basso al centro per i comandi del replay.
func replay_anchor() -> Control:
	return _replay_anchor
