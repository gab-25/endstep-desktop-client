class_name GameOverPanel
extends PanelContainer
## Fine partita: "Vittoria" / "Sconfitta" (o "Partita terminata" per lo spettatore), punteggio del
## match, eventuale motivo e il bottone "Torna alla home".

signal home_pressed()

const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const WIN := Color("#7ee06a")
const LOSE := Color("#ff6a5a")

var _title: Label
var _score: Label
var _reason: Label
var _home: Button


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#14100b")
	sb.border_color = GOLD
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(32)
	add_theme_stylebox_override("panel", sb)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.custom_minimum_size = Vector2(360, 0)
	add_child(box)
	_title = _label(44, GOLD_LIGHT)
	box.add_child(_title)
	_score = _label(28, INK)
	box.add_child(_score)
	_reason = _label(16, DIM)
	_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_reason)
	_home = Button.new()
	_home.text = tr("Return to Home")
	_home.custom_minimum_size = Vector2(0, 44)
	_home.pressed.connect(func() -> void: home_pressed.emit())
	box.add_child(_home)


func _label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


## `outcome`: "win", "lose" o "none". `score`: testo già formattato ("" se non c'è).
func show_result(outcome: String, score: String, reason: String) -> void:
	match outcome:
		"win":
			_title.text = tr("Victory")
			_title.add_theme_color_override("font_color", WIN)
		"lose":
			_title.text = tr("Defeat")
			_title.add_theme_color_override("font_color", LOSE)
		"aborted":
			_title.text = tr("Game aborted")
			_title.add_theme_color_override("font_color", LOSE)
		_:
			_title.text = tr("Game over")
			_title.add_theme_color_override("font_color", GOLD_LIGHT)
	_score.text = score
	_score.visible = score != ""
	_reason.text = reason
	_reason.visible = reason != ""
	visible = true


func set_reason(reason: String) -> void:
	_reason.text = reason
	_reason.visible = reason != ""


## Esito per il posto locale: dal campo `winner`/`winnerId`/... del payload se c'è; con 2 giocatori
## e posto 0 o 1 dal punteggio del match se non è in parità; altrimenti dall'ultimo GAME_OUTCOME
## (`last_winner`, -1 se nessuno). "none" per lo spettatore o se non si capisce.
static func outcome_for(info: Dictionary, local_seat: int, last_winner: int, player_count: int = 2,
		players: Array = []) -> String:
	if local_seat < 0:
		return "none"
	for k in ["winner", "winnerId", "winnerIndex", "winnerSeat"]:
		if info.has(k):
			var w := _seat_of(info[k], players)
			if w >= 0:
				return "win" if w == local_seat else "lose"
	var s: Variant = info.get("matchScore")
	if player_count <= 2 and local_seat <= 1 and s is Dictionary \
			and s.has("player0Wins") and s.has("player1Wins"):
		var a := Card.to_int(s["player0Wins"])
		var b := Card.to_int(s["player1Wins"])
		if a != b:
			return "win" if (a > b) == (local_seat == 0) else "lose"
	if last_winner >= 0:
		return "win" if last_winner == local_seat else "lose"
	return "none"


static func _seat_of(v: Variant, players: Array) -> int:
	var s := str(v)
	if s.is_valid_int():
		return int(s)
	for i in players.size():
		if players[i] != null and players[i].id == s:
			return i
	return -1


## "2–1" (le tue vittorie prima) con 2 giocatori. Con più giocatori solo le tue vittorie
## ("Wins: 2"), se il server le manda come `player<N>Wins`; altrimenti "". Lo spettatore di
## un 1 contro 1: giocatore 0 – giocatore 1.
static func format_score(info: Dictionary, local_seat: int, player_count: int = 2) -> String:
	var s: Variant = info.get("matchScore")
	if not (s is Dictionary):
		return ""
	if player_count > 2:
		var k := "player%dWins" % local_seat
		if local_seat < 0 or not s.has(k):
			return ""
		return TranslationServer.translate("Wins: %d") % Card.to_int(s[k])
	if not s.has("player0Wins") or not s.has("player1Wins"):
		return ""
	var a := Card.to_int(s["player0Wins"])
	var b := Card.to_int(s["player1Wins"])
	if local_seat == 1:
		return "%d–%d" % [b, a]
	return "%d–%d" % [a, b]


func title_text() -> String:
	return _title.text


func score_text() -> String:
	return _score.text if _score.visible else ""


func reason_text() -> String:
	return _reason.text if _reason.visible else ""


## Testo del pulsante di uscita ("Return to Limited" per una partita della run classificata).
func set_home_text(text: String) -> void:
	_home.text = text


func home_button() -> Button:
	return _home
