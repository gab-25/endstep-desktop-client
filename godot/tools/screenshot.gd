extends SceneTree
## Uso: bash scripts/godot.sh -s tools/screenshot.gd -- --scene=res://scenes/login/login_screen.tscn
## Salva uno screenshot in user://screenshots/<nome>.png (serve un display, non --headless).


func _init() -> void:
	var scene_path := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			scene_path = a.substr(8)
	if scene_path == "":
		push_error("manca --scene=res://…")
		quit(1)
		return
	await process_frame # gli autoload sono pronti solo dopo il primo frame
	var packed: PackedScene = load(scene_path)
	if packed == null:
		push_error("scena non trovata: " + scene_path)
		quit(1)
		return
	root.add_child(packed.instantiate())
	await process_frame
	await process_frame
	await process_frame
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots")
	var path := "user://screenshots/%s.png" % scene_path.get_file().get_basename()
	var err := img.save_png(path)
	print("screenshot: ", ProjectSettings.globalize_path(path), " (", err, ")")
	quit(0 if err == OK else 1)
