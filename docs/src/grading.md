# Grading assistant

!!! warning "Experimental"
    The grading assistant is experimental. Use it to explore and to find problems with hints and rubrics, not to assign actual grades. A person must review anything that affects a grade.

## Grading a class (instructor)

`bin/paif-grade.jl` (and the skill `skills/pluto-ai-grading/`) helps grade from a folder of student repository clones: it finds each student's answers, grades rubric exercises with per-item verdicts and evidence,
reviews code exercises, and writes an HTML report plus CSV gradebook that sets the student's own thumbs/comments next to the AI's feedback and flags disagreements.
The code lives in the submodule `PlutoAIFeedback.Grading` (`using PlutoAIFeedback.Grading` gives `grading_config`, `plan_class`, `grade_class`, `describe`, `write_report`, `student_reactions`, ...);
`using PlutoAIFeedback` alone loads only the student and instructor API.

```
julia --project=. bin/paif-grade.jl plan  CLASS_DIR --exercises exercises.json            # dry run: what would be graded, how many model calls; nothing is sent
julia --project=. bin/paif-grade.jl grade CLASS_DIR --exercises exercises.json --yes --out grading-out
julia --project=. bin/paif-grade.jl report CLASS_DIR --exercises exercises.json --out grading-out   # rebuild from the cache, no model calls
```

- **Which exercises**: every exercise with a rubric, every code exercise, and any exercise where the student gave a thumbs down.
- **Answers are read statically by default** (nothing of the student's is executed): the notebook file is parsed and literal answers (`md"""…"""`, strings) are read; both the package form
  `@ai_hint(paif_cfg, "id", response, …)` and the older pasted-in form `@ai_hint("id", response, enabled)` are understood. Code exercises get an AI review of the source ("not run").
- **Run mode** (`grade --yes --run --pat-env …/pluto-skills/PlutoAgentTools`) executes each notebook in a throwaway copy, reads computed answers, and runs students' functions on your `cases`
  (`expected` matches become the score). In run mode `@ai_hint` writes the submission to a file (`PAIF_COLLECT_FILE`) instead of calling a model. Collected data is stored under `OUT/collected/`
  and is merged into a plan or report **only** with `--run` or `--use-collected`; the collection date is printed. See "Run mode is advisory and not sandboxed" below.
- **Scores are computed from your point weights**; the model only says which rubric items are met, with a short quote as evidence. Check borderline and flagged items by hand.
  A classification the model returns that is not one of the four codes counts as ungraded and raises the "grade by hand" flag.
- **Rubric and reference come from your private `exercises.json`** (`defaults.grading_model` optionally picks a stronger model; `--model` overrides; `"ollama"` means the smallest installed `gemma4` on the local Ollama server, else the first model it lists). The numbered rubric item texts are sent with every
  verdict request (grading, one-call, instructor grading, critique), never the points. The students' own `ai_feedback_data.bin` is only used to warn about stale versions.
- **Privacy**: only answer text and code are sent to the model, never names or folder names; nothing is sent without `--yes`; any endpoint works, including a local Ollama server. Student clones are never modified.
- **Flags** (rules): thumbs down but full marks; thumbs up but low score; the hint they saw contradicts the verdicts; a comment; written with a different prompt or data version; answer changed since rating; verdicts that could not be matched to the rubric; run-mode records that look unverified. `--critique` adds an AI review of the hint a student saw.
- Students' feedback only arrives if their repos contain `ai_feedback_ratings.jsonl` (do not ignore it in the course `.gitignore`) or exported text files.
- Output: `index.html`, `student-<id>.html`, `scores_long.csv`, `scores_by_student.csv` and `grading_cache.jsonl` (re-runs are free for unchanged answers; the cache key ignores timings and byte counts in code run reports).

### Run mode is advisory and not sandboxed

Run mode executes student code. The driver (`bin/collect_with_pat.jl`) works in a throwaway copy of the student's folder (without `.git`), with a timeout, and removes environment variables that look like
credentials (names containing `KEY`, `TOKEN`, `SECRET`, `PASSWORD`, `PAIF`, `FOUNDRY`, `ANTHROPIC`, `OPENAI`, ...). **That is not a security boundary.** The notebook runs in the driver's own process, so student code can read
your home directory (SSH keys and other credential files), the other students' clones, your `exercises.json` (rubrics and reference answers) and the network. Only run it on code you trust, and for untrusted code use a container or
`bwrap --unshare-net` (with a read-only bind of the class folder and no access to your home directory).

Because of that, **run-mode scores are advisory**: treat them as a first draft to confirm, not as proof. To make accidental or casual tampering visible, the driver passes a random per-run nonce (`PAIF_COLLECT_NONCE`) and
every collected record carries an HMAC of its content under it (the nonce and the collection date are kept next to the collect file, `*.jsonl.meta`). When a plan is built, an item is flagged
"unverified or possibly tampered with" if its signature is missing or does not match, if its id was recorded more than once, or if its `case_matches` contradict the recorded run report.
Student code in the same process could still read the nonce and forge a valid record, so the flag *informs* you; it does not guarantee anything.

