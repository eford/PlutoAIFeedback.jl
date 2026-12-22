# --- in-memory statistics

"Remember `h` as the latest result for `id` and append a row to the log. Only what is in the process."
function record!(cfg::AIFeedbackConfig, id, h::AIHint; latency=0.0, second=false)
    lock(cfg.lock) do
        second || (cfg.latest[String(id)] = h)          # a second opinion never replaces the primary hint
        return push!(
            cfg.log,
            (;
                time=time(),
                id=String(id),
                second,
                status=h.status,
                model=h.model,
                cached=h.cached,
                classification=h.classification,
                score=h.score,
                max=h.max,
                latency=latency,
            ),
        )
    end
    return h
end

"Show `h` as the latest result for `id` without adding a log row (used on repeated cache hits)."
function note_latest!(cfg::AIFeedbackConfig, id, h::AIHint)
    return lock(() -> (cfg.latest[String(id)]=h; h), cfg.lock)
end

"""
    ai_summary(paif_cfg) -> Vector{NamedTuple}

Snapshot of the latest result per exercise this session: `(id, status, model, classification, score, max, met)`.
It is a plain snapshot, not reactive. To make a cell react to a result, depend on the value returned by
`@ai_hint` (for example `fb_1a = @ai_hint(...)`), not on this function. Held in memory only; nothing is sent anywhere.
"""
function ai_summary(cfg::AIFeedbackConfig)
    lock(cfg.lock) do
        return [
            (;
                id,
                status=h.status,
                model=h.model,
                classification=h.classification,
                score=h.score,
                max=h.max,
                met=copy(h.met),
            ) for (id, h) in sort!(collect(cfg.latest); by=first)
        ]
    end
end

"""
    ai_log(cfg) -> Vector{NamedTuple}

Every request this session: `(time, id, second, status, model, cached, classification, score, max, latency)`; `second` marks second opinions.
"""
ai_log(cfg::AIFeedbackConfig) = lock(() -> copy(cfg.log), cfg.lock)
