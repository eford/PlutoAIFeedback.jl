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
using PlutoAIFeedback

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

# ╔═╡ 00000000-0000-0000-0000-000000000001
PLUTO_PROJECT_TOML_CONTENTS = """
[deps]
PlutoAIFeedback = "8db25a3d-c78a-4241-96de-27bf6ffcdc30"

[compat]
PlutoAIFeedback = "~0.2.0"
"""

# ╔═╡ 00000000-0000-0000-0000-000000000002
PLUTO_MANIFEST_TOML_CONTENTS = """
# This file is machine-generated - editing it directly is not advised

julia_version = "1.13.5"
manifest_format = "2.1"
project_hash = "2c8153f2e2a15c9a6aa364d2e6bae1d9b34ef1d1"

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
deps = ["InteractiveUtils", "UUIDs"]
git-tree-sha1 = "a22faeed449dfaf6e6b22471380fbabb89e6d8d1"
registries = "General"
uuid = "da1fd8a2-8d9e-5ec2-8556-3022fb5608a2"
version = "3.0.4"

[[deps.CodecZlib]]
deps = ["TranscodingStreams", "Zlib_jll"]
git-tree-sha1 = "970758a3d591a2a5c2a907c53f2e2f8c1b1d3537"
registries = "General"
uuid = "944b1d66-785c-5afd-91f1-9de20f533193"
version = "0.7.9"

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

[[deps.HTTP]]
deps = ["Base64", "CodecZlib", "Dates", "EnumX", "Logging", "PrecompileTools", "Random", "Reseau", "SHA", "TranscodingStreams", "URIs", "UUIDs", "Zlib_jll"]
git-tree-sha1 = "4e252910897f4e7a76fb0d70127d5313ab77a542"
registries = "General"
uuid = "cd3eb016-35fb-5094-929b-558a96fad6f3"
version = "2.19.0"

[[deps.InteractiveUtils]]
deps = ["Markdown"]
uuid = "b77e0a4c-d291-57a0-90e8-8db25a27a240"
version = "1.11.0"

[[deps.JSON]]
deps = ["Dates", "Logging", "Parsers", "PrecompileTools", "StructUtils", "UUIDs", "Unicode"]
git-tree-sha1 = "20bd8fbd8f6c9ec2e6d7e6f5ce31230016d7582c"
registries = "General"
uuid = "682c06a0-de6a-54ab-a142-c8b1cf79cde6"
version = "1.15.0"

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

[[deps.Logging]]
uuid = "56ddb016-857b-54e1-b83d-db4d58db5568"
version = "1.11.0"

[[deps.LoweredCodeUtils]]
deps = ["CodeTracking", "Compiler", "JuliaInterpreter", "PrecompileTools"]
git-tree-sha1 = "3cdc86a4fc48a3bc5cd3c55a4e0d6425489e6f31"
registries = "General"
uuid = "6f1432cf-f94c-5a45-995e-cdbf5db27b0b"
version = "3.10.4"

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

[[deps.Reseau]]
deps = ["NetworkOptions", "OpenSSL_jll", "PrecompileTools", "Random", "SHA"]
git-tree-sha1 = "2cccfc00510dbd46959d7753849057fb70c23641"
registries = "General"
uuid = "802f3686-a58f-41ce-bb0c-3c43c75bba36"
version = "1.7.6"

[[deps.Revise]]
deps = ["CRC32c", "CodeTracking", "FileWatching", "JuliaInterpreter", "LibGit2", "LoweredCodeUtils", "OrderedCollections", "Preferences", "REPL", "Serialization", "UUIDs"]
git-tree-sha1 = "4cb1d28d46569dedd5b8e3cc0f7d6808ec867e56"
registries = "General"
uuid = "295af30f-e4ad-537b-8983-00126c2a3abe"
version = "3.18.1"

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

[[deps.StructUtils]]
deps = ["Dates", "UUIDs"]
git-tree-sha1 = "e55e357772dd3b17e104c5a121e525c6f2173586"
registries = "General"
uuid = "ec057cc2-7a8d-4b58-b3b3-92acb9f63b42"
version = "2.13.1"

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

[[deps.TranscodingStreams]]
git-tree-sha1 = "0c45878dcfdcfa8480052b6ab162cdd138781742"
registries = "General"
uuid = "3bb67fe8-82b1-5028-8e26-92a6c54297fa"
version = "0.11.3"

[[deps.URIs]]
deps = ["Serialization"]
git-tree-sha1 = "0a90f22045ab5e6a76b04698c74588ccd96de0a8"
registries = "General"
uuid = "5c2747f8-b7ea-4ff2-ba2e-563bfd36b1d4"
version = "1.8.1"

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

[[deps.nghttp2_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "Libdl"]
uuid = "8e850ede-7688-5339-a07c-302acd2aaf8d"
version = "1.70.0+0"

[registries.General]
url = "https://github.com/JuliaRegistries/General.git"
uuid = "23338594-aafe-5451-b93e-139f81909106"
"""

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
# ╟─00000000-0000-0000-0000-000000000001
# ╟─00000000-0000-0000-0000-000000000002
