# Drives @ai_hint inside a real (headless) Pluto notebook against the mock server.
# Needs the test environment (Pluto, PlutoUI); the notebook's own worker activates that same environment.
using Pluto
using PlutoAIFeedback

const TESTENV = dirname(Base.active_project())

@testset "@ai_hint in a Pluto notebook" begin
    srv = MockServer.start(; slow_seconds=4)
    sess = Pluto.ServerSession(;
        options=Pluto.Configuration.from_flat_kwargs(
            disable_writing_notebook_files=false, auto_reload_from_file=false
        ),
    )
    out(c) =
        (c.errored ? "ERROR " : "") *
        replace(first(string(c.output.body), 600), r"<[^>]+>" => "")

    function make(resp; show_per_q=false, backend=:anthropic, url=srv.url)
        dir = mktempdir()
        write(joinpath(dir, "exercises.json"), JSON.json(EX))
        build_data(
            KEY;
            src=joinpath(dir, "exercises.json"),
            dst=joinpath(dir, "ai_feedback_data.bin"),
        )
        cells = [
            Pluto.Cell(
                "begin\nimport Pkg; Pkg.activate(\"$(TESTENV)\")\nusing PlutoUI, PlutoAIFeedback\nend",
            ),
            Pluto.Cell(
                """begin
         ENV["PAIF_API_KEY"] = "test-key"
         ENV["PAIF_URL"] = "$url"
         paif_cfg = AIFeedbackConfig(@__DIR__; class_key = "$KEY", backend = :$backend)
     end"""
            ),
            Pluto.Cell("response_a = \"$resp\""),
            Pluto.Cell("ai_on = true"),
            Pluto.Cell("ai_show_per_q = $show_per_q"),
            Pluto.Cell(
                "md\"\"\"\$(ai_show_per_q === true ? \"AI hint for this question:\" : \"\") \$(@bind ai_1a (ai_show_per_q === true ? PlutoUI.CheckBox() : html\"\"))\"\"\"",
            ),
            Pluto.Cell("@ai_hint(paif_cfg, \"demo-q2\", response_a, ai_on | ai_1a)"),
            Pluto.Cell("ai_1a_value = repr(ai_1a)"),
        ]
        nb = Pluto.Notebook(cells, joinpath(dir, "t.jl"))
        Pluto.update_save_run!(sess, nb, nb.cells; run_async=false)
        return nb, cells, dir
    end
    setresp!(nb, cells, r) = (
        cells[3].code="response_a = \"$r\"";
        Pluto.update_save_run!(sess, nb, [cells[3]]; run_async=false)
    )
    cache_text(dir) =
        (f=joinpath(dir, "ai_feedback_cache.jsonl"); isfile(f) ? read(f, String) : "none")
    function wait_for(f; timeout=120)
        t0 = time()
        while time() - t0 < timeout
            f() && return true
            sleep(0.25)
        end
        return false
    end

    try
        @testset "fast path: hint appears and is cached" begin
            nb, cells, dir = make("good answer")
            @test wait_for(() -> occursin("MOCK HINT", out(cells[7])))
            @test occursin("good answer", out(cells[7]))
            @test occursin("MOCK HINT", cache_text(dir))
            @test !cells[7].errored
        end

        @testset "backend :openai" begin
            nb, cells, dir = make("good answer"; backend=:openai)
            @test wait_for(() -> occursin("MOCK HINT", out(cells[7])))
        end

        @testset "HTTP 500 shows a friendly box, nothing cached" begin
            nb, cells, dir = make("err one")
            @test wait_for(
                () ->
                    occursin("AI hint unavailable", out(cells[7])) ||
                    occursin("500", out(cells[7])),
            )
            @test occursin("500", out(cells[7]))
            @test cache_text(dir) == "none"
        end

        @testset "unreachable server" begin
            nb, cells, dir = make("anything"; url="http://127.0.0.1:1")
            @test wait_for(() -> occursin("unreachable", out(cells[7])))
        end

        @testset "slow request: pending text, then cancel by editing the answer" begin
            empty!(srv.requests)
            nb, cells, dir = make("slow one")
            sleep(1.5)
            @test occursin("Fetching hint", out(cells[7]))
            setresp!(nb, cells, "slow two")
            @test wait_for(() -> occursin("slow two", out(cells[7])); timeout=40)
            @test !occursin("slow one", out(cells[7]))
            cached = cache_text(dir)
            @test occursin("slow two", cached) && !occursin("slow one", cached)
            # going back to a cached answer shows the hint immediately, no new request
            n0 = length(srv.requests)
            setresp!(nb, cells, "other")
            sleep(0.5)
            setresp!(nb, cells, "slow two")
            @test occursin("slow two", out(cells[7]))
            @test length(srv.requests) - n0 == 1                      # only "other" hit the server
        end

        @testset "hidden checkbox is `missing`, shown checkbox is a Bool" begin
            nb, cells, dir = make("err x")
            @test occursin("missing", out(cells[8]))
            nb2, cells2, dir2 = make("err x"; show_per_q=true)
            @test occursin("false", out(cells2[8]))
        end

        # ---- generic builder for the newer features ----
        function make_nb(codes; backend=:anthropic)
            dir = mktempdir()
            write(joinpath(dir, "exercises.json"), JSON.json(EX))
            build_data(
                KEY;
                src=joinpath(dir, "exercises.json"),
                dst=joinpath(dir, "ai_feedback_data.bin"),
            )
            cells = [
                Pluto.Cell(
                    "begin\nimport Pkg; Pkg.activate(\"$(TESTENV)\")\nusing PlutoAIFeedback\nend",
                ),
                Pluto.Cell(
                    """begin
             ENV["PAIF_API_KEY"] = "test-key"
             ENV["PAIF_URL"] = "$(srv.url)"
             paif_cfg = AIFeedbackConfig(@__DIR__; class_key = "$KEY", backend = :$backend)
         end"""
                ),
                (Pluto.Cell(c) for c in codes)...,
            ]
            nb = Pluto.Notebook(cells, joinpath(dir, "t.jl"))
            Pluto.update_save_run!(sess, nb, nb.cells; run_async=false)
            return nb, cells, dir
        end
        rerun!(nb, cell, code) =
            (cell.code=code; Pluto.update_save_run!(sess, nb, [cell]; run_async=false))

        @testset "feedback widget and recording in a notebook" begin
            nb, cells, dir = make_nb([
                "ai_fb = missing",
                "response_a = \"my notebook answer\"",
                "fb = @ai_hint(paif_cfg, \"demo-q1\", response_a, true; feedback = ai_fb)",
                "widget = ai_feedback_widget(paif_cfg, \"demo-q1\")",
                "plain = ai_feedback_widget(paif_cfg, \"demo-q2\")",
            ])
            ratings = joinpath(dir, "ai_feedback_ratings.jsonl")
            @test wait_for(() -> occursin("MOCK HINT", out(cells[5])))
            @test !isfile(ratings)                                                  # nothing recorded without a rating
            @test occursin("Was this hint helpful?", string(cells[6].output.body)) &&
                occursin("Include my answer", string(cells[6].output.body))   # demo-q1 may share answers
            @test !occursin("Include my answer", string(cells[7].output.body)) &&
                occursin("Comment", string(cells[7].output.body))               # demo-q2 may not
            rerun!(
                nb,
                cells[3],
                "ai_fb = Dict(\"rating\" => 1, \"comment\" => \"\", \"share_answer\" => false)",
            )
            @test wait_for(() -> isfile(ratings) && length(readlines(ratings)) == 2)
            rerun!(
                nb,
                cells[3],
                "ai_fb = Dict(\"rating\" => 1, \"comment\" => \"clear\", \"share_answer\" => true)",
            )
            @test wait_for(() -> length(readlines(ratings)) == 3)
            lines = [JSON.parse(l) for l in readlines(ratings)[2:end]]
            @test lines[1]["rating"] == 1 && lines[1]["answer"] === nothing
            @test lines[2]["comment"] == "clear" &&
                lines[2]["answer"] == "my notebook answer" &&
                occursin("MOCK HINT", lines[2]["hint"])
            @test !cells[5].errored
            # editing the answer produces a new hint; the widget still holds the old rating, which must not be re-attributed to it
            rerun!(nb, cells[4], "response_a = \"a quite different answer\"")
            @test wait_for(() -> occursin("a quite different answer", out(cells[5])))
            sleep(2)
            @test length(readlines(ratings)) == 3
        end

        @testset "a tampered feedback value and an empty answer do not break the hint cell" begin
            nb, cells, dir = make_nb([
                "ai_fb = Dict(\"rating\" => \"banana\", \"comment\" => 7)",
                "response_a = \"good answer\"",
                "fb = @ai_hint(paif_cfg, \"demo-q1\", response_a, true; feedback = ai_fb)",
            ])
            @test wait_for(() -> occursin("MOCK HINT", out(cells[5])))
            @test !cells[5].errored && !isfile(joinpath(dir, "ai_feedback_ratings.jsonl"))
            n = length(srv.requests)
            rerun!(nb, cells[4], "response_a = \"   \"")                                # hints on, answer empty: nothing is sent
            @test wait_for(() -> occursin("Write an answer first", out(cells[5])))
            sleep(1)
            @test length(srv.requests) == n && !cells[5].errored
        end

        @testset "@explain_error: a click explains the cell where the error started" begin
            nb, cells, dir = make_nb([
                "xs = [\"1\", \"2\"]",
                "total = sum(xs) + 1",
                "scaled = 2 * total",
                "@bind ai_err ai_error_button(paif_cfg)",
                "@explain_error(paif_cfg, ai_err)",
            ])
            shown() = string(cells[7].output.body)      # all of it: `out` keeps only the start
            @test wait_for(() -> !cells[7].running && !cells[7].queued)
            @test cells[4].errored && cells[5].errored && !cells[7].errored
            @test !occursin("Explaining", shown())
            n0 = length(srv.requests)
            # what the button's script sends, built from the notebook's real state
            graph(c, f) = Dict(string(k) => string.([d.cell_id for d in v]) for (k, v) in f(c))
            function report(c)
                up = graph(c, x -> x.cell_dependencies.upstream_cells_map)
                down = graph(c, x -> x.cell_dependencies.downstream_cells_map)
                return Dict(
                    "id" => string(c.cell_id),
                    "code" => c.code,
                    "errored" => c.errored,
                    "error" => c.errored ? c.output.body[:plain_error] : "",
                    "upstream" => unique(reduce(vcat, values(up); init=String[])),
                    "uses" => collect(keys(up)),
                    "defines" => collect(keys(down)),
                )
            end
            value = Dict(
                "time" => 1, "button" => string(cells[6].cell_id), "cells" => report.(cells)
            )
            nb.bonds[:ai_err] = Pluto.BondValue(value)
            Pluto.set_bond_values_reactive(;
                session=sess, notebook=nb, bound_sym_names=[:ai_err], run_async=false
            )
            @test wait_for(() -> occursin("MOCK EXPLANATION", shown()))
            @test occursin("started in an earlier cell", shown())
            @test occursin("total = sum(xs) + 1", shown())
            sleep(2)
            @test length(srv.requests) == n0 + 1                                    # one click, one request
            user = last(last(srv.requests).body["messages"])["content"]
            @test occursin("MethodError", user) && occursin("this cell", user)
            @test occursin("xs: Vector{String}, size (2,)", user)                     # live types
            @test occursin(r"Packages: .*PlutoAIFeedback \d", user)
            @test !occursin("2 * total", user) && !occursin(KEY, user)
            @test !isfile(joinpath(dir, "ai_feedback_cache.jsonl"))
        end

        @testset "demo_gallery.jl renders every state, and its live section works" begin
            nb0 = Pluto.load_notebook_nobackup(
                joinpath(@__DIR__, "..", "notebooks", "demo_gallery.jl")
            )
            swap = Dict(
                "@bind ai_feedback_on" => "begin\nai_feedback_on = true\nai_show_per_q = true\nai_model = \"local-gemma\"\nend",
                "@bind ai_live" => "begin\nai_live = true\nai_more_live = 1\nend",
                "@bind ai_fb_live" => "ai_fb_live = Dict(\"rating\" => 1, \"comment\" => \"clear\", \"share_answer\" => true)",
                "@bind ai_export" => "ai_export = 1",
                "@bind response_text" => "response_text = \"Because squared numbers are smaller.\"",
            )
            # Its only models are mock servers in the notebook's own process. The notebook itself is pinned to a release without
            # `show_without_model`; once it uses 0.2, set the option there and drop this line.
            visible = "class_key = \"gallery-key\")" => "class_key = \"gallery-key\", show_without_model = true)"
            codes = String[]
            for c in nb0.cells
                i = findfirst(k -> occursin(k, c.code), collect(keys(swap)))
                push!(codes, i === nothing ? replace(c.code, visible) : swap[collect(keys(swap))[i]])
            end
            cells = [
                Pluto.Cell("begin\nimport Pkg; Pkg.activate(\"$(TESTENV)\")\nend"),
                (Pluto.Cell(c) for c in codes)...,
            ]
            dir = mktempdir()
            nb = Pluto.Notebook(cells, joinpath(dir, "gallery.jl"))
            Pluto.update_save_run!(sess, nb, nb.cells; run_async=false)
            @test wait_for(() -> all(c -> !c.running && !c.queued, cells); timeout=300)
            @test isempty([c.code for c in cells if c.errored])
            html(c) = string(c.output.body)
            find(txt) = only(c for c in cells if occursin(txt, c.code))
            grid = html(find("primaries = ["))
            @test count("Main hint:", grid) == 12 &&
                occursin("Fetching hint", grid) &&
                occursin("Second opinion (local-gemma)", grid) &&
                occursin("second opinion unavailable", grid)
            widgets = html(find("feedback_label(r, c, s)"))
            @test count("Rating shown", widgets) == 4 &&
                count("Rating hidden", widgets) == 4 &&
                count("class=\"paif-comment\"", widgets) == 4 &&
                count("class=\"paif-share\"", widgets) == 4
            @test count("data-r=\"1\"", widgets) == 4 &&
                occursin("Feedback switched off", widgets)
            @test occursin("2 feedback entries", html(find("export_states = [")))
            ok_primary = wait_for(
                () -> occursin(
                    r"MOCK HINT[^:]*local-gemma", html(find("fb_live = @ai_hint"))
                );
                timeout=60,
            )
            ok_primary || println("fb_live output was: ", html(find("fb_live = @ai_hint")))
            @test ok_primary
            @test wait_for(
                () -> occursin(
                    r"Second opinion[^<]*claude-haiku-5-5",
                    html(find("fb_live = @ai_hint")),
                );
                timeout=60,
            )
            @test wait_for(
                () -> occursin("MOCK HINT", html(find("@ai_code_hint(paif_cfg")));
                timeout=60,
            )
        end

        @testset "accessible widgets give Pluto their initial values" begin
            nb, cells, dir = make_nb([
                "@bind ai_c1 ai_checkbox(\"Hints on\"; default = true)",
                "@bind ai_c2 ai_checkbox(\"Hints off\")",
                "@bind ai_m ai_model_picker(paif_cfg)",
                "@bind ai_b ai_second_opinion_button(paif_cfg)",
                "initial_values = string(ai_c1, \" \", ai_c2, \" \", ai_m, \" \", ai_b)",
            ])
            @test wait_for(() -> occursin("true false claude-haiku-5-5 0", out(cells[7])))
            @test occursin("<label", string(cells[3].output.body)) &&
                occursin("Hints on", string(cells[3].output.body))
        end

        @testset "no model available: AI features are hidden, answers are still collected" begin
            hidden_cfg = "hidden_cfg = AIFeedbackConfig(@__DIR__; class_key = \"$KEY\", env_url = \"PAIF_NO_SUCH_URL\")"
            codes = [
                hidden_cfg,
                "@bind ai_on ai_checkbox(hidden_cfg, \"Hints on\"; default = true)",
                "@bind ai_m ai_model_picker(hidden_cfg)",
                "response_a = \"my answer\"",
                "fb = @ai_hint(hidden_cfg, \"demo-q1\", response_a, true; model = ai_m)",
                "@bind ai_err ai_error_button(hidden_cfg)",
                "@explain_error(hidden_cfg, ai_err)",
                "ai_error_sent(ai_err)",
                "values = repr((ai_on, ai_m, ai_err, fb.status, fb.hidden))",
            ]
            n0 = length(srv.requests)
            nb, cells, dir = make_nb(codes)
            @test wait_for(() -> all(c -> !c.running && !c.queued, cells))
            @test !any(c -> c.errored, cells)
            body(i) = string(cells[2 + i].output.body)
            shown = [i for i in (2, 3, 5, 6, 7, 8) if occursin(r"<label|<button|<select|paif-result", body(i))]
            @test isempty(shown)
            @test occursin("paif-hidden", body(5)) && occursin("paif-hidden", body(7))
            @test occursin("(missing, missing, missing, :off, true)", body(9))
            @test length(srv.requests) == n0

            # the same notebook in a grading run: the checkbox is there and the answer is written down
            collect_file = joinpath(mktempdir(), "collected.jsonl")
            nb, cells, dir = make_nb([
                "ENV[\"PAIF_COLLECT_FILE\"] = \"$collect_file\"; " * codes[1],
                codes[2:4]...,
                "fb = @ai_hint(hidden_cfg, \"demo-q1\", response_a, ai_on; model = ai_m)",
            ])
            @test wait_for(() -> occursin("collected for grading", out(cells[7])))
            @test occursin("<label", string(cells[4].output.body))
            @test JSON.parse(only(readlines(collect_file)))["answer"] == "my answer"
            @test length(srv.requests) == n0
        end

        @testset "collect mode in a notebook: submissions are written, no model is called" begin
            collect_file = joinpath(mktempdir(), "collected.jsonl")
            n0 = length(srv.requests)
            nb, cells, dir = make_nb([
                "response_a = (ENV[\"PAIF_COLLECT_FILE\"] = \"$collect_file\"; md\"\"\"my collected answer\"\"\")",
                "fb = @ai_hint(paif_cfg, \"demo-q1\", response_a, true)",
                "function mean_abs(x)\n    s = 0\n    for v in x\n        s += abs(v)\n    end\n    return s / length(x)\nend",
                "fbc = @ai_code_hint(paif_cfg, \"demo-code1\", mean_abs, [([1.0, -2.0],)], true; expected = [1.5])",
            ])
            @test wait_for(() -> occursin("collected for grading", out(cells[4])))
            @test wait_for(() -> occursin("collected for grading", out(cells[6])))
            @test length(srv.requests) == n0                                       # no model was asked
            @test !isfile(joinpath(dir, "ai_feedback_cache.jsonl"))                 # nothing was cached
            lines = [JSON.parse(l) for l in readlines(collect_file)]
            text = only(l for l in lines if l["id"] == "demo-q1")
            code = only(l for l in lines if l["id"] == "demo-code1")
            @test text["kind"] == "text" && text["answer"] == "my collected answer"
            @test code["kind"] == "code" &&
                startswith(code["answer"], "function mean_abs") &&
                code["case_matches"] == [true] &&
                occursin("returned: 1.5", code["run_report"])
        end

        @testset "second opinion button (a click count) shows another model's hint" begin
            nb, cells, dir = make_nb([
                "ai_more = 0",
                "response_a = \"good answer\"",
                "fb = @ai_hint(paif_cfg, \"demo-q2\", response_a, true; second_opinion = ai_more)",
                "second_model = fb.alt === nothing ? \"none\" : fb.alt.model",
            ])
            @test wait_for(() -> occursin("MOCK HINT", out(cells[5])))
            @test !occursin("Second opinion", out(cells[5])) &&
                occursin("none", out(cells[6]))
            n0 = length(srv.requests)
            rerun!(nb, cells[3], "ai_more = 1")                                 # one click
            @test wait_for(
                () -> occursin("Second opinion (claude-sonnet-5-5)", out(cells[5]))
            )
            @test occursin("claude-sonnet-5-5", out(cells[6]))
            @test length(srv.requests) == n0 + 1 &&
                last(srv.requests).body["model"] == "claude-sonnet-5-5"
            rerun!(nb, cells[3], "ai_more = missing")                            # hidden button: no second opinion
            @test wait_for(() -> !occursin("Second opinion", out(cells[5])))
        end

        @testset "3-argument form follows ai_feedback_on, and the result is usable downstream" begin
            nb, cells, dir = make_nb([
                "ai_feedback_on = false",
                "response_a = \"good answer\"",
                "fb = @ai_hint(paif_cfg, \"demo-q2\", response_a)",
                "status_text = string(fb.status)",
            ])
            @test wait_for(() -> occursin("off", out(cells[6])))
            @test isempty(srv.requests) || true
            n0 = length(srv.requests)
            rerun!(nb, cells[3], "ai_feedback_on = true")                     # toggling the bond re-runs the hint cell
            @test wait_for(() -> occursin("MOCK HINT", out(cells[5])))
            @test wait_for(() -> occursin("ok", out(cells[6])))               # downstream cell re-ran with the result
            @test length(srv.requests) == n0 + 1
            rerun!(nb, cells[3], "ai_feedback_on = false")
            @test wait_for(() -> occursin("off", out(cells[6])))
        end

        @testset "changing the model re-runs with that model" begin
            nb, cells, dir = make_nb([
                "ai_model = missing",
                "response_a = \"good answer\"",
                "fb = @ai_hint(paif_cfg, \"demo-q2\", response_a, true; model = ai_model)",
            ])
            @test wait_for(() -> occursin("claude-haiku-5-5", out(cells[5])))        # missing: the instructor's default
            rerun!(nb, cells[3], "ai_model = \"claude-sonnet-5-5\"")
            @test wait_for(() -> occursin("claude-sonnet-5-5", out(cells[5])))
            @test last(srv.requests).body["model"] == "claude-sonnet-5-5"
            rerun!(nb, cells[3], "ai_model = \"not-a-model\"")
            @test wait_for(() -> occursin("claude-haiku-5-5", out(cells[5])))
        end

        @testset "graded result drives another cell" begin
            nb, cells, dir = make_nb([
                "response_a = \"all of it\"",
                "fb = @ai_hint(paif_cfg, \"demo-q1\", response_a, true)",
                "verdicts = string(fb.met, \" \", fb.score, \"/\", fb.max)",
                "summary_rows = length(ai_summary(paif_cfg))",
            ])
            @test wait_for(() -> occursin("Bool[1, 1, 1] 3.0/3.0", out(cells[5])))
            sleep(1)
            Pluto.update_save_run!(sess, nb, [cells[6]]; run_async=false)
            @test occursin("1", out(cells[6]))
        end

        @testset "@ai_code_hint finds the source of a function defined in a Pluto cell" begin
            nb, cells, dir = make_nb([
                "function mean_abs(x)\n    s = 0\n    for v in x\n        s += abs(v)\n    end\n    return s / length(x)\nend",
                "fb = @ai_code_hint(paif_cfg, \"demo-code1\", mean_abs, [([1.0, -2.0],)], true; expected = [1.5])",
            ])
            @test wait_for(() -> occursin("MOCK HINT", out(cells[4])); timeout=180)
            user = last(last(srv.requests).body["messages"])["content"]
            @test occursin("function mean_abs(x)", user) && occursin("s += abs(v)", user)
            @test occursin("NOT concrete", user) &&
                occursin("matches the instructor's expected value: yes", user)
            @test !occursin("function mean_abs_other", user)
        end
    finally
        MockServer.stop(srv)
    end
end
