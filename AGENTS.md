# AGENTS.md

Guidance for AI agents (and humans) developing or using PlutoAIFeedback.

## What this is
A Julia package giving students AI hints on free-text answers in Pluto notebooks. Instructors keep
questions, reference answers and prompts in `exercises.json`, encrypt it (`build_data`) into
`ai_feedback_data.bin`; notebooks load it via `AIFeedbackConfig` and call `@ai_hint` under each answer cell.

## Layout
- `src/result.jl` `AIHint` (what `@ai_hint` returns; renders as a hint box) and its cache-entry (de)serialization; `src/stats.jl` in-memory `ai_summary`/`ai_log`; `src/cache.jl` the JSONL hint cache and cache keys; `src/jsonl.jl` `append_jsonl`/`read_appended`, the one append-only JSON Lines writer and tail reader used by the hint cache, the ratings file and the grading cache.
- `src/prompts.jl` all prompt text (style rules, classification, grading status, code prompt). `src/pipeline.jl` `request_result`: simple / one_call / two_call, rubric parsing, JSON extraction.
- `src/code.jl` `@ai_code_hint` support: `function_source`, `run_case`, `run_report`, `code_prompts`.
- `src/feedback.jl` student feedback: `feedback_settings` (instructor switches in the data file), `ai_feedback_widget` (HTML/JS bond, no PlutoUI dependency), `record_feedback!` (appends to `ai_feedback_ratings.jsonl`; a rating the student takes back is appended as an empty row), `latest_lines` (newest line per exercise and hint, without withdrawn ones), `ai_feedback_export` (`latest`, and `compact` which rewrites the file atomically through a temporary file), instructor `ai_ratings_load`/`ai_ratings_summary` (`latest`, applied per file).
- `src/widgets.jl` accessible `@bind` widgets with real labels (`ai_checkbox`, `ai_model_picker`, `ai_button`, `ai_second_opinion_button`). Keep every new input labelled (a `<label>` or aria-label), every state change announced or visible without colour alone, and re-check `notebooks/demo_gallery.jl` with the pluto-skills accessibility tools (static; browser audit when Chromium can launch).
- Grading lives in the submodule `PlutoAIFeedback.Grading` (`src/grading.jl` includes the `grading_*` files; it imports what it needs from the parent and has its own exports). The main module exports only the student/instructor API. `bin/paif-grade.jl`, `skills/pluto-ai-grading/`: `src/grading_extract.jl` (static reading of Pluto notebooks; understands both macro forms), `src/grading_collect.jl` (reads run-mode collect files and checks their signatures), `src/grading_engine.jl` (`GradeResult`, `grade_input`, grading cache), `src/grading_class.jl` (`plan_class`, flags, `grade_class`), `src/grading_report.jl` (HTML/CSV). The writing side of run mode (`PAIF_COLLECT_FILE`, `PAIF_COLLECT_NONCE`) is `src/collect.jl` in the main module, because `@ai_hint` calls it. `bin/collect_with_pat.jl` is the run-mode driver (pluto-skills/PAT, own process; its pure helpers are in `bin/collect_helpers.jl` so tests can load them).
- `src/crypto.jl` XOR/SHA-256 keystream `ai_encode`/`ai_decode`. Must stay byte-compatible with existing `.bin` files.
- `src/config.jl` `AIFeedbackConfig` (loads and decrypts data eagerly, downloads `data_url` if set and records a `data_warning` when it falls back to a possibly stale local copy; `models = [...]` instead of `class_key` gives a config without exercises, for the error explainer; a second constructor takes already parsed data), `FALLBACK_MODEL`, `env_value` (default env names `PAIF_API_KEY`/`PAIF_URL`, old `FOUNDRY_*` read as fallback), model list helpers (`model_entries` expands `{"ollama": true}` entries; `model_alias` resolves the `"ollama"` alias), `ModelSettings`/`model_settings` (per-model overrides of backend, URL, key variables, ...), `alternate_model` (second opinions), `model_available`/`ai_features_shown` (hide the AI features when no model can be used, unless `show_without_model`; every new widget or macro must ask `ai_features_shown`, which is always true in a collect run because grading needs the checkboxes), `gpt_gateway_settings` (a bare `gpt-` name on a Claude gateway uses OpenAI's format; anything set on the entry wins).
- `src/cache.jl` in-memory + append-only JSON Lines hint cache (see the invariant below: appended, never merged or rewritten).
- `src/backends.jl` request/reply formats for `:anthropic` (direct API at `api.anthropic.com`, any base URL ending in `/v1`, or a gateway) and `:openai`; `user_prompt` (with the numbered `rubric_block` for every verdict-returning call); `call_model`/`request_hint` (the network call).
- `src/hint.jl` `@ai_hint`, `@ai_code_hint` (both expand via `hint_expr`, which uses `PlutoLinks.@use_task`), `fetch_result`.
- `src/explain.jl` the error explainer (`ai_error_button`, `@explain_error`, `ai_error_sent`, `ai_error_reset_button`/`ai_error_reset`), self-contained so that it could become its own package: nothing else in `src/` may depend on it. The button's script reports every cell (code, error, dependencies); Julia picks the cell (`find_target`, `error_origin`) and builds the message (`explain_user_prompt`).
- `src/ollama.jl` local Ollama servers: `ollama_base_url` (`OLLAMA_HOST`/`OLLAMA_PORT`, default `127.0.0.1:11434`), `ollama_models` (reads `/api/tags`, cached for seconds, never throws; embedding-only models are skipped by the server's `capabilities`, else by name), `ollama_preferred` (smallest installed `gemma4`, else the first listed), `expand_ollama_entry`, `ollama_available`.
- `src/instructor.jl` `build_data`, `validate_exercises`, `check_setup` (prints only problems unless `verbose = true`; always returns a `Bool`), `check_notebook`, `new_exercises_template`, `DEFAULT_SYSTEM_PROMPT`.
- `src/mock.jl` `MockServer`: local fake model for both formats (and, with `ollama_models`, a fake Ollama `/api/tags`); it validates request shapes (returns 400 on malformed requests, and when "exactly N" verdicts are requested but fewer than N numbered rubric items are in the user message).
- `templates/exercises.example.json` generic example; regenerate from `DEFAULT_SYSTEM_PROMPT` if that changes.
- `notebooks/` demo notebooks (`demo_student.jl`, `demo_instructor.jl`, `demo_gallery.jl`; class key `demo-class-key`), each with an embedded Pluto environment that lists the registered PlutoAIFeedback and JSON. No data file is committed: `demo_student.jl` builds `ai_feedback_data.bin` from the template the first time and offers only the models this machine can use (Haiku with an API key, a running Ollama's models, else a separate `mock` model). `ai_feedback_data_dev.bin`, if present, is used instead (an instructor notebook of your own can write it).
- `bin/run-pluto.example.sh` launcher template that sets the `PAIF_*` variables and starts Pluto; the filled-in `bin/run-pluto.sh` is git-ignored so keys are never committed.
- `skills/pluto-ai-feedback/` the instructor skill. `extras/worker/` unused legacy Worker (kept on purpose; do not delete).
- `test/runtests.jl` + `test/features.jl` + `test/review_fixes.jl` + `test/explain.jl` unit tests (`test/grading.jl` for the Grading submodule; `bin/paif-grade.jl` and `bin/collect_helpers.jl` are loaded into scratch modules by the tests); `test/live.jl` real-model tests, skipped unless `PLUTOAIFEEDBACK_LIVE_*` variables are set (CI sets none); `test/pluto_headless.jl` runs `@ai_hint` in a headless Pluto against the mock server.

## Commands
```
julia --project=. -e 'using Pkg; Pkg.test()'
PLUTOAIFEEDBACK_SKIP_PLUTO=1 julia --project=. -e 'using Pkg; Pkg.test()'   # skip slow Pluto tests
```
Test-only deps (Pluto, PlutoUI, Pkg, HTTP, Test) live in `test/Project.toml`. Use julia-mcp (`julia_eval`) for quick runs; TestEnv
cannot see `test/Project.toml` here, so run Pluto-dependent tests through `Pkg.test()`.
Manage notebook dependencies with the pluto-skills (`PAT.pkg_add!`, `pkg_rm!`, `pkg_develop!`), never by hand-editing the embedded Project/Manifest.

## Invariants
- **No course-specific content anywhere** (no course names, institution, or real exercise ids). Use ids like `demo-q1`. Before finishing, run
  `grep -riE 'astro|lab ?[0-9]|416|psu|eford@' --exclude-dir=.git .` and inspect every hit (the author line in Project.toml/LICENSE is expected).
- `@__DIR__` inside package code is the package's `src/`; the notebook directory is always passed in by the caller.
- The cache key includes the data `version`; any change to `exercises.json` must bump it.
- Exercise ids are unique across notebooks sharing a folder.
- The class key is obfuscation, not security; keep docs honest about that. Never commit `exercises.json`, any `.bin` file, API keys, `.dev.vars` or a filled-in `bin/run-pluto.sh`.
- Never send `temperature` (some models reject it). Truncate answers to `MAX_RESPONSE_CHARS`. Student text goes inside `<student_answer>` tags.
- Keep dependencies minimal (HTTP, JSON, PlutoLinks + stdlibs). JSON.jl, not JSON3.jl. Pluto-only render helpers use Markdown admonitions, not PlutoTeachingTools.
- The package is registered in the General registry: keep `[compat]` complete (including stdlibs), MIT license, semver. Never add `[sources]` path entries to a committed `Project.toml`; test unreleased code with `pkg_develop!` in a copy.

- The cache file is append-only JSON Lines (`src/cache.jl`, written through `append_jsonl`): header `{"format":2}`, one entry per line, never merged, rewritten or renamed; unreadable lines are skipped; a new entry always starts on its own line. Changing the entry layout needs a new `CACHE_FORMAT`. Keys include `PROMPT_HASH` (a hash of the hint and grading prompts in `prompts.jl`, computed automatically; add any new prompt whose replies are cached to `prompt_hash`, but not `EXPLAIN_PROMPT`, whose replies never reach the hint cache), the data `version`, and the model when it is not the default. No student text on disk.
- Error explainer: `window.editor_state` (browser) and the `workspace#N` modules (Julia) are undocumented Pluto internals, so everything read from them needs a fallback and must never stop an explanation. Only a click may cause a model call (the cell also re-runs for other reasons). Send types and sizes, never values; pass notebook text through `hide_secrets` and `neutralize`. Nothing is written to disk. After changing the button's script, run `test/browser/explain_error.mjs` both with and without `no-state`.
- `AIHint.score`/`.max` are computed from `met` and `points` (`getproperty`), never stored.
- Rubric text, reference answers and notes must never appear in `AIHint` fields or in anything shown to students; expose booleans only. Do not send `expected` values to the model.
- Every notebook variable a macro mentions must be `esc`aped so Pluto tracks the dependency; re-run `test/pluto_headless.jl` after any macro change.
- Student-controlled text (answers, code, run output, the hint a student saw) goes through `neutralize` before it is placed inside `<student_answer>`/`<student_code>`/`<run_report>`/`<hint_seen>` tags; add any new wrapper tag to its regex.
- Every call that asks for one verdict per rubric item must send the numbered rubric item texts (`rubric_block`, no points) in the user message: the prompts say "in the order listed in the user message". Add new hint or grading prompt texts to `prompt_hash`.
- A widget value is untrusted: ratings are coerced to -1/0/1 (`coerce_rating`), the hint macro wraps recording in `safe_record_feedback!` so a bad value never crashes a cell, and `ai_ratings_load` validates every row. An empty answer never reaches a model (`blank_response`).
- WSL `/mnt/c`: Revise does not see source edits, so restart the julia-mcp session (`julia_restart`) after changing `src/`.

- In notebooks the config variable is always named `paif_cfg` (docs, demos, skill, tests); inside `src/` plain `cfg` function arguments are fine.

- The ratings file is append-only while students work; the only rewrite is `ai_feedback_export(...; compact = true)`, which writes a temporary file in the same folder and moves it over the original (never edit the file in place). Only a well-formed empty widget value counts as a withdrawal; garbage records nothing.
- Ollama discovery must never throw or block a notebook for long (short timeouts, results cached for seconds); the `"ollama"` model alias must resolve everywhere a model id is read (`defaults.model`, `grading_model`, an exercise's `model`, `--model`).
- Feedback is local-only: never add network calls for it. A student's answer is written only when the instructor enabled `share_answer` *and* the student ticked the box; hidden inputs must be ignored when recording (tests cover tampered values).

- Grading invariants: nothing is sent to a model without `yes = true`; never modify student clones; send only answer text/code (never student ids or folder names); scores are computed in Julia from `met` and `points`; static extraction never evaluates student code; run mode only in a throwaway copy with a scrubbed environment and a timeout. A classification that is not one of the four codes means ungraded (`met` empty), which raises the grade-by-hand flag. The grade cache key ignores timings.
- Run mode is **advisory and not a sandbox**: student code runs inside the driver's process and can read home-directory credentials, other clones, `exercises.json`, the network and the nonce. Say so wherever run mode is documented (the docs, skills) and recommend a container or `bwrap --unshare-net`. The per-run nonce and HMAC on collected records (`PAIF_COLLECT_NONCE`, `record_signature`) only feed the "unverified / possibly tampered" flag; never describe them as proof. `bin/paif-grade.jl` merges collected data only with `--run` or `--use-collected` and prints its date.
- Default env names are `PAIF_API_KEY`/`PAIF_URL` (Ollama's address: `OLLAMA_HOST`, `OLLAMA_PORT`) (legacy `FOUNDRY_*` only as a fallback for the defaults); the default `anthropic-version` header is `2023-06-01`; `validate_exercises` errors when no model resolves.

- Accessibility checks: static (`PAT.a11y_static`) plus browser: export the gallery (`PAT.export_html`) and run axe via pluto-skills `tools/browser/a11y_audit.mjs` (it needs `browser.newContext()` instead of `browser.newPage()` with the installed axe version, and Chromium needs libnspr4/libnss3/libasound2t64),
  and for real clicks run `test/browser/click_widgets.mjs` against a live gallery (`PAT.start_server`). Remaining axe findings on the gallery are Pluto's own editor chrome (unnamed CodeMirror textboxes, runtime labels, a scroller); in a *static export* Pluto also dims bound widgets, which shows as low-contrast text that disappears in a live notebook.

## Style
BlueStyle (4-space indent in `src/`; tabs are fine in notebook files). Put a space after an integer and before a `.` used for broadcasting (`1 .+ x`).

## Pitfalls
- A cell calling `Pkg.activate` makes Pluto turn its package manager off for that notebook. The demos do not call it, so Pluto installs their packages on first open.
- Pluto notebooks that `using PlutoAIFeedback` resolve it from the General registry. For unreleased code, use `pkg_develop!` on a copy (an absolute path: do not commit such a copy).
- WSL `/mnt/c` has no file-change notifications; Revise falls back to polling.
