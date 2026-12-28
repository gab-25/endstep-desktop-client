extends GutTest
## Mano come su Arena (mockup `mockup-carte-mano-anim-a7.html`): ventaglio su un arco da -12° a
## +12°, carte di circa 150 px a 1600×900 in parte sotto il bordo, carta sollevata al passaggio
## del mouse con le vicine scostate e le altre scurite.

## Il controllo della mano sul tavolo a 1600×900 (Table: da 0,27 a 0,73 in larghezza, da 0,72 al
## fondo in altezza).
const AREA := Vector2(736, 252)


func _h(w: float) -> float:
	return w * CardView.DEFAULT_SIZE.y / CardView.DEFAULT_SIZE.x


func test_seven_cards_fan_like_the_mockup() -> void:
	var s := HandFan.fan_slots(7, AREA)
	assert_eq(s.size(), 7)
	var w: float = s[3]["width"]
	assert_almost_eq(w, 150.0, 1.0, "carte larghe circa 150 px")
	var rots: Array = s.map(func(x: Dictionary) -> float: return x["rot"])
	assert_eq(rots, [-12.0, -8.0, -4.0, 0.0, 4.0, 8.0, 12.0], "da -12° a +12°, 4° per carta")
	assert_almost_eq((s[3]["center"] as Vector2).x, AREA.x / 2.0, 0.01, "la carta centrale al centro")
	# Parte sotto il bordo: 70 px della carta centrale.
	assert_almost_eq((s[3]["center"] as Vector2).y + _h(w) / 2.0, AREA.y + 70.0, 1.0)
	# Sull'arco: le carte ai lati più in basso (14 px a 12° più la rotazione attorno all'origine
	# sotto la carta, circa 4 px).
	for i in 3:
		assert_gt((s[i]["center"] as Vector2).y, (s[i + 1]["center"] as Vector2).y)
		assert_almost_eq((s[i]["center"] as Vector2).y, (s[6 - i]["center"] as Vector2).y, 0.01, "simmetrico")
	assert_almost_eq((s[0]["center"] as Vector2).y - (s[3]["center"] as Vector2).y, 18.0, 1.5)
	# Passo di 70 px tra le carte (più lo spostamento della rotazione attorno all'origine).
	var dx := (s[4]["center"] as Vector2).x - (s[3]["center"] as Vector2).x
	assert_almost_eq(dx, 70.0 + 0.9 * _h(w) * sin(deg_to_rad(4.0)), 0.5)
	for x in s:
		assert_false(x["dim"], "nessuna carta scurita senza mouse")


func test_hover_lifts_straightens_and_pushes_neighbours() -> void:
	var rest := HandFan.fan_slots(7, AREA)
	var hov := HandFan.fan_slots(7, AREA, 3)
	var w: float = rest[3]["width"]
	assert_eq(hov[3]["rot"], 0.0, "si raddrizza")
	assert_almost_eq(float(hov[3]["width"]), w * 1.42, 0.01, "×1,42")
	# Sale di 118 px più l'ingrandimento attorno all'origine (50% 140%).
	var rise := (rest[3]["center"] as Vector2).y - (hov[3]["center"] as Vector2).y
	assert_almost_eq(rise, 118.0 + 0.9 * _h(w) * 0.42, 1.0)
	assert_false(hov[3]["dim"])
	for i in 7:
		if i == 3:
			continue
		var shift := (hov[i]["center"] as Vector2).x - (rest[i]["center"] as Vector2).x
		assert_almost_eq(shift, -26.0 if i < 3 else 26.0, 0.5, "le vicine si scostano di 26 px (%d)" % i)
		assert_true(hov[i]["dim"], "le altre si scuriscono")
		assert_eq(hov[i]["rot"], rest[i]["rot"])


func test_angles_and_spacing_adapt_to_hand_size() -> void:
	var three := HandFan.fan_slots(3, AREA)
	assert_eq(three[0]["rot"], -4.0, "poche carte: 4° per carta")
	var many := HandFan.fan_slots(13, AREA)
	assert_eq(many[0]["rot"], -12.0, "molte carte: sempre al massimo ±12°")
	assert_eq(many[12]["rot"], 12.0)
	var w: float = many[0]["width"]
	# La carta più a destra, ruotata di 12°, resta dentro il controllo.
	var r := deg_to_rad(12.0)
	var right := (many[12]["center"] as Vector2).x + w / 2.0 * cos(r) + _h(w) / 2.0 * sin(r)
	assert_lte(right, AREA.x + 0.5, "il ventaglio sta nella mano")
	assert_eq(HandFan.fan_slots(1, AREA)[0]["rot"], 0.0)
	assert_eq(HandFan.fan_slots(0, AREA), [])
	assert_gt(w, 140.0, "le carte non si rimpiccioliscono, si avvicinano")


func test_scales_with_the_window() -> void:
	var big := HandFan.fan_slots(7, AREA * 2.0)
	assert_almost_eq(float(big[3]["width"]), 300.0, 2.0)
	var hov := HandFan.fan_slots(7, AREA * 2.0, 3)
	var shift := (hov[4]["center"] as Vector2).x - (big[4]["center"] as Vector2).x
	assert_almost_eq(shift, 52.0, 1.0, "anche lo scostamento scala")


# --- nodo -------------------------------------------------------------------------------------

func _fan(n: int) -> Array:
	var fan := HandFan.new()
	fan.size = AREA
	add_child_autofree(fan)
	var views: Array = []
	for i in n:
		var v: CardView = load("res://scenes/game/card_view.tscn").instantiate()
		v.catalog = null
		views.append(v)
		v.bind(Card.from_dict({"id": i + 1, "name": "Card %d" % i, "types": ["Creature"]}))
	fan.set_cards(views)
	return [fan, views]


func test_hovered_card_on_top_others_dimmed_and_restored() -> void:
	var r := _fan(5)
	var fan: HandFan = r[0]
	var views: Array = r[1]
	var v: CardView = views[2]
	v.hovered.emit(3, true)
	assert_eq(fan.hovered_card(), v)
	assert_eq(v.get_index(), fan.get_child_count() - 1, "la carta sollevata vince il mouse sulle vicine")
	assert_eq(v.z_index, 20)
	for i in 5:
		assert_eq((views[i] as CardView).dimmed, i != 2)
	await wait_physics_frames(20)
	assert_almost_eq(v.rotation_degrees, 0.0, 0.01)
	assert_almost_eq(v.scale.x, float(fan._base[v]["scale"]) * HandFan.HOVER_SCALE, 0.001)
	v.hovered.emit(3, false)
	await get_tree().process_frame
	assert_null(fan.hovered_card())
	assert_eq(v.get_index(), 2, "torna al suo posto nel ventaglio")
	for x: CardView in views:
		assert_false(x.dimmed)
		assert_false(x.hit_extra.has_area())


func test_lifted_card_keeps_the_mouse_over_its_old_slot() -> void:
	var r := _fan(5)
	var fan: HandFan = r[0]
	var v: CardView = r[1][2]
	v.hovered.emit(3, true)
	await wait_physics_frames(20)
	assert_true(v.hit_extra.has_area())
	# Un punto in basso, dove c'era la carta a riposo: sotto la carta sollevata.
	var p := Vector2(AREA.x / 2.0, AREA.y - 10.0)
	var local := v.get_global_transform().affine_inverse() * (fan.get_global_transform() * p)
	assert_false(Rect2(Vector2.ZERO, v.size).has_point(local), "fuori dal rettangolo sollevato")
	assert_true(v._has_point(local), "ma conta ancora come sopra la carta")


func test_hand_cards_reset_when_they_leave_the_hand() -> void:
	var r := _fan(3)
	var fan: HandFan = r[0]
	var views: Array = r[1]
	(views[0] as CardView).hovered.emit(1, true)
	fan.set_cards([views[1], views[2]])
	var gone: CardView = views[0]
	assert_false(gone.dimmed)
	assert_eq(gone.z_index, 0)
	assert_false(gone.hit_extra.has_area())
	assert_null(fan.hovered_card())
	gone.free()


func test_limited_half_width_keeps_fan_and_shifted_neighbours_inside() -> void:
	var half := 260.0
	var rest := HandFan.fan_slots(8, AREA, -1, half)
	var w: float = rest[0]["width"]
	var r := deg_to_rad(absf(float(rest[7]["rot"])))
	var reach := w / 2.0 * cos(r) + _h(w) / 2.0 * sin(r)
	assert_lte((rest[7]["center"] as Vector2).x + reach, AREA.x / 2.0 + half + 0.5, "a riposo")
	var hov := HandFan.fan_slots(8, AREA, 3, half)
	assert_lte((hov[7]["center"] as Vector2).x + reach, AREA.x / 2.0 + half + 0.5, "con le vicine scostate")
	assert_eq(float(rest[0]["width"]), float(HandFan.fan_slots(8, AREA)[0]["width"]), "carte della stessa misura")
