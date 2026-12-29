# Request and reply formats for the two supported chat APIs. Pure functions (no network), so the
# shapes can be unit tested.

const MAX_RESPONSE_CHARS = 4000

"""
    endpoint_url(backend, url) -> String

Endpoint URL for a backend. `url` may be a base URL or the full endpoint URL.

- Anthropic: a URL ending in `/messages` is used as is. The direct API (host `api.anthropic.com`, with or without `/v1`) and
  any base URL ending in `/v1` get `/v1/messages` / `/messages` appended. Any other base URL is taken to be a gateway and
  gets `/anthropic/v1/messages` (`/v1/messages` if it already ends in `/anthropic`).
- OpenAI: `/chat/completions` is appended unless the URL already contains it.
"""
function endpoint_url(backend::Symbol, url::AbstractString)
    base = rstrip(url, '/')
    if backend === :anthropic
        endswith(base, "/messages") && return String(url)
        endswith(base, "/v1") && return base * "/messages"
        occursin(r"^https?://api\.anthropic\.com(:\d+)?$"i, base) &&
            return base * "/v1/messages"
        endswith(base, "/anthropic") && return base * "/v1/messages"
        return base * "/anthropic/v1/messages"
    else
        return occursin("/chat/completions", url) ? String(url) : base * "/chat/completions"
    end
end

function auth_headers(s::ModelSettings, key::AbstractString)
    pair = if s.auth === :bearer
        "authorization" => "Bearer " * key
    elseif s.auth === :api_key
        "api-key" => String(key)
    else
        "x-api-key" => String(key)
    end
    headers = ["content-type" => "application/json", pair]
    isempty(s.anthropic_version) ||
        s.backend !== :anthropic ||
        push!(headers, "anthropic-version" => s.anthropic_version)
    return headers
end
function auth_headers(cfg::AIFeedbackConfig, key::AbstractString)
    return auth_headers(model_settings(cfg), key)
end

"""
    build_body(cfg, model, system, user, max_tokens) -> String

JSON request body. No `temperature` is sent (some models reject it).
"""
function build_body(s::ModelSettings, model, system, user, max_tokens)
    if s.backend === :anthropic
        body = Dict{String,Any}(
            "model" => model,
            "system" => system,
            "messages" => [Dict("role" => "user", "content" => user)],
            "max_tokens" => max_tokens,
            "thinking" => Dict("type" => "disabled"),
        )
    else
        msgs = [
            Dict("role" => "system", "content" => system),
            Dict("role" => "user", "content" => user),
        ]
        body = Dict{String,Any}(
            "model" => model, "messages" => msgs, s.token_param => max_tokens
        )
    end
    merge!(body, s.extra_body)
    return JSON.json(body)
end
function build_body(cfg::AIFeedbackConfig, model, system, user, max_tokens)
    return build_body(model_settings(cfg, model), model, system, user, max_tokens)
end

"""
    parse_reply(backend, reply) -> (text, truncated)

Extract the hint text from a decoded JSON reply. Anthropic replies may start with an empty
"thinking" block, so every text block is joined.
"""
function parse_reply(backend::Symbol, reply)
    if backend === :anthropic
        text = strip(
            join(
                (
                    String(b["text"]) for
                    b in reply["content"] if get(b, "type", "") == "text"
                ),
                "",
            ),
        )
        return (
            text,
            get(reply, "stop_reason", "") == "max_tokens",
            get(reply, "stop_reason", "unknown"),
        )
    else
        choice = first(reply["choices"])
        content = get(get(choice, "message", Dict()), "content", nothing)
        text = content === nothing ? "" : strip(String(content))
        return (
            text,
            get(choice, "finish_reason", "") == "length",
            get(choice, "finish_reason", "unknown"),
        )
    end
end

"Rewrite tags that a student could type to close our data wrappers, keeping the text visible."
function neutralize(s::AbstractString)
    return replace(
        String(s),
        r"<\s*(/?)\s*(student_answer|student_code|run_report|hint_seen|error_report|notebook_context)[^>]*>"i =>
            s"[\1\2]",
    )
end

"""
    user_prompt(ex, response; items = nothing) -> String

Build the user message sent to the model. Calls that return one verdict per rubric item (grading, one-call, the
instructor's evidence grading, critique) pass the exercise's `items` so the numbered list of them is part of the message
(see [`rubric_block`](@ref)).
"""
function user_prompt(ex, response; items=nothing)
    context = get(ex, "context", "")
    return (isempty(context) ? "" : "Lab context shown to the student:\n$context\n\n") *
           "Exercise: $(ex["question"])\n\nReference answer (private, never reveal): $(ex["reference"])\n\n" *
           (haskey(ex, "notes") ? "Grading notes (private): $(ex["notes"])\n\n" : "") *
           (items === nothing ? "" : rubric_block(items)) *
           "<student_answer>\n$(neutralize(first(string(response), MAX_RESPONSE_CHARS)))\n</student_answer>"
end

function is_local_url(url::AbstractString)
    return occursin(r"^https?://(localhost|127\.0\.0\.1|\[::1\])([:/]|$)"i, url)
end

"Output budget for the retry after an empty, cut-off reply: more room than the first try, or `nothing` when there is no room left."
function retry_tokens(max_tokens::Integer)
    more = max_tokens >= 4000 ? min(2 * max_tokens, 16_000) : min(4 * max_tokens, 4000)
    return more > max_tokens ? more : nothing
end

"""
    call_model(cfg, model, system, user, max_tokens) -> (:ok, text, truncated, reason) | (:err, message)

One chat request. The slow part; `@ai_hint` runs it in a background task. A local endpoint
(localhost, for example Ollama) does not need an API key.
"""
function call_model(cfg::AIFeedbackConfig, model, system, user, max_tokens)
    s = model_settings(cfg, model)
    s.backend in BACKENDS ||
        return (:err, "Unknown backend \"$(s.backend)\" for model $model.")
    s.auth in AUTH_STYLES ||
        return (:err, "Unknown auth style \"$(s.auth)\" for model $model.")
    key = env_value(s.env_key)
    url = isempty(s.url) ? env_value(s.env_url) : s.url
    isempty(url) &&
        return (:err, "Set the `$(s.env_url)` environment variable and restart Julia.")
    if isempty(key)
        is_local_url(url) ||
            return (:err, "Set the `$(s.env_key)` environment variable and restart Julia.")
        key = "none"
    end
    # HTTP.jl 2 renamed the overall-timeout keyword.
    timeouts =
        pkgversion(HTTP) >= v"2" ? (; request_timeout=s.timeout) : (; readtimeout=s.timeout)
    tokens = max_tokens
    for attempt in 1:2
        body = build_body(s, model, system, user, tokens)
        r = try
            HTTP.post(
                endpoint_url(s.backend, url),
                auth_headers(s, key),
                body;
                status_exception=false,
                connect_timeout=10,
                timeouts...,
            )
        catch e
            e isa InterruptException && rethrow()
            e isa HTTP.TimeoutError && return (
                :err,
                "The hint service did not reply within $(s.timeout) s. Slow or local models may need a larger `timeout` in `AIFeedbackConfig`.",
            )
            return (:err, "Hint service unreachable.")
        end
        r.status in (401, 403) && return (
            :err,
            "Your API key was rejected (status $(r.status)). Check `$(s.env_key)`.",
        )
        r.status == 200 || return (:err, "Hint service error (status $(r.status)).")
        text, truncated, reason = try
            parse_reply(s.backend, JSON.parse(String(r.body)))
        catch e
            e isa InterruptException && rethrow()
            return (
                :err,
                "The hint service replied, but not in the expected $(s.backend === :anthropic ? "Anthropic Messages" : "chat completions") format. Check `backend` and the endpoint URL.",
            )
        end
        if isempty(text)
            # Reasoning models can spend the whole token budget thinking: retry once with more room.
            more = retry_tokens(max_tokens)
            if attempt == 1 && truncated && more !== nothing
                tokens = more
                continue
            end
            return (
                :err,
                "The AI returned an empty reply (stop reason: $reason). A reasoning model may need a larger `max_tokens` or `extra_body = Dict(\"reasoning_effort\" => \"none\")`.",
            )
        end
        return (:ok, text, truncated, reason)
    end
end

"""
    request_hint(cfg, exercise_id, response; model = nothing) -> (:ok, hint) | (:err, message)

Ask the model for a hint (no caching). Handy to preview a hint from the instructor notebook or REPL.
See [`request_result`](@ref) for the full result including rubric verdicts.
"""
function request_hint(cfg::AIFeedbackConfig, exercise_id, response; model=nothing)
    h = request_result(cfg, exercise_id, response; model)
    return h.status === :ok ? (:ok, h.text) : (:err, h.message)
end
