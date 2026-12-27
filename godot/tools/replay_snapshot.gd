extends SceneTree
## Uso: bash scripts/godot.sh -s tools/replay_snapshot.gd -- --frame=N
##        [--replay=res://tests/fixtures/replay_pauper_1.esreplay] [--wait=ms] [--log]
##        [--until-attack]   avanza fino al primo ATTACKERS_DECLARED con attaccanti e scatta
##                           `--wait` ms dopo (usa ~250) per catturare l'animazione a metà
## Carica il replay in un ReplayFeed, va al frame N (indice nel file), mostra il tavolo e salva
## user://screenshots/table_N.png. Serve un display, non --headless.

const DEFAULT_REPLAY := "res://tests/fixtures/replay_pauper_1.esreplay"


func _init() -> void:
	var frame := 0
	var replay := DEFAULT_REPLAY
	var open_log := false
	var until_attack := false
	var wait_ms := 4000
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--frame="):
			frame = a.substr(8).to_int()
		elif a.begins_with("--replay="):
			replay = a.substr(9)
		elif a.begins_with("--wait="):
			wait_ms = a.substr(7).to_int()
		elif a == "--until-attack":
			until_attack = true
		elif a == "--log":
			open_log = true
	await process_frame # gli autoload sono pronti solo dopo il primo frame
	var feed := ReplayFeed.new()
	root.add_child(feed)
	if not feed.load_file(replay):
		push_error("replay non valido: " + replay)
		quit(1)
		return
	var table: Table = load("res://scenes/game/table.tscn").instantiate()
	root.add_child(table)
	table.set_feed(feed)
	var attack_seen := [false]
	feed.event_received.connect(func(ev: Dictionary) -> void:
		if ev.get("type") == "ATTACKERS_DECLARED" and not (ev.get("attackerIds", []) as Array).is_empty():
			attack_seen[0] = true)
	if until_attack:
		frame = 1 << 30
	# Avanti un frame alla volta: il registro riceve gli eventi come dal vivo.
	while feed.current_position()["frame_index"] < frame and not attack_seen[0]:
		var before: int = feed.current_position()["frame_index"]
		feed.step(1)
		if feed.current_position()["frame_index"] == before:
			break
		if until_attack and not attack_seen[0]:
			table.event_animator().advance(10.0) # niente coda arretrata prima dell'attacco
	table.game_log().expanded = open_log
	# Tempo per i layout differiti e per le immagini dal catalogo (cache su disco o rete).
	var deadline := Time.get_ticks_msec() + wait_ms
	while Time.get_ticks_msec() < deadline:
		await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/table_%s.png" % ("attack" if until_attack else str(frame))
	var err := img.save_png(path)
	var pos := feed.current_position()
	print("frame %d (gara %d, turno %d)" % [pos["frame_index"], pos["game"], pos["turn"]])
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)
