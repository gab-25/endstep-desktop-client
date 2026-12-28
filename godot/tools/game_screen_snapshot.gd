extends SceneTree
## Uso: bash scripts/godot.sh -s tools/game_screen_snapshot.gd -- [--kind=over|lose|menu|confirm|chat|reconnect]
## GameScreen con uno stato sintetico (quello di decision_snapshot) e un feed finto. Salva
## user://screenshots/game_screen_<kind>.png. Serve un display, non --headless.

const Snap := preload("res://tools/decision_snapshot.gd")


class FeedStub:
	extends GameFeed
	func push(d: Dictionary) -> void:
		state = GameState.from_dict(d)
		prompt = state.pending_action
		state_changed.emit(state)
		prompt_changed.emit(prompt)


func _init() -> void:
	var kind := "over"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--kind="):
			kind = a.substr(7)
	await process_frame
	var feed := FeedStub.new()
	feed.local_seat = 1
	root.add_child(feed)
	var screen: GameScreen = load("res://scenes/game/game_screen.tscn").instantiate()
	screen.match_id = "m1"
	root.add_child(screen)
	screen.open_feed(feed)
	feed.push(Snap._state("priority"))
	await process_frame
	await process_frame
	match kind:
		"over":
			feed.game_over.emit({"matchScore": {"isMatchOver": true, "gamesPerMatch": 3, "player0Wins": 1, "player1Wins": 2}})
		"lose":
			feed.game_over.emit({"matchScore": {"isMatchOver": true, "gamesPerMatch": 3, "player0Wins": 2, "player1Wins": 1}})
		"menu":
			screen.menu().toggle_button().pressed.emit()
		"confirm":
			screen.menu().match_button().pressed.emit()
		"chat":
			screen.chat().set_open(true)
			screen.apply_backlog({"chat": [
				{"messageId": "a", "username": "Player A", "message": "Good luck, have fun", "userId": "0"},
				{"messageId": "b", "username": "Player B", "message": "You too, gl hf", "userId": "1"}]})
		"reconnect":
			feed.connection_changed.emit("reconnecting")
	for i in 10:
		await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/game_screen_%s.png" % kind
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)
