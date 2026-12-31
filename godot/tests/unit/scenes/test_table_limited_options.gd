extends GutTest
## Opzioni del tavolo Limited (draft e sealed): righe, fonte dei pacchetti, impostazioni
## personalizzate, sola lettura per chi non è host.

const FIX := "res://tests/fixtures/draft/"

var opts: TableOptions
var changes: Array = []


func before_each() -> void:
	changes = []
	opts = TableOptions.new()
	add_child_autofree(opts)
	opts.change_requested.connect(func(c: Dictionary) -> void: changes.append(c))


func _fx(name: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(FIX + name + ".json"))


func _table(config: Dictionary) -> TableInfo:
	return TableInfo.from_dict({"id": "L1", "status": "waiting", "host_user_id": "h", "seats": [], "config": config})


func _draft_config() -> Dictionary:
	return _fx("lobby_draft_set")["response"]["config"]


func test_righe_draft() -> void:
	opts.set_table(_table(_draft_config()), true)
	var keys := opts.row_keys()
	for k in ["packs_from", "packs", "pick_timer", "pick_undo", "players"]:
		assert_has(keys, k)
	assert_does_not_have(keys, "format")
	assert_does_not_have(keys, "match")
	assert_true(opts.control("game") is Label, "il gioco Limited si cambia solo da \"Change game\"")


func test_righe_sealed() -> void:
	opts.set_table(_table({"format": "sealed", "formatId": "casual", "podSize": 8}), true)
	var keys := opts.row_keys()
	assert_has(keys, "packs_from")
	assert_has(keys, "players")
	for k in ["packs", "pick_timer", "pick_undo", "match"]:
		assert_does_not_have(keys, k)


func test_set_un_codice() -> void:
	opts.set_table(_table({"format": "booster", "formatId": "casual", "podSize": 8, "packsPerPlayer": 3}), true)
	opts.editions = LimitedCore.editions(_fx("draft_editions"))
	opts.open_pack_source()
	var picker := opts.pack_source_picker()
	assert_not_null(picker)
	picker.choose_set(["TRK"])
	assert_eq(changes, [_fx("lobby_draft_set")["request"]])


func test_sealed_set_e_chaos() -> void:
	opts.set_table(_table({"format": "sealed", "formatId": "casual", "podSize": 8}), true)
	opts.open_pack_source()
	opts.pack_source_picker().choose_set(["TRK"])
	opts.pack_source_picker().choose_chaos()
	assert_eq(changes[0], _fx("lobby_sealed_set")["request"])
	assert_eq(changes[1]["packSource"], "chaos")
	assert_eq(changes[1]["sealedPackSets"].size(), 6)


func test_cube_e_vuoto() -> void:
	opts.set_table(_table({"format": "booster", "podSize": 8}), true)
	opts.cubes = []
	opts.open_pack_source()
	assert_eq(opts.pack_source_picker().cubes_note(), tr("You have no cube yet. Build a cube to draft from one."))
	opts.cubes = [{"id": "c1", "name": "My cube"}]
	opts.open_pack_source()
	opts.pack_source_picker().choose_cube("c1")
	assert_eq(changes[-1], {"packSource": "cube", "cubeId": "c1"})


func test_avviso_personalizzate() -> void:
	var c := _draft_config()
	c["packsPerPlayer"] = 4
	opts.set_table(_table(c), true)
	assert_has(opts.row_keys(), "reset")
	assert_eq(opts.custom_warning(), tr("This table has custom draft settings. Reset them before starting."))
	opts.reset_settings()
	assert_eq(changes[-1], LimitedCore.reset_body("set", 3))
	opts.set_table(_table(_draft_config()), true)
	assert_does_not_have(opts.row_keys(), "reset")


func test_pacchetti_e_timer() -> void:
	opts.set_table(_table(_draft_config()), true)
	opts.packs_spin("packsPerPlayer").value = 4
	opts.packs_spin("pickTimerSeconds").value = 90
	opts.flush_packs()
	assert_eq(changes[-1], {"packsPerPlayer": 4, "pickTimerSeconds": 90})
	opts.seg_button("pick_undo", 0).pressed.emit()
	assert_eq(changes[-1], {"allowUndo": false})


func test_sola_lettura_non_host() -> void:
	opts.set_table(_table(_draft_config()), false)
	assert_false(opts.is_editable())
	for k in opts.row_keys():
		assert_true(opts.control(k) is Label, k)
	assert_eq(opts.value_text("packs"), "3 × 15 · pick 1")
	assert_string_contains(opts.value_text("packs_from"), "TRK")


# --- "Your cubes" (fase 4, progetto C) ---

func test_cubes_vuoto_porta_ai_cube() -> void:
	opts.set_table(_table({"format": "booster", "podSize": 8}), true)
	opts.cubes = []
	watch_signals(opts)
	opts.open_pack_source()
	opts.pack_source_picker().cubes_note()
	assert_not_null(opts.pack_source_picker().cubes_button())
	opts.pack_source_picker().cubes_button().pressed.emit()
	assert_signal_emitted(opts, "cubes_requested")


func test_nome_del_cube() -> void:
	opts.cubes = [{"id": "c1", "name": "My cube", "cardCount": 360}]
	opts.set_table(_table({"format": "booster", "podSize": 8, "packSource": "cube", "cubeId": "c1"}), false)
	assert_string_contains(opts.value_text("packs_from"), "My cube")


func test_voce_cube() -> void:
	opts.set_table(_table({"format": "booster", "podSize": 8}), true)
	opts.cubes = [{"id": "c1", "name": "My cube", "cardCount": 360}]
	opts.open_pack_source()
	var labels: Array = opts.pack_source_picker().cube_labels()
	assert_eq(labels.size(), 1)
	assert_string_contains(labels[0], "My cube")
	assert_string_contains(labels[0], tr("%d cards") % 360)
