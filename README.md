# ai_context_module_tests

Autowork test suite for the Blazium `ai_context` module.

## Supported Engine Branches

- `blazium_4.8`

## Running Locally

```bash
blazium --headless --path . -s run_tests.gd
```

With JUnit output:

```bash
blazium --headless --path . -s run_tests.gd --aw-junit=results/junit.xml
```

## Test Coverage

| Test File | Classes Covered | Key Scenarios |
|---|---|---|
| `tests/test_ai_context.gd` | `AIContext` | Token budgeting & truncation, priority order, tokenizer estimate/callable/provider, `build_chat_messages`, `build_prompt`, `record_turn`, history trimming & summarizer, log/memory/vision wiring |
| `tests/test_ai_memory_store.gd` | `AIMemoryStore` | CRUD, namespace isolation, `upsert_fact`, pinned survival & eviction, dedup threshold, hybrid `query` filters & punctuation, batch insert, `summarize_episodes`, embedding providers & dimension mismatch/reindex, JSON export/import, File & SQLite3 FTS5 round-trip |
| `tests/test_ai_vision_serializer.gd` | `AIVisionSerializer` | `capture_image` resize/grayscale/ROI, float tensor (normalized/raw), ASCII art, base64 PNG round-trip, frame delta & keyframe gating, recursive `diff_state`, deterministic Markdown, adapters, `serialize_node_state` |
| `tests/test_ai_interaction_log.gd` | `AIInteractionLog` | Closed-log errors, ChatML & Alpaca JSONL formatting, preference & feedback records, PII redactor, byte-limit log rotation (`_001.jsonl`) |
| `tests/test_ai_agent_bridge.gd` | `AIAgentBridge` | `take_complete_sentences`, runtime capabilities, attach/detach LLM/ASR/TTS, full async turn lifecycle & signals (`turn_started`, `response_token`, `sentence_dispatched`, `turn_completed`, `turn_failed`, `interrupted`), barge-in, sync `chat()` fallback, ASR auto-respond |
