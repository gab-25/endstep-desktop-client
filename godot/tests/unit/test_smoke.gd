extends GutTest


func test_engine_version() -> void:
	var info := Engine.get_version_info()
	assert_eq(info.major, 4)
	assert_eq(info.minor, 8)
