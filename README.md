# ai_context_module_tests

<p align="center"><img src=".github/readme/card.png" width="100%" alt="AI Context module tests for Blazium Engine"></p>

**AI Context:** Builds token-budgeted prompts for an in-game AI from the system prompt, live game state, memories and chat history.

Main classes: `AIContext`, `AIMemoryStore`, `AIInteractionLog`, `AIVisionSerializer`, `AIAgentBridge`.

## Watch it run

<a href="https://github.com/blazium-games/blazium-assets/blob/main/Marketing/Videos/modules/module-ai-context-walkthrough.mp4"><img src=".github/readme/results.png" width="100%" alt="The AI Context tests running on Blazium 0.9.83"></a>

Recorded on 2026-12-19 with the released Blazium 0.9.83 editor for Windows (Godot 4.8 line): **29 tests, 251 checks, none failing.** [Watch the walkthrough](https://github.com/blazium-games/blazium-assets/blob/main/Marketing/Videos/modules/module-ai-context-walkthrough.mp4) (28 s). It shows the test files, the code of one test and the real run, with nothing typed by hand.

Run the same tests yourself from this folder. The [Blazium CLI](https://blazium.app/download/cli) downloads the exact editor version and gives you its path, so you test on the same build as the recording:

```bash
blazium-cli install 0.9.83
"$(blazium-cli editors path 0.9.83)" --headless --path . -s run_tests.gd
```

In PowerShell:

```powershell
blazium-cli install 0.9.83
& (blazium-cli editors path 0.9.83) --headless --path . -s run_tests.gd
```

To try another build, install it by version number (`blazium-cli install <version>`) and pass that number to `editors path`. `blazium-cli editors` lists what you have installed.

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
