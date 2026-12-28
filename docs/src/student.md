# Student guide

## For students (what a notebook looks like)

Notebook cells, in order (the settings cell comes **after** the `paif_cfg` cell because the model picker uses it). The configuration variable is called `paif_cfg` (PlutoAIFeedback config) so it will not collide with a `cfg` you use elsewhere in the notebook:

```julia
using PlutoAIFeedback
```

```julia
paif_cfg = AIFeedbackConfig(@__DIR__;
    class_key = "THE-CLASS-KEY",
    data_url = "https://example.edu/mycourse/ai_feedback_data.bin")   # "" = local file only
```

```julia
md"""
**AI hints** (uses your own `PAIF_API_KEY` and `PAIF_URL` environment variables; ...)

- $(@bind ai_feedback_on ai_checkbox(paif_cfg, "Hints on every question"))
- $(@bind ai_show_per_q ai_checkbox(paif_cfg, "Let me choose question by question"))
- $(@bind ai_model ai_model_picker(paif_cfg))
"""
```

Then, under each answer cell (e.g. `response_1`), a checkbox cell and a hint cell:

```julia
md"""$(@bind ai_1 (ai_show_per_q === true ? ai_checkbox("AI hint for this question") : html"")) $(@bind ai_more_1 ai_second_opinion_button(paif_cfg))"""
```

```julia
fb_1 = @ai_hint(paif_cfg, "mycourse-lab1-q1", response_1, ai_feedback_on | ai_1; model = ai_model, second_opinion = ai_more_1)
```

- **No model, no AI features:** when no listed model can be used, the checkboxes, buttons, menus and result boxes are hidden, and so is the outline Pluto draws around the hint cells. See "When no model is available" in the [instructor guide](instructor.md).
  Write `ai_checkbox(paif_cfg, "...")`, with the configuration: `ai_checkbox("...")` cannot tell and is always shown.
  For your own text about these features, `ai_features_shown(paif_cfg)` tells whether they are shown:
  `ai_features_shown(paif_cfg) ? md"Tick the box to get a hint." : md""`. For text about the error explainer use `ai_features_shown(paif_cfg, :explain_error)`, which is also `false` when the instructor has switched the explainer off.
- **Second opinion button** (shown only when the instructor lists more than one model): `@bind ai_more_1 ai_second_opinion_button(paif_cfg)` next to the checkbox, and
  `second_opinion = ai_more_1` in the hint call (above). Each click adds a box with a hint from the next model in the list (never the same one); the result's `fb.alt` holds it.
- The fourth argument is optional: `@ai_hint(paif_cfg, "id", response)` follows the notebook variable `ai_feedback_on`.
- `model = ...` is optional too. A hidden picker gives `missing`, meaning the instructor's default model.
- Optional extras: `second_opinion = ai_more_1` (above) and `feedback = ai_fb_1` (see "Collecting student feedback").
- Combine checkboxes with a single `|`, not `||` (a hidden checkbox is `missing`).
- Students set `PAIF_API_KEY` and `PAIF_URL` (or the names you configure) before starting Julia. For the Anthropic API itself: `PAIF_URL=https://api.anthropic.com` and an Anthropic API key. The older names `FOUNDRY_API_KEY` / `FOUNDRY_URL` are still read when the new ones are unset.
  If the instructor lists models on different services, they may also ask you to set further variables (for example `PAIF_OPENAI_URL`). Set them in the same shell, before starting Pluto. A script that does this for you is described in the [instructor guide](instructor.md).
- **Local models:** if the instructor offers local models and you run Ollama on your computer, the models you have installed appear in the model picker. If Ollama listens somewhere other than `127.0.0.1:11434`, set `OLLAMA_HOST` (a host, `host:port` or URL) or just `OLLAMA_PORT` before starting Pluto.
- **Exporting your feedback:** `ai_feedback_export(paif_cfg, ai_export, ai_fb_1, ai_fb_2)` shows what has been recorded. Name the rating widgets (or the hint results) after the button, so the export updates as you rate. It shows only your newest rating of each hint (`latest = true`) and leaves out a rating you took back;
  `compact = true` also rewrites `ai_feedback_ratings.jsonl` to exactly what is shown (see the instructor guide).
- An empty (or whitespace-only) answer sends nothing: the hint cell shows "Write an answer first." and `fb.status` is `:off`.

See `notebooks/demo_student.jl`.

### Explaining a Julia error

A button that explains an error message takes two cells. It needs no exercise in the data file:

```julia
@bind ai_err ai_error_button(paif_cfg)
```

```julia
@explain_error(paif_cfg, ai_err)
```

A notebook that uses only this feature needs no data file or class key. List the models instead (the entries are the same as in `defaults.models`). For models that need more than a name, see "One list, several providers" in the [instructor guide](instructor.md):

```julia
paif_cfg = AIFeedbackConfig(@__DIR__; models = ["claude-haiku-5-5"])
```

When the student clicks the button, the AI explains what the message means, where the mistake started and how to spot it next time. It hints at the fix but does not write the corrected code.
If the cell failed only because an earlier cell failed, the earlier error is explained.
Once the student has fixed the cell and run it again, the explanation goes away. If the cell now fails with a different error, a note says to click the button again.

| `cell = ...` | Which error is explained |
|---|---|
| `:above` (default) | the nearest cell above the button that has an error; use one button per exercise |
| `:notebook` | the first cell in the notebook that has an error; one button is enough |
| `-1`, `-2`, ... | the cell that many places above the button |
| `:my_function` | the cell that defines this variable or function |
| `"<cell id>"` | the cell with this id |

`model = ai_model` uses the student's choice in the model picker. Use a different bind name (`ai_err_1`, `ai_err_2`, ...) for each button.

**What is sent.** Nothing until the button is clicked. Then: the failing cell, its error message and stack trace, the code of the cells it depends on, the types and array sizes of the variables it uses, the Julia version and the package list.
Values of variables are not sent, except where the code or the error message shows them. Text assigned to names such as `class_key` or `API_KEY` is removed, but do not rely on this to protect a secret typed into a notebook.
Explanations are kept in memory only. To show students exactly what a click sends, add a cell with `ai_error_sent(ai_err)` (with the same `cell = ...` as `@explain_error`). It disappears once the error is fixed.

**A second model.** `ai_error_button(paif_cfg; second_opinion = true)` adds an "Ask another model" button when the config lists at least two models. The other model's answer appears below the first one.

**Limits.** There are at least 10 seconds between requests and at most 20 requests per session. A request that fails counts, an answer from memory does not. At the limit, a message says why there is no explanation. To change the limits in a notebook that lists its own models:

```julia
paif_cfg = AIFeedbackConfig(@__DIR__; models = ["claude-haiku-5-5"], explain_error = Dict("max_calls" => 40, "cooldown" => 5))
```

With a data file, the instructor sets them there (see the [instructor guide](instructor.md)). Either way, a reset button lets students start a new count without restarting the notebook:

```julia
@bind ai_more ai_error_reset_button(paif_cfg)
```

```julia
ai_error_reset(paif_cfg, ai_more)
```

### Accessible controls

`ai_checkbox(label; default)`, `ai_model_picker(paif_cfg)`, `ai_button(label)` and `ai_second_opinion_button(paif_cfg)` are small widgets for `@bind` with real `<label>`s, so screen readers announce each control with its name
(PlutoUI's checkbox and select cannot be labelled). Their values are `true`/`false`, the model id (`missing` with a single model, meaning the default), and the click count. They need no PlutoUI.
The hint, "Fetching hint…" and error boxes are polite live regions, the feedback widget is a labelled group whose selected thumb is marked by an outline and a check mark (not colour alone),
and the export text area is labelled. `notebooks/demo_gallery.jl` shows every element in every shown/hidden combination.

### Using the result in other cells

`@ai_hint` returns an `AIHint` that displays itself as the hint box. Name it (`fb_1 = @ai_hint(...)`) and other cells can use its fields; those cells
re-run when the hint arrives. For graded exercises this lets the notebook react, for example showing a follow-up when `fb_1.met[2]` is false.

| Field | Purpose |
|---|---|
| `status` | Where the request is: `:off` (hints disabled, or hints on but the answer is empty, then `message` says so), `:pending` (request running), `:ok`, or `:error`. Check it before using the other fields. |
| `text` | The hint shown to the student (empty unless `status === :ok`). |
| `message` | The reason when `status === :error` (missing key, timeout, service error, ...). Empty otherwise. |
| `model` | The model id that wrote the hint (useful when students can choose a model). |
| `classification` | For graded exercises: `RESP_ATTEMPT`, `RESP_QUESTION`, `RESP_GAVEUP` or `RESP_OTHER`, so a notebook can tell a real attempt from a question or a give-up. `""` when not graded. |
| `met` | One `Bool` per rubric item, in the instructor's order: was that idea clearly shown? Empty when not graded (or when the model's verdicts did not line up with the rubric). |
| `points` | The weight of each rubric item (same order as `met`). Only the numbers, never the rubric wording. |
| `score`, `max` | *Computed* properties, not stored: points earned (`sum(points[met])`) and available (`sum(points)`). `nothing` when not graded. |
| `show_score` | Whether the instructor wants the score displayed (`show_scores` in the data file). It only affects the hint box; `score` is always available to code. |
| `cached` | `true` if the hint came from the on-disk cache instead of a new model call. |
| `alt` | A second opinion (another `AIHint`, with its own `model`, `text`, ...) after the student clicks the second-opinion button; otherwise `nothing`. |

Rubric *wording* is never in the result, only the booleans. `ai_summary(paif_cfg)` and `ai_log(paif_cfg)` give an in-memory snapshot of this session's
results (a snapshot: to make a cell react, depend on the `fb_1` value, not on `ai_summary`). Nothing is stored or sent anywhere.

### Hints on student code

```julia
function mean_abs(x)      # the student's cell
    ...
end
```

```julia
@ai_code_hint(paif_cfg, "mycourse-lab1-code1", mean_abs, [([1.0, -2.0, 3.0],), ([-0.5],)], ai_feedback_on;
              expected = [2.0, 0.5])
```

Arguments of `@ai_code_hint(paif_cfg, id, f, cases[, enabled]; expected, source, model)`:

- `paif_cfg`, `id`, `enabled`, `model`: as for `@ai_hint`. `enabled` defaults to `ai_feedback_on`.
- `f`: the student's function (the variable, not a call). If it is not defined yet, the hint cell shows Julia's `UndefVarError`.
- `cases`: a vector of test inputs you choose, each a tuple of positional arguments (`([1.0, -2.0],)`; note the trailing comma for one argument) or
  `(args = (...), kwargs = (; scale = 2))`. Each case is run on its own copy of the arguments, so a function that mutates its input cannot affect later cases or the cache.
- `expected` (optional): a vector with one right answer per case. They are compared in Julia (`isapprox` for numbers and numeric arrays, `isequal` otherwise) and the model is told only "matches: yes/NO", never the expected values.
  Leave it out if you want the model to judge correctness from your reference solution alone.
- `source` (optional): the function's source as a string. Normally found automatically (from the saved notebook file for a Pluto cell, or from the source file). Pass it if
  the lookup fails, or to show the model a different version of the code. Editing the code changes the cache key, so a new hint is requested.

The function is run on each case (a tuple of arguments, or `(args = (...), kwargs = (; ...))`) in the notebook's own process with a time limit.
The model receives the source, the results, any error and trimmed backtrace, steady-state time and allocations (the function is called twice so compilation
is not counted), and `code_warntype` output, plus whether each result matches `expected` (the expected values themselves are not sent). It gives hints about
runtime errors, wrong results, type instability and allocations, and is told never to write the fixed code. Limits: student code is run in-process,
so a tight infinite loop cannot be interrupted (the report says so; restart the notebook), and the time limit only works when Julia has more than
one thread (`julia -t 2`; with a single thread a loop that never yields blocks the whole session, and `check_setup` says so); a syntax error means the function never exists, so there is nothing
to run (Pluto shows its own error); pass `source = "..."` if the function's source cannot be located. The student's code is sent to the model, like answers.

