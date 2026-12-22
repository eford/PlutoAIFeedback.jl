# Review fixes: rubric text in prompts, robust feedback rows, direct Anthropic API, tamper-evident run mode, the Grading submodule,
# the paif-grade script and the driver helpers.

using HTTP: HTTP

# A config built from a modified copy of the example exercises.
function cfg_from(modify; kwargs...)
    ex = deepcopy(EX)
    modify(ex)
    dir = mktempdir()
    src = joinpath(dir, "exercises.json")
    write(src, JSON.json(ex))
    build_data(KEY; src, dst=joinpath(dir, "ai_feedback_data.bin"))
    return AIFeedbackConfig(dir; class_key=KEY, kwargs...), dir
end

# a widget value whose lookups fail
struct ExplodingDict <: AbstractDict{String,Any} end
Base.get(::ExplodingDict, k, d) = error("boom")

user_of(req) = last(req.body["messages"])["content"]

@testset "rubric item texts are sent with every verdict request" begin
    items = P.rubric_items(EX["exercises"]["demo-q1"])
    block = P.rubric_block(items)
    @test startswith(block, "Rubric items") &&
        occursin("1. $(items[1].text)", block) &&
        occursin("3. $(items[3].text)", block)
    @test !occursin("1.0", block) && P.rubric_block(P.RubricItem[]) == ""                       # no points, nothing without a rubric
    cfg, _ = make_cfg()
    with_mock(:anthropic) do srv
        h = request_result(cfg, "demo-q1", "all of it")                                       # two_call: grade, then feedback
        @test h.status === :ok && h.met == [true, true, true]
        grading, feedback = srv.requests
        @test occursin(items[2].text, user_of(grading)) &&
            occursin("exactly 3 booleans", grading.body["system"])
        @test !occursin("Rubric items", user_of(feedback))                                       # the feedback call is not a verdict call
        @test all(r -> r.error === nothing, srv.requests)
    end
    one, _ = cfg_from(ex -> ex["exercises"]["demo-q1"]["mode"] = "one_call")
    with_mock(:anthropic) do srv
        h = request_result(one, "demo-q1", "all of it")
        @test h.status === :ok && h.met == [true, true, true] && length(srv.requests) == 1
        @test occursin("3. $(items[3].text)", user_of(only(srv.requests))) &&
            only(srv.requests).error === nothing
    end
    grading_cfg = grading_config(
        let d = mktempdir(), f = joinpath(d, "exercises.json")
            write(f, JSON.json(EX))
            f
        end,
    )
    with_mock(:anthropic) do srv
        g = grade_input(
            grading_cfg, "demo-q1", GradeInput(:text, "all of it"); model="claude-haiku-5-5"
        )
        @test g.status === :ok && g.met == [true, true, true]
        @test occursin(items[1].text, user_of(srv.requests[1])) &&
            occursin("exactly 3 objects", srv.requests[1].body["system"])
        critique = critique_hint(
            grading_cfg, "demo-q1", "all of it", "a hint", g; model="claude-haiku-5-5"
        )
        @test startswith(critique, "MOCK CRITIQUE") &&
            occursin(items[1].text, user_of(last(srv.requests)))
        @test all(r -> r.error === nothing, srv.requests)
        # the mock rejects a request that asks for N verdicts without listing N items
        bad = Dict(
            "model" => "m",
            "system" => "Return exactly 3 booleans.",
            "max_tokens" => 10,
            "messages" => [
                Dict(
                    "role" => "user",
                    "content" => "Exercise: q\n\n1. only one item\n\n<student_answer>\nx\n</student_answer>",
                ),
            ],
        )
        r = HTTP.post(
            srv.url * "/v1/messages",
            ["x-api-key" => "k", "content-type" => "application/json"],
            JSON.json(bad);
            status_exception=false,
        )
        @test r.status == 400 && occursin("only 1 numbered", String(r.body))
    end
    @test P.PROMPT_HASH == P.prompt_hash() && P.prompt_hash("x") != P.PROMPT_HASH
end

@testset "feedback widget values are coerced and cannot crash a hint cell" begin
    @test [P.coerce_rating(x) for x in (1, -1, 0, 1.0, -1.0)] == [1, -1, 0, 1, -1]
    @test all(
        ==(0),
        P.coerce_rating.([2, -3, 0.5, NaN, Inf, "1", nothing, missing, true, [1], Dict()]),
    )
    cfg, dir = make_cfg()
    h = AIHint(; status=:ok, text="t", model="m")
    for (i, bad) in
        enumerate((2, "banana", NaN, nothing, missing, [1], Dict("a" => 1), true))
        @test !P.record_feedback!(
            cfg, "demo-q2", "k$i", h, "a", Dict("rating" => bad, "comment" => "")
        )     # nothing to record, no throw
    end
    @test P.record_feedback!(
        cfg, "demo-q2", "kf", h, "a", Dict("rating" => 1.0, "comment" => 5)
    )              # a JS number: 1.0
    row = JSON.parse(last(readlines(joinpath(dir, "ai_feedback_ratings.jsonl"))))
    @test row["rating"] === 1 && row["comment"] == ""
    # the wrapper used by the macro never throws, even when reading the value itself fails
    @test P.safe_record_feedback!(cfg, "demo-q2", "kx", h, "a", ExplodingDict()) === false
    @test P.safe_record_feedback!(
        cfg, "demo-q2", "ky", h, "a", Dict("rating" => "x", "comment" => 3)
    ) === false
end

@testset "feedback files with bad rows are repaired or dropped" begin
    dir = mktempdir()
    rows = [
        JSON.json((; format=1, type="ratings")),
        JSON.json((; t=1.0, id="demo-q1", model="m", rating=1, comment="fine", hint="h")),
        JSON.json((; t="soon", id="demo-q1", model="m", rating=5, comment="odd rating")),     # rating repaired to 0, comment kept
        JSON.json((; t=2.0, id="demo-q1", model="m", rating=-1, comment=nothing, hint=7)),  # null comment, number hint
        JSON.json((; id="demo-q2", rating="up", comment=nothing)),                              # nothing left: dropped
        JSON.json((; id=3, rating=1, comment="id is a number")),                                # dropped
        JSON.json((; rating=1)),
        "not json at all",
        JSON.json([1, 2]),
    ]
    write(joinpath(dir, "ai_feedback_ratings.jsonl"), join(rows, "\n") * "\n")
    loaded = ai_ratings_load(dir)
    @test length(loaded) == 3
    @test [r["rating"] for r in loaded] == [1, 0, -1] && [r["comment"] for r in loaded] == ["fine", "odd rating", ""]
    @test all(r -> r["t"] isa Float64 && get(r, "hint", "") isa String, loaded) &&
        loaded[3]["hint"] == "7"
    s = only(ai_ratings_summary(dir; by=(:id,)))
    @test s.up == 1 && s.down == 1 && s.n == 2 && s.comments == ["fine", "odd rating"]
    # the grader's summary also copes with raw rows from other sources
    summary = G.reaction_summary([
        Dict{String,Any}("rating" => nothing, "comment" => nothing),
        Dict{String,Any}("rating" => "x"),
        Dict{String,Any}("rating" => -1, "comment" => "no"),
    ])
    @test summary.down && !summary.up && summary.rating == -1 && summary.comments == ["no"]
    @test [r["comment"] for r in student_reactions(dir)["demo-q1"]] == ["odd rating", "fine", ""]    # oldest first; an unreadable time sorts first
end

@testset "Anthropic direct API and environment names" begin
    e(u) = P.endpoint_url(:anthropic, u)
    @test e("https://api.anthropic.com") == "https://api.anthropic.com/v1/messages"
    @test e("https://api.anthropic.com/") == "https://api.anthropic.com/v1/messages"
    @test e("https://api.anthropic.com/v1") == "https://api.anthropic.com/v1/messages"
    @test e("https://api.anthropic.com/v1/") == "https://api.anthropic.com/v1/messages"
    @test e("https://api.anthropic.com/v1/messages") ==
        "https://api.anthropic.com/v1/messages"
    @test e("https://proxy.example/v1") == "https://proxy.example/v1/messages"
    @test e("https://gw.example") == "https://gw.example/anthropic/v1/messages" &&
        e("https://gw.example/anthropic/v1/messages") ==
          "https://gw.example/anthropic/v1/messages"
    @test P.endpoint_url(:openai, "https://api.openai.com/v1") ==
        "https://api.openai.com/v1/chat/completions"

    cfg, _ = make_cfg()
    @test cfg.anthropic_version == "2023-06-01" &&
        cfg.env_key == "PAIF_API_KEY" &&
        cfg.env_url == "PAIF_URL"
    with_mock(:anthropic) do srv
        request_result(cfg, "demo-q2", "x")
        @test any(
            h -> lowercase(first(h)) == "anthropic-version" && last(h) == "2023-06-01",
            only(srv.requests).headers,
        )
        none, _ = make_cfg(; anthropic_version="")
        request_result(none, "demo-q2", "x")
        @test !any(
            h -> lowercase(first(h)) == "anthropic-version", last(srv.requests).headers
        )
        openai, _ = make_cfg(; backend=:openai)
        request_result(openai, "demo-q2", "x")
        @test !any(
            h -> lowercase(first(h)) == "anthropic-version", last(srv.requests).headers
        )
    end
    # the generic names win; the old ones are still read when they are unset; custom names have no fallback
    @test withenv(
        () -> P.env_value("PAIF_API_KEY"),
        "PAIF_API_KEY" => "new",
        "FOUNDRY_API_KEY" => "old",
    ) == "new"
    @test withenv(
        () -> P.env_value("PAIF_API_KEY"),
        "PAIF_API_KEY" => nothing,
        "FOUNDRY_API_KEY" => "old",
    ) == "old"
    @test withenv(
        () -> P.env_value("PAIF_URL"), "PAIF_URL" => "", "FOUNDRY_URL" => "old-url"
    ) == "old-url"
    @test withenv(
        () -> P.env_value("MY_OWN_KEY"), "MY_OWN_KEY" => nothing, "FOUNDRY_API_KEY" => "old"
    ) == ""
    srv = MockServer.start()
    try
        withenv(
            "PAIF_URL" => nothing,
            "PAIF_API_KEY" => nothing,
            "FOUNDRY_URL" => srv.url,
            "FOUNDRY_API_KEY" => "legacy-key",
        ) do
            @test request_hint(cfg, "demo-q2", "x")[1] === :ok
            @test any(
                h -> lowercase(first(h)) == "x-api-key" && last(h) == "legacy-key",
                last(srv.requests).headers,
            )
        end
        withenv(
            "PAIF_URL" => nothing,
            "PAIF_API_KEY" => nothing,
            "FOUNDRY_URL" => nothing,
            "FOUNDRY_API_KEY" => nothing,
        ) do
            @test occursin("PAIF_URL", request_hint(cfg, "demo-q2", "x")[2])
        end
    finally
        MockServer.stop(srv)
    end
end

@testset "notebook_hint_ids reads both macros by parsing" begin
    nb = write_pluto_notebook(
        joinpath(mktempdir(), "nb.jl"),
        [
            "# @ai_hint(paif_cfg, \"in-a-comment\", r)",
            "@ai_hint(paif_cfg, \"demo-q1\", response_1)",
            "function f(x)\n    x\nend",
            "@ai_code_hint(paif_cfg, \"demo-code1\", f, [(1,)], ai_feedback_on; expected = [1])",
            "@ai_hint(\"demo-q3\", response_3, ai_feedback_on)",
            "#=╠═╡\n@ai_hint(paif_cfg, \"demo-disabled\", r)\n  ╠═╡ =#",
        ],
    )
    @test notebook_hint_ids(nb) == ["demo-q1", "demo-code1", "demo-q3"]
    cfg, _ = make_cfg()
    @test check_notebook(nb, cfg).unused_ids == ["demo-q2"] &&
        isempty(check_notebook(nb, cfg).missing_ids)
end

@testset "unknown classifications are ungraded" begin
    @test P.normalize_classification(" resp_attempt ") == "RESP_ATTEMPT" &&
        P.normalize_classification("resp-gaveup") == "RESP_GAVEUP" &&
        P.normalize_classification("resp gave up") == ""
    @test P.normalize_classification("resp_gaveup") == "RESP_GAVEUP" &&
        P.normalize_classification("RESP_MAYBE") == "" &&
        P.normalize_classification(3) == ""
    @test P.read_grade(
        Dict("classification" => " resp_attempt\n", "met" => [true, false]), 2
    ) == ("RESP_ATTEMPT", [true, false])
    @test P.read_grade(
        Dict("classification" => "resp_question", "met" => [true, true]), 2
    ) == ("RESP_QUESTION", [false, false])
    @test P.read_grade(Dict("classification" => "ATTEMPT!", "met" => [true, true]), 2) ==
        ("", nothing)
    @test P.read_grade(Dict("met" => [true, true]), 2) == ("RESP_ATTEMPT", [true, true])
    ev(c) = G.read_evidence_grade(
        Dict(
            "classification" => c,
            "items" => [Dict("met" => true, "evidence" => "e"), Dict("met" => false)],
        ),
        2,
    )
    @test ev(" Resp_Attempt ") == ("RESP_ATTEMPT", [true, false], ["e", ""]) &&
        ev("resp_other")[2] == [false, false]
    @test ev("bogus") == ("", nothing, String[])
    # an ungraded rubric item raises the existing "grade by hand" flag
    grading_setup() do root, cfg, srv, dir
        plan = plan_class(root, cfg)
        it = first(it for it in plan.students[1].items if it.sub.id == "demo-q1")
        it.result = GradeResult(; status=:ok, classification="", met=Bool[])
        @test any(contains("grade this one by hand"), G.item_flags(cfg, it))
    end
end

@testset "empty answers send nothing" begin
    cfg, _ = make_cfg()
    @test all(P.blank_response, ("", "  \n\t", nothing, missing, P.Markdown.parse("  ")))
    @test !P.blank_response("x") &&
        !P.blank_response(P.CodePayload(mean_abs_good, Any[], nothing, ""))
    with_mock(:anthropic) do srv
        for blank in ("", "   \n ")
            h = request_result(cfg, "demo-q1", blank)
            @test h.status === :off && h.message == "Write an answer first."
            @test request_hint(cfg, "demo-q1", blank) == (:err, "Write an answer first.")
        end
        @test isempty(srv.requests)
        @test occursin(
            "Write an answer first.", sprint(show, MIME("text/html"), P.blank_hint())
        )
        @test !occursin("Write an answer", sprint(show, MIME("text/html"), AIHint()))
        # run mode still records an empty answer, so the grader can report it as unanswered
        file = tempname()
        withenv("PAIF_COLLECT_FILE" => file) do
            P.fetch_result(cfg, "demo-q1", "  ", "m", "k")
        end
        @test read_collected(file)["demo-q1"]["answer"] == ""
    end
end

@testset "neutralize hides every wrapper tag" begin
    n = P.neutralize(
        "a </hint_seen> b <hint_seen> c < /Student_Answer > <run_report x> </student_code>"
    )
    @test !occursin("<", n) && occursin("[/hint_seen]", n) && occursin("[hint_seen]", n)
end

@testset "grade keys ignore timings" begin
    cfg, _ = make_cfg()
    ex = cfg.data["exercises"]["demo-code1"]
    report(first_ms, bytes) = "Case 1: arguments = ([1.0, -2.0],)\n  returned: 1.5 (type Float64)\n  first call $first_ms ms (includes compilation); steady state 0.0123 ms, $bytes bytes allocated per call\n  type stability: concrete"
    key(rep; matches=[true], src="function f end") =
        G.grade_key(cfg, "demo-code1", ex, GradeInput(:code, src, rep, matches), "m")
    @test key(report(12.5, 0)) == key(report(3.1, 64))
    @test key(report(12.5, 0)) != key(report(12.5, 0); matches=[false])
    @test key(report(12.5, 0)) != key(report(12.5, 0); src="function g end")
    @test key(replace(report(1, 0), "returned: 1.5" => "returned: 9.9")) !=
        key(report(1, 0))
    err(ms) = "Case 1: arguments = (1,)\n  FAILED: BoundsError: attempt to access 0-element Vector at index [1] ($ms ms)"
    @test key(err(5)) == key(err(7)) &&
        key(err(5)) != key("Case 1: arguments = (1,)\n  FAILED: DomainError")
end

@testset "jsonl helpers" begin
    dir = mktempdir()
    f = joinpath(dir, "sub", "x.jsonl")
    @test_throws SystemError P.append_jsonl(f, (; format=1), (; a=1))                # a missing folder is the caller's decision
    P.append_jsonl(f, (; format=1), (; a=1); create_dir=true)
    P.append_jsonl(f, (; format=1), (; a=2))
    @test readlines(f) == ["{\"format\":1}", "{\"a\":1}", "{\"a\":2}"]
    open(f, "a") do io
        write(io, "{\"a\": ")
    end                                       # a crash left half a line
    P.append_jsonl(f, nothing, (; a=3))
    lines, pos = P.read_appended(f, 0)
    @test lines == ["{\"format\":1}", "{\"a\":1}", "{\"a\":2}", "{\"a\": ", "{\"a\":3}"] &&
        pos == filesize(f)
    @test P.read_appended(f, pos) == (String[], pos)
    P.append_jsonl(f, nothing, (; a=4))
    @test first(P.read_appended(f, pos)) == ["{\"a\":4}"]
    open(f, "a") do io
        write(io, "partial")
    end                                       # no newline yet: left for next time
    @test first(P.read_appended(f, filesize(f) - 7)) == String[]
    write(f, "{\"short\":1}\n")                                                         # replaced by a shorter file: start over
    @test first(P.read_appended(f, pos)) == ["{\"short\":1}"]
    @test P.read_appended(joinpath(dir, "none"), 5) == (String[], 5)
end

@testset "a config from parsed data needs no key and no file" begin
    dir = mktempdir()
    cfg = AIFeedbackConfig(dir, JSON.parse(JSON.json(EX)); timeout=5)
    @test cfg.data !== nothing &&
        cfg.data_error === nothing &&
        cfg.data_warning === nothing &&
        cfg.timeout == 5
    @test P.exercise_ids(cfg) == ["demo-code1", "demo-q1", "demo-q2", "demo-q3"] &&
        !isfile(joinpath(dir, "ai_feedback_data.bin"))
    with_mock(:anthropic) do srv
        @test request_result(cfg, "demo-q2", "x").status === :ok
    end
    @test_throws ArgumentError AIFeedbackConfig(
        dir, JSON.parse(JSON.json(EX)); backend=:bogus
    )
    g = grading_config(
        let f = joinpath(mktempdir(), "exercises.json")
            write(f, JSON.json(EX))
            f
        end;
        timeout=7,
    )
    @test g.timeout == 7 && g.class_key == "" && !isfile(g.data_file)
end

@testset "the package keeps the student API small; grading lives in a submodule" begin
    exported = Set(names(P))
    for name in (
        :AIFeedbackConfig,
        Symbol("@ai_hint"),
        Symbol("@ai_code_hint"),
        :AIHint,
        :ai_button,
        :ai_second_opinion_button,
        :ai_model_picker,
        :build_data,
        :validate_exercises,
        :check_setup,
        :notebook_hint_ids,
        :ai_ratings_summary,
        :MockServer,
    )
        @test name in exported
    end
    for name in (
        :describe,
        :Submission,
        :GradeCache,
        :write_report,
        :collected_file,
        :find_students,
        :plan_class,
        :grade_class,
        :grading_config,
        :GradeResult,
        :extract_submissions,
        :read_collected,
    )
        @test !(name in exported) && !isdefined(P, name)
        @test name in Set(names(G)) && isdefined(G, name)
    end
    @test G isa Module && parentmodule(G) === P && nameof(G) === :Grading
end

@testset "validate_exercises: models, odd entries, unknown keys" begin
    nomodel = deepcopy(EX)
    delete!(nomodel["defaults"], "model")
    delete!(nomodel["defaults"], "models")
    @test any(contains("no model resolves"), validate_exercises(nomodel))
    nomodel["exercises"] = Dict(
        id => merge(ex, Dict("model" => "m")) for (id, ex) in nomodel["exercises"]
    )
    @test isempty(validate_exercises(nomodel))
    @test P.FALLBACK_MODEL == "claude-haiku-5-5" &&
        default_model(AIFeedbackConfig(mktempdir(), nomodel)) == P.FALLBACK_MODEL
    odd = deepcopy(EX)
    odd["exercises"]["demo-odd"] = "just text"
    odd["exercises"]["demo-odd2"] = nothing
    problems = validate_exercises(odd)
    @test count(contains("must be an object"), problems) == 2
    @test any(
        contains("\"defaults\" must be an object"),
        validate_exercises(merge(deepcopy(EX), Dict("defaults" => "x"))),
    )
    typo = deepcopy(EX)
    typo["exercises"]["demo-q1"]["colour"] = "red"
    typo["defaults"]["max_wrods"] = 3
    typo["extra"] = 1
    problems = @test_logs (:warn, r"top level: unknown key \"extra\"") (
        :warn, r"defaults: unknown key \"max_wrods\""
    ) (:warn, r"exercise demo-q1: unknown key \"colour\"") match_mode = :any validate_exercises(
        typo
    )
    @test isempty(problems)                                                                 # a warning, not a problem
    @test_logs validate_exercises(EX)                                                       # the example is clean
end

@testset "unreadable replies are not reported as unreachable" begin
    cfg, _ = make_cfg()
    with_mock(:anthropic) do srv
        for word in ("garbage", "wrongshape")
            status, msg = request_hint(cfg, "demo-q2", "$word answer")
            @test status === :err &&
                occursin("not in the expected", msg) &&
                !occursin("unreachable", msg)
        end
    end
    openai, _ = make_cfg(; backend=:openai)
    with_mock(:openai) do srv
        @test occursin("chat completions", request_hint(openai, "demo-q2", "garbage")[2])
    end
    with_mock(:anthropic) do srv
        ENV["PAIF_URL"] = "http://127.0.0.1:1"
        @test request_hint(cfg, "demo-q2", "x") == (:err, "Hint service unreachable.")
    end
    @test [P.retry_tokens(m) for m in (500, 1500, 4000, 5000, 9000)] == [2000, 4000, 8000, 10000, 16000] &&
        P.retry_tokens(16000) === nothing
    with_mock(:anthropic) do srv
        small = cfg_from(ex -> ex["exercises"]["demo-q2"]["max_tokens"] = 400)[1]
        @test request_result(small, "demo-q2", "empty reply").status === :ok
        lim(req) = req.body["max_tokens"]
        @test lim(srv.requests[1]) == 400 && lim(srv.requests[2]) == 1600
    end
end

@testset "stale data and the one-thread note in check_setup" begin
    cfg, dir = make_cfg()
    stale = AIFeedbackConfig(dir; class_key=KEY, data_url="http://127.0.0.1:1/data")        # nothing listening: local copy used
    out = mktemp() do path, io
        redirect_stdout(io) do
            check_setup(stale; verbose=true)
        end
        flush(io)
        read(path, String)
    end
    @test occursin("! Could not download the hint data", out) &&
        occursin("may be out of date", out)
    @test cfg.data_warning === nothing
    fresh = mktemp() do path, io
        redirect_stdout(io) do
            check_setup(cfg; verbose=true)
        end
        flush(io)
        read(path, String)
    end
    @test !occursin("Could not download", fresh)
end

@testset "reports: pages of students whose names sanitize alike, repeated exercise ids" begin
    grading_setup() do root, cfg, srv, dir
        for who in ("zed a", "zed_a")
            write_pluto_notebook(
                joinpath(root, who, "x.jl"),
                ["response = \"none of it\"", "@ai_hint(\"demo-q3\", response, true)"],
            )
        end
        write_pluto_notebook(
            joinpath(root, "eve", "one.jl"),
            ["response = \"all\"", "@ai_hint(\"demo-q3\", response, true)"],
        )
        write_pluto_notebook(
            joinpath(root, "eve", "two.jl"),
            ["response = \"none\"", "@ai_hint(\"demo-q3\", response, true)"],
        )
        plan = grade_class(plan_class(root, cfg); yes=true)
        files = G.student_files(plan)
        @test files["zed a"] != files["zed_a"] &&
            length(unique(values(files))) == length(plan.students)
        eve = only(s for s in plan.students if s.student == "eve")
        anchors = G.item_anchors(eve)
        @test length(anchors) == 2 &&
            length(unique(anchors)) == 2 &&
            anchors[1] == "item-demo-q3" &&
            anchors[2] == "item-demo-q3-2"
        out = joinpath(dir, "report")
        written = write_report(plan, out)
        @test files["zed a"] in written &&
            files["zed_a"] in written &&
            length(unique(written)) == length(written)
        @test occursin("id=\"item-demo-q3-2\"", read(joinpath(out, files["eve"]), String))
        index = read(joinpath(out, "index.html"), String)
        @test occursin(files["zed a"], index) && occursin(files["zed_a"], index)
    end
end

# --- run mode: tamper evidence ---------------------------------------------------------------------
@testset "run-mode records are signed and checked" begin
    cfg, _ = make_cfg()
    file = tempname()
    payload = P.make_code_payload(
        mean_abs_good, [([1.0, -2.0],), ([-4.0],)], [1.5, 9.0], "function mean_abs_good end"
    )
    withenv("PAIF_COLLECT_FILE" => file, "PAIF_COLLECT_NONCE" => "nonce-1") do
        P.fetch_result(cfg, "demo-q1", "my answer", "m", "k1")
        P.fetch_result(cfg, "demo-code1", payload, "m", "k2")
    end
    recs = read_collected(file; nonce="nonce-1")
    @test all(r -> length(r["sig"]) == 64, values(recs)) &&
        recs["demo-q1"]["answer"] == "my answer"
    @test P.record_signature("nonce-1", recs["demo-q1"]) == recs["demo-q1"]["sig"] &&
        P.record_signature("", recs["demo-q1"]) == ""
    @test P.record_signature("nonce-2", recs["demo-q1"]) != recs["demo-q1"]["sig"]
    problems(f; kw...) = last(G.load_collected(f; kw...))
    @test isempty(problems(file; nonce="nonce-1"))
    @test occursin("does not match", join(problems(file; nonce="nonce-2")["demo-q1"]))
    @test occursin("no integrity data", join(problems(file)["demo-q1"]))                       # no nonce known: the sidecar is missing
    write(
        P.Grading.collected_meta_file(file),
        JSON.json((; nonce="nonce-1", collected_at=1.7e9, status="ok")),
    )
    @test isempty(problems(file)) && G.collected_at(file) == 1.7e9                               # the driver's sidecar supplies nonce and date
    write(P.Grading.collected_meta_file(file), "not json")
    @test G.collected_meta(file) === nothing && G.collected_at(file) == mtime(file)

    # edited content, missing signature, duplicated ids, matches that contradict the report
    write(
        P.Grading.collected_meta_file(file),
        JSON.json((; nonce="nonce-1", collected_at=time())),
    )
    lines = readlines(file)
    edited = replace(lines[1], "my answer" => "a much better answer")
    write(file, join([edited, lines[2]], "\n") * "\n")
    @test occursin("does not match", join(problems(file)["demo-q1"])) &&
        !haskey(problems(file), "demo-code1")
    nosig = JSON.json(Dict(k => v for (k, v) in JSON.parse(lines[1]) if k != "sig"))
    write(file, nosig * "\n")
    @test occursin("no signature", join(problems(file)["demo-q1"]))
    write(file, lines[1] * "\n" * lines[1] * "\n")
    @test occursin("recorded 2 times", join(problems(file)["demo-q1"]))
    forged = JSON.parse(lines[2])
    forged["case_matches"] = [true, true]
    forged["sig"] = P.record_signature("nonce-1", forged)                                       # even a valid signature cannot hide the contradiction
    write(file, JSON.json(forged) * "\n")
    @test occursin(
        "disagree with the recorded run report", join(problems(file)["demo-code1"])
    )
    @test G.matches_consistent(
        "Case 1: x\n  matches the instructor's expected value: yes\nCase 2: y\n  matches the instructor's expected value: NO",
        [true, false],
    )
    @test !G.matches_consistent(
        "Case 1: x\n  matches the instructor's expected value: NO", [true]
    )
    @test G.matches_consistent("Case 1: x\n  FAILED: boom", [false]) &&
        !G.matches_consistent("Case 1: x\n  FAILED: boom", [true])
    @test G.matches_consistent("no cases at all", Bool[])
end

@testset "unverified run-mode records are flagged in the plan; old collected data is ignored unless asked for" begin
    grading_setup() do root, cfg, srv, dir
        collected = mktempdir()
        f = collected_file(collected, "bob", "ex1.jl")
        mkpath(dirname(f))
        rec = (; id="demo-q1", kind="text", answer="all of it")
        write(f, JSON.json(merge(rec, (; sig=P.record_signature("n", rec)))) * "\n")
        bob(plan) = Dict(it.sub.id => it for it in plan.students[2].items)
        # signed with the driver's nonce: trusted; unsigned or wrong-nonce: flagged
        write(G.collected_meta_file(f), JSON.json((; nonce="n", collected_at=time())))
        @test isempty(bob(plan_class(root, cfg; collected_dir=collected))["demo-q1"].flags)
        write(G.collected_meta_file(f), JSON.json((; nonce="other", collected_at=time())))
        flagged = bob(
            grade_class(plan_class(root, cfg; collected_dir=collected); yes=true)
        )["demo-q1"]
        @test any(contains("possibly tampered"), flagged.flags) &&
            any(contains("advisory"), flagged.flags) &&
            flagged.sub.warnings != String[]
        @test flagged.result.status === :ok                                                     # still graded; the instructor decides
        rm(G.collected_meta_file(f))
        @test any(
            contains("possibly tampered"),
            bob(plan_class(root, cfg; collected_dir=collected))["demo-q1"].flags,
        )
    end
end

# --- bin/paif-grade.jl ---------------------------------------------------------------------------------
@testset "paif-grade: argument parsing and the plan / grade / report flow" begin
    cli = Module(:PaifGradeScript)
    Base.include(cli, joinpath(pkgdir(P), "bin", "paif-grade.jl"))
    positional, o = cli.parse_args([
        "plan",
        "dir",
        "--exercises",
        "e.json",
        "--include",
        "a/*.jl",
        "--include",
        "b.jl",
        "--exclude",
        "c.jl",
        "--critique",
        "--timeout",
        "5",
        "--use-collected",
    ])
    @test positional == ["plan", "dir"] &&
        o["exercises"] == "e.json" &&
        o["include"] == ["a/*.jl", "b.jl"] &&
        o["exclude"] == ["c.jl"]
    @test o["critique"] === true &&
        o["timeout"] == "5" &&
        o["use-collected"] === true &&
        !haskey(o, "yes")
    @test_throws ArgumentError cli.parse_args(["plan", "dir", "--exercises"])
    @test_throws ArgumentError cli.parse_args(["plan", "dir", "--bogus", "1"])

    run_cli(args) = mktemp() do path, io
        code = redirect_stdout(io) do
            redirect_stderr(devnull) do
                cli.main(args)
            end
        end
        flush(io)
        (code, read(path, String))
    end
    @test run_cli(String[])[1] == 2 &&
        run_cli(["--help"])[1] == 0 &&
        run_cli(["plan"])[1] == 2
    @test run_cli(["nonsense", "dir"]) == (2, "unknown command nonsense\n")
    @test occursin("--exercises", run_cli(["plan", "dir"])[2]) &&
        run_cli(["plan", "dir", "--bogus", "x"])[1] == 2

    grading_setup() do root, cfg, srv, dir
        src = joinpath(dir, "exercises.json")
        out = joinpath(dir, "out")
        before = fingerprint(root)
        code, text = run_cli(["plan", root, "--exercises", src, "--out", out])
        @test code == 0 &&
            occursin("Grading plan for", text) &&
            occursin("nothing has been sent", text) &&
            isempty(srv.requests)
        code, text = run_cli(["grade", root, "--exercises", src, "--out", out])                       # no --yes: a plan only
        @test code == 0 &&
            occursin("Nothing was sent. Add --yes to grade.", text) &&
            isempty(srv.requests) &&
            !isdir(out)
        code, text = run_cli(["report", root, "--exercises", src, "--out", out])                      # nothing cached yet: no calls, all "not in the cache"
        @test code == 0 && isempty(srv.requests) && isfile(joinpath(out, "index.html"))
        code, text = run_cli([
            "grade", root, "--exercises", src, "--yes", "--out", out, "--timeout", "30"
        ])
        @test code == 0 && occursin("Wrote 6 files", text) && !isempty(srv.requests)
        n = length(srv.requests)
        @test all(r -> r.error === nothing, srv.requests) &&
            isfile(joinpath(out, "grading_cache.jsonl"))
        scores = read(joinpath(out, "scores_by_student.csv"), String)
        @test occursin("alice,4,5,", scores)
        rm(joinpath(out, "index.html"))
        code, text = run_cli(["report", root, "--exercises", src, "--out", out])                      # rebuilt from the cache alone
        @test code == 0 && length(srv.requests) == n && isfile(joinpath(out, "index.html"))
        @test read(joinpath(out, "scores_by_student.csv"), String) == scores
        @test fingerprint(root) == before                                                             # the clones were never touched

        # old run-mode data is merged only with --use-collected (or --run), and its date is printed
        collected = joinpath(out, "collected")
        f = collected_file(collected, "bob", "ex1.jl")
        mkpath(dirname(f))
        write(f, JSON.json((; id="demo-q1", kind="text", answer="all of it")) * "\n")
        write(G.collected_meta_file(f), JSON.json((; nonce="n", collected_at=1.7e9)))
        _, plain = run_cli(["plan", root, "--exercises", src, "--out", out])
        @test !occursin("run-mode data", plain) &&
            occursin("demo-q1: skipped. The answer is computed", plain)
        _, merged = run_cli([
            "plan", root, "--exercises", src, "--out", out, "--use-collected"
        ])
        @test occursin("run-mode data: 1 notebook, collected 20", merged) &&
            occursin("demo-q1 [rubric] 2 calls", merged)
        _, run_flag = run_cli(["plan", root, "--exercises", src, "--out", out, "--run"])
        @test occursin("run-mode data: 1 notebook", run_flag) &&
            occursin("would be executed", run_flag)
        _, none = run_cli([
            "plan",
            root,
            "--exercises",
            src,
            "--out",
            joinpath(dir, "empty-out"),
            "--use-collected",
        ])
        @test occursin("run-mode data: none found", none)
        @test run_cli([
            "grade",
            root,
            "--exercises",
            src,
            "--yes",
            "--run",
            "--out",
            joinpath(dir, "o3"),
        ])[1] == 2   # --run needs --pat-env
    end
end

# --- bin/collect_helpers.jl (the driver's pure helpers) ----------------------------------------------
@testset "run-mode driver helpers" begin
    H = Module(:DriverHelpers)
    Base.include(H, joinpath(pkgdir(P), "bin", "collect_helpers.jl"))
    saved = Dict(ENV)                                       # scrubbing deletes unrelated variables: restore everything
    try
        ENV["MY_API_KEY"] = "k"
        ENV["GITHUB_TOKEN"] = "t"
        ENV["PAIF_URL"] = "u"
        ENV["FOUNDRY_URL"] = "u"
        ENV["ANTHROPIC_BASE"] = "u"
        ENV["SSH_AUTH_SOCK"] = "s"
        ENV["PAIF_COLLECT_NONCE"] = "n"
        ENV["HARMLESS_SETTING"] = "keep"
        H.scrub_environment!()
        for name in (
            "MY_API_KEY",
            "GITHUB_TOKEN",
            "PAIF_URL",
            "FOUNDRY_URL",
            "ANTHROPIC_BASE",
            "SSH_AUTH_SOCK",
            "PAIF_COLLECT_NONCE",
        )
            @test !haskey(ENV, name)
        end
        @test ENV["HARMLESS_SETTING"] == "keep" && haskey(ENV, "PATH")
    finally
        for k in collect(keys(ENV))
            haskey(saved, k) || delete!(ENV, k)
        end
        for (k, v) in saved
            ENV[k] = v
        end
    end
    @test occursin(r"^[0-9a-f]{32}$", H.new_nonce()) && H.new_nonce() != H.new_nonce()

    src = mktempdir()
    mkpath(joinpath(src, ".git"))
    mkpath(joinpath(src, "sub"))
    write(joinpath(src, ".git", "config"), "x")
    write(joinpath(src, "a.jl"), "a")
    write(joinpath(src, "sub", "b.jl"), "b")
    dst = joinpath(mktempdir(), "copy")
    H.copy_without_git(src, dst)
    @test isfile(joinpath(dst, "a.jl")) &&
        isfile(joinpath(dst, "sub", "b.jl")) &&
        !ispath(joinpath(dst, ".git"))

    quiet = tempname()
    write(quiet, "one submission\n")
    @test H.wait_until_settled(quiet, 5; poll=0.01, quiet=3) === :ok                      # stopped growing
    @test H.wait_until_settled(tempname(), 5; poll=0.01, idle=3) === :ok                  # nothing was ever written
    growing = tempname()
    write(growing, "x\n")
    writer = @async for _ in 1:200
        open(io -> write(io, "more\n"), growing, "a")
        sleep(0.01)
    end
    @test H.wait_until_settled(growing, 0.3; poll=0.02, quiet=20) === :timeout            # still growing when time ran out
    wait(writer)
end
