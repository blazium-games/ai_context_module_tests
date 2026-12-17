extends AutoworkTest

class MockTokenizer extends RefCounted:
	var calls: int = 0

	func tokenize(text: String, _add_special: bool = false, _parse_special: bool = false) -> Array:
		calls += 1
		var words := text.strip_edges().split(" ", false)
		var out: Array = []
		for i in range(words.size()):
			out.append(i + 1)
		return out


var _temp_dir: String = ""


func _before_each() -> void:
	_temp_dir = OS.get_user_data_dir().path_join("aw_ai_context_test_%d" % Time.get_ticks_usec())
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


func test_class_registered_and_defaults() -> void:
	assert_true(ClassDB.class_exists("AIContext"), "AIContext class should be registered")
	var ctx := AIContext.new()
	assert_not_null(ctx.get_memory_store(), "AIContext should initialize a default AIMemoryStore")
	assert_not_null(ctx.get_vision_serializer(), "AIContext should initialize a default AIVisionSerializer")
	assert_null(ctx.get_interaction_log(), "Interaction log should be null by default")
	assert_gt(ctx.get_token_budget(), 0, "Default token budget should be positive")
	assert_gt(ctx.get_chars_per_token(), 0.0, "Default chars_per_token should be positive")
	assert_gt(ctx.get_max_history_turns(), 0, "Default max_history_turns should be positive")


func test_property_setters_and_getters() -> void:
	var ctx := AIContext.new()
	ctx.set_system_prompt("You are a helpful guard.")
	assert_eq(ctx.get_system_prompt(), "You are a helpful guard.")

	ctx.set_token_budget(512)
	assert_eq(ctx.get_token_budget(), 512)
	ctx.set_token_budget(0)
	assert_ge(ctx.get_token_budget(), 1, "Token budget minimum should be 1")

	ctx.set_chars_per_token(3.5)
	assert_almost_eq(ctx.get_chars_per_token(), 3.5, 0.01)

	ctx.set_state_budget_ratio(0.25)
	assert_almost_eq(ctx.get_state_budget_ratio(), 0.25, 0.01)

	ctx.set_memory_budget_ratio(0.35)
	assert_almost_eq(ctx.get_memory_budget_ratio(), 0.35, 0.01)

	ctx.set_max_history_turns(6)
	assert_eq(ctx.get_max_history_turns(), 6)

	var mem := AIMemoryStore.new()
	ctx.set_memory_store(mem)
	assert_same(ctx.get_memory_store(), mem)

	var vis := AIVisionSerializer.new()
	ctx.set_vision_serializer(vis)
	assert_same(ctx.get_vision_serializer(), vis)


func test_token_counting_estimate_callable_and_provider() -> void:
	var ctx := AIContext.new()
	ctx.set_chars_per_token(4.0)
	var est := ctx.count_tokens("12345678")
	assert_ge(est, 2, "8 chars at 4 chars/token should be at least 2 tokens")

	ctx.set_tokenizer_callable(func(text: String) -> int:
		return text.length()
	)
	assert_eq(ctx.count_tokens("hello"), 5, "Tokenizer callable should override estimate")

	var mock_tok := MockTokenizer.new()
	ctx.set_tokenizer_provider(mock_tok)
	assert_eq(ctx.count_tokens("one two three"), 3, "Tokenizer provider should count words via tokenize()")
	assert_ge(mock_tok.calls, 1, "Tokenizer provider tokenize() should have been called")


func test_budget_keeps_system_and_user_and_truncates_old_history() -> void:
	var ctx := AIContext.new()
	ctx.set_system_prompt("You are a tavern keeper.")
	ctx.set_token_budget(25)
	ctx.add_history_message("user", "A very long historical user message that definitely exceeds the small token budget")
	ctx.add_history_message("assistant", "A very long historical assistant reply that also cannot fit in the small budget")

	var messages := ctx.build_chat_messages("What is on tap?")
	assert_ge(messages.size(), 2, "Should always preserve system and user messages")
	assert_eq(messages[0]["role"], "system")
	assert_string_contains(messages[0]["content"], "You are a tavern keeper.")
	assert_eq(messages[messages.size() - 1]["role"], "user")
	assert_eq(messages[messages.size() - 1]["content"], "What is on tap?")
	assert_lt(messages.size(), 4, "Oversized history should be truncated under tight budget")
	assert_gt(ctx.get_last_token_count(), 0, "Last token count should be updated after build")


func test_build_chat_messages_merges_state_vision_and_memories() -> void:
	var ctx := AIContext.new()
	ctx.set_system_prompt("Narrator.")
	ctx.set_token_budget(2048)
	ctx.get_memory_store().upsert_fact("king", "King Aldric rules the north.", PackedStringArray(), 0.9, "world", true)
	ctx.get_memory_store().add_memory("The silver key opens the tower gate.", AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(), 0.8, "world")

	var frame := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	frame.fill(Color(1.0, 1.0, 1.0, 1.0))

	var messages := ctx.build_chat_messages("Tell me about the silver key", {"hp": 42, "zone": "courtyard"}, frame, 5, "world")
	assert_ge(messages.size(), 2)
	var sys_content: String = messages[0]["content"]
	assert_string_contains(sys_content, "Narrator.")
	assert_string_contains(sys_content, "courtyard")
	assert_string_contains(sys_content, "King Aldric")
	assert_string_contains(sys_content, "silver key")
	assert_false(ctx.get_last_context().is_empty(), "get_last_context should contain state/memory context")


func test_build_prompt_format() -> void:
	var ctx := AIContext.new()
	ctx.set_system_prompt("Be concise.")
	var prompt := ctx.build_prompt("Hello there")
	assert_string_starts_with(prompt, "system: Be concise.")
	assert_string_contains(prompt, "user: Hello there")
	assert_string_ends_with(prompt, "assistant: ")


func test_record_turn_trims_history_summarizes_and_logs() -> void:
	var ctx := AIContext.new()
	ctx.set_system_prompt("Guide.")
	ctx.set_max_history_turns(1)
	ctx.set_history_summarizer(func(dropped: String) -> String:
		return "SUM:" + str(dropped.length())
	)

	var log := AIInteractionLog.new()
	var log_path := _temp_dir.path_join("context_turns.jsonl")
	assert_eq(log.open(log_path, AIInteractionLog.LOG_FORMAT_CHATML_JSONL, false), OK)
	ctx.set_interaction_log(log)
	assert_same(ctx.get_interaction_log(), log)

	ctx.record_turn("first q", "first a", {"turn": 1}, true, "ns1")
	ctx.record_turn("second q", "second a", {"turn": 2}, true, "ns1")

	var history := ctx.get_history()
	assert_eq(history.size(), 2, "max_history_turns=1 should keep 2 messages (1 exchange)")
	assert_eq(history[0]["content"], "second q")
	assert_eq(history[1]["content"], "second a")
	assert_string_starts_with(ctx.get_history_summary(), "SUM:", "Dropped history should invoke summarizer")
	assert_eq(ctx.get_memory_store().get_count("ns1"), 2, "Episodes should be stored in namespace")
	assert_eq(log.get_entries_written(), 2, "Interaction log should record both turns")

	log.close()
	ctx.set_interaction_log(null)
	assert_null(ctx.get_interaction_log())

	ctx.clear_history()
	assert_eq(ctx.get_history().size(), 0, "clear_history should empty history")
	assert_eq(ctx.get_history_summary(), "", "clear_history should clear summary")
