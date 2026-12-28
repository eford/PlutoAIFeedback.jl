### A Pluto.jl notebook ###
# v1.1.1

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
	using PlutoAIFeedback, JSON, PlutoUI
end

# ╔═╡ 60748006-f6f6-11f1-8265-771ced617bc5
md"""
# Gallery: every visual element, shown and hidden

This notebook renders every box, button and input of PlutoAIFeedback in each state and in every combination of shown and hidden. Section 1 is *live*: real `@ai_hint` and `@ai_code_hint` cells talking to two built-in **mock** model servers (no API key, no tokens). Turn the checkboxes in section 1 on to see requests happen. Sections 2 to 5 are *static*: the states are built directly, so they appear instantly.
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
		# Mock servers do not count as models, so by default the AI features would be hidden.
		return AIFeedbackConfig(dir; class_key = "gallery-key", show_without_model = true)
	end

	local_model = Dict("id" => "local-gemma", "label" => "Local Gemma (OpenAI format, second mock server)",
		"backend" => "openai", "url" => mock_local.url)
	many_models = ["claude-haiku-5-5", local_model]

	# One exercise per combination of the three feedback inputs (rating, comment, share answer), and one with feedback off.
	feedback_exercises = Dict{String,Any}(
		"fb-$r$c$s" => Dict("question" => "Feedback demo", "reference" => "-",
			"feedback" => Dict("rating" => r == 1, "comment" => c == 1, "share_answer" => s == 1))
		for r in 0:1, c in 0:1, s in 0:1)
	feedback_exercises["fb-off"] = Dict("question" => "Feedback demo", "reference" => "-", "feedback" => false)

	paif_cfg = gallery_config(feedback_exercises; models = many_models)
	paif_cfg_single = gallery_config(Dict{String,Any}(); models = ["claude-haiku-5-5"])
	nothing
end

# ╔═╡ 60d60826-f6f6-11f1-b799-0b70105e847b
md"""
## 1. Live example (mock model servers)

Everything below is real: the controls are bound, and the hints come from the mock servers (the main model uses the Anthropic format; **Local Gemma** is served by the second mock in the OpenAI format). Tick *Hints on every question* to start.
"""

# ╔═╡ 60dba0ce-f6f6-11f1-8eeb-4745beb31417
md"""
- $(@bind ai_feedback_on ai_checkbox(paif_cfg, "Hints on every question"))
- $(@bind ai_show_per_q ai_checkbox(paif_cfg, "Let me choose question by question"))
- $(@bind ai_model ai_model_picker(paif_cfg))
"""

# ╔═╡ 60e263d2-f6f6-11f1-9cbf-39a5a9e7088e
md"""
### Question (graded, with a rubric)

Why do we minimize the *sum of squared* residuals rather than the sum of the residuals themselves?
"""

# ╔═╡ 54e873f8-fdc4-11f1-b1d8-c9f23489ccac
@bind response_text TextField((60, 3))

# ╔═╡ 60e79aa8-f6f6-11f1-821b-5db2b1d22ac6
response_live = isempty(strip(response_text)) ? missing : response_text

# ╔═╡ 60ed998c-f6f6-11f1-9196-4b6e5d11e1a1
md"""$(@bind ai_live (ai_show_per_q === true ? ai_checkbox(paif_cfg, "AI hint for this question") : html"")) $(@bind ai_more_live ai_second_opinion_button(paif_cfg))"""

# ╔═╡ 60f2f1e0-f6f6-11f1-946e-cb9b0eaeb556
fb_live = @ai_hint(paif_cfg, "demo-q1", response_live, ai_feedback_on | ai_live; model = ai_model, second_opinion = ai_more_live, feedback = ai_fb_live)

# ╔═╡ 60f95eb6-f6f6-11f1-87c5-471bd9122c9c
@bind ai_fb_live ai_feedback_widget(paif_cfg, "demo-q1")

# ╔═╡ 53ea6195-d1b2-4dc9-98dd-ac956917c23f
fb_live_second_opinion = fb_live.alt === nothing ? "not requested" : "from $(fb_live.alt.model)";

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
	return s / (length(x) -1)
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

# ╔═╡ 6084ac92-f6f6-11f1-9b60-63a7924e4d19
md"""
## 2. Settings and per-question controls

Two things decide what the controls look like: whether the instructor lists **several models** or one (the model picker and the second-opinion button exist only with several), and whether the student ticked **"Let me choose question by question"** (which reveals a checkbox under each answer). The four combinations:
"""

# ╔═╡ 608a0746-f6f6-11f1-9fb9-f73bc056e066
begin
	# Unbound copies of the real controls, so every combination can be shown at once.
	function settings_panel(cfg)
		md"""
- $(ai_checkbox(cfg, "Hints on every question"))
- $(ai_checkbox(cfg, "Let me choose question by question"))
- $(ai_model_picker(cfg))
"""
	end

	function question_controls(cfg; per_question)
		md"""$(per_question ? ai_checkbox(cfg, "AI hint for this question") : html"") $(ai_second_opinion_button(cfg))"""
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
## 3. Hint boxes

A hint cell shows one of four states (nothing, fetching, the hint, or an error), and a **second opinion** from another model can add a second box in any of those states. The grid below shows every combination, then the graded variants.
"""

# ╔═╡ 60aa4062-f6f6-11f1-ae92-ddcaeeae6766
begin
	box_html(h) = sprint(show, MIME("text/html"), h)

	function box_gallery(items)
		HTML(join(("""<section><h3>$(item.title)</h3>$(box_html(item.hint))</section>""" for item in items), "\n"))
	end

	hint_ok = AIHint(; status = :ok, text = "Think about what happens to residuals of opposite sign when you add them up. What does the sum look like?", model = "claude-haiku-5-5")
	hint_pending = AIHint(; status = :pending)
	hint_error = AIHint(; status = :error, message = "The hint service did not reply within 60 s.")
	second_ok = AIHint(; status = :ok, text = "Another way in: imagine two residuals, +3 and -3. Compare their sum with the sum of their squares.", model = "local-gemma")
	second_error = AIHint(; status = :error, message = "Hint service unreachable.")
	hint_graded = AIHint(; status = :ok, text = "You have the cancellation idea. What else does squaring buy you?", model = "claude-haiku-5-5",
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
	(title = "Student asked a question instead of answering", hint = AIHint(; status = :ok, text = "A residual is the difference between a data point and the model. Now write your own attempt.", model = "claude-haiku-5-5", classification = "RESP_QUESTION", met = [false, false, false], points = [1.0, 1.0, 1.0])),
	(title = "Hint read from the cache (looks identical)", hint = PlutoAIFeedback.with_cached(hint_ok)),
])

# ╔═╡ 60bab8a0-f6f6-11f1-8ae4-ff8b4d080475
md"""
## 4. Feedback widget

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
## 5. Export of the student's feedback

Under the **Export my feedback** button, three outcomes: nothing before the button is clicked, a note when nothing was rated, and the text the student can copy.
"""

# ╔═╡ 60cfa7b0-f6f6-11f1-88ed-155e6fa7c519
begin
	sample_export = PlutoAIFeedback.AIFeedbackExport(join([
		JSON.json((; format = 1, type = "ratings")),
		JSON.json((; id = "demo-q1", model = "claude-haiku-5-5", rating = 1, comment = "clear", hint = "Think about the sum of residuals.")),
		JSON.json((; id = "demo-q2", model = "local-gemma", rating = -1, comment = "too vague", hint = "Look at the plot again.")),
	], "\n"), 2)
	export_states = [
		(title = "Before the button is clicked (nothing is shown)", out = ai_feedback_export(paif_cfg, 0)),
		(title = "Clicked, but nothing has been recorded", out = ai_feedback_export(paif_cfg, 1)),
		(title = "Clicked, with two entries recorded", out = sample_export),
	]
	HTML(join(("""<section><h3>$(s.title)</h3>$(sprint(show, MIME("text/html"), s.out))</section>""" for s in export_states), "\n"))
end

# ╔═╡ 00000000-0000-0000-0000-000000000001
PLUTO_PROJECT_TOML_CONTENTS = """
[deps]
JSON = "682c06a0-de6a-54ab-a142-c8b1cf79cde6"
PlutoAIFeedback = "8db25a3d-c78a-4241-96de-27bf6ffcdc30"
PlutoUI = "7f904dfe-b85e-4ff6-b463-dae2292396a8"

[compat]
JSON = "~1.14.0"
PlutoAIFeedback = "0.2"
"""

# ╔═╡ 00000000-0000-0000-0000-000000000002
PLUTO_MANIFEST_TOML_CONTENTS = """
# This file is machine-generated - editing it directly is not advised

julia_version = "1.13.5"
manifest_format = "2.1"
project_hash = "752249397df64a78c618e32d7a29e7e46f2a4f47"

[[deps.AbstractPlutoDingetjes]]
git-tree-sha1 = "e71ee7b4aa06b045259a7d6101e1cb45ad140bce"
registries = "General"
uuid = "6e696c72-6542-2067-7265-42206c756150"
version = "1.4.1"

[[deps.ArgTools]]
uuid = "0dad84c5-d112-42e6-8d28-ef12dabb789f"
version = "1.1.2"

[[deps.Artifacts]]
uuid = "56f22d72-fd6d-98f1-02f0-08ddc0907c33"
version = "1.11.0"

[[deps.Base64]]
uuid = "2a0f44e3-6c83-55bd-87e4-b1978d98bd5f"
version = "1.11.0"

[[deps.CRC32c]]
uuid = "8bf52ea8-c179-5cab-976a-9e18b702a9bc"
version = "1.11.0"

[[deps.CodeTracking]]
deps = ["InteractiveUtils", "REPL", "UUIDs"]
git-tree-sha1 = "cfb7a2e89e245a9d5016b70323db412b3a7438d5"
registries = "General"
uuid = "da1fd8a2-8d9e-5ec2-8556-3022fb5608a2"
version = "3.0.2"

[[deps.CodecZlib]]
deps = ["TranscodingStreams", "Zlib_jll"]
git-tree-sha1 = "970758a3d591a2a5c2a907c53f2e2f8c1b1d3537"
registries = "General"
uuid = "944b1d66-785c-5afd-91f1-9de20f533193"
version = "0.7.9"

[[deps.ColorTypes]]
deps = ["FixedPointNumbers", "Random"]
git-tree-sha1 = "af523e59de94de05b9b367a2ca4d63233aacd222"
registries = "General"
uuid = "3da002f7-5984-5a60-b8a6-cbb66c0b333f"
version = "0.12.5"
weakdeps = ["StyledStrings"]

    [deps.ColorTypes.extensions]
    StyledStringsExt = "StyledStrings"

[[deps.Compiler]]
git-tree-sha1 = "382d79bfe72a406294faca39ef0c3cef6e6ce1f1"
registries = "General"
uuid = "807dbc54-b67e-4c79-8afb-eafe4df6f2e1"
version = "0.1.1"

[[deps.CompilerSupportLibraries_jll]]
deps = ["Artifacts", "Libdl"]
uuid = "e66e0078-7015-5450-92f7-15fbd957f2ae"
version = "1.5.5+2"

[[deps.Dates]]
deps = ["Printf"]
uuid = "ade2ca70-3891-5945-98fb-dc099432e06a"
version = "1.11.0"

[[deps.Downloads]]
deps = ["ArgTools", "FileWatching", "LibCURL", "NetworkOptions"]
uuid = "f43a241f-c20a-4ad4-852c-f6b1247861c6"
version = "1.7.0"

[[deps.EnumX]]
git-tree-sha1 = "c49898e8438c828577f04b92fc9368c388ac783c"
registries = "General"
uuid = "4e289a0a-7415-4d19-859d-a7e5c4648b56"
version = "1.0.7"

[[deps.FileWatching]]
uuid = "7b1f6079-737a-58dc-b8bc-7a2ca5c1b5ee"
version = "1.11.0"

[[deps.FixedPointNumbers]]
deps = ["Random", "Statistics"]
git-tree-sha1 = "59af96b98217c6ef4ae0dfe065ac7c20831d1a84"
registries = "General"
uuid = "53c48c17-4a7d-5ca2-90c5-79b7896eea93"
version = "0.8.6"

[[deps.HTTP]]
deps = ["Base64", "CodecZlib", "Dates", "EnumX", "Logging", "PrecompileTools", "Random", "Reseau", "SHA", "TranscodingStreams", "URIs", "UUIDs", "Zlib_jll"]
git-tree-sha1 = "7963b98f0b1245eda5ca7c2905af73767b52edba"
registries = "General"
uuid = "cd3eb016-35fb-5094-929b-558a96fad6f3"
version = "2.18.0"

[[deps.Hyperscript]]
deps = ["Test"]
git-tree-sha1 = "179267cfa5e712760cd43dcae385d7ea90cc25a4"
registries = "General"
uuid = "47d2ed2b-36de-50cf-bf87-49c2cf4b8b91"
version = "0.0.5"

[[deps.HypertextLiteral]]
deps = ["Tricks"]
git-tree-sha1 = "d1a86724f81bcd184a38fd284ce183ec067d71a0"
registries = "General"
uuid = "ac1192a8-f4b3-4bfe-ba22-af5b92cd3ab2"
version = "1.0.0"

[[deps.IOCapture]]
deps = ["Logging", "Random"]
git-tree-sha1 = "0ee181ec08df7d7c911901ea38baf16f755114dc"
registries = "General"
uuid = "b5f81e59-6552-4d32-b1f0-c071b021bf89"
version = "1.0.0"

[[deps.InteractiveUtils]]
deps = ["Markdown"]
uuid = "b77e0a4c-d291-57a0-90e8-8db25a27a240"
version = "1.11.0"

[[deps.JSON]]
deps = ["Dates", "Logging", "Parsers", "PrecompileTools", "StructUtils", "UUIDs", "Unicode"]
git-tree-sha1 = "4cd7f6d1d468bbc41941a25015962e4d6a7f0442"
registries = "General"
uuid = "682c06a0-de6a-54ab-a142-c8b1cf79cde6"
version = "1.14.0"

    [deps.JSON.extensions]
    JSONArrowExt = ["ArrowTypes"]
    JSONSerializationExt = ["Serialization"]

    [deps.JSON.weakdeps]
    ArrowTypes = "31f734f8-188a-4ce0-8406-c8a06bd891cd"
    Serialization = "9e88b42a-f829-5b0c-bbe9-9e923198166b"

[[deps.JuliaInterpreter]]
deps = ["CodeTracking", "InteractiveUtils", "PrecompileTools", "Random"]
git-tree-sha1 = "bd036e78799a88c34f47f4568cee8ac592ae15ea"
registries = "General"
uuid = "aa1ae85d-cabe-5617-a682-6adf51b2e16a"
version = "0.12.4"

[[deps.JuliaSyntaxHighlighting]]
deps = ["StyledStrings"]
uuid = "ac6e5ff7-fb65-4e79-a425-ec3bc9c03011"
version = "1.12.0"

[[deps.LibCURL]]
deps = ["LibCURL_jll", "MozillaCACerts_jll"]
uuid = "b27032c2-a3e7-50c8-80cd-2d36dbcbfd21"
version = "1.0.0"

[[deps.LibCURL_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "LibSSH2_jll", "Libdl", "OpenSSL_jll", "Zlib_jll", "Zstd_jll", "nghttp2_jll"]
uuid = "deac9b47-8bc7-5906-a0fe-35ac56dc84c0"
version = "8.23.0+0"

[[deps.LibGit2]]
deps = ["LibGit2_jll", "NetworkOptions", "Printf", "SHA"]
uuid = "76f85450-5226-5b5a-8eaa-529ad045b433"
version = "1.11.0"

[[deps.LibGit2_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "LibSSH2_jll", "Libdl", "OpenSSL_jll", "PCRE2_jll", "Zlib_jll"]
uuid = "e37daf67-58a4-590a-8e99-b0245dd2ffc5"
version = "1.9.7+0"

[[deps.LibSSH2_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "Libdl", "OpenSSL_jll", "Zlib_jll"]
uuid = "29816b5a-b9ab-546f-933c-edad1886dfa8"
version = "1.11.104+0"

[[deps.Libdl]]
uuid = "8f399da3-3557-5675-b5ff-fb832c97cbdb"
version = "1.11.0"

[[deps.LinearAlgebra]]
deps = ["Libdl", "OpenBLAS_jll", "libblastrampoline_jll"]
uuid = "37e2e46d-f89d-539d-b4ee-838fcccc9c8e"
version = "1.13.0"

[[deps.Logging]]
uuid = "56ddb016-857b-54e1-b83d-db4d58db5568"
version = "1.11.0"

[[deps.LoweredCodeUtils]]
deps = ["CodeTracking", "Compiler", "JuliaInterpreter", "PrecompileTools"]
git-tree-sha1 = "cb50f244efb843c6a05f5ad11b450177cc1538e1"
registries = "General"
uuid = "6f1432cf-f94c-5a45-995e-cdbf5db27b0b"
version = "3.10.3"

[[deps.MIMEs]]
git-tree-sha1 = "c64d943587f7187e751162b3b84445bbbd79f691"
registries = "General"
uuid = "6c6e2e6c-3030-632d-7369-2d6c69616d65"
version = "1.1.0"

[[deps.Markdown]]
deps = ["Base64", "JuliaSyntaxHighlighting", "StyledStrings"]
uuid = "d6f4376e-aef5-505a-96c1-9c027394607a"
version = "1.11.0"

[[deps.MozillaCACerts_jll]]
uuid = "14a3606d-f60d-562e-9121-12d972cd8159"
version = "2026.12.3"

[[deps.NetworkOptions]]
uuid = "ca575930-c2e3-43a9-ace4-1e988b2c1908"
version = "1.3.0"

[[deps.OpenBLAS_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "Libdl"]
uuid = "4536629a-c528-5b80-bd46-f80d51c5b363"
version = "0.3.30+1"

[[deps.OpenSSL_jll]]
deps = ["Artifacts", "Libdl"]
uuid = "458c3c95-2e84-50aa-8efc-19380b2a3a95"
version = "3.5.10+0"

[[deps.OrderedCollections]]
git-tree-sha1 = "b079a6affebde167dad8ffe0d670b53917fbcb68"
registries = "General"
uuid = "bac558e1-5e72-5ebc-8fee-abe8a469f55d"
version = "2.0.3"

[[deps.PCRE2_jll]]
deps = ["Artifacts", "Libdl"]
uuid = "efcefdf7-47ab-520b-bdef-62a2eaa19f15"
version = "10.49.1+0"

[[deps.Parsers]]
deps = ["Dates", "PrecompileTools"]
git-tree-sha1 = "e5ae52d1f4f19a9591d615cb0f1ef8d415b40933"
registries = "General"
uuid = "69de0a69-1ddd-5017-9359-2bf0b02dc9f0"
version = "3.0.6"

[[deps.PlutoAIFeedback]]
deps = ["Base64", "Downloads", "HTTP", "InteractiveUtils", "JSON", "Markdown", "PlutoLinks", "SHA", "Sockets", "TOML"]
git-tree-sha1 = "caad598bc0ee87c47161ea427d185d1e7274151c"
registries = "General"
uuid = "8db25a3d-c78a-4241-96de-27bf6ffcdc30"
version = "0.2.0"

[[deps.PlutoHooks]]
deps = ["InteractiveUtils", "Markdown", "UUIDs"]
git-tree-sha1 = "844a829c8dc9fd0fe62eced22bc2d0dfd66a3f51"
registries = "General"
uuid = "0ff47ea0-7a50-410d-8455-4348d5de0774"
version = "0.1.0"

[[deps.PlutoLinks]]
deps = ["FileWatching", "InteractiveUtils", "Markdown", "PlutoHooks", "Revise", "UUIDs"]
git-tree-sha1 = "aea4eede5ab3ee188906d0cf3bbfa36eb543dccc"
registries = "General"
uuid = "0ff47ea0-7a50-410d-8455-4348d5de0420"
version = "0.1.8"

[[deps.PlutoUI]]
deps = ["AbstractPlutoDingetjes", "Base64", "ColorTypes", "Dates", "Downloads", "FixedPointNumbers", "Hyperscript", "HypertextLiteral", "IOCapture", "InteractiveUtils", "Logging", "MIMEs", "Markdown", "Random", "Reexport", "URIs", "UUIDs"]
git-tree-sha1 = "9869376035f47756b8b8e711fd0d06a06d51da6f"
registries = "General"
uuid = "7f904dfe-b85e-4ff6-b463-dae2292396a8"
version = "0.7.84"

[[deps.PrecompileTools]]
deps = ["Preferences"]
git-tree-sha1 = "1e697ad6f68af89cd3651bbe9b4a7b5d800adf5a"
registries = "General"
uuid = "aea7be01-6a6a-4083-8856-8a6e6704d82a"
version = "1.4.0"

[[deps.Preferences]]
deps = ["TOML"]
git-tree-sha1 = "aef1987d90dcc2e2cbd919ad10b2d25bcce4f418"
registries = "General"
uuid = "21216c6a-2e73-6563-6e65-726566657250"
version = "1.6.1"

[[deps.Printf]]
deps = ["Unicode"]
uuid = "de0858da-6303-5e67-8744-51eddeeeb8d7"
version = "1.11.0"

[[deps.REPL]]
deps = ["Base64", "Dates", "FileWatching", "InteractiveUtils", "JuliaSyntaxHighlighting", "Markdown", "Sockets", "StyledStrings", "Unicode"]
uuid = "3fa0cd96-eef1-5676-8a61-b3b8758bbffb"
version = "1.11.0"

[[deps.Random]]
deps = ["SHA"]
uuid = "9a3f8284-a2c9-5f02-9a11-845980a1fd5c"
version = "1.11.0"

[[deps.Reexport]]
git-tree-sha1 = "45e428421666073eab6f2da5c9d310d99bb12f9b"
registries = "General"
uuid = "189a3867-3050-52da-a836-e630ba90ab69"
version = "1.2.2"

[[deps.Reseau]]
deps = ["NetworkOptions", "OpenSSL_jll", "PrecompileTools", "Random", "SHA"]
git-tree-sha1 = "51587177282880c73639c156f2d61763dc145d44"
registries = "General"
uuid = "802f3686-a58f-41ce-bb0c-3c43c75bba36"
version = "1.7.4"

[[deps.Revise]]
deps = ["CRC32c", "CodeTracking", "FileWatching", "JuliaInterpreter", "LibGit2", "LoweredCodeUtils", "OrderedCollections", "Preferences", "REPL", "Serialization", "UUIDs"]
git-tree-sha1 = "da47b1bd8be0a3f80073d9b8bf0c614a3c474d58"
registries = "General"
uuid = "295af30f-e4ad-537b-8983-00126c2a3abe"
version = "3.18.0"

    [deps.Revise.extensions]
    DistributedExt = "Distributed"

    [deps.Revise.weakdeps]
    Distributed = "8ba89e20-285c-5b6f-9357-94700520ee1b"

[[deps.SHA]]
uuid = "ea8e919c-243c-51af-8825-aaa63cd721ce"
version = "1.0.0"

[[deps.Serialization]]
uuid = "9e88b42a-f829-5b0c-bbe9-9e923198166b"
version = "1.11.0"

[[deps.Sockets]]
uuid = "6462fe0b-24de-5631-8697-dd941f90decc"
version = "1.11.0"

[[deps.Statistics]]
deps = ["LinearAlgebra"]
git-tree-sha1 = "e2b53ce13a53367e96601081e33d34746b571bad"
registries = "General"
uuid = "10745b16-79ce-11e8-11f9-7d13ad32a3b2"
version = "1.11.5"

    [deps.Statistics.extensions]
    SparseArraysExt = ["SparseArrays"]

    [deps.Statistics.weakdeps]
    SparseArrays = "2f01184e-e22b-5df5-ae63-d93ebab69eaf"

[[deps.StructUtils]]
deps = ["Dates", "UUIDs"]
git-tree-sha1 = "d9cfc07e1d1a8985aa9d03870d642b5d7ab2cf33"
registries = "General"
uuid = "ec057cc2-7a8d-4b58-b3b3-92acb9f63b42"
version = "2.12.1"

    [deps.StructUtils.extensions]
    StructUtilsDBInterfaceExt = ["DBInterface", "Tables"]
    StructUtilsDataFramesExt = ["DataFrames"]
    StructUtilsLazilyInitializedFieldsExt = ["LazilyInitializedFields"]
    StructUtilsMeasurementsExt = ["Measurements"]
    StructUtilsStaticArraysCoreExt = ["StaticArraysCore"]
    StructUtilsTablesExt = ["Tables"]

    [deps.StructUtils.weakdeps]
    DBInterface = "a10d1c49-ce27-4219-8d33-6db1a4562965"
    DataFrames = "a93c6f00-e57d-5684-b7b6-d8193f3e46c0"
    LazilyInitializedFields = "0e77f7df-68c5-4e49-93ce-4cd80f5598bf"
    Measurements = "eff96d63-e80a-5855-80a2-b1b0885c5ab7"
    StaticArraysCore = "1e83bf80-4336-4d27-bf5d-d5a4f845583c"
    Tables = "bd369af6-aec1-5ad0-b16a-f7cc5008161c"

[[deps.StyledStrings]]
uuid = "f489334b-da3d-4c2e-b8f0-e476e12c162b"
version = "1.11.0"

[[deps.TOML]]
deps = ["Dates"]
uuid = "fa267f1f-6049-4f14-aa54-33bafae1ed76"
version = "1.0.3"

[[deps.Test]]
deps = ["InteractiveUtils", "Logging", "Random", "Serialization"]
uuid = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
version = "1.11.0"

[[deps.TranscodingStreams]]
git-tree-sha1 = "0c45878dcfdcfa8480052b6ab162cdd138781742"
registries = "General"
uuid = "3bb67fe8-82b1-5028-8e26-92a6c54297fa"
version = "0.11.3"

[[deps.Tricks]]
git-tree-sha1 = "311349fd1c93a31f783f977a71e8b062a57d4101"
registries = "General"
uuid = "410a4b4d-49e4-4fbc-ab6d-cb71b17b3775"
version = "0.1.13"

[[deps.URIs]]
deps = ["Serialization"]
git-tree-sha1 = "ee4b889033ad0f46b3f32b0f43dd3609494beaed"
registries = "General"
uuid = "5c2747f8-b7ea-4ff2-ba2e-563bfd36b1d4"
version = "1.8.0"

[[deps.UUIDs]]
deps = ["Random", "SHA"]
uuid = "cf7118a7-6976-5b1a-9a39-7adc72f591a4"
version = "1.11.0"

[[deps.Unicode]]
uuid = "4ec0a83e-493e-50e2-b9ac-8f72acf5a8f5"
version = "1.11.0"

[[deps.Zlib_jll]]
deps = ["Libdl"]
uuid = "83775a58-1f1d-513f-b197-d71354ab007a"
version = "1.4.0+0"

[[deps.Zstd_jll]]
deps = ["CompilerSupportLibraries_jll", "Libdl"]
uuid = "3161d3a3-bdf6-5164-811a-617609db77b4"
version = "1.6.0+1"

[[deps.libblastrampoline_jll]]
deps = ["Artifacts", "Libdl"]
uuid = "8e850b90-86db-534c-a0d3-1478176c7d93"
version = "5.15.0+0"

[[deps.nghttp2_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "Libdl"]
uuid = "8e850ede-7688-5339-a07c-302acd2aaf8d"
version = "1.70.0+0"

[registries.General]
url = "https://github.com/JuliaRegistries/General.git"
uuid = "23338594-aafe-5451-b93e-139f81909106"
"""

# ╔═╡ Cell order:
# ╟─60748006-f6f6-11f1-8265-771ced617bc5
# ╠═6078e402-f6f6-11f1-b6aa-fbf659c03e13
# ╟─607eb060-f6f6-11f1-93e6-59f2272b897d
# ╟─60d60826-f6f6-11f1-b799-0b70105e847b
# ╟─60dba0ce-f6f6-11f1-8eeb-4745beb31417
# ╟─60e263d2-f6f6-11f1-9cbf-39a5a9e7088e
# ╠═54e873f8-fdc4-11f1-b1d8-c9f23489ccac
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
# ╟─00000000-0000-0000-0000-000000000001
# ╟─00000000-0000-0000-0000-000000000002
