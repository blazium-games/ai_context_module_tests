extends AutoworkTest

var _temp_dir: String = ""


func _before_each() -> void:
	_temp_dir = OS.get_user_data_dir().path_join("aw_ai_log_test_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_temp_dir)


func _after_each() -> void:
	_remove_dir_recursive(_temp_dir)
	_temp_dir = ""


func _remove_dir_recursive(path: String) -> void:
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var full := path.path_join(entry)
			if dir.current_is_dir():
				_remove_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func test_closed_log_error_handling() -> void:
	var log := AIInteractionLog.new()
	assert_false(log.is_open())
	assert_eq(log.log_interaction("sys", "", "hi", "hello"), "")
	assert_eq(log.log_preference("prompt", "good", "bad"), "")
	assert_ne(log.log_feedback("id_1", 5), OK)


func test_chatml_interaction_logging() -> void:
	var path := _temp_dir.path_join("chatml.jsonl")
	var log := AIInteractionLog.new()
	assert_eq(log.open(path, AIInteractionLog.LOG_FORMAT_CHATML_JSONL, false), OK)
	assert_true(log.is_open())
	assert_eq(log.get_path(), path)
	assert_eq(log.get_format(), AIInteractionLog.LOG_FORMAT_CHATML_JSONL)

	var id := log.log_interaction("System role", "State context", "User asks", "Assistant replies", {"scene": "tavern"})
	assert_false(id.is_empty())
	assert_eq(log.get_entries_written(), 1)
	log.flush()
	log.close()
	assert_false(log.is_open())

	var f := FileAccess.open(path, FileAccess.READ)
	assert_not_null(f)
	var line := f.get_line()
	f.close()
	var parsed = JSON.parse_string(line)
	assert_typeof(parsed, TYPE_DICTIONARY)
	assert_eq(parsed["id"], id)
	assert_eq(parsed["messages"].size(), 4)
	assert_eq(parsed["metadata"]["scene"], "tavern")


func test_alpaca_preference_feedback_and_redactor() -> void:
	var path := _temp_dir.path_join("alpaca.jsonl")
	var log := AIInteractionLog.new()
	log.set_redactor(func(text: String) -> String:
		return text.replace("secret_token", "[REDACTED]")
	)

	assert_eq(log.open(path, AIInteractionLog.LOG_FORMAT_ALPACA_JSONL, false), OK)
	assert_eq(log.get_format(), AIInteractionLog.LOG_FORMAT_ALPACA_JSONL)

	var inter_id := log.log_interaction("Instruct", "Input with secret_token", "Ask", "Reply")
	assert_false(inter_id.is_empty())

	var pref_id := log.log_preference("Tell me secret_token", "Safe answer", "Leaked secret_token")
	assert_false(pref_id.is_empty())

	assert_eq(log.log_feedback(inter_id, 5, "Better reply", "Helpful"), OK)
	assert_eq(log.get_entries_written(), 3)
	log.close()

	var f := FileAccess.open(path, FileAccess.READ)
	assert_not_null(f)
	var full_text := f.get_as_text()
	f.close()

	assert_string_contains(full_text, "[REDACTED]")
	assert_false(full_text.contains("secret_token"), "Redactor must scrub all occurrences before writing")


func test_file_rotation_at_max_bytes() -> void:
	var path := _temp_dir.path_join("rotate.jsonl")
	var rotated := _temp_dir.path_join("rotate_001.jsonl")
	var log := AIInteractionLog.new()
	log.set_max_file_bytes(180)
	assert_eq(log.get_max_file_bytes(), 180)

	assert_eq(log.open(path, AIInteractionLog.LOG_FORMAT_CHATML_JSONL, false), OK)
	for i in range(6):
		log.log_interaction("sys", "", "Question %d" % i, "A sufficiently long assistant answer to exceed 180 bytes quickly")
	log.close()

	assert_file_exists(rotated, "Log should rotate to _001.jsonl once max_file_bytes is exceeded")
