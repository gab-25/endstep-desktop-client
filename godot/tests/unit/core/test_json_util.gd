extends GutTest


func test_integral_floats_become_int() -> void:
	var d = JsonUtil.parse('{"id": 1000000006, "x": [1, 2.5]}')
	assert_eq(typeof(d["id"]), TYPE_INT)
	assert_eq(d["id"], 1000000006)
	assert_eq(typeof(d["x"][0]), TYPE_INT)
	assert_eq(typeof(d["x"][1]), TYPE_FLOAT)
	assert_eq(d["x"][1], 2.5)


func test_invalid_returns_null() -> void:
	assert_null(JsonUtil.parse('{"a":'))
