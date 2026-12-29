extends GutTest
## ReplayControls: comandi sul ReplayFeed, timeline, download, apertura da GameScreen.

const FIXTURE := "res://tests/fixtures/replay_pauper_1.esreplay"
const TMP := "user://test_replay_downloads"

class FakeCatalog:
	extends Node
	signal texture_ready(card_name: String, size: String)
	var ph: Texture2D = CardCatalog._make_tex(Color.RED, Color.WHITE)
	func texture(_n: String, _s: String = "normal") -> Texture2D:
		return ph
	func placeholder() -> Texture2D:
		return ph
	func card_back() -> Texture2D:
		return ph
	func info(_n: String) -> Dictionary:
		return {}
	func request(_names: Array) -> void:
		pass


class FakeApi:
	extends ApiClient
	var paths: Array = []
	var reply: ApiResult = null
	func request(_method: int, path: String, _body: Variant = null, _bearer: String = "") -> ApiResult:
		paths.append(path)
		return reply


var feed: ReplayFeed
var ctl: ReplayControls
var bytes: PackedByteArray


func before_each() -> void:
	bytes = FileAccess.get_file_as_bytes(FIXTURE)
	feed = ReplayFeed.new()
	add_child_autofree(feed)
	assert_true(feed.load_bytes(bytes))
	ctl = ReplayControls.new()
	ctl.download_dir = ProjectSettings.globalize_path(TMP)
	DirAccess.make_dir_recursive_absolute(TMP)
	add_child_autofree(ctl)
	ctl.bind(feed, bytes)


func after_each() -> void:
	var d := DirAccess.open(TMP)
	if d != null:
		for f in d.get_files():
			d.remove(f)
		DirAccess.remove_absolute(TMP)


func test_controls_drive_feed() -> void:
	assert_false(feed.is_playing())
	ctl.play_button().pressed.emit()
	assert_true(feed.is_playing())
	assert_eq(ctl.play_button().text, "⏸")
	ctl.play_button().pressed.emit()
	assert_false(feed.is_playing())
	assert_eq(ctl.play_button().text, "▶")
	var f0: int = feed.current_position()["frame_index"]
	ctl.forward_button().pressed.emit()
	var f1: int = feed.current_position()["frame_index"]
	assert_gt(f1, f0)
	ctl.back_button().pressed.emit()
	assert_lt(feed.current_position()["frame_index"], f1)
	# velocità: 1 -> 2 -> 4 -> 0,5 -> 1
	var seen: Array = []
	for _i in 4:
		ctl.speed_button().pressed.emit()
		seen.append(feed.speed)
	assert_eq(seen, [2.0, 4.0, 0.5, 1.0])
	assert_eq(ctl.speed_button().text, "1×")
	# tastiera
	var ev := InputEventKey.new()
	ev.keycode = KEY_SPACE
	ev.pressed = true
	assert_true(ctl.handle_key(ev))
	assert_true(feed.is_playing())
	ev.keycode = KEY_RIGHT
	assert_true(ctl.handle_key(ev))
	assert_false(feed.is_playing(), "un passo mette in pausa")
	ev.keycode = KEY_A
	assert_false(ctl.handle_key(ev))
	# titolo e punto di vista dall'header
	assert_eq(ctl.title_text(), "Replay · Player A vs Player B · Pauper")
	assert_eq(ctl.pov_text(), "From Player B's point of view")
	assert_string_contains(ctl.time_text(), " / ")


func test_timeline_marks_games() -> void:
	var tl := ctl.timeline_node()
	var entries := feed.timeline()
	assert_eq(tl.tick_count(), entries.size())
	var marks := tl.game_marks()
	assert_eq(marks.size(), 2)
	assert_eq(marks[0]["game"], 1)
	assert_eq(marks[1]["game"], 2)
	assert_lt(marks[0]["ratio"], marks[1]["ratio"])
	# click sul tick di un turno: va a quel turno
	var target: Dictionary = entries[entries.size() / 2]
	var got := ctl.seek_at_ratio(tl.ratio_of(target))
	assert_eq(got["game"], target["game"])
	assert_eq(got["turn"], target["turn"])
	var pos := feed.current_position()
	assert_eq(pos["game"], target["game"])
	assert_eq(pos["turn"], target["turn"])
	# via il mouse
	var tl_size := Vector2(800, 44)
	tl.size = tl_size
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(8.0, 20.0)
	tl._gui_input(click)
	assert_eq(feed.current_position()["frame_index"], entries[0]["frame_index"])


func test_prev_game_goes_to_game_start() -> void:
	var tl := feed.timeline()
	var g1 := tl.filter(func(e: Dictionary) -> bool: return e["game"] == 1)
	feed.seek(1, g1[g1.size() - 1]["turn"])
	ctl.first_button().pressed.emit()
	assert_eq(feed.current_position()["game"], 1)
	assert_eq(feed.current_position()["frame_index"], g1[0]["frame_index"])
	var g2 := tl.filter(func(e: Dictionary) -> bool: return e["game"] == 2)
	feed.seek(2, g2[0]["turn"])
	ctl.first_button().pressed.emit()
	assert_eq(feed.current_position()["game"], 1, "già all'inizio della gara 2: gara precedente")


func test_download_writes_file() -> void:
	var path := ctl.download()
	assert_ne(path, "")
	assert_true(path.begins_with(ProjectSettings.globalize_path(TMP)))
	assert_true(path.get_file().begins_with("endstep-replay-2026-12-27-Player_A-Player_B"))
	assert_true(path.ends_with(".esreplay"))
	assert_eq(FileAccess.get_file_as_bytes(path), bytes)
	assert_string_contains(ctl.notice_text(), "Saved to")


func test_download_does_not_overwrite() -> void:
	var p1 := ctl.download()
	var p2 := ctl.download()
	var p3 := ctl.download()
	assert_ne(p1, p2)
	assert_true(p2.ends_with("-2.esreplay"))
	assert_true(p3.ends_with("-3.esreplay"))
	assert_eq(FileAccess.get_file_as_bytes(p1), bytes)


func test_download_filename_is_safe() -> void:
	var n := ReplayControls.download_filename({"recordedAt": "2026-01-02T03:04:05Z",
			"players": [{"name": "../../etc/pa ss"}, {"name": "Ünï"}]})
	assert_eq(n, "endstep-replay-2026-01-02-______etc_pa_ss-_n_.esreplay")
	assert_false(n.contains("/"))
	var m := ReplayControls.download_filename({"recordedAt": "x", "players": []})
	assert_true(m.ends_with("-match.esreplay"))


func test_download_hidden_without_bytes() -> void:
	var c2 := ReplayControls.new()
	add_child_autofree(c2)
	c2.bind(feed)
	assert_false(c2.download_button().visible)
	assert_eq(c2.download(), "")


func test_replay_screen_over_panel_hides_on_seek_back() -> void:
	var cat := FakeCatalog.new()
	add_child_autofree(cat)
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.catalog = cat
	screen.download_dir = ProjectSettings.globalize_path(TMP)
	add_child_autofree(screen)
	var rf := ReplayFeed.new()
	assert_true(rf.load_bytes(bytes))
	screen.open_replay(rf, bytes)
	assert_not_null(screen.replay_controls())
	assert_eq(screen.replay_controls().get_parent(), screen.replay_anchor())
	rf.step(1 << 20)
	assert_true(rf.is_ended())
	assert_true(screen.game_over_panel().visible)
	rf.seek(1, rf.timeline()[2]["turn"])
	assert_false(screen.game_over_panel().visible, "tornando indietro il pannello sparisce")
	# e riappare risalendo alla fine
	rf.step(1 << 20)
	assert_true(screen.game_over_panel().visible)
	# Chiudi
	var closed := []
	screen.closed.connect(func(): closed.append(1))
	screen.replay_controls().close_requested.emit()
	assert_eq(closed.size(), 1)
	# la decisione non è attiva nei replay
	assert_false(screen.decision_controller().handle_key(_key(KEY_SPACE)))


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	return ev


func test_open_replay_id_fetches_file() -> void:
	var cat := FakeCatalog.new()
	add_child_autofree(cat)
	var api := FakeApi.new()
	add_child_autofree(api)
	var res := ApiResult.new()
	res.ok = true
	res.status = 200
	res.raw = bytes
	api.reply = res
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.catalog = cat
	screen.api = api
	add_child_autofree(screen)
	var ok: bool = await screen.open_replay_id("abc/1")
	assert_true(ok)
	assert_eq(api.paths, ["/api/replays/abc%2F1/file"])
	assert_not_null(screen.replay_controls())
	assert_true(screen.replay_controls().download_button().visible)
	# errore o file non valido
	api.reply = ApiResult.new()
	assert_false(await screen.open_replay_id("zzz"))
	res.raw = PackedByteArray([1, 2, 3])
	api.reply = res
	assert_false(await screen.open_replay_id("zzz"))


## La mano del giocatore in basso sta tutta sopra la barra dei comandi (nel gioco dal vivo è in
## parte sotto il bordo della finestra; nel replay la barra occuperebbe quel bordo).
func test_replay_controls_do_not_cover_hand() -> void:
	var cat := FakeCatalog.new()
	add_child_autofree(cat)
	for sz: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 900)]:
		var vp := SubViewport.new()
		vp.size = sz
		add_child_autofree(vp)
		var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
		screen.catalog = cat
		vp.add_child(screen)
		var rf := ReplayFeed.new()
		assert_true(rf.load_bytes(bytes))
		screen.open_replay(rf, bytes)
		while rf.current_position()["frame_index"] < 113:
			var before: int = rf.current_position()["frame_index"]
			rf.step(1)
			if rf.current_position()["frame_index"] == before:
				break
		await wait_process_frames(4)
		var bar := screen.replay_controls().bottom_bar().get_global_rect()
		var hand := (screen.table()._hands["bottom"] as HandFan).views()
		assert_gt(hand.size(), 0, "carte in mano %s" % sz)
		for v: CardView in hand:
			assert_false(bar.intersects(v.global_bounds()),
				"la barra non copre %s a %s: %s / %s" % [v.card.name, sz, bar, v.global_bounds()])
