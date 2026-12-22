# Turning (exercise, response, model) into an AIHint: simple hint, or graded in one or two calls.

const RubricItem = NamedTuple{(:points, :text),Tuple{Float64,String}}

"""
    rubric_items(exercise) -> Vector{RubricItem}

Rubric of an exercise from the data file: a string with lines like `1 point — idea` (a line without a
point value counts 1), an array of such strings, or an array of `{"points": 1, "text": "idea"}`.
"""
function rubric_items(ex)
    raw = get(ex, "rubric", nothing)
    raw === nothing && return RubricItem[]
    lines = raw isa AbstractString ? split(raw, '\n') : collect(raw)
    items = RubricItem[]
    for l in lines
        if l isa AbstractDict
            push!(items, (; points=Float64(get(l, "points", 1)), text=String(l["text"])))
        else
            line = strip(string(l))
            isempty(line) && continue
            m = match(r"^(\d+(?:\.\d+)?)\s*points?\s*[—–-]\s*(.*)$"i, line)
            push!(
                items,
                if m === nothing
                    (; points=1.0, text=String(line))
                else
                    (; points=parse(Float64, m.captures[1]), text=String(m.captures[2]))
                end,
            )
        end
    end
    return items
end

"Exercise mode: `\"simple\"` (one hint call), `\"two_call\"` (grade, then write feedback) or `\"one_call\"`."
function exercise_mode(ex)
    return String(get(ex, "mode", isempty(rubric_items(ex)) ? "simple" : "two_call"))
end

"""
    extract_json(text) -> Union{Nothing,AbstractDict}

Parse the model's JSON reply, tolerating code fences and surrounding text. Uses first `{` to last `}`
(not a non-nested regex), because the `feedback` text of one-call mode may itself contain braces.
"""
function extract_json(text::AbstractString)
    clean = replace(String(text), r"```[A-Za-z]*\n?" => "")
    a, b = findfirst('{', clean), findlast('}', clean)
    (a === nothing || b === nothing || b < a) && return nothing
    try
        d = JSON.parse(clean[a:b])
        return d isa AbstractDict ? d : nothing
    catch
        return nothing
    end
end

const CLASSIFICATIONS = ("RESP_ATTEMPT", "RESP_QUESTION", "RESP_GAVEUP", "RESP_OTHER")

"""
    normalize_classification(x) -> String

Canonical classification code for a model's value (case, surrounding whitespace and `-`/space for `_` are tolerated), or `""`
when it is not one of the four codes. An unknown classification means the verdicts cannot be trusted: callers treat the
answer as ungraded.
"""
function normalize_classification(x)
    x isa AbstractString || return ""
    c = replace(uppercase(strip(x)), r"[\s-]+" => "_")
    return c in CLASSIFICATIONS ? c : ""
end

"""
Verdicts and classification from a parsed reply. `met` is `nothing` (ungraded) unless it lines up with the rubric and the
classification is one of the known codes (a missing `classification` key counts as `RESP_ATTEMPT`).
"""
function read_grade(parsed, n_items)
    parsed === nothing && return ("RESP_ATTEMPT", nothing)
    classification = if haskey(parsed, "classification")
        normalize_classification(parsed["classification"])
    else
        "RESP_ATTEMPT"
    end
    isempty(classification) && return ("", nothing)
    met = get(parsed, "met", nothing)
    if n_items > 0 &&
        classification == "RESP_ATTEMPT" &&
        met isa AbstractVector &&
        length(met) == n_items
        return (classification, Bool[v === true for v in met])
    end
    return (
        classification,
        n_items > 0 && classification != "RESP_ATTEMPT" ? fill(false, n_items) : nothing,
    )
end

"Rubric fields of an `AIHint` for verdicts `met` (`nothing` = ungraded)."
function grade_fields(items, met)
    return if met === nothing
        (; met=Bool[], points=Float64[])
    else
        (; met, points=Float64[it.points for it in items])
    end
end

"Is `response` an empty or whitespace-only answer (nothing worth sending to a model)? Code payloads never are."
function blank_response(response)
    (response === nothing || response === missing) && return true
    response isa CodePayload && return false
    text = string(response)
    response isa AbstractString || (text = replace(text, r"```[A-Za-z]*" => ""))     # an empty `md"..."` renders as an empty code fence
    return isempty(strip(text))
end

"The result shown when hints are on but the answer is still empty."
blank_hint() = AIHint(; status=:off, message="Write an answer first.")

function error_hint(msg; model="")
    return AIHint(; status=:error, message=String(msg), model=String(model))
end

exercise_words(cfg, ex) = get(ex, "max_words", cfg.data["defaults"]["max_words"])
exercise_tokens(cfg, ex) = get(ex, "max_tokens", cfg.data["defaults"]["max_tokens"])
function show_scores(cfg, ex)
    return get(ex, "show_scores", get(cfg.data["defaults"], "show_scores", false)) === true
end

function with_truncation(text, truncated)
    return truncated ? text * " …(hint cut short)" : text
end

"""
    request_result(cfg, exercise_id, response; model = nothing) -> AIHint

Run the whole request for one exercise (no cache). `response` is the student's text, or a code payload
(see [`@ai_code_hint`](@ref)). `model` is a requested model id; invalid or missing means the default.
An empty or whitespace-only answer sends nothing and gives an `:off` result.
"""
function request_result(cfg::AIFeedbackConfig, exercise_id, response; model=nothing)
    cfg.data === nothing && return error_hint(cfg.data_error)
    ex = get(cfg.data["exercises"], exercise_id, nothing)
    ex === nothing && return error_hint("No hint is set up for this question.")
    blank_response(response) && return blank_hint()
    m = resolve_model(cfg, exercise_id, model)
    return generate(cfg, ex, response, m)
end

function generate(cfg::AIFeedbackConfig, ex, response::CodePayload, model)
    system, user = code_prompts(cfg, ex, response)
    r = call_model(cfg, model, system, user, exercise_tokens(cfg, ex))
    r[1] === :err && return error_hint(r[2]; model)
    return AIHint(; status=:ok, text=with_truncation(r[2], r[3]), model)
end

function generate(cfg::AIFeedbackConfig, ex, response, model)
    max_words = exercise_words(cfg, ex)
    max_tokens = exercise_tokens(cfg, ex)
    base_system = replace(cfg.data["system_prompt"], "{max_words}" => string(max_words))
    items = rubric_items(ex)
    user = user_prompt(ex, response)
    mode = exercise_mode(ex)
    mode in ("simple", "one_call", "two_call") ||
        return error_hint("Unknown mode \"$mode\" for this exercise.")
    shown = show_scores(cfg, ex)

    if mode == "simple"
        r = call_model(cfg, model, base_system, user, max_tokens)
        r[1] === :err && return error_hint(r[2]; model)
        return AIHint(; status=:ok, text=with_truncation(r[2], r[3]), model)
    end

    if mode == "one_call"
        r = call_model(
            cfg,
            model,
            onecall_prompt(base_system, length(items)),
            user_prompt(ex, response; items),
            max_tokens + 400,
        )
        r[1] === :err && return error_hint(r[2]; model)
        parsed = extract_json(r[2])
        feedback = parsed === nothing ? nothing : get(parsed, "feedback", nothing)
        if parsed === nothing || !(feedback isa AbstractString) || isempty(strip(feedback))
            # unusable JSON: show whatever text came back, ungraded
            return AIHint(; status=:ok, text=with_truncation(strip(r[2]), r[3]), model)
        end
        classification, met = read_grade(parsed, length(items))
        return AIHint(;
            status=:ok,
            text=String(strip(feedback)),
            model,
            classification,
            grade_fields(items, met)...,
            show_score=shown,
        )
    end

    # two_call: grade first, then write feedback conditioned on the grade
    g = call_model(
        cfg, model, grading_prompt(length(items)), user_prompt(ex, response; items), 800
    )
    g[1] === :err && return error_hint(g[2]; model)
    classification, met = read_grade(extract_json(g[2]), length(items))
    fields = grade_fields(items, met)
    r = feedback_call(cfg, ex, model, response, classification, items, met)
    r[1] === :err && return error_hint(r[2]; model)
    return AIHint(;
        status=:ok,
        text=with_truncation(r[2], r[3]),
        model,
        classification,
        fields...,
        show_score=shown,
    )
end

"""
Write the feedback text for a graded answer: a reply fitted to the classification, and for a real attempt the instructor's
prompt plus a "grading result" so the feedback cannot disagree with the verdicts. Returns what `call_model` returns.
"""
function feedback_call(
    cfg::AIFeedbackConfig, ex, model, response, classification, items, met
)
    max_words = exercise_words(cfg, ex)
    base_system = replace(cfg.data["system_prompt"], "{max_words}" => string(max_words))
    fields = grade_fields(items, met)
    score = met === nothing ? nothing : sum(fields.points[fields.met]; init=0.0)
    max = met === nothing ? nothing : sum(fields.points; init=0.0)
    unmet =
        met === nothing ? String[] : [items[i].text for i in eachindex(items) if !met[i]]
    answer = "<student_answer>\n$(neutralize(first(string(response), MAX_RESPONSE_CHARS)))\n</student_answer>"
    question = "Exercise: $(ex["question"])"
    system, fuser = if classification == "RESP_QUESTION"
        reply_prompt_question(max_words), "$question\n\n$answer"
    elseif classification == "RESP_GAVEUP"
        reply_prompt_gaveup(max_words), "$question\n\n$answer"
    elseif classification == "RESP_OTHER"
        reply_prompt_other(), "$question\n\n$answer"
    else
        base_system * grading_suffix(grading_status(score, max, unmet)),
        user_prompt(ex, response)
    end
    return call_model(cfg, model, system, fuser, exercise_tokens(cfg, ex))
end
