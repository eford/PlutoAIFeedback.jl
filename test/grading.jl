# Grading: static extraction, planning, grading against the mock server, caching, flags, reports.

function write_pluto_notebook(path, codes)
    ids = ["11111111-1111-1111-1111-" * lpad(string(i), 12, '0') for i in eachindex(codes)]
    mkpath(dirname(path))
    open(path, "w") do io
        println(
            io,
            "### A Pluto.jl notebook ###\n# v0.20.0\n\nusing Markdown\nusing InteractiveUtils\n",
        )
        for (id, c) in zip(ids, codes)
            println(io, "# ╔═╡ ", id, "\n", c, "\n")
        end
        println(io, "# ╔═╡ Cell order:")
        for id in ids
            println(io, "# ╠═", id)
        end
    end
    return path
end

function fingerprint(dir)
    h = UInt8[]
    for (root, _, files) in walkdir(dir), f in sort(files)
        append!(h, P.sha256(read(joinpath(root, f))))
    end
    return bytes2hex(P.sha256(h))
end

function make_class()
    root = mktempdir()
    alice = joinpath(root, "alice")
    write_pluto_notebook(
        joinpath(alice, "lab.jl"),
        [
            "using PlutoAIFeedback",
            "paif_cfg = AIFeedbackConfig(@__DIR__; class_key = \"the-class-key\")",
            "response_1 = md\"\"\"all of it: cancelling and squares\"\"\"",
            "fb_1 = @ai_hint(paif_cfg, \"demo-q1\", response_1, ai_feedback_on | ai_1; model = ai_model)",
            "response_2 = md\"\"\"It halves.\"\"\"",
            "@ai_hint(paif_cfg, \"demo-q3\", response_2)",
            "function mean_abs(x)\n    s = 0\n    for v in x\n        s += abs(v)\n    end\n    return s / length(x)\nend",
            "@ai_code_hint(paif_cfg, \"demo-code1\", mean_abs, [([1.0, -2.0],)], ai_feedback_on; expected = [1.5])",
            "response_3 = \"A plain answer.\"",
            "@ai_hint(paif_cfg, \"demo-q2\", response_3)",
            "#=╠═╡\nresponse_dis = md\"\"\"disabled\"\"\"\n@ai_hint(paif_cfg, \"demo-q2\", response_dis)\n  ╠═╡ =#",
        ],
    )
    # her feedback: thumbs down on the plain exercise (no rubric), thumbs down on q1 (which will earn full marks), thumbs up on q3
    open(joinpath(alice, "ai_feedback_ratings.jsonl"), "w") do io
        println(io, JSON.json((; format=1, type="ratings")))
        println(
            io,
            JSON.json((;
                t=1.0,
                id="demo-q2",
                model="claude-haiku-5-5",
                k="k2",
                rating=-1,
                comment="not helpful",
                hint="Think about the plot.",
                classification="",
                prompt_hash="oldprompt",
                data_version="1",
            )),
        )
        println(
            io,
            JSON.json((;
                t=2.0,
                id="demo-q1",
                model="claude-haiku-5-5",
                k="k1",
                rating=-1,
                comment="",
                hint="Your answer is incomplete: still missing the second idea.",
                classification="RESP_ATTEMPT",
                data_version="1",
            )),
        )
        return println(
            io,
            JSON.json((;
                t=3.0,
                id="demo-q3",
                model="claude-haiku-5-5",
                k="k3",
                rating=1,
                comment="",
                hint="Good.",
                classification="RESP_ATTEMPT",
                data_version="1",
            )),
        )
    end
    # her copy of the exercise data is an older version
    old = deepcopy(EX)
    old["version"] = "0"
    write(joinpath(alice, "exercises.json"), JSON.json(old))
    P.build_data(
        "the-class-key";
        src=joinpath(alice, "exercises.json"),
        dst=joinpath(alice, "ai_feedback_data.bin"),
    )
    rm(joinpath(alice, "exercises.json"))
    # bob: the older pasted-in macro form, a computed answer, an unanswered one, and an exported feedback text
    bob = joinpath(root, "bob")
    write_pluto_notebook(
        joinpath(bob, "ex1.jl"),
        [
            "response_1b = string(\"a\", \"b\")",
            "@ai_hint(\"demo-q1\", response_1b, ai_feedback_on | ai_1)",
            "response_2b = missing",
            "@ai_hint(\"demo-q3\", response_2b, ai_feedback_on | ai_2)",
            "response_3b = md\"\"\"none of it\"\"\"",
            "@ai_hint(\"demo-q2\", response_3b, ai_feedback_on | ai_3)",
        ],
    )
    write(
        joinpath(bob, "my_feedback.txt"),
        join(
            [
                JSON.json((; format=1, type="ratings")),
                JSON.json((;
                    t=5.0,
                    id="demo-q2",
                    model="claude-sonnet-5-5",
                    k="kb",
                    rating=-1,
                    comment="wrong",
                    hint="Try again.",
                    classification="",
                    answer="something else",
                )),
            ],
            "\n",
        ),
    )
    mkpath(joinpath(root, "carol", ".git"))
    mkpath(joinpath(root, ".hidden"))
    return root
end

@testset "static extraction handles both macro forms and never evaluates anything" begin
    root = make_class()
    subs = extract_submissions(joinpath(root, "alice", "lab.jl"))
    @test [s.id for s in subs] == ["demo-q1", "demo-q3", "demo-code1", "demo-q2"]          # the disabled cell is ignored
    @test all(s.student == "alice" for s in subs)
    q1, q3, code, q2 = subs
    @test q1.kind === :text &&
        q1.status === :ok &&
        q1.answer == "all of it: cancelling and squares"
    @test q2.answer == "A plain answer."
    @test code.kind === :code &&
        code.status === :ok &&
        startswith(code.answer, "function mean_abs(x)") &&
        endswith(code.answer, "end")
    @test occursin("1.0, -2.0", code.cases) && occursin("1.5", code.expected)
    old = extract_submissions(joinpath(root, "bob", "ex1.jl"))                              # old form: the id is the first string argument
    @test [s.id for s in old] == ["demo-q1", "demo-q3", "demo-q2"]
    @test old[1].status === :needs_run &&
        old[2].status === :unanswered &&
        old[3].status === :ok &&
        old[3].answer == "none of it"
    # fixtures are real Pluto files
    @test G.notebook_cells(joinpath(root, "alice", "lab.jl"))[1] ==
        ("11111111-1111-1111-1111-000000000001" => "using PlutoAIFeedback")
    # the repository's own demo notebook (written by Pluto) is understood as well
    demo = extract_submissions(
        joinpath(pkgdir(P), "notebooks", "demo_student.jl"); student="demo"
    )
    @test Set(s.id for s in demo) == Set(["demo-q1", "demo-q2", "demo-code1"]) &&
        all(s.status === :ok for s in demo)
    # discovery
    @test [first(p) for p in find_students(root)] == ["alice", "bob", "carol"]               # hidden folders are not students
    @test find_notebooks(joinpath(root, "alice")) == [joinpath(root, "alice", "lab.jl")]
    @test isempty(find_notebooks(joinpath(root, "alice"); exclude=["lab.jl"])) &&
        isempty(find_notebooks(joinpath(root, "alice"); include=["other/*.jl"]))
    @test first(only(find_students(joinpath(root, "alice")))) == "alice"                      # one repository = one student
end

@testset "the students' own feedback is joined and de-duplicated" begin
    root = make_class()
    r = student_reactions(joinpath(root, "alice"))
    @test Set(keys(r)) == Set(["demo-q1", "demo-q2", "demo-q3"])
    s = G.reaction_summary(r["demo-q2"])
    @test s.down &&
        s.rating == -1 &&
        s.comments == ["not helpful"] &&
        s.latest["hint"] == "Think about the plot."
    b = student_reactions(joinpath(root, "bob"))                                               # an exported text file is found by its name
    @test b["demo-q2"][1]["answer"] == "something else"
    # the same entries in a ratings file and in pasted export text count once
    copy_of = joinpath(root, "alice", "pasted_feedback.txt")
    cp(joinpath(root, "alice", "ai_feedback_ratings.jsonl"), copy_of)
    @test length(student_reactions(joinpath(root, "alice"))["demo-q2"]) == 1
    @test G.reaction_summary(Dict{String,Any}[]) === nothing
end

function grading_setup(f; kwargs...)
    root = make_class()
    dir = mktempdir()
    src = joinpath(dir, "exercises.json")
    write(src, JSON.json(EX))
    with_mock(:anthropic) do srv
        cfg = grading_config(src; kwargs...)
        return f(root, cfg, srv, dir)
    end
end

@testset "planning sends nothing and says what would happen" begin
    grading_setup() do root, cfg, srv, dir
        before = fingerprint(root)
        plan = plan_class(root, cfg; critique=true)
        @test isempty(srv.requests)
        @test plan.model == "claude-haiku-5-5" &&
            grading_model(cfg; override="other") == "other"
        a, b, c = plan.students
        by(s) = Dict(it.sub.id => it for it in s.items)
        ai, bi = by(a), by(b)
        @test ai["demo-q1"].reasons == ["rubric", "thumbs-down"] && ai["demo-q1"].calls == 3          # grade + feedback + critique
        @test ai["demo-q3"].reasons == ["rubric"] && ai["demo-q3"].calls == 2
        @test ai["demo-code1"].reasons == ["code"] && ai["demo-code1"].calls == 1
        @test ai["demo-q2"].reasons == ["thumbs-down"] && ai["demo-q2"].calls == 2                    # simple hint + critique
        @test bi["demo-q1"].calls == 0 && occursin("run mode", bi["demo-q1"].skip)
        @test bi["demo-q3"].calls == 0 && occursin("missing or empty", bi["demo-q3"].skip)
        @test bi["demo-q2"].reasons == ["thumbs-down"]
        @test any(contains("version 0"), a.notes) && any(contains("No notebooks"), c.notes)          # alice's data is an old version
        @test G.total_calls(plan) == 3 + 2 + 1 + 2 + 2
        text = describe(plan)
        @test occursin("nothing has been sent", text) &&
            occursin("demo-q1 [rubric, thumbs-down] 3 calls", text) &&
            occursin("skipped", text)
        @test_throws ArgumentError grade_class(plan)                                                   # no yes, no calls
        @test isempty(srv.requests) && fingerprint(root) == before
    end
end

@testset "grading with per-item evidence, caching, flags, critique and reports" begin
    grading_setup() do root, cfg, srv, dir
        before = fingerprint(root)
        out = joinpath(dir, "out")
        plan = grade_class(
            plan_class(root, cfg; critique=true);
            yes=true,
            cache_file=joinpath(out, "grading_cache.jsonl"),
        )
        @test length(srv.requests) == G.total_calls(plan) == 10
        a, b, c = plan.students
        by(s) = Dict(it.sub.id => it for it in s.items)
        ai = by(a)
        g1 = ai["demo-q1"].result                       # "all of it ..." meets every item
        @test g1.status === :ok &&
            g1.score == 3 &&
            g1.max == 3 &&
            g1.met == [true, true, true] &&
            length(g1.evidence) == 3 &&
            all(!isempty, g1.evidence)
        @test startswith(g1.feedback, "MOCK HINT") && !g1.cached
        g3 = ai["demo-q3"].result                       # "It halves." meets only the first item in the mock
        @test g3.score == 1 && g3.max == 2 && g3.met == [true, false]
        @test ai["demo-q2"].result.score === nothing &&
            startswith(ai["demo-q2"].result.feedback, "MOCK HINT")       # no rubric: a hint, no score
        code = ai["demo-code1"].result
        @test code.status === :ok && code.score === nothing && code.kind === :code
        @test any(
            r -> occursin(
                "not run: this is a review of the source only",
                last(r.body["messages"])["content"],
            ),
            srv.requests,
        )
        # flags and critique
        @test any(
            contains("thumbs down but the answer earned full marks"), ai["demo-q1"].flags
        )
        @test any(contains("talks about gaps"), ai["demo-q1"].flags)
        @test ai["demo-q1"].critique == "MOCK CRITIQUE: the hint was fine."
        @test any(contains("thumbs up but the score is low (1/2)"), ai["demo-q3"].flags)
        @test any(contains("left a comment"), ai["demo-q2"].flags) &&
            any(contains("different prompt hash"), ai["demo-q2"].flags)
        @test any(contains("answer has changed"), by(b)["demo-q2"].flags)                                  # bob shared a different answer when rating
        # the student's answer text, and only that, went to the model: never the student's name or folder
        @test !any(
            r -> occursin("alice", JSON.json(r.body)) || occursin("bob", JSON.json(r.body)),
            srv.requests,
        )
        # re-running costs nothing: the grading cache answers
        n = length(srv.requests)
        again = grade_class(
            plan_class(root, cfg; critique=false);
            yes=true,
            cache_file=joinpath(out, "grading_cache.jsonl"),
        )
        graded_again = [it for st in again.students for it in st.items if it.calls > 0]
        @test length(srv.requests) == n &&
            length(graded_again) == 5 &&
            all(it.result.cached for it in graded_again)
        @test again.students[1].items[1].result.score == 3
        # a different answer is a different cache entry
        k1 = G.grade_key(
            cfg,
            "demo-q1",
            cfg.data["exercises"]["demo-q1"],
            GradeInput(:text, "answer one"),
            "m",
        )
        k2 = G.grade_key(
            cfg,
            "demo-q1",
            cfg.data["exercises"]["demo-q1"],
            GradeInput(:text, "answer two"),
            "m",
        )
        @test k1 != k2 &&
            k1 == G.grade_key(
            cfg,
            "demo-q1",
            cfg.data["exercises"]["demo-q1"],
            GradeInput(:text, "answer one"),
            "m",
        )

        # run mode hands the grader real results: expected-value matches become the score of a code exercise without a rubric
        n2 = length(srv.requests)
        run = grade_input(
            cfg,
            "demo-code1",
            GradeInput(
                :code,
                "function mean_abs(x) end",
                "Case 1: returned 1.5\nCase 2: FAILED BoundsError",
                [true, false],
            );
            model="claude-haiku-5-5",
        )
        @test run.score == 1 && run.max == 2 && run.case_matches == [true, false]
        @test length(srv.requests) == n2 + 1 && occursin(
            "Case 2: FAILED BoundsError",
            last(last(srv.requests).body["messages"])["content"],
        )

        # reports
        files = write_report(plan, out)
        @test Set(files) == Set([
            "index.html",
            "student-alice.html",
            "student-bob.html",
            "student-carol.html",
            "scores_long.csv",
            "scores_by_student.csv",
        ])
        index = read(joinpath(out, "index.html"), String)
        @test startswith(index, "<!doctype html>") &&
            occursin("<html lang=\"en\">", index) &&
            occursin("<title>Grading report</title>", index)
        @test occursin("<th scope=\"col\">Student</th>", index) &&
            occursin(
                "<th scope=\"row\"><a href=\"student-alice.html\">alice</a></th>", index
            ) &&
            occursin("Items to look at", index)
        page = read(joinpath(out, "student-alice.html"), String)
        @test occursin("<h1>alice</h1>", page) &&
            occursin("Rubric verdicts", page) &&
            occursin("<th scope=\"row\">1. ", page) &&
            occursin("The student's view", page) &&
            occursin("AI feedback now", page)
        @test occursin("Thumbs down", page) &&
            occursin("Look at this", page) &&
            !occursin("<script", page) &&
            count("<main>", page) == 1
        @test !occursin(cfg.data["exercises"]["demo-q1"]["reference"], index)                              # not on the index page
        long = split(read(joinpath(out, "scores_long.csv"), String), "\n"; keepempty=false)
        @test long[1] ==
            "student,notebook,exercise,kind,status,score,max,items_met,classification,student_rating,flags,note"
        @test any(
            l -> startswith(
                l, "alice,lab.jl,demo-q1,text,graded,3,3,1|1|1,RESP_ATTEMPT,-1,"
            ),
            long,
        )
        @test any(l -> startswith(l, "bob,ex1.jl,demo-q1,text,skipped,"), long)
        by_student = read(joinpath(out, "scores_by_student.csv"), String)
        @test occursin("alice,4,5,", by_student) && occursin("carol,0,0,", by_student)
        @test fingerprint(root) == before                                                                 # the clones were never modified
    end
end

@testset "reports escape student text and sanitize file names" begin
    grading_setup() do root, cfg, srv, dir
        write_pluto_notebook(
            joinpath(root, "dave <b>", "x.jl"),
            [
                "response = md\"\"\"<script>alert(1)</script> all\"\"\"",
                "@ai_hint(\"demo-q1\", response, true)",
            ],
        )
        plan = grade_class(plan_class(root, cfg); yes=true)
        files = write_report(plan, joinpath(dir, "out2"))
        @test "student-dave__b_.html" in files
        html = read(joinpath(dir, "out2", "student-dave__b_.html"), String)
        @test !occursin("<script>alert", html) &&
              occursin("&lt;script&gt;alert&#40;1&#41;", html) ||
            occursin("&lt;script&gt;alert(1)", html)
        @test occursin("dave &lt;b&gt;", html)
    end
end

@testset "collect mode writes submissions instead of calling a model" begin
    grading_setup() do root, cfg, srv, dir
        file = tempname()
        withenv("PAIF_COLLECT_FILE" => file) do
            @test P.collecting()
            hint_cfg, _ = make_cfg()
            h = P.fetch_result(hint_cfg, "demo-q1", "  collected answer  ", "m", "k")                   # as the macro would call it
            @test h.status === :ok && h.model == "collect" && isempty(srv.requests)
            payload = P.make_code_payload(
                mean_abs_good,
                [([1.0, -2.0],), ([-4.0],)],
                [1.5, 9.0],
                "function mean_abs_good end",
            )
            P.fetch_result(hint_cfg, "demo-code1", payload, "m", "kc")
            @test isempty(srv.requests) && !isfile(hint_cfg.cache_file)                                  # no model call, nothing cached
        end
        @test !P.collecting()
        got = read_collected(file)
        @test got["demo-q1"]["kind"] == "text" &&
            got["demo-q1"]["answer"] == "collected answer"
        c = got["demo-code1"]
        @test c["kind"] == "code" &&
            c["case_matches"] == [true, false] &&
            occursin("returned: 1.5", c["run_report"]) &&
            occursin("matches the instructor's expected value: NO", c["run_report"])
        # run mode fills in answers the static reader could not see, and the run results of code exercises
        collected = mktempdir()
        mkpath(dirname(collected_file(collected, "bob", "ex1.jl")))
        write(
            collected_file(collected, "bob", "ex1.jl"),
            JSON.json((; id="demo-q1", kind="text", answer="all of it")) * "\n",
        )
        plan = plan_class(root, cfg; collected_dir=collected)
        bob = Dict(it.sub.id => it for it in plan.students[2].items)
        @test bob["demo-q1"].sub.status === :ok &&
            bob["demo-q1"].sub.answer == "all of it" &&
            bob["demo-q1"].calls == 2
        @test collected_file("c", "bob", "sub/ex1.jl") ==
            joinpath("c", "bob", "sub__ex1.jl.jsonl")
        mkpath(joinpath(collected, "alice"))
        write(
            collected_file(collected, "alice", "lab.jl"),
            JSON.json((;
                id="demo-code1",
                kind="code",
                answer="src",
                run_report="Case 1: returned 1.5",
                case_matches=[true],
            )) * "\n",
        )
        plan2 = grade_class(plan_class(root, cfg; collected_dir=collected); yes=true)
        code = Dict(it.sub.id => it for it in plan2.students[1].items)["demo-code1"]
        @test code.result.score == 1 &&
            code.result.max == 1 &&
            code.sub.case_matches == [true]
        @test any(r -> occursin("Case 1: returned 1.5", JSON.json(r.body)), srv.requests)
    end
end
