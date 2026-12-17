extends AutoworkTest

class MockAsyncLLM extends RefCounted:
	signal token_generated(request_id: int, token_text: String)
	signal generation_completed(request_id: int, full_text: String, stats: Dictionary)
	signal generation_failed(request_id: int, error: String)
	signal generation_cancelled(request_id: int)

	var next_id: int = 10
	var reject_next: bool = false
	var cancel_count: int = 0
	var last_messages: Array = []

	func is_ready() -> bool:
		return true

	func chat_async(messages: Array) -> int:
		last_messages = messages
		if reject_next:
			reject_next = false
			return -1
		var rid := next_id
		next_id += 1
		return rid

	func cancel_generation() -> void:
		cancel_count += 1


class MockSyncLLM extends RefCounted:
	signal token_generated(request_id: int, token_text: String)
	signal generation_completed(request_id: int, full_text: String, stats: Dictionary)
	signal generation_failed(request_id: int, error: String)
	signal generation_cancelled(request_id: int)

	func chat(_messages: Array) -> String:
		return "Synchronous reply."


class MockUnsupportedLLM extends RefCounted:
	signal token_generated(request_id: int, token_text: String)
	signal generation_completed(request_id: int, full_text: String, stats: Dictionary)
	signal generation_failed(request_id: int, error: String)
	signal generation_cancelled(request_id: int)


class MockTTS extends RefCounted:
	var spoken: Array[String] = []
	var cancel_count: int = 0

	func is_model_loaded() -> bool:
		return true

	func speak_streaming(sentence: String) -> void:
		spoken.append(sentence)

	func cancel_generation() -> void:
		cancel_count += 1


class MockASR extends RefCounted:
	signal transcription_completed(request_id: int, result: Dictionary)
	signal transcription_failed(request_id: int, error: String)

	func is_offline_loaded() -> bool:
		return true

	func is_online_loaded() -> bool:
		return false


func test_take_complete_sentences_static_helper() -> void:
	var split := AIAgentBridge.take_complete_sentences("Hello world. Are you ready? Almost")
	var sentences: PackedStringArray = split["sentences"]
	assert_eq(sentences.size(), 2)
	assert_eq(sentences[0], "Hello world.")
	assert_eq(sentences[1], "Are you ready?")
	assert_eq(split["remainder"], "Almost")

	var dec := AIAgentBridge.take_complete_sentences("Pi is 3.14 today! ")
	assert_eq(dec["sentences"].size(), 1)
	assert_eq(dec["sentences"][0], "Pi is 3.14 today!")

	var nl := AIAgentBridge.take_complete_sentences("Line one\nLine two")
	assert_eq(nl["sentences"].size(), 1)
	assert_eq(nl["sentences"][0], "Line one")
	assert_eq(nl["remainder"], "Line two")


func test_capabilities_and_error_without_llm() -> void:
	var bridge := AIAgentBridge.new()
	add_child_autofree(bridge)
	watch_signals(bridge)

	var caps := bridge.get_runtime_capabilities()
	assert_has(caps, "llm_attached")
	assert_false(caps["llm_attached"])
	assert_false(caps["asr_attached"])
	assert_false(caps["tts_attached"])
	assert_false(caps["turn_active"])
	assert_true(caps["memory_attached"])

	assert_eq(bridge.submit_user_text("   "), -1, "Whitespace-only text should return -1")
	assert_eq(bridge.submit_user_text("Hello"), -1, "No attached LLM should fail")
	assert_signal_emitted(bridge, "turn_failed")
	assert_false(bridge.is_turn_active())


func test_async_turn_lifecycle_streaming_and_tts_dispatch() -> void:
	var bridge := AIAgentBridge.new()
	add_child_autofree(bridge)
	watch_signals(bridge)

	var llm := MockAsyncLLM.new()
	var tts := MockTTS.new()
	bridge.attach_llm_session(llm)
	bridge.attach_tts(tts)
	bridge.set_auto_speak_stream(true)
	assert_true(bridge.get_auto_speak_stream())

	var caps := bridge.get_runtime_capabilities()
	assert_true(caps["llm_attached"])
	assert_true(caps["llm_ready"])
	assert_true(caps["tts_attached"])
	assert_true(caps["tts_ready"])

	var rid := bridge.submit_user_text("Greet the traveler", {"zone": "gate"})
	assert_eq(rid, 10)
	assert_true(bridge.is_turn_active())
	assert_signal_emitted_with_parameters(bridge, "turn_started", [10, "Greet the traveler"])

	llm.token_generated.emit(10, "Welcome, ")
	llm.token_generated.emit(10, "traveler. ")
	llm.token_generated.emit(10, "Rest by the fire")

	assert_signal_emit_count(bridge, "response_token", 3)
	assert_signal_emit_count(bridge, "sentence_dispatched", 1)
	assert_eq(tts.spoken.size(), 1)
	assert_eq(tts.spoken[0], "Welcome, traveler.")

	llm.generation_completed.emit(10, "", {"tokens": 6})
	assert_false(bridge.is_turn_active())
	assert_signal_emit_count(bridge, "sentence_dispatched", 2, "Final remainder should flush to TTS on completion")
	assert_eq(tts.spoken.size(), 2)
	assert_eq(tts.spoken[1], "Rest by the fire")
	assert_signal_emitted(bridge, "turn_completed")

	var history := bridge.get_context().get_history()
	assert_eq(history.size(), 2, "Completed turn should be recorded into AIContext history")

	bridge.detach_llm_session()
	assert_false(bridge.get_runtime_capabilities()["llm_attached"])


func test_interrupt_barge_in_and_failure_paths() -> void:
	var bridge := AIAgentBridge.new()
	add_child_autofree(bridge)
	watch_signals(bridge)

	var llm := MockAsyncLLM.new()
	var tts := MockTTS.new()
	bridge.attach_llm_session(llm)
	bridge.attach_tts(tts)

	var rid1 := bridge.submit_user_text("First turn")
	assert_true(bridge.is_turn_active())
	bridge.interrupt()
	assert_false(bridge.is_turn_active())
	assert_signal_emitted(bridge, "interrupted")
	assert_eq(llm.cancel_count, 1)
	assert_eq(tts.cancel_count, 1)

	# Barge-in: starting a new turn while active interrupts the prior turn.
	var rid2 := bridge.submit_user_text("Second turn")
	assert_eq(rid2, rid1 + 1)
	var rid3 := bridge.submit_user_text("Barge in turn")
	assert_eq(rid3, rid2 + 1)
	assert_ge(llm.cancel_count, 2)

	# Backend failure signal
	llm.generation_failed.emit(rid3, "Out of context")
	assert_false(bridge.is_turn_active())
	assert_signal_emitted_with_parameters(bridge, "turn_failed", [rid3, "Out of context"])

	# Rejected chat_async (-1)
	llm.reject_next = true
	assert_eq(bridge.submit_user_text("Will reject"), -1)
	assert_false(bridge.is_turn_active())

	# Unsupported LLM
	var bad_llm := MockUnsupportedLLM.new()
	bridge.attach_llm_session(bad_llm)
	assert_eq(bridge.submit_user_text("No chat method"), -1)
	assert_false(bridge.is_turn_active())


func test_sync_llm_fallback_and_asr_auto_respond() -> void:
	var bridge := AIAgentBridge.new()
	add_child_autofree(bridge)
	watch_signals(bridge)

	var sync_llm := MockSyncLLM.new()
	var asr := MockASR.new()
	bridge.attach_llm_session(sync_llm)
	bridge.attach_asr(asr)
	bridge.set_auto_respond_to_asr(true)
	assert_true(bridge.get_auto_respond_to_asr())
	assert_true(bridge.get_runtime_capabilities()["asr_attached"])
	assert_true(bridge.get_runtime_capabilities()["asr_ready"])

	asr.transcription_completed.emit(1, {"text": "Hello from voice"})
	assert_signal_emitted(bridge, "turn_completed")

	bridge.detach_asr()
	assert_false(bridge.get_runtime_capabilities()["asr_attached"])
