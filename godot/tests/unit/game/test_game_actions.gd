extends GutTest


func test_pass_priority() -> void:
	assert_eq_deep(GameActions.pass_priority(), {"type": "PASS_PRIORITY"})


func test_play_card_without_ability_omits_index() -> void:
	assert_eq_deep(GameActions.play_card(7), {"type": "PLAY_CARD", "cardId": 7, "autoPassAfter": true})


func test_play_card_with_ability_and_no_auto_pass() -> void:
	assert_eq_deep(
		GameActions.play_card(7, 2, false),
		{"type": "PLAY_CARD", "cardId": 7, "autoPassAfter": false, "abilityIndex": 2}
	)


func test_play_card_ability_zero_is_kept() -> void:
	assert_eq_deep(
		GameActions.play_card(7, 0),
		{"type": "PLAY_CARD", "cardId": 7, "autoPassAfter": true, "abilityIndex": 0}
	)


func test_undo() -> void:
	assert_eq_deep(GameActions.undo(), {"type": "UNDO"})


func test_auto_pay() -> void:
	assert_eq_deep(GameActions.auto_pay(), {"type": "AUTO_PAY"})


func test_tap_mana() -> void:
	assert_eq_deep(GameActions.tap_mana(12), {"type": "TAP_MANA", "cardId": 12})


func test_use_floating_mana() -> void:
	assert_eq_deep(GameActions.use_floating_mana("G"), {"type": "USE_FLOATING_MANA", "stringValue": "G"})


func test_cancel() -> void:
	assert_eq_deep(GameActions.cancel(), {"type": "CANCEL"})


func test_decline() -> void:
	assert_eq_deep(GameActions.decline(), {"type": "DECLINE"})


func test_yes_without_value() -> void:
	assert_eq_deep(GameActions.yes(), {"type": "YES"})


func test_yes_with_value() -> void:
	assert_eq_deep(GameActions.yes("Play first"), {"type": "YES", "stringValue": "Play first"})


func test_no() -> void:
	assert_eq_deep(GameActions.no(), {"type": "NO"})


func test_keep_hand() -> void:
	assert_eq_deep(GameActions.keep_hand(), {"type": "KEEP_HAND", "keepHand": true})


func test_mulligan() -> void:
	assert_eq_deep(GameActions.mulligan(), {"type": "MULLIGAN", "keepHand": false})


func test_mulligan_special() -> void:
	assert_eq_deep(GameActions.mulligan_special("Bottom"), {"type": "MULLIGAN_SPECIAL", "stringValue": "Bottom"})


func test_declare_attackers_converts_ids_to_int() -> void:
	assert_eq_deep(
		GameActions.declare_attackers([3, 5.0]),
		{"type": "DECLARE_ATTACKERS", "attackers": [3, 5]}
	)


func test_declare_attackers_empty_means_no_attack() -> void:
	assert_eq_deep(GameActions.declare_attackers([]), {"type": "DECLARE_ATTACKERS", "attackers": []})


## Più difensori (Commander): come il sito, attaccante -> index del difensore nel campo `blockers`.
func test_declare_attackers_with_defenders() -> void:
	assert_eq_deep(GameActions.declare_attackers([7, 9], {7: 0, 9.0: 2.0}),
		{"type": "DECLARE_ATTACKERS", "attackers": [7, 9], "blockers": {"7": 0, "9": 2}})


func test_blockers_keys_are_strings() -> void:
	assert_eq_deep(
		GameActions.declare_blockers({98: 4}),
		{"type": "DECLARE_BLOCKERS", "blockers": {"98": 4}}
	)


func test_blockers_float_keys_become_int_strings() -> void:
	assert_eq_deep(
		GameActions.declare_blockers({98.0: 4.0}),
		{"type": "DECLARE_BLOCKERS", "blockers": {"98": 4}}
	)


func test_blockers_null_assignments_omits_field() -> void:
	var payload := GameActions.declare_blockers({98: 4}, null)
	assert_false(payload.has("blockerAssignments"))
	assert_eq_deep(payload, {"type": "DECLARE_BLOCKERS", "blockers": {"98": 4}})


func test_blockers_empty_assignments_keeps_empty_field() -> void:
	assert_eq_deep(
		GameActions.declare_blockers({98: 4}, {}),
		{"type": "DECLARE_BLOCKERS", "blockers": {"98": 4}, "blockerAssignments": {}}
	)


func test_blockers_with_assignments() -> void:
	assert_eq_deep(
		GameActions.declare_blockers({98: 4, 99: 5}, {98: [4, 5]}),
		{
			"type": "DECLARE_BLOCKERS",
			"blockers": {"98": 4, "99": 5},
			"blockerAssignments": {"98": [4, 5]},
		}
	)


func test_choose_targets() -> void:
	assert_eq_deep(GameActions.choose_targets([10, 11]), {"type": "CHOOSE_TARGETS", "targets": [10, 11]})


func test_ordered_cards_uses_given_type() -> void:
	assert_eq_deep(
		GameActions.ordered_cards("ORDER_BLOCKERS", [4, 5]),
		{"type": "ORDER_BLOCKERS", "orderedCards": [4, 5]}
	)


func test_assign_damage_is_choose_cards() -> void:
	assert_eq_deep(
		GameActions.assign_damage([2, 1]),
		{"type": "CHOOSE_CARDS", "orderedCards": [2, 1]}
	)


func test_number() -> void:
	assert_eq_deep(GameActions.number("CHOOSE_NUMBER", 3), {"type": "CHOOSE_NUMBER", "numberValue": 3})


func test_string_choice() -> void:
	assert_eq_deep(
		GameActions.string_choice("CHOOSE_COLOR", "Blue"),
		{"type": "CHOOSE_COLOR", "stringValue": "Blue"}
	)


func test_choose_modes() -> void:
	assert_eq_deep(
		GameActions.choose_modes([0, 2]),
		{"type": "CHOOSE_MODE", "orderedCards": [0, 2]}
	)


func test_cancel_modes() -> void:
	assert_eq_deep(GameActions.cancel_modes(), {"type": "CHOOSE_MODE", "orderedCards": [], "cancel": true})
	assert_eq_deep(GameActions.skip_modes(), {"type": "CHOOSE_MODE", "orderedCards": []})


func test_choose_ability_multi() -> void:
	assert_eq_deep(GameActions.choose_ability_multi([2, 0]), {"type": "CHOOSE_ABILITY", "orderedCards": [2, 0]})


func test_sideboard_submit() -> void:
	assert_eq_deep(
		GameActions.sideboard_submit([1, 3]),
		{"type": "SIDEBOARD_SUBMIT", "orderedCards": [1, 3]}
	)


func test_sideboard_withdraw() -> void:
	assert_eq_deep(GameActions.sideboard_withdraw(), {"type": "SIDEBOARD_WITHDRAW"})


func test_concede() -> void:
	assert_eq_deep(GameActions.concede(2), {"type": "CONCEDE", "numberValue": 2})


func test_concede_match() -> void:
	assert_eq_deep(GameActions.concede_match(), {"type": "CONCEDE_MATCH"})
