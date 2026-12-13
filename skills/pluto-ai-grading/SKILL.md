---
name: pluto-ai-grading
description: Grade a class from students' repository clones with PlutoAIFeedback. Finds each student's answers in their Pluto notebooks (statically, or by running them in throwaway copies), grades rubric exercises with per-item verdicts and evidence, reviews code exercises, and builds an HTML report plus CSV gradebook that shows the student's own thumbs/comments beside the AI's feedback and flags disagreements. Use for "grade these submissions", "help me grade lab 2", "which hints did students dislike", or "re-grade after I changed the rubric".
---

# Grading a class with PlutoAIFeedback

Everything runs through `bin/paif-grade.jl` in the PlutoAIFeedback folder (`julia --project=. bin/paif-grade.jl ...`); read its header for all options.
The functions behind it live in the submodule `PlutoAIFeedback.Grading` (`using PlutoAIFeedback.Grading`): `grading_config`, `plan_class`, `describe`, `grade_class`, `write_report`. Follow the steps in order and use
AskUserQuestion for every decision below. **Never send anything to a model before the user has seen the dry-run plan and said yes.**

## 1. Gather what you need
- **Class folder**: a folder with one subfolder (a clone) per student, or a single clone. The folder name is the student id (never sent to a model).
- **The instructor's `exercises.json`**: the private file with rubrics, reference answers and `version` (not the students' encrypted copy). Run `validate_exercises` first.
- **Where answers leave the machine**: answers and code go to the model provider under the instructor's key. Ask which endpoint to use: the course gateway, or a local Ollama server so nothing leaves campus (`--backend openai`, `PAIF_URL=http://localhost:11434/v1` and a `grading_model` in `exercises.json`, or give `"grading_model": "ollama"` / `--model ollama` for the smallest installed `gemma4` (else the first model Ollama lists) at the address in `OLLAMA_HOST`/`OLLAMA_PORT`; plus a larger `--timeout`). Set `PAIF_URL` / `PAIF_API_KEY` (the older `FOUNDRY_*` names still work; or `--env-url`/`--env-key`) in the environment, never on the command line.
- **Grading model**: `defaults.grading_model` in `exercises.json`, else `defaults.model`; `--model` overrides. A stronger model than the one students use for hints is a good choice.
- **Students' feedback files**: students' thumbs and comments are in `ai_feedback_ratings.jsonl` (committed to their repo; if it is in `.gitignore` it will not arrive) or in exported text files (default `**/*feedback*.txt`, `--feedback-glob`). A ratings file can hold several lines per hint (a student who changed their mind, or took a rating back as an empty line); `ai_ratings_summary(...; latest = true)` counts each student's final rating once.

## 2. Dry run (always)
`bin/paif-grade.jl plan CLASS --exercises exercises.json [--critique] [--include GLOB] [--exclude GLOB]`
Show the user the plan: students, notebooks, which exercises will be graded and why (rubric, code, thumbs-down), what is skipped and why, and the number of model calls. Point out notebooks that need run mode
("the answer is computed by the notebook"), students on an older data version, and exercise ids missing from `exercises.json`. Ask whether to go ahead, and about:
- `--critique`: one extra call per thumbs-down item asking whether the hint the student saw misled them, leaked the answer, or contradicted the rubric.
- `--run` (run mode): execute each notebook in a throwaway copy to read computed answers and to **run students' functions on your test cases** (code exercises then score by matching `expected`).
  This executes student code on this machine with a timeout and a scrubbed environment variable list, **but it is not a sandbox**: the code runs in the driver's own process and can read your home directory (credential files), the other students' clones, `exercises.json` and the network.
  Only use it for code you trust; otherwise run the whole thing in a container or under `bwrap --unshare-net`. **Run-mode scores are advisory**: collected records are signed with a per-run nonce so the report can flag unverified or inconsistent ones, but student code in the same process could forge them.
  It needs pluto-skills: `--pat-env <pluto-skills>/PlutoAgentTools`, and the notebook must expose the enabling bond (`ai_feedback_on` by default; `--enable-bond NAME` otherwise).
- `--use-collected`: merge run-mode data saved by an earlier run (`OUT/collected`) into a plan or report. It is never merged without `--run` or `--use-collected`; the collection date is printed, so check it is current.

## 3. Grade
`bin/paif-grade.jl grade CLASS --exercises exercises.json --yes [--run --pat-env ...] [--critique] --out grading-out`
Say once more, before a run-mode `--yes`, that it executes student code unsandboxed and that its scores are advisory.
Results are cached in `grading-out/grading_cache.jsonl` (keyed by answer, rubric, data version, model and prompts), so re-running after fixing one student or a typo in the report costs nothing for unchanged answers; changing the rubric or the model re-grades.
`bin/paif-grade.jl report CLASS --exercises exercises.json --out grading-out` rebuilds the report from the cache without calling any model.
Student clones are never modified; all output is in `--out`.

## 4. Review with the instructor
Open `grading-out/index.html` (students, scores, a list of flagged items) and the per-student pages. For each flagged item show: the answer, the per-item verdicts with the AI's evidence, the student's thumbs/comment and the hint they saw beside the AI feedback now, and any critique.
Flags are rules, not verdicts: thumbs-down with full marks, thumbs-up with a low score, a hint that talks about gaps when everything was met (or praises when nothing was), a comment, a hint written with a different prompt/data version, an answer changed after the rating, ungradable verdicts (including an unknown classification), and run-mode records that are unverified or possibly tampered with.
The scores are computed here from your point weights; the AI only says which items are met and why. Treat the CSV (`scores_long.csv`, `scores_by_student.csv`) as a first draft: check borderline items and every flagged one by hand. Ask before any change to the rubric; after changing `exercises.json`, bump its `version`, re-validate, and re-run.

## 5. Hand back
Summarize: students graded, items flagged, items needing manual grading (ungradable, needs-run, errors), calls made, and where the files are. Remind the user that the HTML pages contain student answers and should be stored like any other student work.
