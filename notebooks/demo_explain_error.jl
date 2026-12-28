### A Pluto.jl notebook ###
# v1.1.2

#> [frontmatter]
#> title = "PlutoAIFeedback demo: error explainer"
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

# ╔═╡ baed1780-0288-11f2-a105-0b49794d455b
begin
	# TEMPORARY, for development: use the package in the folder above this notebook instead of the registered release.
	# Once a release has @explain_error, replace this cell with `using PlutoAIFeedback`.
	# After editing the package's source, restart the notebook (Pluto's status menu) to load the changes.
	import Pkg
	Pkg.activate(mktempdir())
	Pkg.develop(; path = joinpath(@__DIR__, ".."))
	using PlutoAIFeedback
end

# ╔═╡ baed16f4-0288-11f2-9ea2-89108f09d6b3
md"""
# Error explainer demo

Several cells below fail **on purpose**. Click the button under one to get an explanation of the error: what the message means, where the mistake started, and a hint for fixing it.

Clicking a button sends the failing cell, its error and the cells it depends on to the AI model. Nothing is sent before that. Allow 10 seconds between requests, and at most 20 per session (section 6 shows how to get more).
"""

# ╔═╡ baed1794-0288-11f2-baa6-65ee525116c5
md"""
## Setup

No data file, class key or exercises: the settings are written right here. The cell below offers Claude Haiku if `PAIF_API_KEY` and `PAIF_URL` are set (and GPT-6 Luna if the URL is a gateway), the models of a local Ollama server if one is running, and otherwise a built-in **mock** model whose replies start with "MOCK".
"""

# ╔═╡ baed1794-0288-11f2-b480-a9cb35318a1e
models = let found = Any[]
	have(name) = !isempty(get(ENV, name, ""))
	ollama_available() && push!(found, Dict("ollama" => true, "extra_body" => Dict("reasoning_effort" => "none")))
	if have("PAIF_API_KEY") && have("PAIF_URL")
		# On a gateway that serves Claude under /anthropic and GPT under /openai/v1, the name is enough for GPT models too.
		# If GPT models are somewhere else, set PAIF_OPENAI_URL.
		occursin("api.anthropic.com", ENV["PAIF_URL"]) || push!(found, Dict("id" => "gpt-6-luna", "extra_body" => Dict("reasoning_effort" => "none")))
		push!(found, "claude-haiku-5-5")
	end
	if isempty(found)
		push!(found, Dict("id" => "mock", "label" => "Mock model (no API key and no local model found)", "backend" => "openai", "url" => MockServer.start().url))
	end
	found
end

# ╔═╡ baed179e-0288-11f2-b455-31a572b80983
# By default the AI features are hidden when only a mock model is available. This demo shows them anyway.
paif_cfg = AIFeedbackConfig(@__DIR__; models, timeout = 180, show_without_model = true)

# ╔═╡ baed17aa-0288-11f2-81ca-2511fae71a6b
@bind ai_model ai_model_picker(paif_cfg)

# ╔═╡ baed17b2-0288-11f2-9768-b1f8d1ebbe32
md"""Model in use: **$(coalesce(ai_model, default_model(paif_cfg)))**"""

# ╔═╡ baed17bc-0288-11f2-bd7e-55013dde1ee4
md"""
## 1. The mistake is in an earlier cell that did not fail

The second cell throws the error, but nothing is wrong with it.
"""

# ╔═╡ baed17bc-0288-11f2-8c83-e7ea2a2b304b
readings = split("4.2, 5.1, 3.9", ", ")

# ╔═╡ baed17c6-0288-11f2-9ed6-b756c277cf62
average = sum(readings) / length(readings)

# ╔═╡ baed17d0-0288-11f2-b9d6-81661f19f0e4
@bind ai_err_1 ai_error_button(paif_cfg)

# ╔═╡ baed17d0-0288-11f2-9d95-63a73492d23e
@explain_error(paif_cfg, ai_err_1; model = ai_model)

# ╔═╡ baed17d0-0288-11f2-87fa-d9669bc5447d
if ai_features_shown(paif_cfg, :explain_error)
	md"""
	**What the button above sends** to the model, until the error is fixed (the instructions it also gets are in `PlutoAIFeedback.EXPLAIN_PROMPT`):
	"""
end

# ╔═╡ baed17d8-0288-11f2-bba8-c3fb911b4217
ai_error_sent(ai_err_1)

# ╔═╡ baed17d8-0288-11f2-82f2-bd500d114acd
md"""
## 2. The error is thrown inside a function

The function works, but it is called with arrays that do not match.
"""

# ╔═╡ baed17e4-0288-11f2-a2ee-973107cdb660
function residuals(x, y, slope, intercept)
	predicted = slope .* x .+ intercept
	return y .- predicted
end

# ╔═╡ baed17e4-0288-11f2-a211-1bc33061d57e
begin
	x_values = 0:0.5:5
	y_values = [0.1, 1.2, 1.9, 3.2, 4.1, 4.8, 6.1, 7.0, 8.2, 8.9]
end

# ╔═╡ baed17ee-0288-11f2-8a8e-f9bcb7273f60
fit_residuals = residuals(x_values, y_values, 1.8, 0.1)

# ╔═╡ baed17ee-0288-11f2-8825-09b6cdbc618e
@bind ai_err_2 ai_error_button(paif_cfg; second_opinion = true)     # the second button needs at least two models

# ╔═╡ baed17f8-0288-11f2-974e-7de49710731b
@explain_error(paif_cfg, ai_err_2; model = ai_model)

# ╔═╡ baed17f8-0288-11f2-b547-2d7348902388
md"""
## 3. One mistake, several failing cells

The misspelled name is in the first cell. The button is asked about the last one (`cell = :rounded_total`), and explains the first.
"""

# ╔═╡ baed1802-0288-11f2-bddf-8bb6d8672ae0
begin
	prices = [2.50, 4.00, 1.25]
	subtotal = sum(price)
end

# ╔═╡ baed1802-0288-11f2-86c8-6b630f2eada7
total = 1.06 * subtotal

# ╔═╡ baed1802-0288-11f2-b927-873d858892a1
rounded_total = round(total; digits = 2)

# ╔═╡ baed180a-0288-11f2-b855-d5c15396cd91
@bind ai_err_3 ai_error_button(paif_cfg)

# ╔═╡ baed180a-0288-11f2-8ef9-8b901f2e48dc
@explain_error(paif_cfg, ai_err_3; cell = :rounded_total, model = ai_model)

# ╔═╡ baed180a-0288-11f2-8d52-4db78f1a96c3
md"""
## 4. One button for the whole notebook

`cell = :notebook` explains the first error in the notebook. Fix section 1 (for example `readings = [4.2, 5.1, 3.9]`), click again, and it moves on to section 2.
"""

# ╔═╡ baed1816-0288-11f2-b1cf-f3f4e0f7150d
@bind ai_err_all ai_error_button(paif_cfg; label = "Explain the first error in this notebook")

# ╔═╡ baed1820-0288-11f2-a669-039b0fea1d68
@explain_error(paif_cfg, ai_err_all; cell = :notebook, model = ai_model)

# ╔═╡ baed1820-0288-11f2-a5e2-6d7413eaa622
md"""
## 5. Try your own

Replace the code below with something that fails, then click the button.
"""

# ╔═╡ baed182a-0288-11f2-84a7-37e50d44ef4d
my_code = [1, 2, 3][4]

# ╔═╡ baed182a-0288-11f2-bb7b-2dfcce06b16d
@bind ai_err_own ai_error_button(paif_cfg)

# ╔═╡ baed182a-0288-11f2-a016-e972454aff8d
@explain_error(paif_cfg, ai_err_own; model = ai_model)

# ╔═╡ baed182a-0288-11f2-8c11-5e0c7a9d4b61
md"""
## 6. More explanations

After 20 requests in one session, a message says that the limit is reached. This button starts a new count, without restarting the notebook.

To change the limits themselves, write for example `AIFeedbackConfig(@__DIR__; models, explain_error = Dict("max_calls" => 40, "cooldown" => 5))` in the setup.
"""

# ╔═╡ baed182a-0288-11f2-9d22-6f1d8bae5c72
@bind ai_more ai_error_reset_button(paif_cfg)

# ╔═╡ baed182a-0288-11f2-ae33-702e9cbf6d83
ai_error_reset(paif_cfg, ai_more)

# ╔═╡ Cell order:
# ╟─baed16f4-0288-11f2-9ea2-89108f09d6b3
# ╠═baed1780-0288-11f2-a105-0b49794d455b
# ╟─baed1794-0288-11f2-baa6-65ee525116c5
# ╠═baed1794-0288-11f2-b480-a9cb35318a1e
# ╠═baed179e-0288-11f2-b455-31a572b80983
# ╟─baed17aa-0288-11f2-81ca-2511fae71a6b
# ╟─baed17b2-0288-11f2-9768-b1f8d1ebbe32
# ╟─baed17bc-0288-11f2-bd7e-55013dde1ee4
# ╠═baed17bc-0288-11f2-8c83-e7ea2a2b304b
# ╠═baed17c6-0288-11f2-9ed6-b756c277cf62
# ╠═baed17d0-0288-11f2-b9d6-81661f19f0e4
# ╟─baed17d0-0288-11f2-9d95-63a73492d23e
# ╟─baed17d0-0288-11f2-87fa-d9669bc5447d
# ╟─baed17d8-0288-11f2-bba8-c3fb911b4217
# ╟─baed17d8-0288-11f2-82f2-bd500d114acd
# ╠═baed17e4-0288-11f2-a2ee-973107cdb660
# ╠═baed17e4-0288-11f2-a211-1bc33061d57e
# ╠═baed17ee-0288-11f2-8a8e-f9bcb7273f60
# ╠═baed17ee-0288-11f2-8825-09b6cdbc618e
# ╟─baed17f8-0288-11f2-974e-7de49710731b
# ╟─baed17f8-0288-11f2-b547-2d7348902388
# ╠═baed1802-0288-11f2-bddf-8bb6d8672ae0
# ╠═baed1802-0288-11f2-86c8-6b630f2eada7
# ╠═baed1802-0288-11f2-b927-873d858892a1
# ╠═baed180a-0288-11f2-b855-d5c15396cd91
# ╠═baed180a-0288-11f2-8ef9-8b901f2e48dc
# ╟─baed180a-0288-11f2-8d52-4db78f1a96c3
# ╠═baed1816-0288-11f2-b1cf-f3f4e0f7150d
# ╠═baed1820-0288-11f2-a669-039b0fea1d68
# ╟─baed1820-0288-11f2-a5e2-6d7413eaa622
# ╠═baed182a-0288-11f2-84a7-37e50d44ef4d
# ╠═baed182a-0288-11f2-bb7b-2dfcce06b16d
# ╠═baed182a-0288-11f2-a016-e972454aff8d
# ╟─baed182a-0288-11f2-8c11-5e0c7a9d4b61
# ╟─baed182a-0288-11f2-9d22-6f1d8bae5c72
# ╠═baed182a-0288-11f2-ae33-702e9cbf6d83
