### A Pluto.jl notebook ###
# v1.1.1

#> [frontmatter]
#> title = "PlutoAIFeedback demo: instructor workflow"
#> language = "en"

using Markdown
using InteractiveUtils

# ╔═╡ f82b5476-f690-11f1-b32e-6f01ddfdb912
begin
	import Pkg
	Pkg.activate(dirname(@__FILE__))
	using PlutoAIFeedback, JSON
end

# ╔═╡ f826a8f4-f690-11f1-b92a-bb5e1eadf887
md"""
# Instructor workflow

1. Write questions and reference answers in `exercises.json`.
2. Validate it and encrypt it into `ai_feedback_data.bin` (the file students download).
3. Preview a hint, and check that everything is ready before deploying.

The exercises (`exercises.json`, which you never publish) are built in a temporary folder, and the encrypted data file and the hint cache are written next to this notebook. The demo can use a built-in mock model, so it needs no API key. The encrypted data file is written next to this notebook as `ai_feedback_data.bin`, where `demo_student.jl` finds it, so there is nothing to copy between notebooks.
"""

# ╔═╡ f8302ff0-f690-11f1-857b-d1fc449eb9f0
workdir = mktempdir()

# ╔═╡ f834c77c-f690-11f1-9871-7935b8b03808
md"""## 1. Start from the template

`new_exercises_template` copies a small, generic `exercises.json`. Edit one for your own notebook: one entry per answer cell, with a unique id (for example `"mycourse-lab1-q2a"`; ids must be unique across notebooks that share a cache file), the question text, and your reference answer. Add optional `notes` (common mistakes), `context`, `max_words`, `max_tokens` or `model` per exercise. **Bump `"version"` whenever you change anything** so students' cached hints are discarded.
"""

# ╔═╡ f8398fde-f690-11f1-bb10-c7d1c6db0056
exercises_path = new_exercises_template(joinpath(workdir, "exercises.json"))

# ╔═╡ f83f15e2-f690-11f1-a516-6f16a1f13fb1
validate_exercises(exercises_path)

# ╔═╡ 050ecdb6-f697-11f1-9616-fd3741257a3d
md"""
### Optional fields

- **`rubric`** (lines like `1 point — idea`) makes an exercise *graded*: the model returns a true/false verdict per item, the score is computed in Julia, and the notebook can react to it (`fb.met`, `fb.score`). `"mode"` picks `"two_call"` (grade, then write feedback that cannot contradict the grade; most reliable), `"one_call"` (faster and cheaper), or `"simple"` (no grading). The rubric wording stays private; students only get booleans. Set `"show_scores": true` in `defaults` to show points in the hint box.
- **`defaults.models`** lists the models students may choose from (a dropdown appears when there is more than one); `defaults.model` is the instructor's default.
- **Code exercises**: put the instructor's solution in `reference`, and optionally `focus` (what to look at: correctness, type stability, allocations). Student code is run by `@ai_code_hint` on the inputs you pass in the notebook.
"""

# ╔═╡ f843575e-f690-11f1-90a2-71a1f6c47bec
md"""## 2. Build the encrypted data file

The key must equal the `class_key` in the student notebooks' `AIFeedbackConfig`. It is obfuscation, not security: anyone who can read the notebook can decrypt the file. Do not put anything in it that you would not hand to a determined student. Never publish `exercises.json`.
"""

# ╔═╡ f847e302-f690-11f1-8e08-319109a1c4b6
data_path = build_data("demo-class-key"; src = exercises_path, dst = joinpath(@__DIR__, "ai_feedback_data.bin"))

# ╔═╡ f84dc574-f690-11f1-ba04-074b87724935
md"""## 3. Preview a hint

Here the "model" is the built-in mock server. With a real endpoint, set the `PAIF_API_KEY` and `PAIF_URL` environment variables (or the names you pass as `env_key`/`env_url`) before starting Julia and skip the mock.
"""

# ╔═╡ f852a828-f690-11f1-9872-55f898c19d14
paif_cfg = AIFeedbackConfig(@__DIR__; class_key = "demo-class-key", data_file = data_path)

# ╔═╡ f857b57a-f690-11f1-ad56-15f7af2bca79
begin
	mock = MockServer.start()
	ENV[paif_cfg.env_key] = "demo-key"
	ENV[paif_cfg.env_url] = mock.url
end

# ╔═╡ f85d3478-f690-11f1-8d0d-3929d4c98a17
request_hint(paif_cfg, "demo-q1", "Because squared numbers are bigger.")

# ╔═╡ f862aa68-f690-11f1-92d0-d7f04542513e
md"""## 4. Check readiness

`check_setup` reports whether the data loaded, whether the environment variables are set, and (given notebook paths) whether every `@ai_hint` id exists in the data. Add `live = true` to send one real request.
"""

# ╔═╡ f867ec1a-f690-11f1-8640-d1138a4e55f6
check_setup(paif_cfg)

# ╔═╡ b10c41fc-f6ef-11f1-8e92-5b89df3fc516
md"""## 5. Review student feedback

If you enable `feedback` in the data file, students can rate hints and export what was recorded. Collect their files (or whole folders) and summarize them. Here two made-up students' files stand in for real ones:
"""

# ╔═╡ b112e2de-f6ef-11f1-a2dc-cd3971c92148
begin
	students = joinpath(workdir, "submissions"); mkpath(students)
	fake(id, model, rating, comment) = JSON.json((; id, model, rating, comment, prompt_hash = "p1"))
	write(joinpath(students, "student1.txt"), join([fake("demo-q2", "claude-haiku-4-5", 1, ""), fake("demo-q1", "claude-haiku-4-5", -1, "too vague")], "\n"))
	write(joinpath(students, "student2.txt"), join([fake("demo-q2", "claude-sonnet-5-5", 1, "helpful"), fake("demo-q1", "claude-haiku-4-5", -1, "")], "\n"))
end;

# ╔═╡ 462dc6ea-4b03-4eb6-af3a-b45757b17a6d
ai_ratings_summary(readdir(students; join = true)...; by = (:id, :model))   # worst-rated first; a folder is searched only for ai_feedback_ratings.jsonl, so name the files

# ╔═╡ Cell order:
# ╟─f826a8f4-f690-11f1-b92a-bb5e1eadf887
# ╠═f82b5476-f690-11f1-b32e-6f01ddfdb912
# ╠═f8302ff0-f690-11f1-857b-d1fc449eb9f0
# ╟─f834c77c-f690-11f1-9871-7935b8b03808
# ╠═f8398fde-f690-11f1-bb10-c7d1c6db0056
# ╠═f83f15e2-f690-11f1-a516-6f16a1f13fb1
# ╟─050ecdb6-f697-11f1-9616-fd3741257a3d
# ╟─f843575e-f690-11f1-90a2-71a1f6c47bec
# ╠═f847e302-f690-11f1-8e08-319109a1c4b6
# ╟─f84dc574-f690-11f1-ba04-074b87724935
# ╠═f852a828-f690-11f1-9872-55f898c19d14
# ╠═f857b57a-f690-11f1-ad56-15f7af2bca79
# ╠═f85d3478-f690-11f1-8d0d-3929d4c98a17
# ╟─f862aa68-f690-11f1-92d0-d7f04542513e
# ╠═f867ec1a-f690-11f1-8640-d1138a4e55f6
# ╟─b10c41fc-f6ef-11f1-8e92-5b89df3fc516
# ╠═b112e2de-f6ef-11f1-a2dc-cd3971c92148
# ╠═462dc6ea-4b03-4eb6-af3a-b45757b17a6d
