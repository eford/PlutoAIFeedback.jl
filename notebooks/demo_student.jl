### A Pluto.jl notebook ###
# v1.1.1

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
			!isempty(PlutoAIFeedback.env_value("PAIF_API_KEY")) && !isempty(PlutoAIFeedback.env_value("PAIF_URL")) && push!(models, "claude-haiku-5-5")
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
	# By default the AI features are hidden when only a mock model is available. This demo shows them anyway.
	paif_cfg = AIFeedbackConfig(@__DIR__; class_key = "demo-class-key", data_file, show_without_model = true)
end;

# ╔═╡ fe6cc21a-f696-11f1-9ece-b354bb0a7e16
md"""
**AI hints** (uses your own `PAIF_API_KEY` and `PAIF_URL` environment variables; hints are saved in
`ai_feedback_cache.jsonl` next to this notebook). Turning hints on sends your answer text to the AI model.

- $(@bind ai_feedback_on ai_checkbox(paif_cfg, "Hints on every question"))
- $(@bind ai_show_per_q ai_checkbox(paif_cfg, "Let me choose question by question"))
- $(@bind ai_model ai_model_picker(paif_cfg))
"""

# ╔═╡ fe7c806a-f696-11f1-bc22-4d02e6761421
md"""## Question 1

Why do we minimize the *sum of squared* residuals rather than the sum of the residuals themselves?"""

# ╔═╡ fe85f302-f696-11f1-8f70-618eec9a5785
response_1 = md"""Because squared numbers are bigger."""

# ╔═╡ fe8ffe56-f696-11f1-bbfd-5f7f44d4e39b
md"""$(@bind ai_1 (ai_show_per_q === true ? ai_checkbox(paif_cfg, "AI hint for this question") : html"")) $(@bind ai_more_1 ai_second_opinion_button(paif_cfg))"""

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
md"""$(@bind ai_q2 (ai_show_per_q === true ? ai_checkbox(paif_cfg, "AI hint for this question") : html""))"""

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
md"""$(@bind ai_code1 (ai_show_per_q === true ? ai_checkbox(paif_cfg, "AI hint for this question") : html""))"""

# ╔═╡ b626346c-6b3a-4b65-bed6-dd7d2f66f869
@bind ai_fb_code1 ai_feedback_widget(paif_cfg, "demo-code1")

# ╔═╡ a3a07d46-f6ef-11f1-aba4-693b8bfa5d7a
md"""### Your feedback on the hints

Click once to show exactly what has been recorded (it then updates as you add feedback; review it, then copy it into your submission): $(@bind ai_export ai_button("Export my feedback"))
"""

# ╔═╡ a3a7cc68-f6ef-11f1-9887-b50280657aae
ai_feedback_export(paif_cfg, ai_export, ai_fb_q1, ai_fb_q2, ai_fb_code1)

# ╔═╡ 00000000-0000-0000-0000-000000000001
PLUTO_PROJECT_TOML_CONTENTS = """
[deps]
JSON = "682c06a0-de6a-54ab-a142-c8b1cf79cde6"
PlutoAIFeedback = "8db25a3d-c78a-4241-96de-27bf6ffcdc30"
"""

# ╔═╡ 00000000-0000-0000-0000-000000000002
PLUTO_MANIFEST_TOML_CONTENTS = """
# This file is machine-generated - editing it directly is not advised

julia_version = "1.13.5"
manifest_format = "2.1"
project_hash = "55a4886ae495dea10dedaa7dd5834c3fc043950a"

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
git-tree-sha1 = "7963b98f0b1245eda5ca7c2905af73767b52edba"
registries = "General"
uuid = "cd3eb016-35fb-5094-929b-558a96fad6f3"
version = "2.18.0"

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

[[deps.Logging]]
uuid = "56ddb016-857b-54e1-b83d-db4d58db5568"
version = "1.11.0"

[[deps.LoweredCodeUtils]]
deps = ["CodeTracking", "Compiler", "JuliaInterpreter", "PrecompileTools"]
git-tree-sha1 = "cb50f244efb843c6a05f5ad11b450177cc1538e1"
registries = "General"
uuid = "6f1432cf-f94c-5a45-995e-cdbf5db27b0b"
version = "3.10.3"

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

[[deps.TranscodingStreams]]
git-tree-sha1 = "0c45878dcfdcfa8480052b6ab162cdd138781742"
registries = "General"
uuid = "3bb67fe8-82b1-5028-8e26-92a6c54297fa"
version = "0.11.3"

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

[[deps.nghttp2_jll]]
deps = ["Artifacts", "CompilerSupportLibraries_jll", "Libdl"]
uuid = "8e850ede-7688-5339-a07c-302acd2aaf8d"
version = "1.70.0+0"

[registries.General]
url = "https://github.com/JuliaRegistries/General.git"
uuid = "23338594-aafe-5451-b93e-139f81909106"
"""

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
# ╟─00000000-0000-0000-0000-000000000001
# ╟─00000000-0000-0000-0000-000000000002
