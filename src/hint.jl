"Request a result and, on success, store it in the cache and the in-memory log."
function fetch_result(cfg::AIFeedbackConfig, exercise_id, response, model, k; second=false)
    # Collect mode (instructor grading, see grading_collect.jl): write the submission to a file, call no model.
    collecting() && return collect_submission!(exercise_id, response, k)
    t0 = time()
    h = request_result(cfg, exercise_id, response; model)
    h.status === :ok && store_result(cfg, k, exercise_id, h)
    record!(cfg, exercise_id, h; latency=time() - t0, second)
    return h
end

# What a hint cell shows, given the cache hit (or nothing) and the background task.
function state_of(want, hit, task)
    want || return AIHint()
    hit !== nothing && return hit
    task isa Task &&
        istaskfailed(task) &&
        return error_hint(
            "Internal error while preparing the hint: " * sprint(showerror, task.result)
        )
    task isa Task && istaskdone(task) && fetch(task) isa AIHint && return fetch(task)
    return AIHint(; status=:pending)
end

"""
    split_macro_args(args; strict = true) -> (positional, options)

Split a macro's arguments into positional ones and keyword options (`; model = x` or `, model = x`). Shared by the hint macros
(which reject anything else with `strict`) and the grader's static reader (which ignores what it does not understand).
"""
function split_macro_args(args; strict::Bool=true)
    pos, kws = Any[], Dict{Symbol,Any}()
    for a in args
        if a isa Expr && a.head === :parameters
            for kw in a.args
                if kw isa Expr && kw.head in (:kw, :(=))
                    kws[kw.args[1]] = kw.args[2]
                elseif strict
                    error("unsupported macro option: $kw")
                end
            end
        elseif a isa Expr && a.head === :(=)
            kws[a.args[1]] = a.args[2]
        else
            push!(pos, a)
        end
    end
    return pos, kws
end

# The cell body shared by @ai_hint and @ai_code_hint. Every notebook variable it mentions is `esc`aped,
# so Pluto sees the dependencies and re-runs the cell when they change.
function hint_expr(cfg, id, resp, enabled, model, more, feedback=nothing)
    return quote
        let
            cfg_, id_, resp_ = $(esc(cfg)), $(esc(id)), $(esc(resp))
            visible_ = $ai_features_shown(cfg_)
            on_ = visible_ && $(esc(enabled)) === true && !ismissing(resp_)
            blank_ = on_ && !$collecting() && $blank_response(resp_)      # nothing to send yet (collect mode still records it)
            want = on_ && !blank_
            model_ = want ? $resolve_model(cfg_, id_, $(esc(model))) : ""
            k = want ? $cache_key(cfg_, id_, resp_, model_) : ""
            hit = want && !$collecting() ? $cached_result(cfg_, k) : nothing     # collect mode ignores the cache
            need_fetch = want && hit === nothing

            task = $(PlutoLinks).@use_task([k, need_fetch]) do
                need_fetch ? $fetch_result(cfg_, id_, resp_, model_, k) : nothing
            end

            # second opinion: the `n`-th click of the button asks the next model in the instructor's list
            n_ = $(esc(more))
            model2 = if want && n_ isa Integer && n_ > 0
                $alternate_model(cfg_, id_, model_, n_)
            else
                nothing
            end
            want2 = model2 !== nothing
            k2 = want2 ? $cache_key(cfg_, id_, resp_, model2) : ""
            hit2 = want2 && !$collecting() ? $cached_result(cfg_, k2) : nothing
            need_fetch2 = want2 && hit2 === nothing

            task2 = $(PlutoLinks).@use_task([k2, need_fetch2]) do
                if need_fetch2
                    $fetch_result(cfg_, id_, resp_, model2, k2; second=true)
                else
                    nothing
                end
            end

            primary = $state_of(want, hit, task)
            fb_ = $(esc(feedback))
            want &&
                primary.status === :ok &&
                fb_ isa AbstractDict &&
                $safe_record_feedback!(cfg_, id_, k, primary, resp_, fb_)
            hit !== nothing && $note_latest!(cfg_, id_, hit)
            if !visible_
                $AIHint(; hidden=true)
            elseif blank_
                $blank_hint()
            elseif want2
                $with_fields(primary; alt=$state_of(want2, hit2, task2))
            else
                primary
            end
        end
    end
end

"""
    @ai_hint(paif_cfg, exercise_id, response)
    @ai_hint(paif_cfg, exercise_id, response, enabled; model = ai_model, second_opinion = ai_more, feedback = ai_fb)

Put this in its own cell right after the cell that defines `response` (the call may be assigned, `fb_1 = @ai_hint(...)`, so other cells can use the result). It shows the hint (a cached one
immediately; otherwise it is fetched in a background task, the cell shows "Fetching hint…" and re-runs
itself when the task finishes, so other cells keep running). Changing the answer, `enabled` or the model
cancels the old request.

It also *returns* an [`AIHint`](@ref), so `fb = @ai_hint(...)` lets other cells use `fb.met`, `fb.score`, …

- `enabled` defaults to the notebook variable `ai_feedback_on` (the settings checkbox). It may be `missing`
  (a hidden checkbox); only `true` turns hints on. Combine checkboxes with a single `|`, not `||`:
  `false | missing` is `missing`, which `||` would reject.
- `model`: a model id, usually the student's dropdown choice (see [`model_options`](@ref)); `missing`,
  or an id the instructor did not list, means the instructor's default.
- `second_opinion`: the value of `@bind ai_more ai_second_opinion_button(paif_cfg)` (or `ai_button(label)`): the number of clicks. Each click shows an extra box
  with a hint from the next model in the instructor's `defaults.models` (never the same model as the main hint),
  available as `fb.alt`. `missing`, `0` or a single-model setup shows nothing.
- When no model is available, the cell shows nothing, not even saved hints (see `show_without_model` in [`AIFeedbackConfig`](@ref)).
- An empty or whitespace-only answer sends nothing: the result is `:off` with the message "Write an answer first.".
- `feedback`: the value of `@bind ai_fb ai_feedback_widget(paif_cfg, id)`. When the instructor enabled `feedback` for the
  exercise, a thumbs rating or comment on the displayed hint is appended to `ai_feedback_ratings.jsonl` (see the instructor guide in the docs).
  It refers to the main hint, not to a second opinion.
"""
macro ai_hint(args...)
    pos, kws = split_macro_args(args)
    length(pos) in (3, 4) ||
        error("@ai_hint expects (paif_cfg, exercise_id, response[, enabled]; model = ...)")
    for k in keys(kws)
        k in (:model, :second_opinion, :feedback) || error("@ai_hint: unknown option $k")
    end
    return hint_expr(
        pos[1],
        pos[2],
        pos[3],
        length(pos) == 4 ? pos[4] : :ai_feedback_on,
        get(kws, :model, nothing),
        get(kws, :second_opinion, nothing),
        get(kws, :feedback, nothing),
    )
end

"""
    @ai_code_hint(paif_cfg, exercise_id, f, cases[, enabled]; expected = nothing, source = nothing, model = nothing, second_opinion = nothing, feedback = nothing)

Like [`@ai_hint`](@ref), but for a function `f` the student wrote. `cases` is a vector of test inputs, each a
tuple of arguments (or `(args = (..), kwargs = (; ..))`). The function is run on every case (in the notebook's
own process, with a time limit) and the result, error, timing, allocations and type stability are sent to the
model together with the function's source. `expected` (optional) is a vector of the right answers, compared in
Julia; the model is told only whether each case matches.

Student code is run in-process: a function stuck in an infinite loop cannot be interrupted, and the time limit only works
when Julia has more than one thread (`julia -t 2`; with a single thread a loop that never yields blocks the whole session). Pass
`source = "..."` if the source cannot be found automatically.
"""
macro ai_code_hint(args...)
    pos, kws = split_macro_args(args)
    length(pos) in (4, 5) ||
        error("@ai_code_hint expects (paif_cfg, exercise_id, f, cases[, enabled]; ...)")
    for k in keys(kws)
        k in (:expected, :source, :model, :second_opinion, :feedback) ||
            error("@ai_code_hint: unknown option $k")
    end
    payload = :($make_code_payload(
        $(pos[3]),
        $(pos[4]),
        $(get(kws, :expected, nothing)),
        $(get(kws, :source, nothing)),
    ))
    return hint_expr(
        pos[1],
        pos[2],
        payload,
        length(pos) == 5 ? pos[5] : :ai_feedback_on,
        get(kws, :model, nothing),
        get(kws, :second_opinion, nothing),
        get(kws, :feedback, nothing),
    )
end

function make_code_payload(f, cases, expected, source)
    (f === missing || cases === missing) && return missing
    src = source === nothing ? function_source(f) : String(source)
    return CodePayload(
        f,
        Any[c for c in cases],
        expected === nothing ? nothing : Any[e for e in expected],
        src,
    )
end
