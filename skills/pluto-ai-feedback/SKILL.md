---
name: pluto-ai-feedback
description: Set up AI hints (PlutoAIFeedback.jl) for an instructor's Pluto notebook or set of notebooks. Creates exercises.json from the notebook's questions and solutions, adds the settings, setup, checkbox and @ai_hint cells, builds the encrypted data file, and tests that it is ready to deploy (with the mock server, no API key needed). Use for "add AI feedback to this notebook", "set up hints for lab X", "update the hint data", or "is my AI feedback ready to deploy".
---

# PlutoAIFeedback setup for instructors

Read the pluto-skills `docs/invocation.md` for how to call PAT (julia-mcp `julia_eval`, or the CLI) if you have not this conversation. All notebook edits go through PAT / `pluto-authoring` (never hand-write cell delimiters or the embedded Project/Manifest); package changes go through `pluto-packages` (`PAT.pkg_add!`, `pkg_rm!`, `pkg_develop!`). Use JSON.jl, not JSON3.jl, in any scripts.

Package docs: the PlutoAIFeedback docs (`docs/src`) and `AGENTS.md`. Student-side API: `AIFeedbackConfig(@__DIR__; class_key, data_url, backend, timeout)`, `@ai_hint(paif_cfg, id, response[, enabled]; model = ai_model)` (returns an `AIHint` with `met`, `score`, …) and `@ai_code_hint(paif_cfg, id, f, cases[, enabled]; expected, source, model)`. Instructor API: `new_exercises_template`, `validate_exercises`, `build_data`, `check_notebook`, `check_setup`, `request_hint`, `MockServer`. Grading is the separate skill `pluto-ai-grading` (submodule `PlutoAIFeedback.Grading`).

## Workflow

### 1. Gather settings (AskUserQuestion)
Ask only what you cannot infer; give a recommended default.
- Which notebook(s), and where the course folder is (where `exercises.json` and the data file go; keep `exercises.json` out of any published repo).
- **Exercise id prefix**, unique across notebooks sharing a folder (for example `mycourse-lab2-`; then `...q1a`).
- **Class key** (a shared obfuscation key, not a secret; suggest a random string) and **data URL** where students download `ai_feedback_data.bin` (or empty for local-only).
- **Backend**: `:anthropic` or `:openai` (and `auth`/`token_param` for Azure or older deployments), and the env var names if not `PAIF_API_KEY`/`PAIF_URL` (the older `FOUNDRY_API_KEY`/`FOUNDRY_URL` are still read as a fallback). The direct Anthropic API needs only `PAIF_URL=https://api.anthropic.com`. Also ask whether students may use local models: `{"ollama": true}` in `defaults.models` offers whatever each student has installed in Ollama (address from `OLLAMA_HOST`/`OLLAMA_PORT`), and `"model": "ollama"` means the smallest `gemma4`, else the first listed. Models on different services can be mixed in one list, each with its own `backend`, `env_url` and `env_key` (see the instructor guide).
- Which questions get hints (default: every free-text answer cell), and hint length (`max_words`, default 120).
- Whether to grade with a rubric (and `one_call` vs `two_call`), whether students may choose among several models (and the default), whether some models are reached differently (another provider, a local Ollama URL: per-model `backend`/`url`/`env_key`/`env_url`), whether to offer a second-opinion button, and whether to collect student feedback on hints (`feedback` in the data file: which of `rating`, `comment`, `share_answer` to show; explain what an export contains), whether to show scores, and whether any exercises are *code* exercises (a student-written function plus the test inputs and, optionally, expected values).
- For local servers such as Ollama: `backend = :openai`, base URL `http://localhost:11434/v1`, and a larger `timeout` (180 s or more).

### 2. Read the notebook
Use `PAT.summary(path)` and `PAT.cells(path; kinds=["doc"])`, not a raw Read. Identify each free-text answer cell (typically `response_*` defined as `md"""..."""` or missing) and, for each, the question text (the nearest preceding doc cell), any lab context shown to students, and the instructor's reference answer (the answer cell in the solution version, or ask for it). Ask the user for any reference answer you cannot find; never invent one.

### 3. Write `exercises.json`
In the course folder run `new_exercises_template("exercises.json")` (julia-mcp, env = the PlutoAIFeedback project, or `using PlutoAIFeedback` in a scratch environment), then replace the example entries: one per answer cell, with `question`, `reference`, optional `notes` (common mistakes, what a good answer must mention), `context`, `max_words`, and, when asked, a `rubric` (`1 point — idea` lines, each a distinct idea the answer must show; never put the answer wording in a way that could be echoed) with `mode`, or `focus` for code exercises. Put several choices under `defaults.models` with the instructor's `defaults.model`. Keep the default `system_prompt` unless asked. Set `"version"` (bump it on every later change). Run `validate_exercises("exercises.json")` and fix everything it reports.

### 4. Edit the notebook (via PAT)
- `PAT.add_cell!` near the top, in this order: `using PlutoAIFeedback` (the package's own widgets need no PlutoUI); the `paif_cfg = AIFeedbackConfig(@__DIR__; class_key = ..., data_url = ..., backend = ...)` cell; then the settings `md"""` cell with `@bind` widgets `ai_checkbox(paif_cfg, "Hints on every question")` (`ai_feedback_on`), `ai_checkbox(paif_cfg, "Let me choose question by question")` (`ai_show_per_q`) and `ai_model_picker(paif_cfg)` (`ai_model`); put your own explanatory text about the AI features behind `ai_features_shown(paif_cfg)`, so it disappears with them when no model is available; use these package widgets, not PlutoUI's, so screen readers get labels. The settings cell must come after the `paif_cfg` cell because the picker uses `model_options(paif_cfg)`. Copy the exact cell text from the package README or `notebooks/demo_student.jl`.
- After each answer cell (and its `still_missing` check, if any) add two cells: the per-question checkbox cell (`@bind ai_<id>`) and `fb_<id> = @ai_hint(paif_cfg, "<prefix><id>", response_<id>, ai_feedback_on | ai_<id>; model = ai_model)` (omit `; model = ...` and `second_opinion` if there is a single model; with several models you can add `second_opinion = ai_more_<id>` bound to `ai_second_opinion_button(paif_cfg)` in the checkbox cell, as in the README; name the result only if other cells will use it). If feedback is enabled, add `feedback = ai_fb_<id>` to the hint call and a cell `@bind ai_fb_<id> ai_feedback_widget(paif_cfg, "<prefix><id>")` after it, and once at the end `@bind ai_export ai_button("Export my feedback")` plus `ai_feedback_export(paif_cfg, ai_export, ai_fb_<id>, ...)`, passing every rating widget so the export refreshes as students rate (by default it shows only each hint's newest rating; `compact = true` also rewrites the ratings file to that, atomically). For a code exercise add `@ai_code_hint(paif_cfg, "<prefix><id>", student_fn, [cases...], ai_feedback_on; expected = [...])` after the cell defining the function. Use `--after <cell id>` placement and unique bind names. The hint cell contains only the `@ai_hint(...)` call, which may be assigned to a name (`fb_<id> = @ai_hint(...)`, as in the README) when other cells use the result; keep other code out of it.
- Error explainer (only if the user wants it): two cells, `@bind ai_err ai_error_button(paif_cfg)` and `@explain_error(paif_cfg, ai_err; model = ai_model)`. One pair after each exercise with its own bind name, or one pair for the notebook with `cell = :notebook`. No entry in `exercises.json` is needed; `"defaults": {"explain_error": false}` switches it off, and `{"max_calls": 40, "cooldown": 5}` there changes the limits. Optional: `ai_error_button(paif_cfg; second_opinion = true)` for a second model, and `@bind ai_more ai_error_reset_button(paif_cfg)` plus `ai_error_reset(paif_cfg, ai_more)` so students can start a new count.
- Package: `PlutoAIFeedback` is in the General registry, so `using` suffices in embedded mode. Only for testing unreleased changes, `PAT.pkg_develop!(copy_path, "<abs path to PlutoAIFeedback>")` on a **copy** of the notebook, never on the one to ship (it records an absolute path). In external-environment notebooks (`pkg_mode` = "external") add the registered package to that project instead.
- Finish with `PAT.lint(path)` and `pluto-validate`.

### 5. Build the data file
`build_data(CLASS_KEY; src = "exercises.json", dst = "ai_feedback_data.bin")`. Place `ai_feedback_data.bin` next to the notebook for local runs; tell the user to upload it to the data URL.

### 6. Test readiness
1. `check_setup(paif_cfg; notebooks = [paths], verbose = true)` (without `verbose` it prints only problems and returns `true`/`false`): data loads, ids all exist (`missing_ids` empty, `duplicate_ids` empty), no unexpected unused ids.
2. Mock-server run: on a **copy** of the notebook (PAT `open_session` on the copy; `pkg_develop!` the package into the copy only if testing unreleased code), start `MockServer.start()` (if it runs in the notebook's own process, add `show_without_model = true` to `AIFeedbackConfig`, or the AI features stay hidden), set `PAIF_URL` / `PAIF_API_KEY`, switch hints on with `PAT.set_bonds!(h, :ai_feedback_on => true)`, and confirm every `@ai_hint` cell finishes with status ok and writes `ai_feedback_cache.jsonl`. Use `pluto-run` for a plain end-to-end run with hints off (no errors).
3. For graded exercises check `request_result(paif_cfg, id, "a deliberately weak answer")` and a strong one against the mock server: scores and `met` should differ. For code exercises check that `PlutoAIFeedback.function_source` finds the function in the *saved* notebook file.
4. If the user has real credentials in the environment and agrees (it uses tokens), run `check_setup(paif_cfg; live = true, verbose = true)` once and show the hint; check it does not reveal the reference answer.
5. Report: ids covered, version, files to deploy (`ai_feedback_data.bin` only; **not** `exercises.json`), the class key and data URL used, and reminders: tell students that turning hints on sends their answers to the AI provider; the class key is obfuscation not security; bump `version` when data changes.

### Reviewing feedback later
Collect students' exported text or ratings files and run `ai_ratings_summary(folder; by = (:id, :model, :prompt_hash), latest = true)` (`latest = true` counts each student's final rating of each hint once); low `up_rate` rows and their comments point to prompts or exercises that need work. Bump `version` after changing prompts or exercises.

### Updating later
Edit `exercises.json`, bump `version`, re-validate, rebuild, re-upload, and re-run step 6.1. Students' cached hints are discarded automatically by the version bump.

## Rules
- Never commit or publish `exercises.json`, real API keys, or `.dev.vars`.
- Do not change a shipped notebook beyond the cells above; show a `PAT.diff_notebooks` summary when done.
- Do not put course-specific text into the PlutoAIFeedback package itself; course content lives only in the instructor's folder.
