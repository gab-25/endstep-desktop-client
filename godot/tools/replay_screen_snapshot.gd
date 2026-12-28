extends SceneTree
## Uso: bash scripts/godot.sh -s tools/replay_screen_snapshot.gd -- [--replay=res://…] [--turn=N]
## Apre il replay nella schermata di partita (con i comandi del lettore) e salva
## user://screenshots/replay_screen.png. Serve un display, non --headless.


func _init() -> void:
	var replay := "res://tests/fixtures/replay_pauper_1.esreplay"
	var turn := 4
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--replay="):
			replay = a.substr(9)
		elif a.begins_with("--turn="):
			turn = a.substr(7).to_int()
	await process_frame
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	root.add_child(screen)
	await process_frame
	if not screen.open_replay_file(replay):
		push_error("replay non valido: " + replay)
		quit(1)
		return
	screen.replay_controls().download_dir = ProjectSettings.globalize_path("user://downloads")
	var f: ReplayFeed = screen.feed as ReplayFeed
	f.seek(1, turn)
	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/replay_screen.png"
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)
