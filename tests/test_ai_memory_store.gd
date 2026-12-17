extends AutoworkTest

class MockEmbeddingProvider extends RefCounted:
	var embed_calls: int = 0
	var batch_calls: int = 0

	func embed(text: String, _normalize: bool = true) -> PackedFloat32Array:
		embed_calls += 1
		var v := PackedFloat32Array()
		v.resize(4)
		v[0] = 1.0 if text.contains("sword") else 0.0
		v[1] = 1.0 if text.contains("river") else 0.0
		v[2] = 0.5
		v[3] = 0.1
		return v

	func embed_batch(texts: PackedStringArray, normalize: bool = true) -> Array:
		batch_calls += 1
		var out: Array = []
		for t in texts:
			out.append(embed(t, normalize))
		return out


var _temp_dir: String = ""


func _before_each() -> void:
	_temp_dir = OS.get_user_data_dir().path_join("aw_ai_memory_test_%d" % Time.get_ticks_usec())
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


func test_crud_and_empty_text_rejection() -> void:
	var store := AIMemoryStore.new()
	assert_eq(store.add_memory(""), -1, "Empty text should return -1")
	assert_eq(store.get_count(), 0)

	var id := store.add_memory("The lighthouse shines every dusk", AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(["coast", "lore"]), 0.75, "default", false)
	assert_ge(id, 0, "Valid memory should return non-negative id")
	assert_eq(store.get_count(), 1)

	var entry := store.get_entry(id)
	assert_false(entry.is_empty())
	assert_eq(entry["text"], "The lighthouse shines every dusk")

	assert_true(store.remove_memory(id), "Removing existing memory should return true")
	assert_false(store.remove_memory(id), "Removing missing memory should return false")
	assert_true(store.get_entry(id).is_empty())
	assert_eq(store.get_count(), 0)


func test_namespaces_and_clear() -> void:
	var store := AIMemoryStore.new()
	store.add_memory("Secret stash behind the waterfall", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(), 0.6, "npc_alpha")
	store.add_memory("Market opens at sunrise", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(), 0.6, "npc_beta")

	assert_eq(store.get_count("npc_alpha"), 1)
	assert_eq(store.get_count("npc_beta"), 1)
	assert_eq(store.get_count(), 2)

	assert_eq(store.query("waterfall", 5, AIMemoryStore.MEMORY_KIND_ANY, PackedStringArray(), "npc_beta").size(), 0)
	assert_eq(store.query("waterfall", 5, AIMemoryStore.MEMORY_KIND_ANY, PackedStringArray(), "npc_alpha").size(), 1)

	var cleared_alpha := store.clear("npc_alpha")
	assert_eq(cleared_alpha, 1)
	assert_eq(store.get_count("npc_alpha"), 0)
	assert_eq(store.get_count("npc_beta"), 1)

	assert_eq(store.clear(), 1, "Clearing all namespaces should remove remaining entry")
	assert_eq(store.get_count(), 0)


func test_upsert_fact_and_pinned_eviction() -> void:
	var store := AIMemoryStore.new()
	var id1 := store.upsert_fact("hero_title", "Novice", PackedStringArray(["bio"]), 0.8, "hero", true)
	var id2 := store.upsert_fact("hero_title", "Champion", PackedStringArray(["bio"]), 0.9, "hero", true)
	assert_eq(id1, id2, "upsert_fact with same key should update in place")
	assert_eq(store.get_entry(id1)["text"], "Champion")
	assert_eq(store.get_pinned("hero").size(), 1)

	for i in range(5):
		store.add_memory("Unpinned filler episode %d" % i, AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(), 0.5, "hero", false)

	var evicted := store.evict_to_limit(2, "hero")
	assert_eq(evicted, 4)
	assert_eq(store.get_count("hero"), 2)
	assert_false(store.get_entry(id1).is_empty(), "Pinned fact must survive eviction")

	store.set_max_entries(2)
	assert_eq(store.get_max_entries(), 2)
	store.add_memory("Triggering global max entries eviction", AIMemoryStore.MEMORY_KIND_WORKING, PackedStringArray(), 0.4, "hero", false)
	assert_le(store.get_count(), 2, "set_max_entries should enforce cap on insert")


func test_dedup_threshold_and_query_filters() -> void:
	var store := AIMemoryStore.new()
	store.set_dedup_threshold(0.99)
	assert_almost_eq(store.get_dedup_threshold(), 0.99, 0.001)

	var a := store.add_memory("The southern bridge is closed", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(["bridge"]))
	var b := store.add_memory("The southern bridge is closed", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(["bridge"]))
	assert_eq(a, b, "Identical memory above dedup threshold should reinforce existing entry")
	assert_eq(store.get_count(), 1)

	store.set_dedup_threshold(0.0)
	store.add_memory("Working note about silver ore", AIMemoryStore.MEMORY_KIND_WORKING, PackedStringArray(["mining"]))
	store.add_memory("Episode about silver armor", AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(["combat"]))

	var working_hits := store.query("silver", 5, AIMemoryStore.MEMORY_KIND_WORKING)
	assert_eq(working_hits.size(), 1)
	assert_string_contains(working_hits[0]["text"], "silver ore")

	var tagged_hits := store.query("silver", 5, AIMemoryStore.MEMORY_KIND_ANY, PackedStringArray(["combat"]))
	assert_eq(tagged_hits.size(), 1)
	assert_string_contains(tagged_hits[0]["text"], "silver armor")

	var punct_hits := store.query("!!! \"southern\" (bridge) AND -closed* ???", 3)
	assert_ge(punct_hits.size(), 1, "Punctuation in query should never break retrieval")


func test_batch_insert_and_summarize_episodes() -> void:
	var store := AIMemoryStore.new()
	var ids := store.add_memories_batch([
		{"text": "Episode alpha happened", "kind": AIMemoryStore.MEMORY_KIND_EPISODE, "namespace_id": "ep_ns"},
		{"text": "Episode beta happened", "kind": AIMemoryStore.MEMORY_KIND_EPISODE, "namespace_id": "ep_ns"},
		{"text": "Episode gamma happened", "kind": AIMemoryStore.MEMORY_KIND_EPISODE, "namespace_id": "ep_ns"},
	])
	assert_eq(ids.size(), 3)
	assert_eq(store.get_count("ep_ns"), 3)

	var sum_id := store.summarize_episodes(3, func(joined: String) -> String:
		return "DIGEST: " + str(joined.length())
	, "ep_ns")
	assert_ge(sum_id, 0)
	assert_eq(store.get_count("ep_ns"), 1)
	assert_string_starts_with(store.get_entry(sum_id)["text"], "DIGEST:")


func test_embedding_provider_callable_and_reindex() -> void:
	var store := AIMemoryStore.new()
	assert_false(store.has_embedding_provider())
	assert_eq(store.get_embedding_model_id(), "hash_ngram_v1")
	store.add_memory("Fallback embedded entry")
	assert_eq(store.get_embedding_dimension(), 128)

	var provider := MockEmbeddingProvider.new()
	store.set_embedding_provider(provider, "mock-embed-4d")
	assert_true(store.has_embedding_provider())
	assert_eq(store.get_embedding_model_id(), "mock-embed-4d")
	assert_eq(store.get_embedding_dimension(), 4)
	assert_true(store.has_dimension_mismatch(), "Switching from 128D to 4D should flag dimension mismatch")

	assert_eq(store.reindex_embeddings(), 1)
	assert_false(store.has_dimension_mismatch(), "Reindex should resolve dimension mismatch")

	store.add_memories_batch([
		{"text": "A sharp sword", "kind": AIMemoryStore.MEMORY_KIND_FACT},
		{"text": "A deep river", "kind": AIMemoryStore.MEMORY_KIND_FACT},
	])
	assert_ge(provider.batch_calls, 1, "add_memories_batch should call embed_batch on provider")

	store.clear_embedding_provider()
	assert_false(store.has_embedding_provider())
	assert_eq(store.get_embedding_model_id(), "hash_ngram_v1")


func test_json_export_import_and_file_backend_roundtrip() -> void:
	var store := AIMemoryStore.new()
	store.upsert_fact("inn_name", "The Copper Kettle", PackedStringArray(["town"]), 0.9, "town_ns", true)
	store.add_memory("Travelers arrived from the eastern pass", AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(), 0.6, "town_ns")

	var exported := store.export_json("town_ns")
	assert_false(exported.is_empty())

	var imported := AIMemoryStore.new()
	assert_eq(imported.import_json(exported), 2)
	assert_eq(imported.get_count("town_ns"), 2)

	var file_base := _temp_dir.path_join("mem_file_store")
	assert_eq(store.set_storage_backend(AIMemoryStore.STORAGE_BACKEND_FILE), OK)
	assert_eq(store.get_storage_backend(), AIMemoryStore.STORAGE_BACKEND_FILE)
	assert_eq(store.save(file_base), OK)

	var loaded := AIMemoryStore.new()
	assert_eq(loaded.load(file_base), OK)
	assert_eq(loaded.get_count("town_ns"), 2)
	assert_eq(loaded.get_pinned("town_ns").size(), 1)


func test_sqlite3_backend_roundtrip_and_fts_search() -> void:
	if not AIMemoryStore.is_sqlite3_available():
		pending("SQLite3 backend not compiled into this engine build")
		return

	var db_path := _temp_dir.path_join("memory_fts.db")
	var store := AIMemoryStore.new()
	assert_eq(store.set_storage_backend(AIMemoryStore.STORAGE_BACKEND_SQLITE3), OK)
	assert_eq(store.get_storage_backend(), AIMemoryStore.STORAGE_BACKEND_SQLITE3)

	store.add_memory("The merchant caravan carries emerald gems north", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(["trade"]), 0.8, "world")
	store.add_memory("Quiet forest clearing with ancient moss", AIMemoryStore.MEMORY_KIND_EPISODE, PackedStringArray(["nature"]), 0.5, "world")
	store.add_memory("Emerald ring hidden in another namespace", AIMemoryStore.MEMORY_KIND_FACT, PackedStringArray(), 0.7, "other")

	assert_eq(store.save(db_path), OK)

	var loaded := AIMemoryStore.new()
	assert_eq(loaded.set_storage_backend(AIMemoryStore.STORAGE_BACKEND_SQLITE3), OK)
	assert_eq(loaded.load(db_path), OK)
	assert_eq(loaded.get_count(), 3)

	var fts_all := loaded.search_text_fts("emerald", 5)
	assert_eq(fts_all.size(), 2, "FTS across all namespaces should match both emerald entries")

	var fts_ns := loaded.search_text_fts("emerald!!! (caravan) \"gems\"", 5, "world")
	assert_eq(fts_ns.size(), 1, "FTS with punctuation and namespace filter should match cleanly")
	assert_string_contains(fts_ns[0]["text"], "merchant caravan")
