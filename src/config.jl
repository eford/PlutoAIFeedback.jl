const BACKENDS = (:anthropic, :openai)
const AUTH_STYLES = (:x_api_key, :bearer, :api_key)

"Model id used when the data file names no model at all (`defaults.model` and `defaults.models` both missing)."
const FALLBACK_MODEL = "claude-haiku-5-5"

"Value of the `anthropic-version` header sent by default (the Messages API requires one)."
const DEFAULT_ANTHROPIC_VERSION = "2023-06-01"

"Default names of the API key and endpoint URL environment variables."
const DEFAULT_ENV_KEY = "PAIF_API_KEY"
const DEFAULT_ENV_URL = "PAIF_URL"

# Earlier versions used these names; they are still read when the generic one is not set.
const LEGACY_ENV = Dict("PAIF_API_KEY" => "FOUNDRY_API_KEY", "PAIF_URL" => "FOUNDRY_URL")

"""
    env_value(name) -> String

The value of environment variable `name` (`""` if unset). The default names `PAIF_API_KEY` / `PAIF_URL` fall back to the
older `FOUNDRY_API_KEY` / `FOUNDRY_URL` when unset or empty.
"""
function env_value(name::AbstractString)
    v = get(ENV, name, "")
    isempty(v) && haskey(LEGACY_ENV, name) && (v = get(ENV, LEGACY_ENV[name], ""))
    return v
end

const EXPLAIN_ERROR_FORM = "true, false or an object with max_calls (a whole number, at least 1) and/or cooldown (seconds, at least 0)"

"Whether `x` is a valid `explain_error` setting (in `defaults` or as a keyword)."
function valid_explain_error(x)
    x isa Bool && return true
    x isa AbstractDict && all(k -> k in ("max_calls", "cooldown"), keys(x)) || return false
    max_calls, cooldown = get(x, "max_calls", 1), get(x, "cooldown", 0)
    return max_calls isa Integer &&
           !(max_calls isa Bool) &&
           max_calls >= 1 &&
           cooldown isa Real &&
           !(cooldown isa Bool) &&
           isfinite(cooldown) &&
           cooldown >= 0
end

"""
    AIFeedbackConfig(dir; class_key, data_url = "", backend = :anthropic, kwargs...)

Everything a notebook needs to give hints. Build one in the notebook's setup cell and name it `paif_cfg` (so it does not clash with a `cfg` used elsewhere); `dir` must be
the notebook's folder (pass `@__DIR__` from the notebook, never from inside the package).
Loads the encrypted data file on construction: downloads `data_url` if non-empty (falling back to
the cached copy `data_file` on failure; `check_setup` warns when that happens), then decrypts it with `class_key`.

    AIFeedbackConfig(dir; models = ["claude-haiku-5-5"], kwargs...)

Without a data file: no `class_key`, no exercises, only the listed models (the same entries as `defaults.models` in the data
file). For notebooks that use [`@explain_error`](@ref) but no hints. Here `explain_error = Dict("max_calls" => 40, "cooldown" => 5)`
changes the explainer's limits (requests per session, and seconds between them; the defaults are 20 and 10).

    AIFeedbackConfig(dir, data::AbstractDict; kwargs...)

The same with the already parsed (decrypted) data, for instructor tools that read `exercises.json` directly; no `class_key`,
`data_url` or `data_file`.

Keyword arguments:
- `class_key`: shared key used to decrypt the data file (see the docs: obfuscation, not security).
- `data_url`: where students download the data file from; `""` uses only the local file.
- `ratings_file`: where student ratings are recorded (default `ai_feedback_ratings.jsonl` in `dir`; only used when the data file enables `feedback`, see the README).
- `data_file`, `cache_file`: default to `ai_feedback_data.bin` and `ai_feedback_cache.jsonl` in `dir` (the cache is append-only JSON Lines).
- `backend`: `:anthropic` (Messages API) or `:openai` (chat completions, including Azure).
- `env_key`, `env_url`: names of the environment variables holding the API key and endpoint URL
  (default `PAIF_API_KEY` / `PAIF_URL`; the older `FOUNDRY_API_KEY` / `FOUNDRY_URL` are still read when those are unset).
- `auth`: how the key is sent: `:x_api_key` (default for `:anthropic`), `:bearer` (default for
  `:openai`), or `:api_key` (Azure OpenAI's `api-key` header).
- `token_param`: name of the output-limit field for `:openai` (default `"max_completion_tokens"`;
  use `"max_tokens"` for older deployments).
- `anthropic_version`: sent as the `anthropic-version` header for `:anthropic` (default `"2023-06-01"`); `""` sends none.
- `extra_body`: extra top-level fields merged into every request, e.g. `Dict("reasoning_effort" => "none")` to stop a local reasoning model from spending the token budget on hidden thinking.
- `timeout`: seconds to wait for each model reply (default 60; local models such as Ollama can need 180 or more).
- `show_without_model`: when no listed model can be used (no key or address, Ollama not running, or only a [`MockServer`](@ref)), the
  buttons, menus and result boxes are hidden. `true` shows them anyway, for demos and debugging. See [`model_available`](@ref).
"""
struct AIFeedbackConfig
    dir::String
    class_key::String
    data_url::String
    data_file::String
    cache_file::String
    backend::Symbol
    env_key::String
    env_url::String
    auth::Symbol
    token_param::String
    anthropic_version::String
    timeout::Int
    extra_body::Dict{String,Any}
    data::Any                        # decrypted data Dict, or nothing
    data_error::Union{Nothing,String}
    data_warning::Union{Nothing,String}   # e.g. the download failed and a possibly stale local copy was used
    cache::Dict{String,AIHint}
    cache_pos::Base.RefValue{Int}    # bytes of the cache file already read
    ratings_file::String
    ratings_last::Dict{String,Any}   # exercise id => last feedback widget value seen (a rating is recorded only when it changes)
    lock::ReentrantLock
    latest::Dict{String,Any}         # id => most recent AIHint shown (in memory only)
    log::Vector{Any}                 # one NamedTuple per request or cache hit (in memory only)
    show_without_model::Bool
end

function AIFeedbackConfig(
    dir::AbstractString;
    class_key::Union{Nothing,AbstractString}=nothing,
    models::Union{Nothing,AbstractVector}=nothing,
    explain_error::Union{Nothing,Bool,AbstractDict}=nothing,
    data_url::AbstractString="",
    data_file::AbstractString=joinpath(dir, "ai_feedback_data.bin"),
    kwargs...,
)
    (class_key === nothing) == (models === nothing) && throw(
        ArgumentError(
            "AIFeedbackConfig needs either `class_key` (a data file with exercises) or `models` (no exercises), not both",
        ),
    )
    if models !== nothing
        isempty(models) && throw(ArgumentError("`models` must list at least one model"))
        explain_error = something(explain_error, true)
        valid_explain_error(explain_error) ||
            throw(ArgumentError("`explain_error` must be $EXPLAIN_ERROR_FORM"))
        data = Dict{String,Any}(
            "version" => "1",
            "defaults" =>
                Dict{String,Any}("models" => models, "explain_error" => explain_error),
            "exercises" => Dict{String,Any}(),
        )
        return AIFeedbackConfig(dir, data; kwargs...)
    end
    explain_error === nothing || throw(
        ArgumentError(
            "`explain_error` goes with `models`; with a data file, set it in the file's `defaults`",
        ),
    )
    data, err, warning = load_data(data_url, data_file, class_key)
    return make_config(
        dir;
        class_key,
        data_url,
        data_file,
        data,
        data_error=err,
        data_warning=warning,
        kwargs...,
    )
end

function AIFeedbackConfig(dir::AbstractString, data::AbstractDict; kwargs...)
    return make_config(
        dir;
        class_key="",
        data_url="",
        data_file=joinpath(dir, "ai_feedback_data.bin"),
        data,
        data_error=nothing,
        data_warning=nothing,
        kwargs...,
    )
end

function make_config(
    dir::AbstractString;
    class_key,
    data_url,
    data_file,
    data,
    data_error,
    data_warning,
    cache_file::AbstractString=joinpath(dir, "ai_feedback_cache.jsonl"),
    ratings_file::AbstractString=joinpath(dir, "ai_feedback_ratings.jsonl"),
    backend::Symbol=:anthropic,
    env_key::AbstractString=DEFAULT_ENV_KEY,
    env_url::AbstractString=DEFAULT_ENV_URL,
    auth::Symbol=backend === :openai ? :bearer : :x_api_key,
    token_param::AbstractString="max_completion_tokens",
    anthropic_version::AbstractString=DEFAULT_ANTHROPIC_VERSION,
    timeout::Integer=60,
    extra_body::AbstractDict=Dict{String,Any}(),
    show_without_model::Bool=false,
)
    backend in BACKENDS ||
        throw(ArgumentError("backend must be one of $BACKENDS, got :$backend"))
    auth in AUTH_STYLES ||
        throw(ArgumentError("auth must be one of $AUTH_STYLES, got :$auth"))
    cfg = AIFeedbackConfig(
        String(dir),
        String(class_key),
        String(data_url),
        String(data_file),
        String(cache_file),
        backend,
        String(env_key),
        String(env_url),
        auth,
        String(token_param),
        String(anthropic_version),
        Int(timeout),
        Dict{String,Any}(string(k) => v for (k, v) in extra_body),
        data,
        data_error,
        data_warning,
        Dict{String,AIHint}(),
        Ref(0),
        String(ratings_file),
        Dict{String,Any}(),
        ReentrantLock(),
        Dict{String,Any}(),
        Any[],
        show_without_model,
    )
    refresh_cache!(cfg)
    return cfg
end

"""
    load_data(data_url, data_file, class_key) -> (data, error_message, warning)

Download (if `data_url` is set), keep the cached copy only if it decrypts, and read `data_file`. Exactly one of `data` and
`error_message` is `nothing`. `warning` is non-`nothing` when a download was requested but failed (or did not decrypt) and the
local file was used instead: that copy may be out of date.
"""
function load_data(
    data_url::AbstractString, data_file::AbstractString, class_key::AbstractString
)
    warning = nothing
    if !isempty(data_url)
        try
            tmp = Downloads.download(data_url, tempname(); timeout=10)
            ai_decode(read(tmp, String), class_key)   # only replace the cached copy with a readable one
            mv(tmp, data_file; force=true)
        catch e
            warning = "Could not download the hint data from $data_url ($(first(sprint(showerror, e), 120)))"
        end
    end
    isfile(data_file) || return (
        nothing,
        "Hint data not found. Check your internet connection and reload.",
        nothing,
    )
    warning === nothing || (
        warning *=
            "; using the local copy $data_file from " *
            Libc.strftime("%Y-%m-%d %H:%M", mtime(data_file)) *
            ", which may be out of date."
    )
    try
        return (ai_decode(read(data_file, String), class_key), nothing, warning)
    catch
        return (nothing, "Hint data could not be read. Re-download the notebook.", nothing)
    end
end

"Version string of the loaded data; part of every cache key so a data update discards old hints."
function data_version(cfg::AIFeedbackConfig)
    return cfg.data === nothing ? "none" : string(cfg.data["version"])
end

"Ids of all exercises in the loaded data."
function exercise_ids(cfg::AIFeedbackConfig)
    return if cfg.data === nothing
        String[]
    else
        sort!(String.(collect(keys(cfg.data["exercises"]))))
    end
end

function Base.show(io::IO, cfg::AIFeedbackConfig)
    n = cfg.data === nothing ? 0 : length(cfg.data["exercises"])
    return print(
        io,
        "AIFeedbackConfig(",
        repr(cfg.dir),
        ", backend = :",
        cfg.backend,
        ", ",
        n,
        " exercises, data version ",
        data_version(cfg),
        ")",
    )
end

"""
    model_entries(cfg) -> Vector{Dict}

The models students may choose from: `defaults.models` in the data file (strings, or objects with
`id`, optional `label`, and optional per-model connection settings, see [`ModelSettings`](@ref)), or just the default model.
An entry with `"ollama": true` is replaced by the models installed on the local Ollama server (or, with an `id`, points that model at it); see [`ollama_models`](@ref).
"""
function model_entries(cfg::AIFeedbackConfig)
    cfg.data === nothing && return Dict{String,Any}[]
    raw = get(cfg.data["defaults"], "models", nothing)
    if raw === nothing || isempty(raw)
        d = get(cfg.data["defaults"], "model", nothing)   # not default_model: its "ollama" alias looks at this very list
        return [Dict{String,Any}("id" => d === nothing ? FALLBACK_MODEL : String(d))]
    end
    entries = Dict{String,Any}[]
    for m in raw
        if m isa AbstractString
            push!(entries, Dict{String,Any}("id" => String(m)))
        elseif get(m, "ollama", false) === true
            append!(entries, expand_ollama_entry(m))
        else
            push!(entries, Dict{String,Any}(string(k) => v for (k, v) in m))
        end
    end
    return unique(e -> e["id"], entries)
end

"Ids of the selectable models."
model_ids(cfg::AIFeedbackConfig) = String[m["id"] for m in model_entries(cfg)]

"The instructor's default model id (from `defaults.model`, where `\"ollama\"` means the preferred installed Ollama model, else the first listed model, else [`FALLBACK_MODEL`](@ref); `validate_exercises` requires one of them)."
function default_model(cfg::AIFeedbackConfig)
    cfg.data === nothing && return FALLBACK_MODEL
    d = get(cfg.data["defaults"], "model", nothing)
    d !== nothing && return model_alias(cfg, String(d))
    raw = get(cfg.data["defaults"], "models", nothing)
    (raw === nothing || isempty(raw)) && return FALLBACK_MODEL
    ids = model_ids(cfg)
    return isempty(ids) ? FALLBACK_MODEL : first(ids)
end

"""
    model_options(paif_cfg) -> Vector{Pair{String,String}}

`id => label` pairs for the instructor's models. Students normally use the labelled picker instead, in the settings cell after the `paif_cfg` cell:

    \$(@bind ai_model ai_model_picker(paif_cfg))

See [`ai_model_picker`](@ref). With one model the picker is hidden and `ai_model` is `missing`, which means "use the default".
"""
function model_options(cfg::AIFeedbackConfig)
    return [m["id"] => String(get(m, "label", m["id"])) for m in model_entries(cfg)]
end

"""
    resolve_model(cfg, exercise_id, requested) -> String

Model for one request: `requested` (e.g. the student's dropdown choice, ignored if `missing`,
empty or not in the instructor's list), else the exercise's `model`, else the default.
"""
function resolve_model(cfg::AIFeedbackConfig, exercise_id, requested=nothing)
    ex = cfg.data === nothing ? nothing : get(cfg.data["exercises"], exercise_id, nothing)
    requested isa AbstractString && requested in model_ids(cfg) && return String(requested)
    return exercise_model(cfg, ex)
end

function exercise_model(cfg, ex)
    return ex !== nothing && haskey(ex, "model") ? model_alias(cfg, String(ex["model"])) : default_model(cfg)
end

"The model id `id` stands for: the alias `\"ollama\"` is the preferred installed Ollama model (else the first other model), anything else is itself."
function model_alias(cfg, id::String)
    id == "ollama" || return id
    id in model_ids(cfg) && return id    # a real model that happens to be called that
    best = ollama_default_id()
    best !== nothing && return best
    others = filter(m -> m != "ollama", model_ids(cfg))
    return isempty(others) ? FALLBACK_MODEL : first(others)
end

default_auth(backend::Symbol) = backend === :openai ? :bearer : :x_api_key

"""
Connection settings for one model: the configuration's values, overlaid with any of these keys set on the
model's entry in `defaults.models`: `backend`, `auth`, `token_param`, `anthropic_version`, `timeout`,
`extra_body`, `env_key`, `env_url`, and `url` (a literal endpoint URL, used instead of the `env_url`
variable; handy for a local server such as `http://localhost:11434/v1`).
Names starting with `gpt-` get some of these automatically, see [`gpt_gateway_settings`](@ref).
"""
struct ModelSettings
    backend::Symbol
    auth::Symbol
    token_param::String
    anthropic_version::String
    timeout::Int
    extra_body::Dict{String,Any}
    env_key::String
    env_url::String
    url::String
end

function Base.:(==)(a::ModelSettings, b::ModelSettings)
    return all(getfield(a, f) == getfield(b, f) for f in fieldnames(ModelSettings))
end

"""
    gpt_gateway_settings(cfg, model, entry) -> Dict

Settings for a model named `gpt-...` that is listed without saying how to reach it, when the configuration is for Claude: OpenAI's
format at `PAIF_OPENAI_URL`, or else at `/openai/v1` on the gateway that serves Claude under `/anthropic` (the usual Azure layout),
with the same key in an `api-key` header. Empty when it does not apply: another name, an entry with its own `backend`, `url` or
`env_url`, or Anthropic's own API, which serves no such model.
"""
function gpt_gateway_settings(cfg::AIFeedbackConfig, model, entry)
    none = Dict{String,Any}()
    model isa AbstractString && startswith(lowercase(model), "gpt-") || return none
    cfg.backend === :anthropic || return none
    any(k -> haskey(entry, k), ("backend", "url", "env_url")) && return none
    auth = cfg.auth === :x_api_key ? "api_key" : string(cfg.auth)
    settings = Dict{String,Any}("backend" => "openai", "auth" => auth)
    if !isempty(env_value("PAIF_OPENAI_URL"))
        settings["env_url"] = "PAIF_OPENAI_URL"
        return settings
    end
    url = rstrip(env_value(cfg.env_url), '/')
    (isempty(url) || occursin(r"^https?://api\.anthropic\.com([:/]|$)"i, url)) &&
        return none
    gateway = replace(url, r"(/anthropic)?(/v1)?(/messages)?$" => "")
    settings["url"] = gateway * "/openai/v1"
    return settings
end

function model_settings(cfg::AIFeedbackConfig, model=nothing)
    entry =
        model === nothing ? nothing : findfirst(m -> m["id"] == model, model_entries(cfg))
    e = entry === nothing ? Dict{String,Any}() : model_entries(cfg)[entry]
    e = merge(gpt_gateway_settings(cfg, model, e), e)
    backend = Symbol(get(e, "backend", cfg.backend))
    auth = if haskey(e, "auth")
        Symbol(e["auth"])
    else
        (haskey(e, "backend") ? default_auth(backend) : cfg.auth)
    end
    extra = merge(
        cfg.extra_body,
        Dict{String,Any}(string(k) => v for (k, v) in get(e, "extra_body", Dict())),
    )
    return ModelSettings(
        backend,
        auth,
        String(get(e, "token_param", cfg.token_param)),
        String(get(e, "anthropic_version", cfg.anthropic_version)),
        Int(get(e, "timeout", cfg.timeout)),
        extra,
        String(get(e, "env_key", cfg.env_key)),
        String(get(e, "env_url", cfg.env_url)),
        String(get(e, "url", "")),
    )
end

"""
    model_available(paif_cfg) -> Bool

Whether at least one model of this configuration can be used: it has an address, and a key unless the address is local. A
[`MockServer`](@ref) started in the same Julia process does not count, and an Ollama address counts only while Ollama answers and
has a model. No other server is contacted, so a wrong key or an unreachable gateway still counts as available and gives an
error message when used.
"""
function model_available(cfg::AIFeedbackConfig)
    cfg.data === nothing && return usable(model_settings(cfg))
    named = (exercise_model(cfg, ex) for ex in values(cfg.data["exercises"]))
    ids = unique!(vcat(model_ids(cfg), default_model(cfg), collect(String, named)))
    return any(id -> usable(model_settings(cfg, id)), ids)
end

function usable(s::ModelSettings)
    url = isempty(s.url) ? env_value(s.env_url) : s.url
    (isempty(url) || MockServer.is_mock(url)) && return false
    ollama = ollama_base_url()
    startswith(replace(url, "//localhost" => "//127.0.0.1") * "/", ollama * "/") &&
        return ollama_available(; base=ollama)
    return is_local_url(url) || !isempty(env_value(s.env_key))
end

"""
    ai_features_shown(paif_cfg) -> Bool
    ai_features_shown(paif_cfg, :explain_error) -> Bool

Whether the notebook shows the AI features (checkboxes, buttons, menus, results), for text that should appear only with them:

    ai_features_shown(paif_cfg) ? md"Tick the box to get a hint." : md""

`true` when a model is available ([`model_available`](@ref)) or `show_without_model` is set, and always in a grading run, which needs
no model but does need the checkboxes. With `:explain_error`, also `false` when the instructor has switched off the error explainer.
"""
function ai_features_shown(cfg::AIFeedbackConfig)
    return cfg.show_without_model || collecting() || model_available(cfg)
end

"""
    alternate_model(cfg, exercise_id, primary, n) -> Union{Nothing,String}

The model for the `n`-th second opinion: the next listed model after `primary`, cycling through the others
(never `primary` itself). `nothing` when only one model is configured.
"""
function alternate_model(cfg::AIFeedbackConfig, exercise_id, primary, n::Integer)
    ids = model_ids(cfg)
    length(ids) < 2 && return nothing
    i = findfirst(==(primary), ids)
    i === nothing && return ids[mod1(n, length(ids))]
    return ids[mod1(i + ((n - 1) % (length(ids) - 1)) + 1, length(ids))]
end
