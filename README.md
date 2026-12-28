# PlutoAIFeedback

AI **hints** (never answers) on free-text answers in [Pluto](https://plutojl.org) notebooks.
Students tick a checkbox; a short hint appears under their answer. The questions, reference
answers and prompt live in an encrypted data file that you build and publish; hints are cached on disk
next to the notebook, so repeated answers cost nothing.

- Works with the Anthropic Messages API (directly at `api.anthropic.com`, or through a gateway), OpenAI-style chat completions (including Azure OpenAI) and local servers such as Ollama, which can offer whatever models each student has installed.
- Each student uses their own API key and endpoint URL from environment variables (`PAIF_API_KEY` and `PAIF_URL`).
- The request runs in a background task, so the notebook stays responsive.
- Includes a local mock server, so you can develop and test without a key or tokens.

> **Privacy.** Turning hints on sends the student's answer text, plus your question and reference
> answer, to the model provider. Tell students so. The encryption of the data file is
> *obfuscation, not security*: the class key is in the notebook source, so a determined student can
> decrypt the reference answers. Do not rely on it for anything that must stay secret.

## See it in action

![Walk-through of the gallery notebook: a hint arrives, a second opinion is requested, the student rates it and exports the feedback](docs/src/assets/gallery.gif)

[`notebooks/demo_gallery.jl`](notebooks/demo_gallery.jl) shows every control and hint state. Open it in Pluto to try it. Section 1 is live and uses built-in mock models (no API key, no tokens); sections 2 to 5 show each state directly.

## Status and AI use disclosure

> **Experimental grading.** The grading assistant (`PlutoAIFeedback.Grading` and `paif-grade`) is experimental. Use it to explore
> and to spot problems with hints and rubrics, **not to assign actual grades**. Model verdicts can be wrong and run-mode scores are advisory
> and can be forged by student code. A person must review anything that affects a grade.

**AI use disclosure.** This package was developed with substantial assistance from Anthropic's Claude (through Claude Code): Claude wrote
most of the code, tests, documentation and skills, and also reviewed them. The author directed the design, made the judgement calls and
reviewed the results, but the code has had limited use in real classes, so read it before relying on it. At run time the package sends
student answer text to the model provider you configure (see the privacy note above).

## Documentation

Full documentation: <https://eford.github.io/PlutoAIFeedback.jl/dev/>
(or build it locally with `julia --project=docs docs/make.jl`; the sources are in [`docs/src`](docs/src)).

- [Student guide](docs/src/student.md): what a notebook looks like, widgets, using the result, code hints, explaining Julia errors.
- [Instructor guide](docs/src/instructor.md): `exercises.json`, rubrics, models, configuration, local models, collecting student feedback, the hint cache.
- [Grading assistant](docs/src/grading.md): `paif-grade` for a folder of student clones, including the advisory, unsandboxed run mode.
- [API reference](docs/src/api.md), [troubleshooting and development](docs/src/development.md).
- [`AGENTS.md`](AGENTS.md): invariants for contributors and AI assistants; [`skills/`](skills): Claude Code skills for authoring notebooks and grading.

## Quick start

PlutoAIFeedback is in the General registry. In a Pluto notebook, `using PlutoAIFeedback` is enough: Pluto's package manager installs it. From a REPL:

```julia
using Pkg
Pkg.add("PlutoAIFeedback")
```

Then, in a Pluto notebook:

```julia
using PlutoAIFeedback

paif_cfg = AIFeedbackConfig(@__DIR__;
    class_key = "THE-CLASS-KEY",
    data_url = "https://example.edu/mycourse/ai_feedback_data.bin")   # "" = local file only
```

Each student sets `PAIF_API_KEY` (and optionally `PAIF_URL`) before starting Julia.
To mix providers (Claude, an OpenAI-style or Azure model, Ollama) list each model with its own connection settings in `defaults.models`; see "One list, several providers" in the instructor guide. `{"ollama": true}` offers whatever models the student has installed in Ollama (default port 11434; `OLLAMA_HOST` or `OLLAMA_PORT` override it), preferring the smallest `gemma4`.
`bin/run-pluto.example.sh` sets the environment variables and starts Pluto: copy it to `bin/run-pluto.sh` (git-ignored, so keys are never committed) and fill it in. See the guides above for the remaining cells.

## Development

`julia --project=. -e 'using Pkg; Pkg.test()'` (the headless-Pluto tests take several minutes; set `PLUTOAIFEEDBACK_SKIP_PLUTO=1` to skip them). See [`AGENTS.md`](AGENTS.md).
`extras/worker/` holds an unused legacy Cloudflare Worker design; see its README.

## License

See [`LICENSE`](LICENSE).
