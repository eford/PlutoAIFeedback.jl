using Test
using JSON: JSON
using PlutoAIFeedback
using PlutoAIFeedback.Grading
const P = PlutoAIFeedback
const G = PlutoAIFeedback.Grading

const EX = JSON.parsefile(joinpath(pkgdir(P), "templates", "exercises.example.json"))
const KEY = "test-class-key"

# Write the data file and a config for it in a fresh "notebook" folder.
function make_cfg(; backend=:anthropic, key=KEY, kwargs...)
    dir = mktempdir()
    src = joinpath(dir, "exercises.json")
    write(src, JSON.json(EX))
    build_data(key; src, dst=joinpath(dir, "ai_feedback_data.bin"))
    # widgets are shown although most tests have no usable model
    return AIFeedbackConfig(dir; class_key=key, backend, show_without_model=true, kwargs...),
    dir
end

function with_mock(f, cfg_backend; kwargs...)
    srv = MockServer.start(; kwargs...)
    old = (get(ENV, "PAIF_URL", nothing), get(ENV, "PAIF_API_KEY", nothing))
    ENV["PAIF_URL"] = srv.url
    ENV["PAIF_API_KEY"] = "mock-key"
    try
        f(srv)
    finally
        MockServer.stop(srv)
        for (n, v) in zip(("PAIF_URL", "PAIF_API_KEY"), old)
            v === nothing ? delete!(ENV, n) : (ENV[n] = v)
        end
    end
end

@testset "crypto" begin
    blob = P.ai_encode("""{"secret": "SECRET-XYZ"}""", KEY)
    @test !occursin("SECRET", blob)
    @test P.ai_decode(blob, KEY)["secret"] == "SECRET-XYZ"
    @test_throws Exception P.ai_decode(blob, "wrong-key")
    @test P.ai_encode("x", KEY) != P.ai_encode("x", KEY)   # fresh nonce each time
end

@testset "validate_exercises" begin
    @test isempty(validate_exercises(EX))
    bad = deepcopy(EX)
    delete!(bad["exercises"]["demo-q1"], "reference")
    @test any(contains("reference"), validate_exercises(bad))
    bad2 = deepcopy(EX)
    bad2["system_prompt"] = "no placeholder"
    @test any(contains("max_words"), validate_exercises(bad2))
    bad3 = deepcopy(EX)
    bad3["exercises"]["demo q"] = Dict("question" => "REPLACE", "reference" => "x")
    @test length(validate_exercises(bad3)) >= 2
    @test validate_exercises("/nonexistent.json") == ["file not found: /nonexistent.json"]
end

@testset "config and data" begin
    cfg, dir = make_cfg()
    @test cfg.dir == dir                              # never the package's own src dir
    @test cfg.cache_file == joinpath(dir, "ai_feedback_cache.jsonl")
    @test P.exercise_ids(cfg) == ["demo-code1", "demo-q1", "demo-q2", "demo-q3"]
    wrong = AIFeedbackConfig(dir; class_key="nope")
    @test wrong.data === nothing && occursin("could not be read", wrong.data_error)
    missing_file = AIFeedbackConfig(mktempdir(); class_key=KEY)
    @test occursin("not found", missing_file.data_error)
    @test_throws ArgumentError AIFeedbackConfig(dir; class_key=KEY, backend=:bogus)
end

@testset "cache" begin
    cfg, dir = make_cfg()
    k = P.cache_key(cfg, "demo-q1", "  my answer \n")
    @test k == P.cache_key(cfg, "demo-q1", "my answer")           # whitespace-insensitive
    @test k != P.cache_key(cfg, "demo-q2", "my answer")
    @test P.cached_result(cfg, k) === nothing
    h = AIHint(; status=:ok, text="a hint", model="m")
    P.store_result(cfg, k, "demo-q1", h)
    file = joinpath(dir, "ai_feedback_cache.jsonl")
    @test cfg.cache_file == file && isfile(file)
    lines = readlines(file)
    @test JSON.parse(lines[1]) == Dict("format" => 2) && length(lines) == 2
    entry = JSON.parse(lines[2])
    @test entry["k"] == k &&
        entry["id"] == "demo-q1" &&
        entry["model"] == "m" &&
        entry["t"] > 0 &&
        haskey(entry, "pkg")
    @test entry["h"]["text"] == "a hint" && !occursin("my answer", join(lines))            # no student text on disk
    other = AIFeedbackConfig(dir; class_key=KEY)                # a second notebook, same folder
    @test P.cached_result(other, k).text == "a hint" && P.cached_result(other, k).cached
    P.store_result(other, "k2", "demo-q1", AIHint(; status=:ok, text="second"))
    P.store_result(cfg, "k3", "demo-q1", AIHint(; status=:ok, text="third"))
    @test P.cached_result(cfg, "k2").text == "second"             # picked up without re-reading everything
    @test P.cached_result(other, "k3").text == "third"
    @test length(readlines(file)) == 4                             # appended, never rewritten
    # a damaged line, and a half-written last line, lose only themselves
    open(file, "a") do io
        write(io, "this is not json\n", "{\"k\": \"half")
    end
    P.store_result(other, "k4", "demo-q1", AIHint(; status=:ok, text="fourth"))
    fresh = AIFeedbackConfig(dir; class_key=KEY)
    @test Set(keys(fresh.cache)) == Set([k, "k2", "k3", "k4"])    # the new entry starts on its own line
    # an old-format flat cache file is ignored and left alone
    old = joinpath(dir, "ai_feedback_cache.json")
    write(old, "{\"abc\": \"old hint\"}")
    @test isempty(AIFeedbackConfig(mktempdir(); class_key=KEY, cache_file=old).cache) &&
        read(old, String) == "{\"abc\": \"old hint\"}"
    # an unwritable cache location only costs persistence
    ro = AIFeedbackConfig(
        dir; class_key=KEY, cache_file=joinpath(dir, "no_such_dir", "c.jsonl")
    )
    @test P.store_result(ro, "x", "demo-q1", h).text == "a hint" &&
        P.cached_result(ro, "x").text == "a hint"
    # new data version or new prompts invalidate old hints
    EX2 = deepcopy(EX)
    EX2["version"] = "99"
    write(joinpath(dir, "exercises.json"), JSON.json(EX2))
    build_data(
        KEY; src=joinpath(dir, "exercises.json"), dst=joinpath(dir, "ai_feedback_data.bin")
    )
    @test P.cache_key(AIFeedbackConfig(dir; class_key=KEY), "demo-q1", "my answer") != k
    @test P.prompt_hash() == P.PROMPT_HASH &&
        occursin(r"^[0-9a-f]{12}$", P.PROMPT_HASH) &&
        P.prompt_hash("changed prompt") != P.PROMPT_HASH
end

@testset "request shapes" begin
    cfg_a, _ = make_cfg(backend=:anthropic)
    cfg_o, _ = make_cfg(backend=:openai)
    @test P.endpoint_url(:anthropic, "https://gw.example/") ==
        "https://gw.example/anthropic/v1/messages"
    for u in ("https://gw.example/anthropic", "https://gw.example/anthropic/")
        @test P.endpoint_url(:anthropic, u) == "https://gw.example/anthropic/v1/messages"
    end
    @test P.endpoint_url(:anthropic, "https://gw.example/v1/messages") ==
        "https://gw.example/v1/messages"
    @test P.endpoint_url(:openai, "https://gw.example/v1") ==
        "https://gw.example/v1/chat/completions"
    azure = "https://r.openai.azure.com/openai/deployments/d/chat/completions?api-version=1"
    @test P.endpoint_url(:openai, azure) == azure
    body_a = JSON.parse(P.build_body(cfg_a, "m", "SYS", "USR", 50))
    @test body_a["system"] == "SYS" &&
        body_a["thinking"]["type"] == "disabled" &&
        !haskey(body_a, "temperature")
    body_o = JSON.parse(P.build_body(cfg_o, "m", "SYS", "USR", 50))
    @test body_o["messages"][1]["role"] == "system" && body_o["max_completion_tokens"] == 50
    @test !haskey(body_o, "thinking") && !haskey(body_o, "system")
    cfg_old, _ = make_cfg(backend=:openai, token_param="max_tokens")
    @test haskey(JSON.parse(P.build_body(cfg_old, "m", "S", "U", 5)), "max_tokens")
    @test P.auth_headers(cfg_a, "K") == [
        "content-type" => "application/json",
        "x-api-key" => "K",
        "anthropic-version" => "2023-06-01",
    ]
    @test last(P.auth_headers(cfg_o, "K")) == ("authorization" => "Bearer K")
    cfg_az, _ = make_cfg(backend=:openai, auth=:api_key)
    @test last(P.auth_headers(cfg_az, "K")) == ("api-key" => "K")
    # replies
    thinking_first = Dict(
        "content" => [
            Dict("type" => "thinking", "thinking" => ""),
            Dict("type" => "text", "text" => " hi "),
        ],
        "stop_reason" => "max_tokens",
    )
    @test P.parse_reply(:anthropic, thinking_first)[1:2] == ("hi", true)
    oa = Dict(
        "choices" =>
            [Dict("message" => Dict("content" => "yo"), "finish_reason" => "length")],
    )
    @test P.parse_reply(:openai, oa)[1:2] == ("yo", true)
end

@testset "request_hint against the mock server ($backend)" for backend in
                                                               (:anthropic, :openai)
    cfg, _ = make_cfg(; backend)
    with_mock(backend) do srv
        status, hint = request_hint(cfg, "demo-q2", "squares are positive")
        @test status === :ok
        @test startswith(hint, "MOCK HINT")
        req = last(srv.requests)
        @test req.error === nothing
        user = if backend === :anthropic
            req.body["messages"][1]["content"]
        else
            req.body["messages"][2]["content"]
        end
        @test occursin("Reference answer (private", user) &&
            occursin("<student_answer>", user)
        @test occursin(
            "under 120 words",
            if backend === :anthropic
                req.body["system"]
            else
                req.body["messages"][1]["content"]
            end,
        )
        # per-exercise override of max_words
        request_hint(cfg, "demo-q3", "x")
        sys = if backend === :anthropic
            last(srv.requests).body["system"]
        else
            last(srv.requests).body["messages"][1]["content"]
        end
        @test occursin("under 60 words", sys)
        @test request_hint(cfg, "demo-q2", "err please")[1] === :err
        @test occursin("500", request_hint(cfg, "demo-q2", "err please")[2])
        @test request_hint(cfg, "no-such-id", "x") ==
            (:err, "No hint is set up for this question.")
    end
    ENV["PAIF_API_KEY"] = ""
    ENV["PAIF_URL"] = "https://gateway.example.invalid/"
    @test occursin("PAIF_API_KEY", request_hint(cfg, "demo-q2", "x")[2])
    delete!(ENV, "PAIF_API_KEY")
    delete!(ENV, "PAIF_URL")
    @test occursin("PAIF_URL", request_hint(cfg, "demo-q2", "x")[2])
    with_mock(backend) do srv
        ENV["PAIF_URL"] = "http://127.0.0.1:1"           # nothing listening
        @test request_hint(cfg, "demo-q2", "x") == (:err, "Hint service unreachable.")
    end
end

@testset "data download" begin
    cfg, dir = make_cfg()
    blob = read(joinpath(dir, "ai_feedback_data.bin"), String)
    srv = MockServer.start(; data=blob)
    try
        fresh = mktempdir()
        c = AIFeedbackConfig(fresh; class_key=KEY, data_url=srv.url * "/data")
        @test c.data !== nothing && isfile(joinpath(fresh, "ai_feedback_data.bin"))
    finally
        MockServer.stop(srv)
    end
    # server gone: the cached copy is used
    c2 = AIFeedbackConfig(
        dirname(joinpath(dir, "x")); class_key=KEY, data_url="http://127.0.0.1:1/data"
    )
    @test c2.data !== nothing
    @test c2.data_warning !== nothing &&
        occursin("out of date", c2.data_warning) &&
        occursin("http://127.0.0.1:1/data", c2.data_warning)
end

@testset "notebook checks" begin
    cfg, dir = make_cfg()
    nb = joinpath(dir, "nb.jl")
    write(
        nb,
        """
@ai_hint(cfg, "demo-q1", response_1, ai_on | ai_1)
@ai_hint(cfg, "typo-q2", response_2, ai_on | ai_2)
@ai_hint(cfg, "demo-q1", response_3, ai_on | ai_3)
""",
    )
    @test notebook_hint_ids(nb) == ["demo-q1", "typo-q2", "demo-q1"]
    r = check_notebook(nb, cfg)
    @test r.missing_ids == ["typo-q2"] &&
        r.duplicate_ids == ["demo-q1"] &&
        r.unused_ids == ["demo-code1", "demo-q2", "demo-q3"]
    @test !redirect_stdout(() -> check_setup(cfg; notebooks=[nb]), devnull)
    # a problem is printed even without verbose; the good news is not
    out = mktemp() do path, io
        redirect_stdout(io) do
            check_setup(cfg; notebooks=[nb])
        end
        flush(io)
        read(path, String)
    end
    @test occursin("✗", out) && occursin("typo-q2", out) && !occursin("✓", out)
end

@testset "new_exercises_template" begin
    path = joinpath(mktempdir(), "exercises.json")
    @test new_exercises_template(path) == path
    @test isempty(validate_exercises(path))
    @test_throws ArgumentError new_exercises_template(path)
end

include("features.jl")
include("explain.jl")
include("visibility.jl")
include("grading.jl")
include("review_fixes.jl")
include("live.jl")

if get(ENV, "PLUTOAIFEEDBACK_SKIP_PLUTO", "0") != "1"
    include("pluto_headless.jl")
end
