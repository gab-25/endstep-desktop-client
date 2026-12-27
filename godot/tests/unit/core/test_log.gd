extends GutTest

const TMP := "user://test_logs"


func test_debug_disabled_by_default() -> void:
	assert_false(Log.debug_enabled)


func test_old_logs_removed() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)
	var today := Time.get_unix_time_from_system()
	var old := Time.get_date_string_from_unix_time(int(today - 20 * 86400))
	var fresh := Time.get_date_string_from_unix_time(int(today - 2 * 86400))
	for n in ["endstep-%s.log" % old, "endstep-%s.log" % fresh, "altro.txt"]:
		var f := FileAccess.open(TMP + "/" + n, FileAccess.WRITE)
		f.store_line("x")
		f.close()
	assert_eq(Log.rotate(TMP, 14), 1)
	assert_false(FileAccess.file_exists("%s/endstep-%s.log" % [TMP, old]))
	assert_true(FileAccess.file_exists("%s/endstep-%s.log" % [TMP, fresh]))
	assert_true(FileAccess.file_exists(TMP + "/altro.txt"))
	for n in DirAccess.get_files_at(TMP):
		DirAccess.remove_absolute(TMP + "/" + n)
	DirAccess.remove_absolute(TMP)
