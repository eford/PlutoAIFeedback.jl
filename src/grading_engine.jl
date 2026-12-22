# Grading, step 2: grade one answer (or one function) against the instructor's rubric, with per-item evidence.

"""
    GradeResult

Instructor-side result for one submission: `status` (`:ok` or `:error` with `message`), `kind`, `model`, `classification`,
`met` / `points` / `evidence` (one entry per rubric item), `case_matches` (code exercises run with expected values),
`feedback` (the AI feedback text), `cached`. `h.score` and `h.max` are computed from `met` and `points`; for code exercises
without a rubric they count the matching cases instead. Unlike [`PlutoAIFeedback.AIHint`](@ref) this holds evidence quotes and is for the
instructor only.
"""
Base.@kwdef struct GradeResult
    status::Symbol = :ok
    kind::Symbol = :text
    message::String = ""
    model::String = ""
    classification::String = ""
    met::Vector{Bool} = Bool[]
    points::Vector{Float64} = Float64[]
    evidence::Vector{String} = String[]
    case_matches::Vector{Bool} = Bool[]
    feedback::String = ""
    cached::Bool = false
end

function rubric_graded(g::GradeResult)
    return !isempty(getfield(g, :met)) &&
           length(getfield(g, :met)) == length(getfield(g, :points))
end

function Base.getproperty(g::GradeResult, name::Symbol)
    if name === :score
        rubric_graded(g) && return sum(getfield(g, :points)[getfield(g, :met)]; init=0.0)
        cm = getfield(g, :case_matches)
        return isempty(cm) ? nothing : Float64(count(cm))
    elseif name === :max
        rubric_graded(g) && return sum(getfield(g, :points); init=0.0)
        cm = getfield(g, :case_matches)
        return isempty(cm) ? nothing : Float64(length(cm))
    end
    return getfield(g, name)
end
function Base.propertynames(g::GradeResult, private::Bool=false)
    return (fieldnames(GradeResult)..., :score, :max)
end
function grade_fields_of(g::GradeResult)
    return (; (n => getfield(g, n) for n in fieldnames(GradeResult))...)
end
function with_grade_fields(g::GradeResult; kw...)
    return GradeResult(; merge(grade_fields_of(g), NamedTuple(kw))...)
end

"What the grader is given for one submission (the answer text or the function's source, plus run-mode results for code)."
struct GradeInput
    kind::Symbol
    answer::String
    run_report::Union{Nothing,String}
    case_matches::Vector{Bool}
end
GradeInput(kind, answer) = GradeInput(kind, String(answer), nothing, Bool[])

"The model for grading: an explicit override, else `defaults.grading_model`, else the default model (the alias `\"ollama\"` means the preferred installed Ollama model, as for `defaults.model`)."
function grading_model(cfg::AIFeedbackConfig; override=nothing)
    override !== nothing && !isempty(override) && return model_alias(cfg, String(override))
    m = get(cfg.data["defaults"], "grading_model", nothing)
    return m === nothing ? default_model(cfg) : model_alias(cfg, String(m))
end

"Does grading this exercise involve a rubric?"
has_rubric(ex) = !isempty(rubric_items(ex))

function rubric_hash(ex)
    return first(
        bytes2hex(
            sha256(join((string(it.points, "|", it.text) for it in rubric_items(ex)), "\n"))
        ),
        12,
    )
end

"""
The run report without what changes from run to run: the timing and allocation lines (and any number followed by `ms`, `s` or
`bytes`), so that re-running a notebook does not miss the grading cache. Returned values, error text and type-stability
verdicts stay.
"""
function stable_report(report::AbstractString)
    lines = [l for l in split(report, '\n') if !occursin(r"^\s*first call ", l)]
    return replace(
        join(lines, "\n"), r"\b\d+(?:\.\d+)?(?:e[-+]?\d+)?\s?(?:ms|s|bytes)\b" => "#"
    )
end

"Cache key for a grade: changes with the answer (the source), rubric, data version, model, prompts and (code) run results, but not with timings."
function grade_key(cfg::AIFeedbackConfig, id, ex, input::GradeInput, model)
    return bytes2hex(
        sha256(
            join(
                (
                    PROMPT_HASH,
                    data_version(cfg),
                    id,
                    rubric_hash(ex),
                    String(input.kind),
                    model,
                    input.answer,
                    stable_report(something(input.run_report, "")),
                    join(Int.(input.case_matches), ","),
                ),
                '\0',
            ),
        ),
    )
end

# --- cache (grading_cache.jsonl, append-only like the hint cache) ----------------------------------

"""
    GradeCache(file)

The append-only grading cache (`grading_cache.jsonl`, JSON Lines like the hint cache): grades keyed by answer, rubric, data version, model,
prompts and (code) run results without timings, so re-running a grade for unchanged answers costs no model calls.
"""
mutable struct GradeCache
    file::String
    entries::Dict{String,GradeResult}
    pos::Int
    lock::ReentrantLock
end

function GradeCache(file::AbstractString)
    return (
        c=GradeCache(String(file), Dict{String,GradeResult}(), 0, ReentrantLock());
        refresh!(c);
        c
    )
end

function result_entry(g::GradeResult)
    return (;
        status=String(g.status),
        kind=String(g.kind),
        model=g.model,
        classification=g.classification,
        met=g.met,
        points=g.points,
        evidence=g.evidence,
        case_matches=g.case_matches,
        feedback=g.feedback,
    )
end

function result_from_entry(d)
    return GradeResult(;
        status=Symbol(get(d, "status", "ok")),
        kind=Symbol(get(d, "kind", "text")),
        model=String(get(d, "model", "")),
        classification=String(get(d, "classification", "")),
        met=Bool[x === true for x in get(d, "met", Bool[])],
        points=Float64[x for x in get(d, "points", Float64[])],
        evidence=String[string(x) for x in get(d, "evidence", String[])],
        case_matches=Bool[x === true for x in get(d, "case_matches", Bool[])],
        feedback=String(get(d, "feedback", "")),
        cached=true,
    )
end

function refresh!(c::GradeCache)
    lines, pos = read_appended(c.file, c.pos)
    for line in lines
        try
            d = JSON.parse(line)
            haskey(d, "k") &&
                haskey(d, "r") &&
                (c.entries[String(d["k"])] = result_from_entry(d["r"]))
        catch
        end
    end
    c.pos = pos
    return c
end

function get_grade(c::GradeCache, k)
    return lock(
        () -> (haskey(c.entries, k) || refresh!(c); get(c.entries, k, nothing)), c.lock
    )
end

function put_grade!(c::GradeCache, k, id, g::GradeResult)
    stored = with_grade_fields(g; cached=true)
    lock(c.lock) do
        c.entries[k] = stored
        return append_jsonl(
            c.file,
            (; format=1, type="grades"),
            (;
                k,
                id=String(id),
                t=time(),
                pkg=string(pkgversion(parentmodule(@__MODULE__))),
                r=result_entry(g),
            );
            create_dir=true,
        )
    end
    return stored
end

# --- grading ---------------------------------------------------------------------------------------

function grading_error(msg; model="", kind=:text)
    return GradeResult(; status=:error, message=String(msg), model=String(model), kind)
end

"""
    grade_input(cfg, exercise_id, input; model, cache = nothing) -> GradeResult

Grade one submission against the exercise's rubric. With a rubric: one call for per-item verdicts with evidence (score computed
here from the point weights), then one for AI feedback conditioned on the grade. Without a rubric: one hint (or code-review) call.
Results are looked up in and stored to `cache` when one is given.
"""
function grade_input(
    cfg::AIFeedbackConfig,
    exercise_id,
    input::GradeInput;
    model,
    cache::Union{Nothing,GradeCache}=nothing,
)
    ex = get(cfg.data["exercises"], exercise_id, nothing)
    ex === nothing && return grading_error(
        "No exercise \"$exercise_id\" in the instructor's exercises.";
        model,
        kind=input.kind,
    )
    key = grade_key(cfg, exercise_id, ex, input, model)
    if cache !== nothing
        hit = get_grade(cache, key)
        hit === nothing || return hit
    end
    g = compute_grade(cfg, ex, input, model)
    g.status === :ok && cache !== nothing && put_grade!(cache, key, exercise_id, g)
    return g
end

function compute_grade(cfg::AIFeedbackConfig, ex, input::GradeInput, model)
    items = rubric_items(ex)
    kind = input.kind
    if input.kind === :code
        payload = CodePayload(nothing, Any[], nothing, input.answer)
        system, user = code_prompts(cfg, ex, payload; report=input.run_report)
    end
    met = nothing
    evidence = String[]
    classification = ""
    if !isempty(items)
        g = call_model(
            cfg,
            model,
            grading_evidence_prompt(length(items)),
            user_prompt(ex, input.answer; items),
            1200,
        )
        g[1] === :err && return grading_error(g[2]; model, kind)
        parsed = extract_json(g[2])
        classification, met, evidence = read_evidence_grade(parsed, length(items))
    end
    # feedback text
    r = if kind === :code
        call_model(cfg, model, system, user, exercise_tokens(cfg, ex))
    elseif !isempty(items)
        feedback_call(cfg, ex, model, input.answer, classification, items, met)
    else
        call_model(
            cfg,
            model,
            replace(
                cfg.data["system_prompt"],
                "{max_words}" => string(exercise_words(cfg, ex)),
            ),
            user_prompt(ex, input.answer),
            exercise_tokens(cfg, ex),
        )
    end
    r[1] === :err && return grading_error(r[2]; model, kind)
    f = grade_fields(items, met)
    return GradeResult(;
        status=:ok,
        kind,
        model,
        classification,
        met=f.met,
        points=f.points,
        evidence=met === nothing ? String[] : evidence,
        case_matches=input.case_matches,
        feedback=with_truncation(r[2], r[3]),
    )
end

"Verdicts and evidence from the grader's JSON; `met` is `nothing` (ungraded) when it does not line up with the rubric or the classification is not one of the known codes."
function read_evidence_grade(parsed, n_items)
    parsed === nothing && return ("RESP_ATTEMPT", nothing, String[])
    classification = if haskey(parsed, "classification")
        normalize_classification(parsed["classification"])
    else
        "RESP_ATTEMPT"
    end
    isempty(classification) && return ("", nothing, String[])      # unknown classification: ungraded, flagged for grading by hand
    list = get(parsed, "items", nothing)
    if list isa AbstractVector &&
        length(list) == n_items &&
        all(x -> x isa AbstractDict, list)
        met = Bool[get(x, "met", false) === true for x in list]
        evidence = String[string(get(x, "evidence", "")) for x in list]
        classification == "RESP_ATTEMPT" || (met = fill(false, n_items))
        return (classification, met, evidence)
    end
    return (classification, nothing, String[])
end

"""
    critique_hint(cfg, exercise_id, answer, hint_seen, result; model) -> String

Optional, instructor-facing: did the hint the student saw mislead them, leak the answer, or contradict the grading? One call.
"""
function critique_hint(
    cfg::AIFeedbackConfig, exercise_id, answer, hint_seen, result::GradeResult; model
)
    ex = cfg.data["exercises"][exercise_id]
    verdicts = if isempty(result.met)
        "(no rubric)"
    else
        join(
            (
                "item $i: " * (result.met[i] ? "met" : "not met") for
                i in eachindex(result.met)
            ),
            "; ",
        )
    end
    user =
        user_prompt(ex, answer; items=rubric_items(ex)) *
        "\n\n<hint_seen>\n$(neutralize(first(string(hint_seen), 2000)))\n</hint_seen>\n\nInstructor grading verdicts: $verdicts"
    r = call_model(cfg, model, CRITIQUE_PROMPT, user, 400)
    return r[1] === :ok ? String(strip(r[2])) : "(critique unavailable: $(r[2]))"
end
