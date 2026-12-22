# Ollama support. A model entry `{"ollama": true}` stands for the models installed on the student's own Ollama server: its address
# comes from the environment (OLLAMA_HOST, as for Ollama itself, and OLLAMA_PORT) and the list from the server's `/api/tags`.

const OLLAMA_DEFAULT_PORT = 11434

"The model family preferred when an Ollama entry names no model: the smallest installed one of this family."
const OLLAMA_PREFERRED_FAMILY = "gemma4"

"How long (seconds) an installed-model list is reused, so a picker redraw does not call the server again; an empty answer is reused only briefly, so a server that was still starting is noticed soon."
const OLLAMA_CACHE_SECONDS = 20
const OLLAMA_CACHE_SECONDS_EMPTY = 3

const OLLAMA_CACHE = Dict{String,Tuple{Float64,Vector{NamedTuple{(:name, :size),Tuple{String,Float64}}}}}()
const OLLAMA_CACHE_LOCK = ReentrantLock()

"""
    ollama_base_url() -> String

Address of the Ollama server, without a path: `http://127.0.0.1:11434` unless the environment says otherwise.
`OLLAMA_HOST` (the variable Ollama itself uses) may be a host, `host:port`, `:port` or a full URL; `OLLAMA_PORT` sets only the port
and wins over a port in `OLLAMA_HOST`. A bind-all address such as `0.0.0.0` is reached as `127.0.0.1`.
"""
function ollama_base_url()
    host = strip(get(ENV, "OLLAMA_HOST", ""))
    scheme = "http"
    m = match(r"^(https?)://(.*)$"i, host)
    if m !== nothing
        scheme = lowercase(m.captures[1])
        host = m.captures[2]
    end
    host = rstrip(String(first(split(host, '/'; limit=2))), '/')
    port = ""
    pm = match(r"^(.*):(\d+)$", host)
    if pm !== nothing && !(startswith(host, "[") && !occursin("]:", host))   # a bare IPv6 address has colons but no port
        host, port = String(pm.captures[1]), String(pm.captures[2])
    end
    (isempty(host) || host in ("0.0.0.0", "::", "[::]")) && (host = "127.0.0.1")
    envport = strip(get(ENV, "OLLAMA_PORT", ""))
    occursin(r"^\d+$", envport) && (port = String(envport))
    isempty(port) && m === nothing && (port = string(OLLAMA_DEFAULT_PORT))
    return scheme * "://" * host * (isempty(port) ? "" : ":" * port)
end

"""
Embedding-only models cannot write hints. A recent Ollama lists each model's `capabilities` (a chat model has `"completion"`); when it
does, believe it, otherwise (an older server) go by the name.
"""
function ollama_is_chat_model(name::AbstractString, capabilities=nothing)
    capabilities isa AbstractVector && !isempty(capabilities) && return "completion" in capabilities
    return !occursin("embed", lowercase(name))
end

"""
    ollama_models(base = ollama_base_url()) -> Vector{NamedTuple{(:name, :size)}}

The chat models installed on the Ollama server at `base`, in the order the server lists them (`name` is the tag to use as a model id, `size`
is bytes). Empty when the server is not running or answers oddly; never throws. The answer is reused for a few seconds.
"""
function ollama_models(base::AbstractString=ollama_base_url())
    lock(OLLAMA_CACHE_LOCK) do
        hit = get(OLLAMA_CACHE, base, nothing)
        if hit !== nothing
            ttl = isempty(hit[2]) ? OLLAMA_CACHE_SECONDS_EMPTY : OLLAMA_CACHE_SECONDS
            time() - hit[1] < ttl && return hit[2]
        end
        models = fetch_ollama_models(base)
        OLLAMA_CACHE[String(base)] = (time(), models)
        return models
    end
end

function fetch_ollama_models(base::AbstractString)
    found = NamedTuple{(:name, :size),Tuple{String,Float64}}[]
    try
        # Generous overall limit: the very first request in a session also compiles the HTTP client (several seconds on a slow disk).
        # A server that is not running refuses the connection at once, so this only matters for one that accepts and then stalls.
        timeouts =
            pkgversion(HTTP) >= v"2" ? (; request_timeout=15) : (; readtimeout=15)
        r = HTTP.get(
            base * "/api/tags"; status_exception=false, connect_timeout=2, timeouts...
        )
        r.status == 200 || return found
        for m in get(JSON.parse(String(r.body)), "models", [])
            name = get(m, "name", get(m, "model", nothing))
            name isa AbstractString && ollama_is_chat_model(name, get(m, "capabilities", nothing)) ||
                continue
            size = get(m, "size", 0)
            push!(found, (; name=String(name), size=size isa Real ? Float64(size) : 0.0))
        end
    catch e
        e isa InterruptException && rethrow()
        @debug "could not list Ollama models" base exception = e
    end
    return found
end

"""
    ollama_preferred(models) -> Union{Nothing,String}

The model to use when none is named: the smallest installed `gemma4` model, else the first one listed, else `nothing`.
"""
function ollama_preferred(models)
    isempty(models) && return nothing
    gemma = filter(m -> startswith(lowercase(m.name), OLLAMA_PREFERRED_FAMILY), models)
    isempty(gemma) && return first(models).name
    return argmin(m -> m.size, gemma).name
end

"The entries a `{\"ollama\": true}` model entry stands for: one for its `id`, or one per installed model (the preferred one first)."
function expand_ollama_entry(e::AbstractDict)
    base = ollama_base_url()
    settings = Dict{String,Any}(string(k) => v for (k, v) in e if k != "ollama")
    get!(settings, "backend", "openai")
    get!(settings, "url", base * "/v1")
    get!(settings, "timeout", 300)        # local models can be slow
    haskey(settings, "id") && return [settings]
    models = ollama_models(base)
    best = ollama_preferred(models)
    ordered = sort(models; by=m -> m.name != best, alg=Base.MergeSort)   # stable: the preferred one first, the rest as listed
    return [
        merge(settings, Dict{String,Any}("id" => m.name, "label" => m.name * " (Ollama)")) for m in ordered
    ]
end

"""
Id of the Ollama model that the alias `\"ollama\"` stands for (see [`ollama_preferred`](@ref)), or `nothing` when no Ollama model is available.
"""
ollama_default_id() = ollama_preferred(ollama_models())

"""
    ollama_available(; base = ollama_base_url()) -> Bool

Whether an Ollama server answers at `base` (`OLLAMA_HOST` / `OLLAMA_PORT`, default `http://127.0.0.1:11434`) and has at least one chat model installed,
that is, whether `{"ollama": true}` models would be usable. Quick (the answer is shared with [`ollama_models`](@ref) and reused for a few seconds) and never throws.

    ollama_available() || (mock = MockServer.start())   # fall back to the mock server
"""
ollama_available(; base::AbstractString=ollama_base_url()) = !isempty(ollama_models(base))
