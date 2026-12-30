extends GutTest


func test_set_replaces_value() -> void:
	assert_eq(Patch.apply(3, {"s": 5}), 5)


func test_object_merges_and_keeps_untouched_keys() -> void:
	var prev := {"a": 1, "b": 2}
	var result = Patch.apply(prev, {"o": {"b": {"s": 3}}})
	assert_eq_deep(result, {"a": 1, "b": 3})


func test_object_deletes_keys() -> void:
	var prev := {"a": 1, "b": 2}
	var result = Patch.apply(prev, {"o": {}, "d": ["a"]})
	assert_eq_deep(result, {"b": 2})


func test_array_reuses_by_id_and_patches() -> void:
	var prev := [{"id": "0", "life": 20}, {"id": "1", "life": 20}]
	var patch := {"a": [
		{"id": "1", "p": {"o": {"life": {"s": 17}}}},
		{"id": "0"},
	]}
	var result = Patch.apply(prev, patch)
	assert_eq_deep(result, [{"id": "1", "life": 17}, {"id": "0", "life": 20}])


func test_array_inserts_values() -> void:
	var result = Patch.apply([], {"a": [{"v": {"id": 9}}]})
	assert_eq_deep(result, [{"id": 9}])


func test_does_not_mutate_prev() -> void:
	var prev := {"a": {"x": 1}, "b": [{"id": "0", "life": 20}]}
	var snapshot := prev.duplicate(true)
	Patch.apply(prev, {"o": {"a": {"o": {"x": {"s": 2}}}, "b": {"a": [{"id": "0", "p": {"o": {"life": {"s": 1}}}}]}}})
	assert_eq_deep(prev, snapshot)
