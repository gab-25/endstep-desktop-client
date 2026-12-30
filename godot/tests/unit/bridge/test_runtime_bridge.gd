extends GutTest
## Strato gdext: runtime, operazioni attese con `await`, conversioni JSON e panic.


func test_runtime_class_registered() -> void:
	assert_true(ClassDB.class_exists("EndstepRuntime"))
	assert_true(Runtime is EndstepRuntime)


func test_operation_resolves_next_frame() -> void:
	var after_call := false
	var sig: Signal = Runtime.debug_echo_later(42)
	after_call = true
	var v = await sig
	assert_true(after_call)
	assert_eq(v, 42)


func test_operation_resolves_from_background_task() -> void:
	var v = await Runtime.debug_echo_async("ciao", 30)
	assert_eq(v, "ciao")
	assert_eq(Runtime.debug_pending_operations(), 0)


func test_json_numbers() -> void:
	var d: Dictionary = Runtime.debug_json_roundtrip('{"a":3.0,"b":1010000007,"c":1.5,"d":"7"}')
	assert_eq(typeof(d["a"]), TYPE_INT)
	assert_eq(d["a"], 3)
	assert_eq(typeof(d["b"]), TYPE_INT)
	assert_eq(d["b"], 1010000007)
	assert_eq(typeof(d["c"]), TYPE_FLOAT)
	assert_eq(typeof(d["d"]), TYPE_STRING)


func test_panic_becomes_error() -> void:
	assert_null(Runtime.debug_panic())
	assert_engine_error("panic")
	assert_engine_error("endstep-core: panic in debug_panic")
