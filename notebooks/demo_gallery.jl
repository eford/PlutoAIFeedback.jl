### A Pluto.jl notebook ###
# v1.1.0

#> [frontmatter]
#> title = "PlutoAIFeedback gallery"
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

# ╔═╡ 6078e402-f6f6-11f1-b6aa-fbf659c03e13
begin
	import Pkg
	Pkg.activate(dirname(@__FILE__))
	using PlutoAIFeedback, JSON
end

# ╔═╡ 60748006-f6f6-11f1-8265-771ced617bc5
md"""
# Gallery: every visual element, shown and hidden

This notebook renders every box, button and input of PlutoAIFeedback in each state and in every combination of shown and hidden. Sections 1 to 4 are *static*: the states are built directly, so they appear instantly. Section 5 is *live*: real `@ai_hint` and `@ai_code_hint` cells talking to two built-in **mock** model servers (no API key, no tokens). Turn the checkboxes in section 5 on to see requests happen.
"""

# ╔═╡ 607eb060-f6f6-11f1-93e6-59f2272b897d
begin
	# Two mock model servers: one speaks the Anthropic format, the other the OpenAI format.
	mock_main = MockServer.start()
	mock_local = MockServer.start()
	ENV["PAIF_URL"] = mock_main.url
	ENV["PAIF_API_KEY"] = "gallery-key"

	gallery_dir = mktempdir()
	template = JSON.parsefile(joinpath(pkgdir(PlutoAIFeedback), "templates", "exercises.example.json"))

	# Writes an exercises file, encrypts it, and returns a configuration that reads it.
	function gallery_config(exercises; models)
		data = deepcopy(template)
		data["defaults"]["models"] = models
		data["defaults"]["model"] = first(models) isa AbstractString ? first(models) : first(models)["id"]
		merge!(data["exercises"], exercises)
		dir = mktempdir(gallery_dir; cleanup = false)
		write(joinpath(dir, "exercises.json"), JSON.json(data))
		build_data("gallery-key"; src = joinpath(dir, "exercises.json"), dst = joinpath(dir, "ai_feedback_data.bin"))
		return AIFeedbackConfig(dir; class_key = "gallery-key")
	end

	local_model = Dict("id" => "local-gemma", "label" => "Local Gemma (OpenAI format, second mock server)",
		"backend" => "openai", "url" => mock_local.url)
	many_models = ["claude-haiku-4-5", local_model]

	# One exercise per combination of the three feedback inputs (rating, comment, share answer), and one with feedback off.
	feedback_exercises = Dict{String,Any}(
		"fb-$r$c$s" => Dict("question" => "Feedback demo", "reference" => "-",
			"feedback" => Dict("rating" => r == 1, "comment" => c == 1, "share_answer" => s == 1))
		for r in 0:1, c in 0:1, s in 0:1)
	feedback_exercises["fb-off"] = Dict("question" => "Feedback demo", "reference" => "-", "feedback" => false)

	paif_cfg = gallery_config(feedback_exercises; models = many_models)
	paif_cfg_single = gallery_config(Dict{String,Any}(); models = ["claude-haiku-4-5"])
	nothing
end

# ╔═╡ 6084ac92-f6f6-11f1-9b60-63a7924e4d19
md"""
## 1. Settings and per-question controls

Two things decide what the controls look like: whether the instructor lists **several models** or one (the model picker and the second-opinion button exist only with several), and whether the student ticked **"Let me choose question by question"** (which reveals a checkbox under each answer). The four combinations:
"""

# ╔═╡ 608a0746-f6f6-11f1-9fb9-f73bc056e066
begin
	# Unbound copies of the real controls, so every combination can be shown at once.
	function settings_panel(cfg)
		md"""
- $(ai_checkbox("Hints on every question"))
- $(ai_checkbox("Let me choose question by question"))
- $(ai_model_picker(cfg))
"""
	end

	function question_controls(cfg; per_question)
		md"""$(per_question ? ai_checkbox("AI hint for this question") : html"") $(ai_second_opinion_button(cfg))"""
	end

	function combination(title, cfg; per_question)
		md"""
### $(title)

$(settings_panel(cfg))

Under each answer: $(question_controls(cfg; per_question))
"""
	end
end


# ╔═╡ 608f2adc-f6f6-11f1-ac74-4d2112036515
combination("Several models, per-question checkbox shown", paif_cfg; per_question = true)

# ╔═╡ 60945e44-f6f6-11f1-b9e9-ebfbd57e2ca3
combination("Several models, per-question checkbox hidden", paif_cfg; per_question = false)

# ╔═╡ 609a38f0-f6f6-11f1-abc2-c7c815871830
combination("One model, per-question checkbox shown", paif_cfg_single; per_question = true)

# ╔═╡ 609f7e6e-f6f6-11f1-ac88-05c8d2020a21
combination("One model, per-question checkbox hidden", paif_cfg_single; per_question = false)

# ╔═╡ 60a4cc34-f6f6-11f1-bd92-0790f2c93e12
md"""
## 2. Hint boxes

A hint cell shows one of four states (nothing, fetching, the hint, or an error), and a **second opinion** from another model can add a second box in any of those states. The grid below shows every combination, then the graded variants.
"""

# ╔═╡ 60aa4062-f6f6-11f1-ae92-ddcaeeae6766
begin
	box_html(h) = sprint(show, MIME("text/html"), h)

	function box_gallery(items)
		HTML(join(("""<section><h3>$(item.title)</h3>$(box_html(item.hint))</section>""" for item in items), "\n"))
	end

	hint_ok = AIHint(; status = :ok, text = "Think about what happens to residuals of opposite sign when you add them up. What does the sum look like?", model = "claude-haiku-4-5")
	hint_pending = AIHint(; status = :pending)
	hint_error = AIHint(; status = :error, message = "The hint service did not reply within 60 s.")
	second_ok = AIHint(; status = :ok, text = "Another way in: imagine two residuals, +3 and -3. Compare their sum with the sum of their squares.", model = "local-gemma")
	second_error = AIHint(; status = :error, message = "Hint service unreachable.")
	hint_graded = AIHint(; status = :ok, text = "You have the cancellation idea. What else does squaring buy you?", model = "claude-haiku-4-5",
		classification = "RESP_ATTEMPT", met = [true, false, false], points = [1.0, 1.0, 1.0])
	nothing
end

# ╔═╡ 60afc4b8-f6f6-11f1-bf29-b78cf85f6e58
begin
	primaries = ["hint shown" => hint_ok, "fetching" => hint_pending, "error" => hint_error]
	seconds = ["no second opinion" => nothing, "second opinion shown" => second_ok, "second opinion fetching" => hint_pending, "second opinion error" => second_error]
	grid_items = [(title = "Main hint: $(p[1]); $(s[1])",
			hint = s[2] === nothing ? p[2] : PlutoAIFeedback.with_fields(p[2]; alt = s[2]))
		for p in primaries for s in seconds]
	box_gallery(vcat([(title = "Hints switched off (nothing is shown)", hint = AIHint())], grid_items))
end

# ╔═╡ 60b53420-f6f6-11f1-aa76-a12f3a01691e
box_gallery([
	(title = "Graded answer, score hidden (the default)", hint = hint_graded),
	(title = "Graded answer, score shown (instructor set show_scores)", hint = PlutoAIFeedback.with_fields(hint_graded; show_score = true)),
	(title = "Student asked a question instead of answering", hint = AIHint(; status = :ok, text = "A residual is the difference between a data point and the model. Now write your own attempt.", model = "claude-haiku-4-5", classification = "RESP_QUESTION", met = [false, false, false], points = [1.0, 1.0, 1.0])),
	(title = "Hint read from the cache (looks identical)", hint = PlutoAIFeedback.with_cached(hint_ok)),
])

# ╔═╡ 60bab8a0-f6f6-11f1-8ae4-ff8b4d080475
md"""
## 3. Feedback widget

The instructor decides, per exercise, which of the three inputs appear: **rating** (thumbs), **comment**, and **include my answer** (sharing). All eight combinations, plus feedback switched off:
"""

# ╔═╡ 60c07718-f6f6-11f1-9a69-491d2d32c3c8
begin
	feedback_label(r, c, s) = "Rating $(r == 1 ? "shown" : "hidden"), comment $(c == 1 ? "shown" : "hidden"), include-answer $(s == 1 ? "shown" : "hidden")" * (r + c + s == 0 ? " (nothing is visible)" : "")
	feedback_items = [(label = feedback_label(r, c, s), id = "fb-$r$c$s") for r in 1:-1:0 for c in 1:-1:0 for s in 1:-1:0]
	push!(feedback_items, (label = "Feedback switched off for this exercise (nothing is shown)", id = "fb-off"))
	HTML(join(("""<section><h3>$(i.label)</h3>$(sprint(show, MIME("text/html"), ai_feedback_widget(paif_cfg, i.id)))</section>""" for i in feedback_items), "\n"))
end

# ╔═╡ 60c7c08e-f6f6-11f1-b2b5-276814362a29
md"""
## 4. Export of the student's feedback

Under the **Export my feedback** button, three outcomes: nothing before the button is clicked, a note when nothing was rated, and the text the student can copy.
"""

# ╔═╡ 60cfa7b0-f6f6-11f1-88ed-155e6fa7c519
begin
	sample_export = PlutoAIFeedback.AIFeedbackExport(join([
		JSON.json((; format = 1, type = "ratings")),
		JSON.json((; id = "demo-q1", model = "claude-haiku-4-5", rating = 1, comment = "clear", hint = "Think about the sum of residuals.")),
		JSON.json((; id = "demo-q2", model = "local-gemma", rating = -1, comment = "too vague", hint = "Look at the plot again.")),
	], "\n"), 2)
	export_states = [
		(title = "Before the button is clicked (nothing is shown)", out = ai_feedback_export(paif_cfg, 0)),
		(title = "Clicked, but nothing has been recorded", out = ai_feedback_export(paif_cfg, 1)),
		(title = "Clicked, with two entries recorded", out = sample_export),
	]
	HTML(join(("""<section><h3>$(s.title)</h3>$(sprint(show, MIME("text/html"), s.out))</section>""" for s in export_states), "\n"))
end

# ╔═╡ 60d60826-f6f6-11f1-b799-0b70105e847b
md"""
## 5. Live example (mock model servers)

Everything below is real: the controls are bound, and the hints come from the mock servers (the main model uses the Anthropic format; **Local Gemma** is served by the second mock in the OpenAI format). Tick *Hints on every question* to start.
"""

# ╔═╡ 60dba0ce-f6f6-11f1-8eeb-4745beb31417
md"""
- $(@bind ai_feedback_on ai_checkbox("Hints on every question"))
- $(@bind ai_show_per_q ai_checkbox("Let me choose question by question"))
- $(@bind ai_model ai_model_picker(paif_cfg))
"""

# ╔═╡ 60e263d2-f6f6-11f1-9cbf-39a5a9e7088e
md"""
### Question (graded, with a rubric)

Why do we minimize the *sum of squared* residuals rather than the sum of the residuals themselves?
"""

# ╔═╡ 60e79aa8-f6f6-11f1-821b-5db2b1d22ac6
response_live = md"""Because squared numbers are bigger."""

# ╔═╡ 60ed998c-f6f6-11f1-9196-4b6e5d11e1a1
md"""$(@bind ai_live (ai_show_per_q === true ? ai_checkbox("AI hint for this question") : html"")) $(@bind ai_more_live ai_second_opinion_button(paif_cfg))"""

# ╔═╡ 60f95eb6-f6f6-11f1-87c5-471bd9122c9c
@bind ai_fb_live ai_feedback_widget(paif_cfg, "demo-q1")

# ╔═╡ 60f2f1e0-f6f6-11f1-946e-cb9b0eaeb556
fb_live = @ai_hint(paif_cfg, "demo-q1", response_live, ai_feedback_on | ai_live; model = ai_model, second_opinion = ai_more_live, feedback = ai_fb_live)

# ╔═╡ 53ea6195-d1b2-4dc9-98dd-ac956917c23f
fb_live_second_opinion = fb_live.alt === nothing ? "not requested" : "from **$(fb_live.alt.model)**";

# ╔═╡ 60ffb644-f6f6-11f1-8aee-0f33fb407cab
md"""Result object for other cells: status **$(fb_live.status)**, rubric items met **$(count(fb_live.met))** of **$(length(fb_live.met))**, second opinion $(fb_live_second_opinion)."""

# ╔═╡ 6105d196-f6f6-11f1-ae99-e3efdd818a6c
md"""
### Question (student code)

Write `mean_abs(x)`: the mean of the absolute values of a vector of floats, without allocating a temporary array.
"""

# ╔═╡ 6113a9bc-f6f6-11f1-a9cf-5bebd8ab3610
function mean_abs(x)
	s = 0
	for v in x
		s += abs(v)
	end
	return s / length(x)
end

# ╔═╡ 6119fe32-f6f6-11f1-a120-4f7805c64c96
@ai_code_hint(paif_cfg, "demo-code1", mean_abs, [([1.0, -2.0, 3.0],), ([-0.5],)], ai_feedback_on; expected = [2.0, 0.5], model = ai_model)

# ╔═╡ 611f700e-f6f6-11f1-a2bc-5d0af8a5ca26
md"""### Export

Click to review exactly what has been recorded: $(@bind ai_export ai_button("Export my feedback"))
"""

# ╔═╡ 61258df4-f6f6-11f1-9ae5-979a80110376
ai_feedback_export(paif_cfg, ai_export)

# ╔═╡ 612b7ce8-f6f6-11f1-81f1-43fe1601d7d3
md"""
## Reference: what shows when

| Element | Shown when | Hidden when |
|:--|:--|:--|
| Model picker | the instructor lists more than one model | one model |
| "Ask another model" button | more than one model | one model |
| Per-question checkbox | the student ticked "Let me choose question by question" | it is not ticked |
| Hint box | hints are on for that question and an answer exists | hints off, or no answer yet |
| "Fetching hint" box | a request is running | a result or an error has arrived |
| Error box | the request failed (missing key, timeout, service error) | the request worked |
| Second-opinion box | the student clicked "Ask another model" | not clicked, or one model |
| Score in the hint title | graded exercise and `show_scores` is set | not graded, or `show_scores` unset |
| Thumbs buttons | `feedback.rating` is true | false |
| Comment box | `feedback.comment` is true | false |
| "Include my answer" checkbox | `feedback.share_answer` is true | false (default) |
| Whole feedback widget | the exercise has a `feedback` setting that is not `false` | no setting, or `false` |
| Export text | the student clicked "Export my feedback" | not clicked |
"""

# ╔═╡ Cell order:
# ╟─60748006-f6f6-11f1-8265-771ced617bc5
# ╠═6078e402-f6f6-11f1-b6aa-fbf659c03e13
# ╟─607eb060-f6f6-11f1-93e6-59f2272b897d
# ╟─6084ac92-f6f6-11f1-9b60-63a7924e4d19
# ╟─608a0746-f6f6-11f1-9fb9-f73bc056e066
# ╟─608f2adc-f6f6-11f1-ac74-4d2112036515
# ╟─60945e44-f6f6-11f1-b9e9-ebfbd57e2ca3
# ╟─609a38f0-f6f6-11f1-abc2-c7c815871830
# ╟─609f7e6e-f6f6-11f1-ac88-05c8d2020a21
# ╟─60a4cc34-f6f6-11f1-bd92-0790f2c93e12
# ╟─60aa4062-f6f6-11f1-ae92-ddcaeeae6766
# ╟─60afc4b8-f6f6-11f1-bf29-b78cf85f6e58
# ╟─60b53420-f6f6-11f1-aa76-a12f3a01691e
# ╟─60bab8a0-f6f6-11f1-8ae4-ff8b4d080475
# ╟─60c07718-f6f6-11f1-9a69-491d2d32c3c8
# ╟─60c7c08e-f6f6-11f1-b2b5-276814362a29
# ╟─60cfa7b0-f6f6-11f1-88ed-155e6fa7c519
# ╟─60d60826-f6f6-11f1-b799-0b70105e847b
# ╟─60dba0ce-f6f6-11f1-8eeb-4745beb31417
# ╟─60e263d2-f6f6-11f1-9cbf-39a5a9e7088e
# ╠═60e79aa8-f6f6-11f1-821b-5db2b1d22ac6
# ╟─60ed998c-f6f6-11f1-9196-4b6e5d11e1a1
# ╟─60f2f1e0-f6f6-11f1-946e-cb9b0eaeb556
# ╟─60f95eb6-f6f6-11f1-87c5-471bd9122c9c
# ╟─53ea6195-d1b2-4dc9-98dd-ac956917c23f
# ╟─60ffb644-f6f6-11f1-8aee-0f33fb407cab
# ╟─6105d196-f6f6-11f1-ae99-e3efdd818a6c
# ╠═6113a9bc-f6f6-11f1-a9cf-5bebd8ab3610
# ╟─6119fe32-f6f6-11f1-a120-4f7805c64c96
# ╟─611f700e-f6f6-11f1-a2bc-5d0af8a5ca26
# ╟─61258df4-f6f6-11f1-9ae5-979a80110376
# ╟─612b7ce8-f6f6-11f1-81f1-43fe1601d7d3
