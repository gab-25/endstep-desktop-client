class_name PlayScreen
extends Control
## Schermata Gioca: a sinistra le schede "Find a match",
## "Open a table" (`OpenTablePanel`), come il sito (Limited sta nella barra in alto);
## a destra il pannello "What's happening now" (`NowPanel`).
##
## Contratto con la Shell: `interest_lists()` dà gli elenchi di `Lobby` mostrati. Il pannello di
## destra conta tavoli, coda, partite e cose proprie su ogni scheda, quindi `lobbies`,
## `lobbiesMine`, `activeMatches` e `queue` (che serve anche a "Find a match") ci sono sempre;
## `spectatable` solo con la scheda Live aperta (il sito la legge solo mentre è aperta). A ogni
## cambio di scheda, a sinistra o a destra, emette `interest_changed` e la Shell ridichiara
## l'interesse. `preselect_deck(deck_id)` ("Play with this deck" dell'editor, Task 17) spunta il
## formato del deck con quel deck e apre "Find a match".
##
## Tavoli: `table_action` crea, entra o entra con un codice con un `TableService` nuovo (fuori
## dall'albero) e, a buon fine, lo passa a `Shell.open_table(id, service)`. Una sola azione alla
## volta per tutto il client (`table_busy`, condiviso tra le istanze di Gioca): un secondo clic
## non manda nulla, nemmeno rientrando in Gioca mentre la prima è in volo. Se Gioca si chiude
## prima della risposta, l'azione finisce da sola: un tavolo creato resta in Yours con "Return".

signal interest_changed()
## Un'azione sui tavoli è partita (true) o finita (false).
signal table_busy_changed(busy: bool)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const GREEN := Color("#7ee06a")
const RED := Color("#ff6a5a")
const DARK := Color("#1a1006")
const LINE := Color(1, 1, 1, 0.09)
const PANEL := Color(0.078, 0.059, 0.039, 0.72)
const CINZEL := preload("res://assets/fonts/Cinzel.ttf")
const INTER := preload("res://assets/fonts/Inter.ttf")
## `staleTime` predefinita del sito (`appDefault`, 30 s): l'elenco dei deck si rilegge solo se
## è più vecchio.
const DECKS_STALE_SECS := 30.0
const TABS := ["find", "open"]
const TAB_LABELS := {"find": "Find a match", "open": "Open a table"}

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `open_game` e `show_toast`.
var session: Node = null
var lobby: Node = null
var matchmaking: Node = null
var settings: Node = null
var decks: Node = null
var catalog: Node = null
var shell: Node = null
## Orologio in secondi epoch (come `Matchmaking`).
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()
## Partita contro il bot: `(deck: Dictionary) -> {match_id, error, resumed}`.
var start_bot: Callable = func(deck: Dictionary) -> Dictionary:
	var id: String = await BotMatch.start(deck)
	return {"match_id": id, "error": BotMatch.last_error, "resumed": BotMatch.resumed}
## Deck per "Play vs bot" quando l'elenco dei deck è vuoto: `() -> {decks: Array, created: bool}`,
## con i dizionari di `BotMatch.playable_decks`; `created` se è appena nato il deck di prova
## dell'ospite (l'unico caso in cui la partita parte senza una scelta dell'utente).
var practice_decks: Callable = func() -> Dictionary:
	var u: Variant = session.get("user") if session != null else null
	var guest := BotMatch.is_guest(u if u is Dictionary else {})
	var list: Array = await BotMatch.playable_decks(null, guest)
	return {"decks": list, "created": BotMatch.created_practice}

## `TableService` nuovo per ogni azione sui tavoli (i test ne iniettano uno finto).
var make_table_service: Callable = func() -> Node:
	var s := TableService.new()
	s.session = session
	return s

var _tab := "find"
var _tab_buttons: Dictionary = {}
var _pages: Dictionary = {}
var _find: FindMatchPanel
var _open: OpenTablePanel
var _now: NowPanel
## Servizio dell'azione sui tavoli in volo (fuori dall'albero), condiviso tra le istanze di Gioca.
static var _busy_service: Node = null
## Esito dell'ultima azione di questa istanza: [ok, servizio].


static func cinzel(weight: int = 700, spacing: int = 1) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = CINZEL
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	f.spacing_glyph = spacing
	return f


static func inter(weight: int = 600) -> FontVariation:
	var f := FontVariation.new()
	f.base_font = INTER
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	return f


## Numero con le migliaia separate da virgole, come `toLocaleString("en-US")` del sito.
static func thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## Casella di spunta disegnata (quella del tema quasi non si vede sul fondo scuro).
static func check_icon(on: bool) -> Texture2D:
	var n := 18
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var border := GOLD if on else DIM
	for i in n:
		for j in n:
			var edge := i < 2 or j < 2 or i >= n - 2 or j >= n - 2
			if on:
				img.set_pixel(i, j, GOLD)
			elif edge:
				img.set_pixel(i, j, border)
	if on:
		# Segno di spunta: due tratti spessi.
		for t in range(0, 40):
			var f := t / 39.0
			var p: Vector2
			if f < 0.35:
				p = Vector2(4, 9).lerp(Vector2(7.5, 12.5), f / 0.35)
			else:
				p = Vector2(7.5, 12.5).lerp(Vector2(14, 5), (f - 0.35) / 0.65)
			for dx: int in [-1, 0, 1]:
				for dy: int in [-1, 0, 1]:
					var x := int(roundf(p.x)) + dx
					var y := int(roundf(p.y)) + dy
					if absi(dx) + absi(dy) <= 1 and x >= 0 and y >= 0 and x < n and y < n:
						img.set_pixel(x, y, DARK)
	return ImageTexture.create_from_image(img)


static func panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 14
	sb.shadow_offset = Vector2(0, 6)
	return sb


func _ready() -> void:
	session = _autoload(session, "Session")
	lobby = _autoload(lobby, "Lobby")
	matchmaking = _autoload(matchmaking, "Matchmaking")
	settings = _autoload(settings, "Settings")
	decks = _autoload(decks, "Decks")
	catalog = _autoload(catalog, "CardCatalog")
	_build()
	if table_busy():
		_watch_busy()
	if decks != null and decks.has_method("load_list"):
		var age: float = decks.list_age() if decks.has_method("list_age") else INF
		if age > DECKS_STALE_SECS:
			decks.load_list()


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	margin.add_child(row)

	# Sinistra: schede.
	var left := PanelContainer.new()
	left.add_theme_stylebox_override("panel", panel_style())
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.25
	row.add_child(left)
	var lbox := VBoxContainer.new()
	lbox.add_theme_constant_override("separation", 0)
	left.add_child(lbox)
	lbox.add_child(_tab_bar())
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, 20 if side in ["left", "right"] else 18)
	lbox.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_find = FindMatchPanel.new(self)
	_find.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_find.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(_find)
	_pages["find"] = scroll
	var oscroll := ScrollContainer.new()
	oscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(oscroll)
	_open = OpenTablePanel.new(self)
	_open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_open.size_flags_vertical = Control.SIZE_EXPAND_FILL
	oscroll.add_child(_open)
	_pages["open"] = oscroll

	# Destra: "What's happening now".
	var right := PanelContainer.new()
	right.add_theme_stylebox_override("panel", panel_style())
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	row.add_child(right)
	_now = NowPanel.new(self)
	_now.tab_changed.connect(func(_id: String) -> void: interest_changed.emit())
	right.add_child(_now)
	_apply_tab()


func _tab_bar() -> Control:
	var bar := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = LINE
	sb.border_width_bottom = 1
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	bar.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	bar.add_child(row)
	for id in TABS:
		var b := Button.new()
		b.text = tr(TAB_LABELS[id])
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", inter(600))
		b.add_theme_font_size_override("font_size", 15)
		b.pressed.connect(show_tab.bind(id))
		_tab_buttons[id] = b
		row.add_child(b)
	return bar


func _tab_style(on: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.border_color = GOLD if on else Color(0, 0, 0, 0)
	sb.border_width_bottom = 2
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 11
	return sb


## Apre la scheda `id` ("find", "open").
func show_tab(id: String) -> void:
	if not (id in TABS) or id == _tab:
		return
	_tab = id
	_apply_tab()
	interest_changed.emit()


func current_tab() -> String:
	return _tab


func _apply_tab() -> void:
	for id in TABS:
		_pages[id].visible = id == _tab
		var b: Button = _tab_buttons[id]
		var on: bool = id == _tab
		for s in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(s, _tab_style(on))
		b.add_theme_color_override("font_color", GOLD2 if on else DIM)
		b.add_theme_color_override("font_hover_color", GOLD2 if on else INK)
		b.add_theme_color_override("font_pressed_color", GOLD2)


## Elenchi di `Lobby` mostrati (contratto della Shell).
func interest_lists() -> Array:
	var lists := ["lobbies", "lobbiesMine", "activeMatches", "activeDrafts", "queue"]
	if _now != null and _now.current_tab() == "live":
		lists.append("spectatable")
	return lists


func find_panel() -> FindMatchPanel:
	return _find


func open_panel() -> OpenTablePanel:
	return _open


func now_panel() -> NowPanel:
	return _now


func table_busy() -> bool:
	return is_instance_valid(_busy_service)


## Come `table_busy`, senza un'istanza (un'azione sui tavoli in volo in tutto il client).
static func table_busy_static() -> bool:
	return is_instance_valid(_busy_service)


## Azione sui tavoli con un `TableService` nuovo: `op` "create" (`arg` = tipo di
## `Formats.TABLE_KINDS`), "join" (`arg` = id del tavolo pubblico) o "code" (`arg` = codice o
## link d'invito). Il tavolo nuovo usa la config ricordata per il suo tipo (`TableMemory`).
## Riuscita: la Shell apre la lobby con il servizio. Restituisce "" oppure il
## messaggio d'errore da mostrare; "" senza fare nulla se un'altra azione è in volo.
func table_action(op: String, arg: String) -> String:
	return await run_table_action(self, op, arg)


## Attesa della fine di un'azione sui tavoli, indipendente dalla schermata che l'ha avviata.
class _TableWait extends RefCounted:
	signal done()
	var result: Array = []

	func finish(ok: bool, svc: Node) -> void:
		result = [ok, svc]
		done.emit()


## Azione sui tavoli ("create" con il tipo di tavolo, "join" con l'id, "code") per una schermata
## `host` che ha `shell`, `settings`, `make_table_service` (Gioca e Limited). Un'azione alla volta
## in tutto il client; a fine azione la lobby si apre solo se `host` è ancora la schermata della
## Shell e nessuna partita si è aperta nel frattempo. Restituisce l'errore ("" se riuscita).
static func run_table_action(host: Control, op: String, arg: String) -> String:
	if is_instance_valid(_busy_service) or arg == "":
		return ""
	var svc: Node = host.make_table_service.call()
	_busy_service = svc
	if host.has_signal("table_busy_changed"):
		host.table_busy_changed.emit(true)
	var fallback := host.tr("Failed to open table") if op == "create" else host.tr("Failed to join lobby")
	# Config ricordata per quel tipo di tavolo (`_w` del sito), dalla lobby dell'host.
	var cfg: Dictionary = TableMemory.config_for(arg, TableMemory.read(host.settings, arg)) if op == "create" else {}
	var wait := _TableWait.new()
	_run_table_action(svc, op, arg, cfg, wait.finish)
	if wait.result.is_empty():
		await wait.done
	var ok: bool = wait.result[0]
	var err := ""
	var t: Variant = svc.get("table") if is_instance_valid(svc) else null
	if ok and t is TableInfo and (t as TableInfo).id != "" and _can_open_table_for(host):
		host.shell.open_table((t as TableInfo).id, svc)
	else:
		if not ok:
			var e: Variant = svc.get("last_error") if is_instance_valid(svc) else null
			err = str(e) if e is String and e != "" else fallback
		# Riuscita ma non più apribile (partita aperta nel frattempo, altra schermata): il tavolo
		# resta sul server e compare in Yours con "Return"; il servizio non serve più.
		if is_instance_valid(svc) and svc.get_parent() == null:
			svc.free()
	if is_instance_valid(host) and host.has_signal("table_busy_changed"):
		host.table_busy_changed.emit(false)
	return err


## true se la lobby si può ancora aprire alla fine di un'azione sui tavoli: `host` è ancora la
## schermata della Shell e nessuna partita è stata aperta nel frattempo (Review Focus 1: la partita
## trovata o "Back" hanno la precedenza).
static func _can_open_table_for(host: Variant) -> bool:
	if not is_instance_valid(host) or host.shell == null or not host.is_inside_tree() or host.is_queued_for_deletion():
		return false
	var sh: Node = host.shell
	if sh.has_method("game_open") and sh.game_open():
		return false
	if sh.has_method("current_screen") and sh.current_screen() != host:
		return false
	return true


static func _run_table_action(svc: Node, op: String, arg: String, cfg: Dictionary, done: Callable) -> void:
	var ok := false
	match op:
		"create":
			ok = await svc.create(arg, "", true, cfg)
		"join":
			ok = await svc.join(arg)
		"code":
			ok = await svc.join_by_code(arg)
	if _busy_service == svc:
		_busy_service = null
	if done.is_valid():
		done.call(ok, svc)
	elif is_instance_valid(svc) and svc.get_parent() == null:
		svc.free()


## Rientrando in Gioca con un'azione di un'altra istanza in volo: i pannelli si aggiornano quando
## finisce.
func _watch_busy() -> void:
	while is_instance_valid(_busy_service):
		await get_tree().process_frame
		if not is_instance_valid(self) or not is_inside_tree():
			return
	table_busy_changed.emit(false)


## "Queue" di una riga di "In queue": le scelte di quel giocatore in "Find a match" (non entra in
## coda), con il toast del sito "Set to theirs: …" e "Undo".
func queue_for(row: Dictionary, summary: String) -> void:
	show_tab("find")
	var prev := _find.set_to_theirs(row)
	if prev.is_empty() or shell == null:
		return
	shell.show_toast(tr("Set to theirs: %s") % summary, tr("Undo"),
		_find.restore_selection.bind(prev))


## Bottone oro a pillola (azione principale).
static func gold_button(text: String, font_size: int = 14, pad := Vector2(20, 7)) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", cinzel(700, 1))
	b.add_theme_font_size_override("font_size", font_size)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, DARK)
	b.add_theme_color_override("font_disabled_color", Color(GOLD2, 0.5))
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = GOLD.lightened(0.12) if st == "hover" else GOLD
		sb.border_color = GOLD2
		sb.border_width_top = 1
		if st == "disabled":
			sb.bg_color = Color(GOLD, 0.14)
			sb.border_color = Color(GOLD, 0.45)
			sb.set_border_width_all(1)
		sb.set_corner_radius_all(999)
		sb.content_margin_left = pad.x
		sb.content_margin_right = pad.x
		sb.content_margin_top = pad.y
		sb.content_margin_bottom = pad.y
		b.add_theme_stylebox_override(st, sb)
	return b


## Bottone trasparente a pillola (azione secondaria).
static func ghost_button(text: String, font_size: int = 13, pad := Vector2(14, 5)) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", inter(600))
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", INK)
	b.add_theme_color_override("font_disabled_color", Color(INK, 0.45))
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.11 if st == "hover" else (0.03 if st == "disabled" else 0.07))
		sb.border_color = Color(1, 1, 1, 0.08 if st == "disabled" else 0.16)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(999)
		sb.content_margin_left = pad.x
		sb.content_margin_right = pad.x
		sb.content_margin_top = pad.y
		sb.content_margin_bottom = pad.y
		b.add_theme_stylebox_override(st, sb)
	return b


## "Play with this deck" (editor, Task 17): spunta il formato del deck con quel deck.
func preselect_deck(deck_id: String) -> void:
	show_tab("find")
	_find.preselect(deck_id)


func before_leave() -> void:
	_find.close_popups()
