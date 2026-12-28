# Hiding the AI features when no model is available: `model_available` and `show_without_model`.

@testset "is a model available?" begin
    clean = (
        "PAIF_URL" => nothing,
        "PAIF_API_KEY" => nothing,
        "FOUNDRY_URL" => nothing,
        "FOUNDRY_API_KEY" => nothing,
        "PAIF_OPENAI_URL" => nothing,
        "OLLAMA_PORT" => nothing,
        "OLLAMA_HOST" => "127.0.0.1:1",                    # nothing listens there
    )
    available(models...) =
        P.model_available(AIFeedbackConfig(mktempdir(); models=collect(Any, models)))
    withenv(clean...) do
        @test !available("claude-haiku-5-5")
        @test !available(Dict("ollama" => true))
        @test !available(Dict("ollama" => true, "id" => "gemma4:e2b"))
        @test !available(Dict("id" => "x", "url" => "https://example.org/v1"))     # no key
        @test available(Dict("id" => "x", "url" => "http://localhost:1234/v1"))    # a local server needs none
        withenv("PAIF_URL" => "https://example.org", "PAIF_API_KEY" => "k") do
            @test available("claude-haiku-5-5")
            @test available(Dict("ollama" => true))         # requests would fall back to the default model
        end
        withenv("PAIF_URL" => "https://example.org") do
            @test !available("claude-haiku-5-5")
        end
        withenv("PAIF_API_KEY" => "k") do
            @test !available("claude-haiku-5-5")
        end

        # one exercise with its own reachable model is enough
        data = deepcopy(EX)
        data["defaults"]["models"] = [
            Dict("id" => "far", "url" => "https://example.org/v1"),
            Dict("id" => "near", "url" => "http://localhost:1234/v1"),
        ]
        data["defaults"]["model"] = "far"
        @test P.model_available(AIFeedbackConfig(mktempdir(), data))

        # a mock server in this process is not a model, also behind the usual variables
        mock = MockServer.start()
        entry = Dict("id" => "mock", "backend" => "openai", "url" => mock.url)
        @test !available(entry)
        @test !available(
            merge(
                entry, Dict("url" => replace(mock.url, "127.0.0.1" => "localhost") * "/v1")
            ),
        )
        withenv("PAIF_URL" => mock.url, "PAIF_API_KEY" => "k") do
            @test !available("claude-haiku-5-5")
        end
        MockServer.stop(mock)
        @test available(entry)                              # the port is an ordinary local address again

        # a data file that did not load keeps its error message visible when there is a key
        broken() = AIFeedbackConfig(mktempdir(); class_key=KEY)
        @test !P.model_available(broken())
        withenv("PAIF_URL" => "https://example.org", "PAIF_API_KEY" => "k") do
            @test P.model_available(broken())
        end
    end
end

@testset "widgets without a model" begin
    html(x) = sprint(show, MIME"text/html"(), x)
    withenv(
        "PAIF_NO_SUCH_KEY" => nothing,
        "PAIF_COLLECT_FILE" => nothing,
        "OLLAMA_HOST" => "127.0.0.1:1",
    ) do
        cfg(; kw...) = AIFeedbackConfig(mktempdir(), EX; env_key="PAIF_NO_SUCH_KEY", kw...)
        widgets(c) = (
            ai_checkbox(c, "Hints"),
            ai_model_picker(c),
            ai_second_opinion_button(c),
            ai_feedback_widget(c, "demo-q1"),
            ai_error_button(c),
            ai_error_reset_button(c),
        )
        @test all(w -> isempty(html(w)), widgets(cfg()))
        @test all(w -> !isempty(html(w)), widgets(cfg(; show_without_model=true)))
        withenv("PAIF_COLLECT_FILE" => joinpath(mktempdir(), "c.jsonl")) do
            @test all(w -> !isempty(html(w)), widgets(cfg()))      # a grading run needs the checkboxes
        end
        @test occursin("<label", html(ai_checkbox("Hints")))        # without a configuration: always shown
        @test isempty(html(ai_error_sent(missing)))

        @test !ai_features_shown(cfg()) && !ai_features_shown(cfg(), :explain_error)
        shown = cfg(; show_without_model=true)
        @test ai_features_shown(shown) && ai_features_shown(shown, :explain_error)
        off = deepcopy(EX)
        off["defaults"]["explain_error"] = false
        no_explainer = AIFeedbackConfig(mktempdir(), off; show_without_model=true)
        @test ai_features_shown(no_explainer) &&
            !ai_features_shown(no_explainer, :explain_error)
        @test_throws ArgumentError ai_features_shown(shown, :hints)

        # results: nothing to read, and a style that removes Pluto's outline
        for x in (
            AIHint(; hidden=true), P.explain_request(cfg(), nothing, :above, nothing).result
        )
            @test occursin("paif-hidden", html(x)) && !occursin("paif-result", html(x))
        end
        out = mktemp() do path, io
            redirect_stdout(() -> check_setup(cfg(); verbose=true), io)
            flush(io)
            read(path, String)
        end
        @test occursin("show_without_model", out)
    end
end
