extends GutTest

const HELP_TEXT := "Usi Discord? Imposta una password su endstep.cc e accedi qui."
const SETTINGS_LINK := "Apri le impostazioni dell'account"

var _opened: Array = []


func before_each() -> void:
	_opened = []


func _make() -> Control:
	var s: Control = load("res://scenes/login/login_screen.tscn").instantiate()
	s.open_url = func(u): _opened.append(u)
	add_child_autofree(s)
	return s


func _find_text(root: Node, text: String, type: String) -> Node:
	for n in root.find_children("*", type, true, false):
		if n.text == text:
			return n
	return null


func test_discord_help_link() -> void:
	var s := _make()
	assert_null(_find_text(s, "Accedi con Discord", "Button"), "il bottone Discord non esiste più")
	assert_not_null(_find_text(s, HELP_TEXT, "Label"), "etichetta di aiuto")
	var link := _find_text(s, SETTINGS_LINK, "LinkButton") as LinkButton
	assert_not_null(link, "link alle impostazioni")
	link.pressed.emit()
	assert_eq(_opened, ["https://endstep.cc/settings"])


func test_other_links_use_injected_opener() -> void:
	var s := _make()
	for t in ["Password dimenticata?", "Crea un account"]:
		var l := _find_text(s, t, "LinkButton") as LinkButton
		assert_not_null(l, t)
		l.pressed.emit()
	assert_eq(_opened, ["https://endstep.cc", "https://endstep.cc"])
	assert_not_null(_find_text(s, "oppure", "Label"))
	assert_not_null(_find_text(s, "Gioca come ospite", "Button"))
