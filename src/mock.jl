"""
    MockServer

A tiny local stand-in for the chat API, for demos, tests and pre-deployment checks without an
API key or tokens. Speaks both the Anthropic and OpenAI formats and rejects malformed requests
with a 400, so it also verifies that requests have the right shape.

    srv = MockServer.start()
    ENV["PAIF_URL"] = srv.url; ENV["PAIF_API_KEY"] = "mock-key"
    MockServer.stop(srv)

Special answers: starting with `err` gives HTTP 500; starting with `slow` waits `slow_seconds`; `garbage` and `wrongshape` give a
200 reply that is not JSON / not in the API's format.
Fake grading: an answer containing `none` meets no rubric item, `all` meets every item, otherwise only the first;
A request for "exactly N" verdicts is answered with a 400 unless the user message lists at least N numbered
rubric items (`1. ...`), so a prompt that forgets to send the rubric is caught. `empty` returns an empty reply cut off by `max_tokens` unless the limit is at least 1000 (a reasoning model that
spent its budget); `question?` and `idk` classify as a question and a give-up.
"""
module MockServer

using HTTP: HTTP
using JSON: JSON
using Sockets: Sockets

struct Server
    server::Any
    port::Int
    url::String
    requests::Vector{Any}   # one NamedTuple per request received
end

const PORTS = Set{Int}()     # of the servers running in this process

# Whether `url` belongs to a mock server started in this process.
function is_mock(url::AbstractString)
    m = match(r"^http://(?:127\.0\.0\.1|localhost):(\d+)(?:/|$)", url)
    return m !== nothing && parse(Int, m.captures[1]) in PORTS
end

function student_text(user::AbstractString)
    return (
        m=match(r"<student_(?:answer|code)>\n(.*?)\n</student_(?:answer|code)>"s, user);
        m === nothing ? "" : String(m.captures[1])
    )
end

function reply_text(user::AbstractString, model)
    return "MOCK HINT ($model): reconsider \"" * first(student_text(user), 60) * "\""
end

# Deterministic fake grading: "none" in the answer meets no rubric item, "all" meets all, otherwise only the first.
function verdicts(sys, answer)
    m = match(r"array of exactly (\d+) booleans", sys)
    n = m === nothing ? 0 : parse(Int, m.captures[1])
    met = if occursin("none", answer)
        fill(false, n)
    elseif occursin("all", answer)
        fill(true, n)
    else
        [i == 1 for i in 1:n]
    end
    cls = if startswith(answer, "question?")
        "RESP_QUESTION"
    elseif startswith(answer, "idk")
        "RESP_GAVEUP"
    else
        "RESP_ATTEMPT"
    end
    cls == "RESP_ATTEMPT" || (met = fill(false, n))
    return if n == 0
        Dict("classification" => cls)
    else
        Dict("classification" => cls, "met" => met)
    end
end

# Fake instructor grading (evidence JSON): same keywords as `verdicts`.
function evidence_verdicts(sys, answer)
    m = match(r"exactly (\d+) objects", sys)
    n = m === nothing ? 0 : parse(Int, m.captures[1])
    met = if occursin("none", answer)
        fill(false, n)
    elseif occursin("all", answer)
        fill(true, n)
    else
        [i == 1 for i in 1:n]
    end
    cls = if startswith(answer, "question?")
        "RESP_QUESTION"
    elseif startswith(answer, "idk")
        "RESP_GAVEUP"
    else
        "RESP_ATTEMPT"
    end
    cls == "RESP_ATTEMPT" || (met = fill(false, n))
    return Dict(
        "classification" => cls,
        "items" => [
            Dict(
                "met" => met[i],
                "evidence" => met[i] ? "\"" * first(answer, 20) * "\"" : "not shown",
            ) for i in 1:n
        ],
    )
end

# "exactly N booleans / objects" in the system prompt: how many verdicts the request asks for (0 if none).
function requested_verdicts(sys)
    return (
        m=match(r"exactly (\d+) (?:booleans|objects)", sys);
        m === nothing ? 0 : parse(Int, m.captures[1])
    )
end

# Numbered lines ("1. text") in the user message: the rubric items the model was given.
numbered_items(user) = length(collect(eachmatch(r"^\d+\. "m, user)))

function shape_error(path, headers, body)
    if endswith(path, "/messages")
        any(h -> lowercase(first(h)) == "x-api-key", headers) ||
            return "missing x-api-key header"
        for f in ("model", "system", "messages", "max_tokens")
            haskey(body, f) || return "missing field $f"
        end
        haskey(body, "temperature") && return "temperature must not be sent"
    elseif endswith(path, "/chat/completions")
        any(h -> lowercase(first(h)) in ("authorization", "api-key"), headers) ||
            return "missing auth header"
        haskey(body, "messages") || return "missing field messages"
        body["messages"][1]["role"] == "system" ||
            return "first message must have role system"
        any(f -> haskey(body, f), ("max_tokens", "max_completion_tokens")) ||
            return "missing output limit"
    else
        return "unknown path $path"
    end
    sys = endswith(path, "/messages") ? body["system"] : body["messages"][1]["content"]
    user = last(body["messages"])["content"]
    n_asked, n_given = requested_verdicts(sys), numbered_items(user)
    n_asked > n_given &&
        return "$n_asked verdicts requested but only $n_given numbered rubric items in the user message"
    return nothing
end

"""
    start(; port = 0, slow_seconds = 3, data = nothing) -> Server

Start on `127.0.0.1`; `port = 0` picks a free port. If `data` (a string) is given, it is served
at `/data` so a data URL can be tested too. If `ollama_models` (a vector of `name => size_in_bytes`) is given, `/api/tags` lists them like an Ollama server. Use `srv.url` as the endpoint URL; append
`/chat/completions` or use the plain base for the Anthropic format (it adds the path itself).
"""
function start(;
    port::Integer=0,
    slow_seconds::Real=3,
    data::Union{Nothing,AbstractString}=nothing,
    ollama_models=nothing,
)
    if port == 0
        sock = Sockets.listen(Sockets.localhost, 0)
        port = Int(last(Sockets.getsockname(sock)))
        close(sock)
    end
    requests = Any[]
    server = HTTP.serve!("127.0.0.1", port) do req
        path = String(first(split(req.target, '?')))
        if path == "/data"
            data === nothing && return HTTP.Response(404, "no data")
            return HTTP.Response(200, data)
        end
        if path == "/api/tags"
            ollama_models === nothing && return HTTP.Response(404, "not an Ollama server")
            listing = [
                Dict(
                    "name" => n,
                    "model" => n,
                    "size" => z,
                    "capabilities" => [occursin("embed", n) ? "embedding" : "completion"],
                ) for (n, z) in ollama_models
            ]
            return HTTP.Response(
                200, ["content-type" => "application/json"], JSON.json(Dict("models" => listing))
            )
        end
        body = try
            JSON.parse(String(copy(req.body)))
        catch
            return HTTP.Response(400, "bad json")
        end
        err = shape_error(path, req.headers, body)
        push!(requests, (; path, headers=copy(req.headers), body, error=err))
        err === nothing || return HTTP.Response(400, JSON.json(Dict("error" => err)))
        sys = endswith(path, "/messages") ? body["system"] : body["messages"][1]["content"]
        user = last(body["messages"])["content"]
        answer = student_text(user)
        startswith(answer, "err") &&
            return HTTP.Response(500, JSON.json(Dict("error" => "mock failure")))
        startswith(answer, "slow") && sleep(slow_seconds)
        startswith(answer, "garbage") && return HTTP.Response(
            200, ["content-type" => "application/json"], "<html>not json</html>"
        )
        startswith(answer, "wrongshape") && return HTTP.Response(
            200,
            ["content-type" => "application/json"],
            JSON.json(Dict("unexpected" => true)),
        )
        limit = get(body, "max_tokens", get(body, "max_completion_tokens", 10_000))
        if startswith(answer, "empty") && limit < 1000          # like a reasoning model that used its whole budget
            empty_reply = if endswith(path, "/messages")
                Dict(
                    "content" => [Dict("type" => "thinking", "thinking" => "")],
                    "stop_reason" => "max_tokens",
                )
            else
                Dict(
                    "choices" => [
                        Dict(
                            "message" => Dict("role" => "assistant", "content" => ""),
                            "finish_reason" => "length",
                        ),
                    ],
                )
            end
            return HTTP.Response(
                200, ["content-type" => "application/json"], JSON.json(empty_reply)
            )
        end
        text = if occursin("helping an instructor grade", sys)
            JSON.json(evidence_verdicts(sys, answer))
        elseif occursin("<error_report>", user)
            "MOCK EXPLANATION ($(body["model"])): check the **types**."
        elseif occursin("reviewing a hint", sys)
            "MOCK CRITIQUE: the hint was fine."
        elseif occursin("You are evaluating a student's submission", sys)
            JSON.json(verdicts(sys, answer))
        elseif occursin("single JSON object", sys)
            v = verdicts(sys, answer)
            v["feedback"] =
                "MOCK FEEDBACK {braces ok} for \"" * first(answer, 40) * "\""
            JSON.json(v)
        else
            reply_text(user, body["model"])
        end
        payload = if endswith(path, "/messages")
            Dict(
                "content" => [
                    Dict("type" => "thinking", "thinking" => ""),
                    Dict("type" => "text", "text" => text),
                ],
                "stop_reason" => "end_turn",
            )
        else
            Dict(
                "choices" => [
                    Dict(
                        "message" => Dict("role" => "assistant", "content" => text),
                        "finish_reason" => "stop",
                    ),
                ],
            )
        end
        return HTTP.Response(
            200, ["content-type" => "application/json"], JSON.json(payload)
        )
    end
    push!(PORTS, port)
    return Server(server, Int(port), "http://127.0.0.1:$port", requests)
end

function stop(s::Server)
    delete!(PORTS, s.port)
    return close(s.server)
end

end # module MockServer
