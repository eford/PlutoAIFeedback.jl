# Instructor guide

## For instructors

1. **Write `exercises.json`**: `new_exercises_template("exercises.json")` copies a generic example.
   One entry per answer cell, with a unique id; optional `notes`, `context`, `max_words`, `max_tokens`, `model`.
2. **Validate and build**: `validate_exercises("exercises.json")` (it reports problems, including exercises for which no model resolves, and warns about keys it does not know, which are usually typos), then
   `build_data("THE-CLASS-KEY"; src = "exercises.json", dst = "ai_feedback_data.bin")`.
   Bump `"version"` in `exercises.json` whenever anything changes; it invalidates students' cached hints.
3. **Publish `ai_feedback_data.bin`** at the `data_url` (never `exercises.json`).
4. **Check**: `check_setup(paif_cfg; notebooks = ["lab1.jl"], live = false)` verifies the data loads, environment variables
   are set, and every `@ai_hint` or `@ai_code_hint` id exists. It warns when `data_url` could not be reached and a possibly stale local copy of the data file was used instead, and when Julia has a single thread (code exercises
   cannot be timed out then). With `live = true` it sends one real request. It prints only the problems (lines starting with ✗ or !) and returns `true` or `false`; add `verbose = true` for the full report.
5. Try it without a key: `srv = MockServer.start()`, then set `ENV["PAIF_URL"] = srv.url` and any `PAIF_API_KEY`. In a notebook, also pass `show_without_model = true` to `AIFeedbackConfig`, because a mock server does not count as a model.

### Rubrics, modes and models (optional fields in `exercises.json`)

- `"rubric"`: lines like `1 point — idea` (or a list of strings / `{"points", "text"}`). The model returns a true/false verdict per item and a classification
  (`RESP_ATTEMPT`, `RESP_QUESTION`, `RESP_GAVEUP`, `RESP_OTHER`); the **score is computed in Julia**, not by the model. Questions and give-ups get a fitting reply
  instead of a hint on content.
- `"mode"`: `"two_call"` (default with a rubric: grade, then write feedback conditioned on the grade so it cannot contradict the score), `"one_call"` (grade and feedback in one JSON
  reply: faster and cheaper, less reliable on small models) or `"simple"` (no grading, the default without a rubric).
- `defaults.show_scores` / per-exercise `show_scores`: show points in the hint box (default `false`).
- `defaults.models`: models students may pick (strings, or objects), and `defaults.model` as the default. The model is part of the cache key.
  An object entry can also say *how to reach that model*, so one list can mix providers (any setting left out is inherited from `AIFeedbackConfig`):
  ```json
  "models": [
    "claude-haiku-5-5",
    {"id": "gemma4:e4b-it-qat", "label": "Gemma (on your laptop)", "backend": "openai",
     "url": "http://localhost:11434/v1", "timeout": 300, "extra_body": {"reasoning_effort": "none"}},
    {"id": "my-azure-deployment", "backend": "openai", "auth": "api_key", "env_url": "AZURE_OPENAI_URL", "env_key": "AZURE_OPENAI_KEY"}
  ]
  ```
  Per-model keys: `backend`, `auth`, `token_param`, `anthropic_version`, `timeout`, `extra_body`, `env_key`, `env_url`, and `url` (a literal URL used instead of the `env_url` variable;
  it suits a local server, which is the same on every student's machine; remote URLs usually belong in an environment variable). `check_setup` lists every model's endpoint and variables.
- Code exercises: `reference` holds your solution; optional `focus` (e.g. `["correctness", "type stability", "allocations"]`) and `code_system_prompt` at top level.

See `notebooks/demo_instructor.jl`. The Claude Code skill in `skills/pluto-ai-feedback/` automates steps 1 to 4 for a given notebook;
install it by symlinking: `ln -s "$(pwd)/skills/pluto-ai-feedback" ~/.claude/skills/pluto-ai-feedback`.

## Configuration

`AIFeedbackConfig(dir; class_key, data_url = "", backend = :anthropic, env_key = "PAIF_API_KEY", env_url = "PAIF_URL", ...)`

| Setting | Meaning |
|---|---|
| `backend` | `:anthropic` (Messages API) or `:openai` (chat completions) |
| `env_key`, `env_url` | names of the environment variables holding the key and the endpoint (defaults `PAIF_API_KEY` / `PAIF_URL`; `FOUNDRY_API_KEY` / `FOUNDRY_URL` are read as a fallback for the defaults only) |
| `env_url` value | base URL or the full endpoint URL. Anthropic: `https://api.anthropic.com` (or any URL ending in `/v1`) gets `/v1/messages` (`/messages`) appended; a URL ending in `/messages` is used as is; any other base URL is taken to be a gateway and gets `/anthropic/v1/messages` (`/v1/messages` if it already ends in `/anthropic`). OpenAI: `/chat/completions` is appended unless present |
| `auth` | `:x_api_key` (Anthropic default), `:bearer` (OpenAI default), `:api_key` (Azure `api-key` header) |
| `token_param` | `"max_completion_tokens"` (default for `:openai`) or `"max_tokens"` for older deployments |
| `anthropic_version` | sent as the `anthropic-version` header for `:anthropic` (default `"2023-06-01"`, which the Messages API requires); `""` sends none |
| `data_file`, `cache_file` | default to `ai_feedback_data.bin` and `ai_feedback_cache.jsonl` in the notebook's folder |
| `show_without_model` | `true` shows the AI features even when no model is available (default `false`, see below) |

Always pass `@__DIR__` from the notebook; the package cannot know the notebook's folder.
Exercise ids must be unique across all notebooks that share a folder (and so a cache file).

### When no model is available

By default, a notebook hides its AI features when none of the listed models can be used: the address or key is not set, Ollama is not running or has no models, or the only model is a `MockServer` started in the notebook. Saved hints are hidden too.
Everything else in the notebook works as usual, and a grading run still collects the answers.

- The package contacts only Ollama to decide this. A wrong key or an unreachable gateway still counts as available, and gives an error message when a student asks for a hint.
- Students who forgot to set their key now see nothing instead of a message about the missing variable. `check_setup(paif_cfg)` says what is missing.
- After setting a variable, restart the notebook. After starting Ollama, re-run the `paif_cfg` cell.
- Text you write yourself stays. Wrap it in `if ai_features_shown(paif_cfg) ... end` to show it only together with the AI features.
- For demos and debugging, `AIFeedbackConfig(...; show_without_model = true)` shows everything.

## Installing the package

PlutoAIFeedback is in the Julia General registry, so notebooks only need `using PlutoAIFeedback`
and Pluto's built-in package manager installs it. The demo notebooks in this repository use that same embedded setup, so opening one installs what it needs.
To try unreleased changes from a clone of this repository, see "Testing unreleased changes" below.

## Migrating from a pasted-in cell

Older notebooks pasted a `begin ... end` setup cell defining `DATA_URL`, `CLASS_KEY`, `fetch_hint`, and a local `@ai_hint(id, response, enabled)` macro.
Replace that cell with `using PlutoAIFeedback` and a `paif_cfg = AIFeedbackConfig(...)` cell, and add `paif_cfg,` as the first argument of each
`@ai_hint`. Existing `ai_feedback_data.bin` files keep working (same encryption). The hint cache has a new format and file name (`ai_feedback_cache.jsonl`), so hints cached by earlier versions are simply not reused; the old `ai_feedback_cache.json` is ignored and can be deleted.

## Testing unreleased changes

Notebooks that say `using PlutoAIFeedback` get the registered release. To test changes that are not released yet, work from the repository folder (`PKG` below) in these layers, cheapest first:

1. **Offline test suite** (no key, no network except localhost):
   ```
   cd PKG
   julia --project=. -e 'using Pkg; Pkg.test()'
   PLUTOAIFEEDBACK_SKIP_PLUTO=1 julia --project=. -e 'using Pkg; Pkg.test()'    # skip the ~4 minute headless-Pluto part
   julia +1.10 --project=. -e 'using Pkg; Pkg.test()'                           # the oldest supported Julia (needs juliaup)
   ```
   It covers encryption, caching, both backends against `MockServer`, rubrics, models, code reports, and `@ai_hint`/`@ai_code_hint` in a real headless Pluto.
2. **A real model** (uses tokens, except for a local server): set the `PLUTOAIFEEDBACK_LIVE_*` variables (see below) and run the same `Pkg.test()`.
   For example with Ollama: `PLUTOAIFEEDBACK_LIVE_URL=http://localhost:11434/v1 PLUTOAIFEEDBACK_LIVE_KEY=ollama PLUTOAIFEEDBACK_LIVE_BACKEND=openai PLUTOAIFEEDBACK_LIVE_MODEL=<tag> PLUTOAIFEEDBACK_LIVE_TIMEOUT=300`.
3. **A notebook, by hand.** The demos in `notebooks/` already work from a clone (see "Installing the package"): `demo_student.jl` builds its own demo data file the first time and offers Claude Haiku only if an API key is set, local models only if Ollama is running, and a mock model otherwise.
   To try unreleased code in a notebook copy, make the package resolve to the clone: with pluto-skills, `PAT.pkg_develop!("copy_of_demo.jl", "/absolute/path/to/PKG")`, then open it in Pluto (this keeps Pluto's package manager on).
   That records an absolute path, so never commit or hand out such a copy. A notebook that only says `using PlutoAIFeedback` needs no such step. With no API key and no local model the demo uses the mock server; to try a real model, export
   `PAIF_URL` and `PAIF_API_KEY` in the shell **before** starting Julia/Pluto from it.
4. **A student-like environment.** Check that a clean install of the release works: `JULIA_DEPOT_PATH=$(mktemp -d) julia -e 'using Pkg; Pkg.add("PlutoAIFeedback"); using PlutoAIFeedback'`
   (slow: it reinstalls everything). Also open a notebook with Pluto's package manager on to see that the first run installs dependencies.
5. **Before a release:** tests green on Julia 1.10 and current; every dependency (including stdlibs) has a `[compat]` entry; no course-specific text (`grep -riE 'astro|lab ?[0-9]|416|psu' .`);
   `version` bumped in `Project.toml` and a tagged release. New versions reach the General registry through the usual registration process; read the current General registry guidelines first.

## One list, several providers (Claude, an OpenAI-style model, Ollama)

Each entry of `defaults.models` can say how to reach that model, so one list can mix providers. This example is for an Azure API Management gateway that serves
Claude under `/anthropic` and GPT models under `/openai/v1`, plus a local Ollama server (`notebooks/demo_instructor.jl` shows the steps; put a list like this in `defaults.models`):

```julia
exercises["defaults"]["models"] = [
    "claude-haiku-5-5",                                   # Anthropic backend, PAIF_API_KEY / PAIF_URL (the defaults)
    Dict("id" => "gpt-6-luna", "backend" => "openai", "auth" => "api_key",
         "env_url" => "PAIF_OPENAI_URL",                  # same PAIF_API_KEY, different URL
         "extra_body" => Dict("reasoning_effort" => "none")),
    Dict("ollama" => true,                                # whatever the student has installed in Ollama (see below)
         "extra_body" => Dict("reasoning_effort" => "none")),
]
```

- **Claude** sends `x-api-key` to `<PAIF_URL>/anthropic/v1/messages`.
- **An OpenAI-style model** sends the key to `<its URL>/chat/completions`. Azure wants the key in an `api-key` header (`"auth": "api_key"`) and the URL to end in `/openai/v1`.
  Other OpenAI-compatible servers usually want `Authorization: Bearer`, which is the default for `"backend": "openai"`.
- **A bare `"gpt-..."` name works on such a gateway.** With the default `backend = :anthropic`, a name starting with `gpt-` and no `backend`, `url` or `env_url` of its own uses OpenAI's format, the `api-key` header and `PAIF_OPENAI_URL`,
  or `<PAIF_URL>/openai/v1` if that is not set. This does not happen when `PAIF_URL` is Anthropic's own API. For any other layout write the entry out as above. You can still add other settings, such as `extra_body`, to a `gpt-` entry.
- **`"id"` is the model's name on the service.** On Azure it is the *deployment name*, which can differ from the model name.
- **`env_url` and `env_key` name environment variables; `url` is a literal.** Use `url` only for something that is the same on every machine, such as Ollama.
  Keep remote URLs and all keys in environment variables, because the data file is only obfuscated.
- A reasoning model can spend a small token budget on hidden thinking and return nothing (`finish_reason: "length"`). The package retries once with 4x the budget; `reasoning_effort: "none"` avoids it if the model accepts that field.

### Environment variables and the launcher script

Pluto reads environment variables when it starts, so set them in the shell first. `bin/run-pluto.example.sh` does that and then starts Pluto. Copy it to `bin/run-pluto.sh`,
which is in `.gitignore` so your key is never committed, fill in the values, and run `bash bin/run-pluto.sh`:

```bash
export PAIF_API_KEY="..."                           # the key
export PAIF_URL="https://YOUR-GATEWAY.example.edu"  # Claude's base URL
export PAIF_OPENAI_URL="${PAIF_URL%/}/openai/v1"    # the OpenAI-style models
julia -e 'using Pluto; Pluto.run()'
```

If a model's hint fails, test the request outside Julia to separate a wrong URL from a wrong model name. A 404 from `<url>/chat/completions` with a correct key is usually the path
(add `/openai/v1`) or the deployment name; a 401 "missing subscription key" is the header (`api-key` instead of Bearer):

```bash
curl -s -w "\n[%{http_code}]\n" "$PAIF_OPENAI_URL/chat/completions" -H "api-key: $PAIF_API_KEY" -H "content-type: application/json" \
  -d '{"model":"gpt-6-luna","messages":[{"role":"user","content":"hi"}],"max_completion_tokens":50}'
```

## Local models (Ollama)

Put `{"ollama": true}` in `defaults.models` and each student gets the models installed on *their own* Ollama server:

```json
"defaults": {"model": "claude-haiku-5-5",
             "models": ["claude-haiku-5-5", {"ollama": true, "extra_body": {"reasoning_effort": "none"}}]}
```

- **Which models:** the list comes from the server's `/api/tags`, so the picker shows whatever the student has pulled (embedding-only models are left out: the server's own `capabilities` list decides, else the name), labelled `<tag> (Ollama)`.
  The list is read when the notebook builds the picker and reused for 20 seconds; if Ollama is not running, the Ollama models are simply missing. `check_setup(cfg; verbose = true)` prints what it found.
  `ollama_available()` returns `true` when a server answers and has at least one chat model, so a notebook can choose between Ollama and the mock server.
- **The default Ollama model:** set `defaults.model`, `defaults.grading_model` or an exercise's `model` (and the grading assistant's `--model`) to `"ollama"` to mean *the smallest installed `gemma4` model, else the first model Ollama lists*.
  If nothing is installed it falls back to the first other model in your list.
- **The port:** the default is `http://127.0.0.1:11434`. Students who run Ollama elsewhere set `OLLAMA_HOST` (the variable Ollama itself uses: a host, `host:port`, `:port` or a URL; `0.0.0.0` is reached as `127.0.0.1`) or just `OLLAMA_PORT`
  (which wins over a port in `OLLAMA_HOST`) in the shell before starting Pluto. No key is needed for a local server.
- **One fixed model:** `{"ollama": true, "id": "gemma4:e4b-it-qat"}` names the model yourself and still takes the address from the environment.
  Other keys on the entry (`timeout`, `extra_body`, ...) apply to every model it stands for; `timeout` defaults to 300 s.
- **Not covered:** an older, hand-written entry with `"backend": "openai", "url": "http://localhost:11434/v1"` still works, but has a fixed port and a fixed model name.

Ollama serves an OpenAI-compatible API, which is why these entries use `backend = :openai`. Local models can take
a minute per call, and graded `two_call` exercises make two calls, so raise `timeout`. Reasoning models (gemma, qwen3, …) may spend the whole `max_tokens` budget on hidden thinking and return nothing: the package retries once with 4x the budget, and you can switch thinking off with `extra_body = Dict("reasoning_effort" => "none")`. (Tested: a single hint from `gemma4:e4b-it-qat` takes about 50 s on a laptop; `token_param` makes no difference there.)

## Testing against a real model

`Pkg.test()` always runs offline (mock server). To also run `test/live.jl` against a real endpoint, set `PLUTOAIFEEDBACK_LIVE_URL`, `_LIVE_KEY`, `_LIVE_BACKEND`
(`anthropic` or `openai`) and `_LIVE_MODEL` (optionally `_LIVE_TIMEOUT`, `_LIVE_TOKEN_PARAM`) in your shell or in a gitignored `test/live.env` file.
Without all of them the live tests are skipped, so GitHub CI passes without secrets. The live test checks that a hint (and a rubric grade) comes back and that a sentinel word
in the reference answer does not leak, even when the student's answer asks for it. The CI workflow has an optional manual job that uses repository secrets of the same names.

## Collecting student feedback on the hints

Optionally, students can rate each hint (👍/👎), leave a comment, and choose to share their answer, so you can see which models, exercises and prompts work.
**Nothing is ever sent over the network.** Feedback is written to a local file and students export it themselves.

**Instructor: switch it on in the data file** (nothing is recorded or shown without a `feedback` setting). Per-exercise `feedback` overrides `defaults.feedback`; `false` turns it off for one exercise:

```json
"defaults": {"feedback": {"rating": true, "comment": true, "share_answer": false, "label": "Was this hint helpful?"}},
"exercises": {"some-id": {"feedback": {"share_answer": true}}}
```

Each of `rating`, `comment` and `share_answer` says whether that input is shown (`rating` and `comment` default to `true`, `share_answer` to `false`). Hidden inputs are also ignored when recording.

**Notebook:** put the widget under the hint (a thumb button pair, a comment box and an "include my answer" checkbox, each only if enabled) and pass its value to the hint cell, plus an export button:

```julia
fb_1 = @ai_hint(paif_cfg, "some-id", response_1, ai_feedback_on | ai_1; feedback = ai_fb_1)
```
```julia
@bind ai_fb_1 ai_feedback_widget(paif_cfg, "some-id")
```
```julia
@bind ai_export ai_button("Export my feedback")
```
```julia
ai_feedback_export(paif_cfg, ai_export)
```

**What is recorded**, one line per rating or comment, in `ai_feedback_ratings.jsonl` next to the notebook (appended, like the hint cache): time, exercise id, model, the hint's cache key, the **hint text**,
classification, rubric verdicts and weights, the rating (`1`, `-1`, or `0` for comment-only), the comment, data-file `version`, prompt hash and package version.
The student's **answer** (or, for code hints, the source) is included **only if** `share_answer` is enabled for that exercise *and* the student ticked the box. A rating refers to the main hint, not to a second opinion.

**Student side:** the export button shows exactly the text that would be shared (nothing has been sent); the student copies it into their submission or saves it as a file. They can also hand in `ai_feedback_ratings.jsonl` itself.

The file only grows while the student works, so a student who changes their mind has several lines for one hint. `ai_feedback_export(paif_cfg, ai_export, fb_1; latest = true, compact = false)` handles that:
- `latest = true` (the default) shows only the newest line for each hint, and leaves out a rating the student took back (clicked again to withdraw, which is recorded as an empty line).
- `compact = true` also rewrites `ai_feedback_ratings.jsonl` to exactly what is shown, so what is stored is what would be shared. The new text goes to a temporary file in the same folder, which is then moved over the original, so the file is never left half written. Older lines are removed for good, and the box says how many.
- `latest = false` shows every line.

**Instructor analysis:** collect the exported text files and/or ratings files (or whole student folders) and summarize:

```julia
using PlutoAIFeedback
ai_ratings_summary("submissions/")                          # by exercise and model, worst-rated first
ai_ratings_summary("submissions/"; by = (:id, :model, :prompt_hash))   # did a prompt change help?
ai_ratings_summary("a.txt", "b.txt"; by = (:model,))                   # any of :id, :model, :prompt_hash, :data_version, :classification
ai_ratings_load("submissions/")                              # the raw rows (including hints, comments and shared answers)
ai_ratings_summary("submissions/"; latest = true)           # count each student's final rating of each hint once (the default counts every line)
```

Each summary row has the grouping fields plus `n` (rated), `up`, `down`, `up_rate` and the `comments`. Treat the rows with shared answers as student work: store them as carefully as any other submission.
Tell students what the export contains. Because the exported text is easy to edit, treat it as indicative, not as an audit trail.

## The error explainer

`ai_error_button` and `@explain_error` (see the [student guide](student.md)) work with any data file, including older ones: putting the button in a notebook is what switches them on.
To switch them off for a whole class without editing notebooks, set `"defaults": {"explain_error": false}` in `exercises.json`, bump `version` and rebuild. The button then disappears.

To change the limits (20 requests per session, 10 seconds apart), use an object instead: `"explain_error": {"max_calls": 40, "cooldown": 5}`. Leave out the one you do not want to change.
The limits prevent accidental overuse, they are not a budget: students can restart the notebook, or click `ai_error_reset_button` if you put one in. The limits do not apply to `@ai_hint`.

Explanations use the default model unless the notebook passes `model = ai_model`. They describe the fix in words and are told not to write corrected code, but a model may not always follow that. Try the button on a few typical mistakes with the model you plan to use.

## The hint cache

Hints are cached in `ai_feedback_cache.jsonl` next to the notebook, shared by every notebook in that folder. It is JSON Lines: a header line `{"format":2}`, then one line per hint
(`k` key, `id` exercise id, `model`, `t` time, `pkg` package version, `h` the hint fields). It is only ever appended to, so notebooks writing at the same time cannot lose each other's
entries, and a damaged line loses only itself. It contains no student text (the key is a hash). The key includes the model, the data-file `version`, and a hash of the package's own
prompts, so editing your exercises *or* upgrading to a version with different prompts discards old hints. Delete the file to clear the cache.

