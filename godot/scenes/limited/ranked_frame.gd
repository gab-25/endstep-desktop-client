class_name RankedFrame
extends PanelContainer
## Una cornice della pagina Limited: un prodotto in offerta, oppure la run aperta o il pod (con
## `product` quello della run). Didascalia, nome e tipo; pannello d'azione dello stato; tre
## tessere dei passi; pannello delle carte; piè di pagina con la regola e l'uscita. Testi del
## sito (`RankedDraftView`). Le azioni passano dall'autoload `RankedDraft` della schermata.

const NUMBERS := ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]

var screen: Node
var product: Dictionary = {}
## true per la cornice della run o del pod (stato da `ranked.kind`), false per un'offerta.
var is_run := false
## Il primo prodotto ha il pulsante dorato.
var lead := true

var _kind := "offer"
## Cosa fa il pulsante d'azione: "join", "sealed", "confirm" o un'azione della run.
var action_id := ""
var _hub: Dictionary = {}
var _caption: Label
var _name: Label
var _type: Label
var _big: Label
var _small: Label
var _action: Button
var _note: Label
var _extra: VBoxContainer
var _tiles_title: Label
var _tiles: HBoxContainer
var _cards_title: Label
var _cards_button: Button
var _footer: Label
var _leave: Button
var _leave_cost: Label
var _leave_dialog: ConfirmationDialog
var _secondary: Button
var _range: RatingRangePicker
var _range_run := ""
var _deadline := ""
var _cards_popup: PopupPanel
var _cards_search: LineEdit
var _cards_list: ItemList
var _cards: Array = []


func _init(owner_screen: Node = null, p: Dictionary = {}, run_frame: bool = false) -> void:
	screen = owner_screen
	product = p
	is_run = run_frame
	_build()


func _ranked() -> Node:
	return screen.ranked if screen != null else null


func _now() -> int:
	return screen.now_ms() if screen != null else int(Time.get_unix_time_from_system() * 1000.0)


## Numero da un campo del server: `def` se manca, è null o non è un numero.
static func num(v: Variant, def: float = 0.0) -> float:
	return float(v) if v is int or v is float else def


static func number_word(n: int) -> String:
	return NUMBERS[n] if n >= 0 and n < NUMBERS.size() else PlayScreen.thousands(n)


static func cap(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if s != "" else s


## "1:05", "12:30", "1:02:03" (come il sito).
static func clock_text(ms: int) -> String:
	var t: int = maxi(0, ms / 1000)
	var h := t / 3600
	var m := (t % 3600) / 60
	var s := t % 60
	if h > 0:
		return "%d:%02d:%02d" % [h, m, s]
	return "%d:%02d" % [m, s]


static func hours_text(h: int) -> String:
	if h >= 24 and h % 24 == 0:
		var d := h / 24
		return "%s %s" % [number_word(d), "day" if d == 1 else "days"]
	return "%s %s" % [number_word(h), "hour" if h == 1 else "hours"]


func _label(size: int, color: Color, wrap := true) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _build() -> void:
	add_theme_stylebox_override("panel", PlayScreen.panel_style())
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	add_child(row)
	var main := VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 10)
	row.add_child(main)
	_caption = _label(11, PlayScreen.GOLD, false)
	_caption.add_theme_font_override("font", PlayScreen.inter(700))
	main.add_child(_caption)
	_name = _label(24, PlayScreen.GOLD2, false)
	_name.add_theme_font_override("font", PlayScreen.cinzel(700))
	main.add_child(_name)
	_type = _label(12, PlayScreen.DIM, false)
	main.add_child(_type)
	_big = _label(16, PlayScreen.INK)
	_big.add_theme_font_override("font", PlayScreen.inter(700))
	main.add_child(_big)
	_small = _label(13, PlayScreen.DIM)
	main.add_child(_small)
	_extra = VBoxContainer.new()
	_extra.add_theme_constant_override("separation", 8)
	main.add_child(_extra)
	_range = RatingRangePicker.new()
	_range.visible = false
	_range.changed.connect(_on_range_changed)
	main.add_child(_range)
	var go := HBoxContainer.new()
	go.add_theme_constant_override("separation", 12)
	main.add_child(go)
	_action = PlayScreen.gold_button("", 15, Vector2(22, 8))
	_action.pressed.connect(_on_action)
	go.add_child(_action)
	_secondary = PlayScreen.ghost_button("", 13, Vector2(14, 5))
	_secondary.visible = false
	_secondary.pressed.connect(_on_secondary)
	go.add_child(_secondary)
	_note = _label(12, PlayScreen.DIM)
	_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	go.add_child(_note)
	_tiles_title = _label(12, PlayScreen.GOLD, false)
	_tiles_title.add_theme_font_override("font", PlayScreen.inter(700))
	main.add_child(_tiles_title)
	_tiles = HBoxContainer.new()
	_tiles.add_theme_constant_override("separation", 10)
	main.add_child(_tiles)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	main.add_child(foot)
	_footer = _label(12, PlayScreen.DIM)
	_footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(_footer)
	_leave_cost = _label(12, PlayScreen.DIM, false)
	_leave_cost.visible = false
	foot.add_child(_leave_cost)
	_leave = PlayScreen.ghost_button("", 12, Vector2(10, 4))
	_leave.visible = false
	_leave.pressed.connect(_on_leave)
	foot.add_child(_leave)
	_leave_dialog = ConfirmationDialog.new()
	_leave_dialog.title = tr("Leave this run?")
	_leave_dialog.ok_button_text = tr("Leave run")
	_leave_dialog.cancel_button_text = tr("Keep playing")
	_leave_dialog.confirmed.connect(func() -> void:
		var r := _ranked()
		if r != null:
			r.leave_run())
	add_child(_leave_dialog)
	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(220, 0)
	side.add_theme_constant_override("separation", 8)
	row.add_child(side)
	_cards_title = _label(12, PlayScreen.GOLD, false)
	_cards_title.add_theme_font_override("font", PlayScreen.inter(700))
	side.add_child(_cards_title)
	_cards_button = PlayScreen.ghost_button(tr("See the cards"), 12, Vector2(10, 4))
	_cards_button.pressed.connect(open_cards)
	side.add_child(_cards_button)
	_build_cards_popup()


func _build_cards_popup() -> void:
	_cards_popup = PopupPanel.new()
	_cards_popup.size = Vector2i(360, 480)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_cards_popup.add_child(box)
	_cards_search = LineEdit.new()
	_cards_search.placeholder_text = tr("Search")
	_cards_search.clear_button_enabled = true
	_cards_search.text_changed.connect(func(_t: String) -> void: _fill_cards())
	box.add_child(_cards_search)
	_cards_list = ItemList.new()
	_cards_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_cards_list.custom_minimum_size = Vector2(340, 420)
	box.add_child(_cards_list)
	add_child(_cards_popup)


# --- stato ---------------------------------------------------------------------------------------

func kind() -> String:
	return _kind


func run() -> Dictionary:
	var r: Variant = _hub.get("run")
	return r if r is Dictionary else {}


func _rules() -> Dictionary:
	var r: Variant = _hub.get("rules")
	return r if r is Dictionary else {}


func _rule(key: String, fallback: int) -> int:
	var v: Variant = _rules().get(key)
	return int(v) if v is float or v is int else fallback


func _mode() -> String:
	var r := run()
	if not r.is_empty():
		return str(r.get("mode", "pod_draft"))
	return str(product.get("mode", "pod_draft"))


func _ms_until(iso: Variant) -> Variant:
	if not iso is String or iso == "":
		return null
	return RankedCore.ms_until(iso, _now())


func render(hub: Dictionary) -> void:
	_hub = hub
	var ranked := _ranked()
	_kind = str(ranked.kind) if is_run and ranked != null else "offer"
	var busy: bool = ranked != null and ranked.busy
	var mode := _mode()
	_caption.text = (tr("Your run") if not run().is_empty() else tr("Ranked")) + " · " + (tr("Sealed") if mode == "sealed" else tr("Draft"))
	var rn := run()
	_name.text = str(rn.get("productName", "")) if not rn.is_empty() and str(rn.get("productName", "")) != "" else str(product.get("name", tr("Ranked")))
	_type.text = _kind_line()
	_type.visible = _type.text != ""
	for c in _extra.get_children():
		c.queue_free()
	_big.text = ""
	_small.text = ""
	_note.text = ""
	_action.visible = false
	_action.disabled = busy
	action_id = ""
	_leave.visible = false
	_leave_cost.visible = false
	_secondary.visible = false
	_secondary.disabled = busy
	_range.visible = false
	_deadline = ""
	_render_state(busy)
	_big.visible = _big.text != ""
	_small.visible = _small.text != ""
	_note.visible = _note.text != ""
	_render_tiles()
	_footer.text = _footer_line()
	_cards_title.text = tr("In this cube") if str(product.get("sourceKind", "cube")) == "cube" else tr("In this set")
	_cards_button.visible = not product.is_empty()


## Stato del pannello d'azione; `render_run_state` (Task 7) copre gli stati della run.
func _render_state(busy: bool) -> void:
	var rc: Dictionary = RankedCore.open_ready_check(_hub, _now())
	var confirmed_rc: Variant = _hub.get("readyCheck")
	match _kind:
		"offer":
			_render_offer(busy)
		"pod":
			if confirmed_rc is Dictionary and str(confirmed_rc.get("kind", "")) == "pod":
				_render_check(confirmed_rc, busy, true)
			else:
				_render_pod()
			_leave.text = tr("Leave the pod")
			_leave.visible = true
			_leave.disabled = busy
		_:
			render_run_state(busy, rc)


func _render_offer(busy: bool) -> void:
	var seats := _rule("podSeats", 8)
	_action.visible = true
	if str(product.get("mode", "")) == "pod_draft":
		var wait: Variant = _ms_until(_hub.get("podCooldownUntil"))
		if wait != null and int(wait) > 0:
			_big.text = tr("You can join a pod again in") + " " + clock_text(int(wait))
			_small.text = tr("You left a draft recently, so the pod queue is closed to you for a while.")
		else:
			var confirming := int(product.get("confirming", 0)) if product.get("confirming") != null else 0
			var queued := int(product.get("queued", 0)) if product.get("queued") != null else 0
			var waiting: int = maxi(0, queued - confirming)
			var starts := tr("starts when %s players have joined.") % number_word(seats)
			if confirming > 0:
				_big.text = "%s confirming a pod · %s waiting for the next" % [PlayScreen.thousands(confirming), PlayScreen.thousands(waiting)]
				_small.text = tr("The next draft") + " " + starts
			elif waiting >= seats:
				_big.text = "%s waiting for a pod" % PlayScreen.thousands(waiting)
				_small.text = tr("A pod forms as soon as %s of them are free to draft.") % number_word(seats)
			else:
				_big.text = "%s of %d waiting for a pod" % [PlayScreen.thousands(waiting), seats]
				_small.text = tr("The draft") + " " + starts
		_action.text = tr("Join the draft")
		action_id = "join"
		_action.tooltip_text = tr("Join the draft for %s") % str(product.get("name", ""))
		_action.disabled = busy or (wait != null and int(wait) > 0)
	else:
		var q := int(product.get("queued", 0)) if product.get("queued") != null else 0
		_big.text = "%s %s looking for a match" % [PlayScreen.thousands(q), "player" if q == 1 else "players"]
		_small.text = tr("Anyone with a %s run can be your opponent.") % str(product.get("name", ""))
		_action.text = tr("Start sealed")
		action_id = "sealed"
		_action.tooltip_text = tr("Start %s") % str(product.get("name", ""))
		_note.text = tr("Opens your packs and starts your run.")
	_set_gold(lead)


func _render_pod() -> void:
	var pod: Variant = _hub.get("pod")
	if not pod is Dictionary:
		return
	var seats := int(num(pod.get("seats"), _rule("podSeats", 8)))
	var waiting := int(pod.get("waiting", 0)) if pod.get("waiting") != null else 0
	var confirming := int(pod.get("confirming", 0)) if pod.get("confirming") != null else 0
	var taken: int = mini(maxi(1, maxi(0, waiting - confirming)), seats)
	var since: Variant = _ms_until(pod.get("queuedSince"))
	_big.text = tr("Waiting for the pod") + ("  " + clock_text(-int(since)) if since != null else "")
	var place: Variant = pod.get("place")
	var lead_text := ""
	if confirming > 0:
		lead_text = tr("A pod is confirming now; you’re in line for the next one. ") if place == null \
				else tr("A pod is confirming now; you’re %s in line for the next one. ") % _ordinal(int(place))
	elif place != null and int(place) > seats:
		lead_text = tr("You’re %s in line. ") % _ordinal(int(place))
	_small.text = lead_text + tr("%d of %d seats taken.") % [taken, seats] + " " \
			+ tr("When the pod fills you’ll get a notification anywhere on Endstep, and %d seconds to confirm.") % _rule("readyCheckSeconds", 60)
	_extra.add_child(_seat_bar(taken, seats))


static func _ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1: suffix = "st"
			2: suffix = "nd"
			3: suffix = "rd"
	return "%d%s" % [n, suffix]


func _seat_bar(taken: int, seats: int) -> Control:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	bar.tooltip_text = tr("%d of %d seats taken, one of them yours") % [taken, seats]
	for i in seats:
		var dot := Panel.new()
		dot.custom_minimum_size = Vector2(16, 16)
		var st := StyleBoxFlat.new()
		st.set_corner_radius_all(8)
		st.bg_color = PlayScreen.GOLD if i == 0 else (PlayScreen.GOLD.darkened(0.45) if i < taken else Color(1, 1, 1, 0.08))
		dot.add_theme_stylebox_override("panel", st)
		bar.add_child(dot)
	return bar


## Conferma (pod o partita) dentro la cornice: titolo con il conto alla rovescia, "I’m ready".
func _render_check(rc: Dictionary, busy: bool, gold: bool) -> void:
	var left: Variant = _ms_until(rc.get("expiresAt"))
	var pod := str(rc.get("kind", "")) == "pod"
	var line := tr("%d of %d confirmed. The draft starts when everyone has.") % [int(num(rc.get("confirmedCount"))), int(num(rc.get("seats"), _rule("podSeats", 8)))] if pod \
			else tr("The match starts when you both have. Your opponent is named when it starts.")
	_big.text = (tr("Your pod is ready") if pod else tr("Opponent found")) + ("  " + clock_text(int(left)) if left != null else "")
	var confirmed: bool = rc.get("confirmed", false) == true
	_small.text = (tr("You’re confirmed.") + " " + line) if confirmed else line
	if not confirmed:
		_action.visible = true
		_action.text = tr("I’m ready")
		action_id = "confirm"
		_action.disabled = busy or left == null or int(left) <= 0
		_note.text = tr("Anyone who doesn’t confirm in time loses their place.") if pod \
				else tr("If you don’t confirm in time, you stop looking. It costs nothing.")
	_set_gold(gold)


## Stati della run (drafting, building, ready, looking, playing, settling), come `Ge` del sito.
func render_run_state(busy: bool, rc: Dictionary) -> void:
	var r := run()
	if r.is_empty():
		return
	match _kind:
		"drafting":
			_big.text = tr("Drafting now")
			_small.text = tr("Your pod of %s is picking. Each pick has a %d-second clock.") % [number_word(_rule("podSeats", 8)), _rule("podPickSeconds", 75)]
			_set_action("draft", tr("Back to the draft"), busy)
			return
		"building":
			_big.text = tr("Build your deck")
			_small.text = tr("Take as long as you need. Your matches start once you submit it, and you can change it between matches.")
			_set_action("build", tr("Build your deck"), false)
			_show_leave(busy)
			return
	var lines := _record_lines(r)
	_big.text = lines[0]
	_small.text = lines[1]
	match _kind:
		"ready":
			_show_range(r)
			_set_action("find", tr("Find a match"), busy or not _range.valid())
			_note.text = _range_note(r)
			_show_leave(busy)
		"looking":
			if not rc.is_empty() and str(rc.get("kind", "")) == "match":
				_big.text = ""
				_small.text = ""
				_render_check(rc, busy, true)
			else:
				var since: Variant = _ms_until(r.get("queuedSince"))
				_big.text = tr("Looking for an opponent") + ("  " + clock_text(-int(since)) if since != null else "")
				_small.text = ""
			_secondary.text = tr("Stop looking")
			_secondary.visible = true
			_show_leave(busy)
		"playing":
			if r.get("pendingClose", false) == true:
				_small.text = (_small.text + "\n" if _small.text != "" else "") + tr("This run ends after this match.")
			var ranked := _ranked()
			var mid: String = ranked.live_match_id() if ranked != null and ranked.has_method("live_match_id") else ""
			if mid != "":
				_set_action("match", tr("Return to the match"), false)
			_show_leave(busy)


func _set_action(id: String, text: String, disabled: bool) -> void:
	action_id = id
	_action.text = text
	_action.visible = true
	_action.disabled = disabled
	_set_gold(true)


func _show_range(r: Dictionary) -> void:
	var rr: Variant = _rules().get("ratingRange")
	_range.setup(rr if rr is Dictionary else {})
	var rid := str(r.get("id", ""))
	if rid != _range_run:
		_range_run = rid
		var v: Variant = r.get("ratingRange")
		_range.select(int(v) if v is float or v is int else null)
	_range.visible = true


func _range_note(r: Dictionary) -> String:
	var v: Variant = _range.value()
	if v == null:
		var pname := str(r.get("productName", "")) if r.get("productName") != null else ""
		return tr("Anyone with a %s run open, closest rating first.") % (pname if pname != "" else tr("this product’s"))
	return tr("Only players within %d of your Limited rating. Fewer people, so it can take longer.") % int(v)


func _on_range_changed() -> void:
	if _kind != "ready":
		return
	var ranked := _ranked()
	_action.disabled = (ranked != null and ranked.busy) or not _range.valid()
	_note.text = _range_note(run())


## "Leave run" in `building` o `active` senza `pendingClose` (come il sito).
func _show_leave(busy: bool) -> void:
	var r := run()
	if r.get("pendingClose", false) == true or not str(r.get("status", "")) in ["building", "active"]:
		return
	_leave.text = tr("Leave run")
	_leave.visible = true
	_leave.disabled = busy
	if _hub.get("leaveCostUndecided", false) != true:
		_leave_cost.text = RankedCore.leave_text(r)
		_leave_cost.visible = true


## Due righe del riepilogo della run (`Fe` del sito).
func _record_lines(r: Dictionary) -> Array:
	var rec: Dictionary = RankedCore.record(r)
	var played := int(rec["won"]) + int(rec["lost"]) + int(rec["drawn"])
	var live: Dictionary = RankedCore.live_slot(r)
	var total := int(r.get("slotsTotal", 0)) if r.get("slotsTotal") != null else 0
	if _kind == "settling":
		return [tr("Run complete."), tr("Your Limited rating is being updated.")]
	if _kind == "playing":
		var opp := ""
		if not live.is_empty():
			var s: Dictionary = _slot_list(r)[int(live["index"])]
			opp = str(s.get("opponentName", "")) if s.get("opponentName") != null else ""
		return ["Match %d is on." % (played + 1), ("Against %s." % opp) if opp != "" else ""]
	var left: int = maxi(0, total - played - (0 if live.is_empty() else 1))
	var first := tr("No matches played yet.") if played == 0 else "%s %s played." % [cap(number_word(played)), "match" if played == 1 else "matches"]
	var second := "%s left to play." % cap(number_word(left)) if left > 0 else ""
	return [first, second]


static func _slot_list(r: Dictionary) -> Array:
	var s: Variant = r.get("slots")
	return s if s is Array else []


func _set_gold(gold: bool) -> void:
	_action.modulate = Color.WHITE if gold else Color(0.85, 0.85, 0.85)


func _kind_line() -> String:
	if product.is_empty():
		return ""
	var t := ""
	if str(product.get("sourceKind", "")) == "cube":
		t = "Cube · %s cards" % PlayScreen.thousands(int(num(product.get("cardCount"))))
	else:
		var ref := str(product.get("sourceRef", "")) if product.get("sourceRef") != null else ""
		t = "Set" + (" · " + ref if ref != "" else "")
	var ends: Variant = product.get("endsAt")
	if ends is String and ends != "":
		var d := _month_day(ends)
		if d != "":
			t += " · Open until " + d
	return t


static func _month_day(iso: String) -> String:
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var parts := iso.substr(0, 10).split("-")
	if parts.size() != 3:
		return ""
	var m := int(parts[1])
	if m < 1 or m > 12:
		return ""
	return "%s %d" % [MONTHS[m - 1], int(parts[2])]


func _footer_line() -> String:
	match _kind:
		"offer":
			if _hub.get("leaveCostUndecided", false) == true:
				return tr("Your Limited rating moves once, when the run ends.")
			return tr("Your Limited rating moves once, when the run ends. Leaving a run early can cost rating.")
		"pod":
			return tr("Leaving the pod is free. Once the draft starts, quitting it ends the run and can hold you out of the pod queue for a while.")
	return run_footer_line()


## Piè di pagina degli stati della run (`Le` del sito).
func run_footer_line() -> String:
	match _kind:
		"drafting":
			return tr("Quitting the draft ends the run, prices its matches like leaving, and can hold you out of the pod queue for a while.")
		"playing":
			return tr("A match in progress always finishes, even past the deadline or if you leave the run.")
		"settling":
			return tr("When the rating is in, this run moves to Recent runs and you can start another.")
	var when := _date_time(str(run().get("effectiveDeadlineAt", "")))
	if when == "":
		return tr("Matches not played by the deadline cost the same as leaving.")
	_deadline = tr("Play your matches by ") + when
	var rest := ". " + tr("Matches not played by then cost the same as leaving.")
	var ext := _rule("deadlineExtensionHours", 0)
	if _kind == "looking" and ext > 0:
		rest = ". " + tr("While you are looking or playing, that can stretch by up to %s.") % hours_text(ext)
	return _deadline + rest


## "Fri, Jan 8, 12:00" nell'ora locale (`Ee` del sito).
static func _date_time(iso: String) -> String:
	if iso == "":
		return ""
	var unix := Time.get_unix_time_from_datetime_string(iso.substr(0, 19))
	if unix == 0 and not iso.begins_with("1970"):
		return ""
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var d := Time.get_datetime_dict_from_unix_time(unix + bias)
	const DAYS := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%s, %s %d, %02d:%02d" % [DAYS[int(d["weekday"])], MONTHS[int(d["month"]) - 1], int(d["day"]), int(d["hour"]), int(d["minute"])]


# --- tessere -------------------------------------------------------------------------------------

func tiles_title() -> String:
	return _tiles_title.text


func _tile_steps() -> Array:
	var seats := _rule("podSeats", 8)
	var games := _rule("gamesPerMatch", 3)
	var hours := _rule("runDeadlineHours", 168)
	var slots := int(_hub.get("slotsPerRun", 3)) if _hub.get("slotsPerRun") != null else 3
	var mode := _mode()
	var first: Array
	if mode == "pod_draft":
		first = [tr("Draft"), tr("A pod of %s") % number_word(seats), tr("Every seat is a player")]
	else:
		var sub := ""
		if not product.is_empty():
			sub = "%s packs of %d" % [cap(number_word(int(num(product.get("packsPerPlayer"))))), int(num(product.get("cardsPerPack")))]
		first = [tr("Open"), tr("Your sealed pool"), sub]
	var build := [tr("Build"), tr("Your deck"), tr("After the draft, at your own pace") if mode == "pod_draft" else tr("At your own pace")]
	var play := [tr("Play"), "%s %s" % [cap(number_word(slots)), "match" if slots == 1 else "matches"],
			"Best of %s, within %s" % [number_word(games), hours_text(hours)]]
	return [first, build, play]


## Tessere della run (`Me`/`Pe` del sito).
func run_tiles() -> Array:
	var r := run()
	var mode := _mode()
	var total := int(r.get("slotsTotal", _hub.get("slotsPerRun", 3))) if r.get("slotsTotal", _hub.get("slotsPerRun")) != null else 3
	var games := _rule("gamesPerMatch", 3)
	var play_later := [tr("Play"), "%s %s" % [cap(number_word(total)), "match" if total == 1 else "matches"],
			"Best of %s, within %s" % [number_word(games), hours_text(_rule("runDeadlineHours", 168))]]
	match _kind:
		"drafting":
			return [[tr("Draft"), tr("In progress"), tr("At your pod’s table")],
					[tr("Build"), tr("Your deck"), tr("After the draft, at your own pace") if mode == "pod_draft" else tr("At your own pace")], play_later]
		"building":
			var by := _month_day_weekday(str(r.get("effectiveDeadlineAt", "")))
			if by != "":
				play_later[2] = "By " + by
			return [[tr("Draft") if mode == "pod_draft" else tr("Open"), tr("Done"), ""],
					[tr("Build"), tr("Build your deck"), tr("From your pool, no time limit")], play_later]
	var slots := _slot_list(r)
	var rc: Variant = _hub.get("readyCheck")
	var next := -1
	if _kind in ["ready", "looking"]:
		for i in total:
			var st := str(slots[i].get("state", "")) if i < slots.size() and slots[i] is Dictionary else ""
			if st != "played" and st != "matched":
				next = i
				break
	var out: Array = []
	for i in total:
		var s: Dictionary = slots[i] if i < slots.size() and slots[i] is Dictionary else {}
		var label := "Match %d" % (i + 1)
		var opp := str(s.get("opponentName", "")) if s.get("opponentName") != null else ""
		var against := ("against " + opp) if opp != "" else ""
		match str(s.get("state", "")):
			"played":
				out.append([label, {"win": tr("Won"), "loss": tr("Lost"), "draw": tr("Draw")}.get(str(s.get("result", "")), tr("Played")), against])
			"matched":
				out.append([label, tr("Live"), against])
			_:
				if i == next and _kind == "looking":
					if rc is Dictionary and str(rc.get("kind", "")) == "match":
						out.append([label, tr("Opponent found"), tr("Confirm to start")])
					else:
						var rr: Variant = r.get("ratingRange")
						out.append([label, tr("Looking"), tr("Closest rating first, then wider") if rr == null else "Within ±%d of your rating" % int(rr)])
				elif i == next:
					out.append([label, tr("Up next"), tr("Starts when you find a match")])
				else:
					out.append([label, tr("Not played"), ("After match %d" % i) if i > 0 else ""])
	return out


static func _month_day_weekday(iso: String) -> String:
	var full := _date_time(iso)
	return full.substr(0, full.rfind(",")) if full != "" else ""


func _render_tiles() -> void:
	for c in _tiles.get_children():
		c.queue_free()
	var steps: Array
	match _kind:
		"offer":
			_tiles_title.text = tr("How a run works")
			steps = _tile_steps()
		"pod":
			_tiles_title.text = tr("What happens next")
			steps = _tile_steps()
		"drafting", "building":
			_tiles_title.text = tr("Your run")
			steps = run_tiles()
		_:
			_tiles_title.text = tr("Your matches")
			steps = run_tiles()
	_tile_data = steps
	for s in steps:
		var box := PanelContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var st := StyleBoxFlat.new()
		st.bg_color = Color(1, 1, 1, 0.04)
		st.set_corner_radius_all(6)
		st.content_margin_left = 10
		st.content_margin_right = 10
		st.content_margin_top = 8
		st.content_margin_bottom = 8
		box.add_theme_stylebox_override("panel", st)
		var v := VBoxContainer.new()
		box.add_child(v)
		for i in (s as Array).size():
			var l := _label([11, 14, 12, 11][mini(i, 3)], [PlayScreen.GOLD, PlayScreen.INK, PlayScreen.DIM, PlayScreen.GREEN][mini(i, 3)])
			l.text = str(s[i])
			l.visible = l.text != ""
			v.add_child(l)
		_tiles.add_child(box)


var _tile_data: Array = []


func tile_texts() -> Array:
	var out: Array = []
	for s in _tile_data:
		for t in s:
			if str(t) != "":
				out.append(str(t))
	return out


# --- carte ---------------------------------------------------------------------------------------

func cards_title() -> String:
	return _cards_title.text


## Apre l'elenco delle carte del prodotto (lette una volta dal servizio).
func open_cards() -> void:
	var ranked := _ranked()
	if ranked == null or product.is_empty():
		return
	var d: Dictionary = await ranked.product_cards(str(product.get("id", "")))
	_cards = []
	for c in d.get("cards", []):
		if c is Dictionary:
			_cards.append(str(c.get("name", "")))
	_cards.sort()
	_cards_popup.title = str(d.get("name", product.get("name", "")))
	_fill_cards()
	if is_inside_tree():
		_cards_popup.popup_centered()


func _fill_cards() -> void:
	_cards_list.clear()
	var q := _cards_search.text.strip_edges().to_lower()
	for n in _cards:
		if q == "" or str(n).to_lower().contains(q):
			_cards_list.add_item(str(n))


func card_list() -> Array:
	var out: Array = []
	for i in _cards_list.item_count:
		out.append(_cards_list.get_item_text(i))
	return out


func card_search() -> LineEdit:
	return _cards_search


# --- azioni --------------------------------------------------------------------------------------

func _on_action() -> void:
	var ranked := _ranked()
	if ranked == null:
		return
	match action_id:
		"join":
			ranked.join_pod(str(product.get("id", "")))
		"sealed":
			ranked.start_sealed(str(product.get("id", "")))
		"confirm":
			ranked.confirm()
		_:
			on_run_action(action_id)


## Azioni della run: riprende il draft, apre la costruzione, torna alla partita, cerca.
func on_run_action(id: String) -> void:
	var sh: Node = screen.shell if screen != null else null
	var ranked := _ranked()
	match id:
		"draft":
			if sh != null and sh.has_method("open_run_draft"):
				sh.open_run_draft(str(run().get("podLobbyId", "")))
			elif sh != null:
				sh.open_draft()
		"build":
			if sh != null:
				sh.open_build({"source": "run"})
		"match":
			if sh != null and ranked != null:
				sh.open_game(ranked.live_match_id())
		"find":
			if ranked != null and _range.valid():
				ranked.find_match(_range.value())


func _on_secondary() -> void:
	var ranked := _ranked()
	if ranked != null and _kind == "looking":
		ranked.stop_looking()


func _on_leave() -> void:
	var ranked := _ranked()
	if ranked != null and _kind == "pod":
		ranked.leave_pod()
	else:
		on_run_leave()


## "Leave run": dialogo con il costo (`Leave this run?`).
func on_run_leave() -> void:
	var lines: Array = []
	if _kind == "playing":
		lines.append(tr("Your run ends when the match in progress finishes."))
	if _hub.get("leaveCostUndecided", false) == true:
		lines.append(tr("How leaving is rated has not been decided yet."))
	else:
		lines.append(RankedCore.leave_text(run()))
	_leave_dialog.dialog_text = "\n\n".join(lines)
	if is_inside_tree():
		_leave_dialog.popup_centered()


# --- accesso per i test --------------------------------------------------------------------------

func caption_text() -> String:
	return _caption.text


func name_text() -> String:
	return _name.text


func kind_text() -> String:
	return _type.text


func action_button() -> Button:
	return _action


func action_text() -> String:
	return _action.text if _action.visible else ""


func status_text() -> String:
	return (_big.text + "\n" + _small.text).strip_edges()


func note_text() -> String:
	return _note.text


func footer_text() -> String:
	return _footer.text


func leave_button() -> Button:
	return _leave


func secondary_button() -> Button:
	return _secondary


func range_picker() -> RatingRangePicker:
	return _range


func leave_text() -> String:
	return _leave_cost.text if _leave_cost.visible else ""


func leave_dialog() -> ConfirmationDialog:
	return _leave_dialog


func deadline_text() -> String:
	return _deadline
