# Serves a small notebook with errors for explain_error.mjs, answered by the mock server (no model, no API key).
#   julia --project=<environment with Pluto and this package> explain_error_server.jl [port]
# Prints the URL, with Pluto's secret, to pass to explain_error.mjs.
using Pluto, PlutoAIFeedback, UUIDs

port = isempty(ARGS) ? 2345 : parse(Int, ARGS[1])
mock = MockServer.start()
padding = join(("# line $i" for i in 1:200), "\n")     # so long that the editor does not draw all of it
codes = [
    "begin\nimport Pkg; Pkg.activate(\"$(dirname(Base.active_project()))\")\nusing PlutoAIFeedback\nend",
    """begin
    ENV["PAIF_URL"] = "$(mock.url)"
    ENV["PAIF_API_KEY"] = "mock-key"
    paif_cfg = AIFeedbackConfig(mktempdir(); models = ["claude-haiku-5-5", "claude-sonnet-5-5"],
        explain_error = Dict("max_calls" => 2, "cooldown" => 0))
end""",
    "xs = [\"1\", \"2\"]",
    "total = begin\n$padding\nsum(xs) + 1 # LAST LINE\nend",
    "scaled = 2 * total",
    "@bind ai_err ai_error_button(paif_cfg; second_opinion = true)",
    "@explain_error(paif_cfg, ai_err)",
    # shows the test what would reach the model
    "ai_error_sent(ai_err)",
    "@bind ai_more ai_error_reset_button(paif_cfg)",
    "ai_error_reset(paif_cfg, ai_more)",
]
# not 00000000-...: Pluto reserves those ids for the embedded package files
cells = [Pluto.Cell(UUID(UInt128(1) << 124 + parse(UInt128, string(i); base=16)), code) for (i, code) in enumerate(codes)]
path = joinpath(mktempdir(), "explain_error.jl")
Pluto.save_notebook(Pluto.Notebook(cells, path))
# flushed, so that the URL is there at once when the output goes to a file
function show_url(event)
    return event isa Pluto.ServerStartEvent &&
           (println("URL: ", event.address); flush(stdout))
end
Pluto.run(; port, on_event=show_url, launch_browser=false, notebook=path)
