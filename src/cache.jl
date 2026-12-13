# Hint cache: an in-memory Dict mirrored to an append-only JSON Lines file shared by every notebook in the
# same folder. Line 1 is a header {"format":2}; every other line is one entry:
#   {"k": <key>, "id": <exercise id>, "model": ..., "t": <unix time>, "pkg": <package version>, "h": {<hint fields>}}
# Appending (never rewriting) means notebooks writing at the same time cannot lose each other's entries, and
# a damaged line only loses that one entry. No student text is stored, only a hash of it inside the key.

const CACHE_FORMAT = 2

"Text that identifies a response in the cache key (overridden for code payloads)."
key_text(response) = strip(string(response))

"""
Cache key for one (exercise, answer, model) triple. It includes the data-file `version` (so editing the
exercises discards old hints) and a hash of the package's own prompts (so improving a prompt does too).
"""
function cache_key(cfg::AIFeedbackConfig, exercise_id, response, model=nothing)
    base = string(
        PROMPT_HASH, '\0', data_version(cfg), '\0', exercise_id, '\0', key_text(response)
    )
    if model !== nothing && !isempty(model) && model != resolve_model(cfg, exercise_id)
        base *= '\0' * model
    end
    return bytes2hex(sha256(base))
end

# Read the lines appended since we last looked (only complete lines), skipping the header and damaged lines.
function refresh_cache!(cfg::AIFeedbackConfig)
    lines, pos = read_appended(cfg.cache_file, cfg.cache_pos[])
    for line in lines
        try
            d = JSON.parse(line)
            haskey(d, "k") &&
                haskey(d, "h") &&
                (cfg.cache[String(d["k"])] = hint_from_entry(d["h"]))
        catch
        end
    end
    cfg.cache_pos[] = pos
    return cfg
end

"Look up a hint; on a miss, read what other notebooks appended in the meantime."
cached_result(cfg::AIFeedbackConfig, k) = lock(cfg.lock) do
    haskey(cfg.cache, k) && return cfg.cache[k]
    refresh_cache!(cfg)
    return get(cfg.cache, k, nothing)
end

"Store a result in memory and append it to the cache file. A file that cannot be written only costs persistence."
function store_result(cfg::AIFeedbackConfig, k, exercise_id, h::AIHint)
    stored = with_cached(h)
    lock(cfg.lock) do
        cfg.cache[k] = stored
        try
            line = (;
                k,
                id=String(exercise_id),
                model=h.model,
                t=time(),
                pkg=string(pkgversion(@__MODULE__)),
                h=entry_of(h),
            )
            append_jsonl(cfg.cache_file, (; format=CACHE_FORMAT), line)
        catch e
            @debug "could not write the hint cache" cfg.cache_file exception = e
        end
    end
    return stored
end
