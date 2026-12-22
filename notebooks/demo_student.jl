### A Pluto.jl notebook ###
# v1.0.4

#> [frontmatter]
#> title = "PlutoAIFeedback demo: student view"
#> language = "en"

using Markdown
using InteractiveUtils

# This Pluto notebook uses @bind for interactivity. When running this notebook outside of Pluto, the following 'mock version' of @bind gives bound variables a default value (instead of an error).
macro bind(def, element)
    #! format: off
    return quote
        local iv = try Base.loaded_modules[Base.PkgId(Base.UUID("6e696c72-6542-2067-7265-42206c756150"), "AbstractPlutoDingetjes")].Bonds.initial_value catch; b -> missing; end
        local el = $(esc(element))
        global $(esc(def)) = Core.applicable(Base.get, el) ? Base.get(el) : iv(el)
        el
    end
    #! format: on
end

# ╔═╡ fe57ce46-f696-11f1-b8a6-2fac77109027
begin
	using Pkg
	Pkg.activate(dirname(@__FILE__))
	using PlutoAIFeedback, JSON
end

# ╔═╡ fe4c2a0a-f696-11f1-ae73-b7c47f2f0eb8
md"""
# Student view: AI hints on written answers and on code

Write an answer in each answer cell, tick the checkbox below, and a short **hint** (never the answer) appears under it. Hints come from Claude Haiku if you set an API key, from a local Ollama model if one is running, and otherwise from a built-in **mock** model (its hints start with "MOCK") so you can see how everything works.
"""

# ╔═╡ 451e8d84-e28d-4c19-a95c-84d82fe87f0c
begin # Find or create data_file
	# Real students download this file from the instructor. Here, your own instructor notebook (for example a copy of demo_instructor.jl) can write ai_feedback_data_dev.bin next to this
	# notebook (git-ignored, so only on your machine); use it when it exists, exactly as it is.
	# Otherwise build a demo file from the package's example exercises, offering only the models this machine can actually use:
	# Claude Haiku if an API key is set, the models in a running Ollama server, and a mock model only if neither is available.
	# (The mock is its own model with its own address, so it never takes over the settings real models use.)
	data_file, mock = let dev = joinpath(@__DIR__, "ai_feedback_data_dev.bin"), generic = joinpath(@__DIR__, "ai_feedback_data.bin")
		mock = nothing
		if isfile(dev)
			(dev, mock)
		else
			exercises = JSON.parsefile(joinpath(pkgdir(PlutoAIFeedback), "templates", "exercises.example.json"))
			models = Any[]
			!isempty(PlutoAIFeedback.env_value("PAIF_API_KEY")) && !isempty(PlutoAIFeedback.env_value("PAIF_URL")) && push!(models, "claude-haiku-4-5")
			ollama_available() && push!(models, Dict("ollama" => true, "extra_body" => Dict("reasoning_effort" => "none")))
			if isempty(models)
				mock = MockServer.start()
				push!(models, Dict("id" => "mock", "label" => "Mock model (no API key and no local model found)", "backend" => "openai", "url" => mock.url))
			end
			exercises["defaults"]["models"] = models
			exercises["defaults"]["model"] = first(models) isa AbstractString ? first(models) : (haskey(first(models), "ollama") ? "ollama" : "mock")
			src = joinpath(mktempdir(), "exercises.json")
			write(src, JSON.json(exercises))
			build_data("demo-class-key"; src, dst = generic)
			(generic, mock)
		end
	end
end;

# ╔═╡ a9aa4f11-64eb-4de1-97b8-7be1be797fde
begin
	# The class key must match the one used when the data file was built (see demo_instructor.jl).
	# It is obfuscation, not security.
	paif_cfg = AIFeedbackConfig(@__DIR__; class_key = "demo-class-key", data_file)
end;

# ╔═╡ fe6cc21a-f696-11f1-9ece-b354bb0a7e16
md"""
**AI hints** (uses your own `PAIF_API_KEY` and `PAIF_URL` environment variables; hints are saved in
`ai_feedback_cache.jsonl` next to this notebook). Turning hints on sends your answer text to the AI model.

- $(@bind ai_feedback_on ai_checkbox("Hints on every question"))
- $(@bind ai_show_per_q ai_checkbox("Let me choose question by question"))
- $(@bind ai_model ai_model_picker(paif_cfg))
"""

# ╔═╡ fe7c806a-f696-11f1-bc22-4d02e6761421
md"""## Question 1

Why do we minimize the *sum of squared* residuals rather than the sum of the residuals themselves?"""

# ╔═╡ fe85f302-f696-11f1-8f70-618eec9a5785
response_1 = md"""Because squared numbers are bigger."""

# ╔═╡ fe8ffe56-f696-11f1-bbfd-5f7f44d4e39b
md"""$(@bind ai_1 (ai_show_per_q === true ? ai_checkbox("AI hint for this question") : html"")) $(@bind ai_more_1 ai_second_opinion_button(paif_cfg))"""

# ╔═╡ fe9b58dc-f696-11f1-ae4a-4320344ebf45
fb_q1 = @ai_hint(paif_cfg, "demo-q1", response_1, ai_feedback_on | ai_1; model = ai_model, second_opinion = ai_more_1, feedback = ai_fb_q1)

# ╔═╡ a397ad22-f6ef-11f1-b039-f5ab3eea5359
# Thumbs up/down and a comment. Which inputs appear is the instructor's choice (the data file's "feedback" setting).
# Ratings are saved to ai_feedback_ratings.jsonl next to this notebook; nothing is sent anywhere.
@bind ai_fb_q1 ai_feedback_widget(paif_cfg, "demo-q1")

# ╔═╡ fea59f9a-f696-11f1-9280-ab715568c733
# The hint above is also a value. This exercise has a rubric, so other cells can react to which items were met.
!isempty(fb_q1.met) ? md"Rubric items met: **$(count(fb_q1.met))** of $(length(fb_q1.met))." : nothing

# ╔═╡ feb3f70c-f696-11f1-b001-a90a16af9f04
md"""### Question 2

The plot shows the fitted line sitting below most of the points at large x. What does this tell you about the model, and what would you try next?"""

# ╔═╡ fec327cc-f696-11f1-aed3-cb1d3f48c56d
response_2 = md"""The fit looks bad."""

# ╔═╡ 27c427c8-f7ed-11f1-8a7a-573d2409f53e
md"""$(@bind ai_q2 (ai_show_per_q === true ? ai_checkbox("AI hint for this question") : html""))"""

# ╔═╡ fed16b02-f696-11f1-bd5d-6b5061ba5461
@ai_hint(paif_cfg, "demo-q2", response_2, ai_feedback_on | ai_q2; model = ai_model, feedback = ai_fb_q2)

# ╔═╡ 27e25ebe-f7ed-11f1-8369-d923f31b9971
@bind ai_fb_q2 ai_feedback_widget(paif_cfg, "demo-q2")

# ╔═╡ fedc76c8-f696-11f1-a35d-dd27cd7d5f3c
md"""### Question 3 (code)
Write `mean_abs(x)`: the mean of the absolute values of a vector of floats, without allocating a temporary array."""

# ╔═╡ fee8e66a-f696-11f1-a329-99011a5a366c
function mean_abs(x)
	s = 0
	for v in x
		s += abs(v)
	end
	return s / length(x)
end

# ╔═╡ fef6f110-f696-11f1-9ee1-e9b61569e865
@ai_code_hint(paif_cfg, "demo-code1", mean_abs, [([1.0, -2.0, 3.0],), ([-0.5],)], ai_feedback_on | ai_code1; expected = [2.0, 0.5], model = ai_model, feedback = ai_fb_code1)

# ╔═╡ 4f853510-339a-4e8a-adb2-483f6dd21669
md"""$(@bind ai_code1 (ai_show_per_q === true ? ai_checkbox("AI hint for this question") : html""))"""

# ╔═╡ b626346c-6b3a-4b65-bed6-dd7d2f66f869
@bind ai_fb_code1 ai_feedback_widget(paif_cfg, "demo-code1")

# ╔═╡ a3a07d46-f6ef-11f1-aba4-693b8bfa5d7a
md"""### Your feedback on the hints

Click once to show exactly what has been recorded (it then updates as you add feedback; review it, then copy it into your submission): $(@bind ai_export ai_button("Export my feedback"))
"""

# ╔═╡ a3a7cc68-f6ef-11f1-9887-b50280657aae
ai_feedback_export(paif_cfg, ai_export, ai_fb_q1, ai_fb_q2, ai_fb_code1)

# ╔═╡ Cell order:
# ╟─fe4c2a0a-f696-11f1-ae73-b7c47f2f0eb8
# ╠═fe57ce46-f696-11f1-b8a6-2fac77109027
# ╟─451e8d84-e28d-4c19-a95c-84d82fe87f0c
# ╠═a9aa4f11-64eb-4de1-97b8-7be1be797fde
# ╟─fe6cc21a-f696-11f1-9ece-b354bb0a7e16
# ╟─fe7c806a-f696-11f1-bc22-4d02e6761421
# ╠═fe85f302-f696-11f1-8f70-618eec9a5785
# ╟─fe8ffe56-f696-11f1-bbfd-5f7f44d4e39b
# ╠═fe9b58dc-f696-11f1-ae4a-4320344ebf45
# ╟─a397ad22-f6ef-11f1-b039-f5ab3eea5359
# ╟─fea59f9a-f696-11f1-9280-ab715568c733
# ╟─feb3f70c-f696-11f1-b001-a90a16af9f04
# ╠═fec327cc-f696-11f1-aed3-cb1d3f48c56d
# ╟─27c427c8-f7ed-11f1-8a7a-573d2409f53e
# ╟─fed16b02-f696-11f1-bd5d-6b5061ba5461
# ╟─27e25ebe-f7ed-11f1-8369-d923f31b9971
# ╟─fedc76c8-f696-11f1-a35d-dd27cd7d5f3c
# ╠═fee8e66a-f696-11f1-a329-99011a5a366c
# ╟─fef6f110-f696-11f1-9ee1-e9b61569e865
# ╟─4f853510-339a-4e8a-adb2-483f6dd21669
# ╟─b626346c-6b3a-4b65-bed6-dd7d2f66f869
# ╟─a3a07d46-f6ef-11f1-aba4-693b8bfa5d7a
# ╟─a3a7cc68-f6ef-11f1-9887-b50280657aae
