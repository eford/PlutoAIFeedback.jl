# Grading, step 3: join the students' own feedback, plan the run, grade, flag problems.

# --- the students' reactions (thumbs, comments, the hint they saw) ----------------------------------

"""
    student_reactions(student_dir; feedback_glob = "**/*feedback*.txt") -> Dict{String,Vector{Dict}}

Feedback entries by exercise id, oldest first, from `ai_feedback_ratings.jsonl` files and from exported feedback text files
(matching `feedback_glob`) under `student_dir`. Entries present in both (same key, time, rating and comment) count once.
"""
function student_reactions(
    dir::AbstractString; feedback_glob::AbstractString="**/*feedback*.txt"
)
    rx = glob_regex(feedback_glob)
    files = String[]
    for (root, dirs, names) in walkdir(dir)
        filter!(d -> !startswith(d, ".") && d != "node_modules", dirs)
        for n in names
            rel = replace(relpath(joinpath(root, n), dir), "\\" => "/")
            (n == "ai_feedback_ratings.jsonl" || occursin(rx, rel)) &&
                push!(files, joinpath(root, n))
        end
    end
    seen = Set{Tuple}()
    by_id = Dict{String,Vector{Dict{String,Any}}}()
    for r in ai_ratings_load(files...)
        sig = (get(r, "k", ""), get(r, "t", 0), get(r, "rating", 0), get(r, "comment", ""))
        sig in seen && continue
        push!(seen, sig)
        push!(get!(by_id, String(r["id"]), Dict{String,Any}[]), r)
    end
    for v in values(by_id)
        sort!(v; by=r -> (t=get(r, "t", 0); t isa Real && isfinite(t) ? Float64(t) : 0.0))
    end
    return by_id
end

"Summary of one exercise's reactions: `down` (any thumbs down), the latest entry, all comments."
function reaction_summary(entries)
    isempty(entries) && return nothing
    latest = last(entries)
    rating(r) = coerce_rating(get(r, "rating", 0))
    comment(r) = comment_text(get(r, "comment", ""))
    rated = filter(r -> rating(r) != 0, entries)
    return (;
        down=any(r -> rating(r) == -1, entries),
        up=any(r -> rating(r) == 1, entries),
        rating=isempty(rated) ? 0 : rating(last(rated)),
        latest,
        entries,
        comments=String[comment(r) for r in entries if !isempty(comment(r))],
    )
end

# --- the student's copy of the exercise data (cross-check) -------------------------------------------

"A `class_key = \"…\"` (or `CLASS_KEY = \"…\"`) literal found in a student's notebook, or `nothing`."
function find_class_key(notebooks)
    for nb in notebooks
        m = match(
            r"class_key\s*=\s*\"([^\"]+)\"|CLASS_KEY\s*=\s*\"([^\"]+)\"", read(nb, String)
        )
        m === nothing || return String(something(m.captures[1], m.captures[2]))
    end
    return nothing
end

"The data `version` and exercise ids in the student's `ai_feedback_data.bin`, or `nothing` (not found, or the key does not decrypt it)."
function student_data(dir::AbstractString, key)
    key === nothing && return nothing
    for (root, dirs, names) in walkdir(dir)
        filter!(d -> !startswith(d, "."), dirs)
        "ai_feedback_data.bin" in names || continue
        try
            d = ai_decode(read(joinpath(root, "ai_feedback_data.bin"), String), key)
            return (;
                version=string(d["version"]),
                ids=Set(String.(collect(keys(d["exercises"])))),
            )
        catch
        end
    end
    return nothing
end

# Fill in answers and run results that a run-mode collection produced (see grading_collect.jl). Records that look unreliable
# (no or wrong signature, duplicate ids, inconsistent matches) get warnings, which plan_class turns into flags.
function merge_collected(subs, collected_dir, student, notebook_rel)
    collected_dir === nothing && return subs
    got, problems = load_collected(collected_file(collected_dir, student, notebook_rel))
    isempty(got) && return subs
    return map(subs) do sub
        c = get(got, sub.id, nothing)
        c === nothing && return sub
        warnings = String[w for w in get(problems, sub.id, String[])]
        if sub.kind === :text
            answer = String(get(c, "answer", ""))
            return with_fields(
                sub; answer, status=isempty(answer) ? :unanswered : :ok, warnings
            )
        end
        return with_fields(
            sub;
            run_report=String(get(c, "run_report", "")),
            case_matches=Bool[x === true for x in get(c, "case_matches", Bool[])],
            warnings,
        )
    end
end

"The flag raised for an item whose run-mode record looks unreliable."
function unverified_flag(reasons)
    return "Run-mode record unverified or possibly tampered with: " *
           join(reasons, "; ") *
           ". Run-mode scores are advisory; check this item by hand."
end

# --- the plan ---------------------------------------------------------------------------------------

"One submission and what the grader will do with it."
mutable struct ItemReport
    sub::Submission
    reasons::Vector{String}            # why it is graded: "rubric", "code", "thumbs-down"
    skip::String                       # non-empty: not graded, and why
    reaction::Any                      # reaction_summary or nothing
    result::Union{Nothing,GradeResult}
    critique::String
    flags::Vector{String}
    calls::Int                         # model calls this item needs
end

struct StudentReport
    student::String
    dir::String
    notebooks::Vector{String}
    items::Vector{ItemReport}
    notes::Vector{String}
end

struct ClassPlan
    class_dir::String
    cfg::AIFeedbackConfig
    model::String
    students::Vector{StudentReport}
    critique::Bool
end

total_calls(p::ClassPlan) = sum((it.calls for s in p.students for it in s.items); init=0)

"""
    grading_config(exercises_path; kwargs...) -> AIFeedbackConfig

A configuration for grading, built from the instructor's `exercises.json` (the private source of rubrics and reference answers).
Keyword arguments are those of [`AIFeedbackConfig`](@ref) (backend, env_key, env_url, timeout, ...).
"""
function grading_config(exercises_path::AbstractString; kwargs...)
    problems = validate_exercises(exercises_path)
    isempty(problems) || throw(
        ArgumentError("$exercises_path has problems:\n  - " * join(problems, "\n  - "))
    )
    return AIFeedbackConfig(
        mktempdir(), JSON.parse(read(exercises_path, String)); kwargs...
    )
end

"""
    plan_class(class_dir, cfg; model = nothing, include, exclude, feedback_glob, critique = false, class_key = nothing) -> ClassPlan

Read the students' notebooks and feedback (nothing is run, nothing is sent anywhere) and decide what would be graded and how many
model calls that takes. An exercise is graded if it has a rubric, is a code exercise, or the student gave it a thumbs down.
"""
function plan_class(
    class_dir::AbstractString,
    cfg::AIFeedbackConfig;
    model=nothing,
    include=String[],
    exclude=String[],
    feedback_glob="**/*feedback*.txt",
    critique::Bool=false,
    class_key=nothing,
    collected_dir=nothing,
)
    gm = grading_model(cfg; override=model)
    students = StudentReport[]
    for (student, dir) in find_students(class_dir)
        notebooks = find_notebooks(dir; include, exclude)
        notes = String[]
        isempty(notebooks) && push!(notes, "No notebooks with hint cells were found.")
        reactions = student_reactions(dir; feedback_glob)
        theirs = student_data(
            dir, class_key === nothing ? find_class_key(notebooks) : class_key
        )
        if theirs !== nothing && theirs.version != data_version(cfg)
            push!(
                notes,
                "The student's exercise data is version $(theirs.version); yours is $(data_version(cfg)). They may be on an older notebook.",
            )
        end
        items = ItemReport[]
        for nb in notebooks,
            sub in merge_collected(
                extract_submissions(nb; student), collected_dir, student, relpath(nb, dir)
            )

            ex = get(cfg.data["exercises"], sub.id, nothing)
            reaction = reaction_summary(get(reactions, sub.id, Dict{String,Any}[]))
            it = ItemReport(sub, String[], "", reaction, nothing, "", String[], 0)
            isempty(sub.warnings) || push!(it.flags, unverified_flag(sub.warnings))
            if ex === nothing
                it.skip = "Exercise \"$(sub.id)\" is not in your exercises file."
            else
                has_rubric(ex) && push!(it.reasons, "rubric")
                sub.kind === :code && push!(it.reasons, "code")
                reaction !== nothing && reaction.down && push!(it.reasons, "thumbs-down")
                if isempty(it.reasons)
                    it.skip = "Not selected: no rubric, not code, and no thumbs-down."
                elseif sub.status === :unanswered
                    it.skip = "No answer found (the answer is missing or empty)."
                elseif sub.status === :needs_run
                    it.skip = "The answer is computed by the notebook; it can only be read by running it (run mode)."
                else
                    it.calls =
                        (has_rubric(ex) ? 2 : 1) +
                        (critique && reaction !== nothing && reaction.down ? 1 : 0)
                end
            end
            push!(items, it)
        end
        theirs !== nothing && for it in items
            it.sub.id in theirs.ids ||
                isempty(it.skip) && push!(
                    it.flags,
                    "This exercise id is not in the student's own exercise data (older or different notebook?).",
                )
        end
        push!(students, StudentReport(student, dir, notebooks, items, notes))
    end
    return ClassPlan(abspath(class_dir), cfg, gm, students, critique)
end

"A short text summary of a plan: what would be sent, and how many calls."
function describe(p::ClassPlan)
    io = IOBuffer()
    println(io, "Grading plan for ", p.class_dir)
    println(
        io,
        "  model: ",
        p.model,
        "   (nothing has been sent; use yes = true / --yes to grade)",
    )
    n_items = sum(length(s.items) for s in p.students; init=0)
    graded = sum(count(it -> it.calls > 0, s.items) for s in p.students; init=0)
    println(
        io,
        "  ",
        length(p.students),
        " students, ",
        n_items,
        " submissions found, ",
        graded,
        " to grade, ",
        total_calls(p),
        " model calls",
    )
    for s in p.students
        println(
            io,
            "  - ",
            s.student,
            ": ",
            count(it -> it.calls > 0, s.items),
            " to grade of ",
            length(s.items),
            " (",
            join(s.notes, " "),
            ")",
        )
        for it in s.items
            it.calls > 0 ||
                (println(io, "      ", it.sub.id, ": skipped. ", it.skip); continue)
            println(
                io,
                "      ",
                it.sub.id,
                " [",
                join(it.reasons, ", "),
                "] ",
                it.calls,
                " call",
                it.calls == 1 ? "" : "s",
            )
        end
    end
    return String(take!(io))
end

# --- flags -----------------------------------------------------------------------------------------

"Rule-based reasons the instructor may want to look at this item."
function item_flags(cfg::AIFeedbackConfig, it::ItemReport)
    flags = String[]
    g, r = it.result, it.reaction
    ex = get(cfg.data["exercises"], it.sub.id, nothing)
    g === nothing && return flags
    if g.status === :error
        push!(flags, "Grading failed: $(g.message)")
        return flags
    end
    ex !== nothing &&
        has_rubric(ex) &&
        !rubric_graded(g) &&
        push!(
            flags,
            "The grader's verdicts could not be matched to the rubric items; grade this one by hand.",
        )
    sc, mx = g.score, g.max
    r === nothing && return flags
    if sc !== nothing && mx !== nothing && mx > 0
        r.down &&
            sc >= mx &&
            push!(flags, "The student gave a thumbs down but the answer earned full marks.")
        r.rating == 1 &&
            sc <= mx / 2 &&
            push!(
                flags,
                "The student gave a thumbs up but the score is low ($(round(Int, sc))/$(round(Int, mx))).",
            )
    end
    seen = String(get(r.latest, "hint", ""))
    if rubric_graded(g) && !isempty(seen)
        all(g.met) &&
            occursin(
                r"(?i)\b(incomplete|still missing|not yet|does not mention|doesn't mention)\b",
                seen,
            ) &&
            push!(
                flags,
                "The hint the student saw talks about gaps, but every rubric item is met.",
            )
        !any(g.met) &&
            occursin(
                r"(?i)\b(excellent|full marks|fully correct|complete answer)\b", seen
            ) &&
            push!(
                flags,
                "The hint the student saw sounds positive, but no rubric item is met.",
            )
    end
    isempty(r.comments) || push!(flags, "The student left a comment.")
    for (field, mine) in (("prompt_hash", PROMPT_HASH), ("data_version", data_version(cfg)))
        theirs = string(get(r.latest, field, ""))
        !isempty(theirs) &&
            theirs != mine &&
            push!(
                flags,
                "The student's hint was written with a different $(replace(field, "_" => " ")) ($theirs; now $mine).",
            )
    end
    shared = get(r.latest, "answer", nothing)
    shared isa AbstractString &&
        strip(shared) != strip(it.sub.answer) &&
        push!(flags, "The answer has changed since the student rated the hint.")
    return flags
end

# --- running it --------------------------------------------------------------------------------------

"""
    grade_class(plan::ClassPlan; yes = false, cache_file = nothing, inputs = Dict(), progress = identity) -> ClassPlan

Grade everything in the plan. Nothing is sent unless `yes = true`; otherwise this throws. With `cache_only = true` nothing is ever sent: only grades already in the cache are shown. `cache_file` is the grading cache
(`grading_cache.jsonl`). `inputs` maps `(student, notebook, id)` to a ready-made [`GradeInput`](@ref) (run mode results); items
without one are graded from the statically read answer. Each item's `result`, `critique` and `flags` are filled in.
"""
function grade_class(
    plan::ClassPlan;
    yes::Bool=false,
    cache_file=nothing,
    inputs=Dict{Any,GradeInput}(),
    progress=identity,
    cache_only::Bool=false,
)
    if cache_only
        cache = GradeCache(
            if cache_file === nothing
                throw(ArgumentError("cache_only needs cache_file"))
            else
                cache_file
            end,
        )
        for s in plan.students, it in s.items
            if it.calls > 0
                input = get(
                    inputs,
                    (s.student, it.sub.notebook, it.sub.id),
                    GradeInput(
                        it.sub.kind, it.sub.answer, it.sub.run_report, it.sub.case_matches
                    ),
                )
                ex = plan.cfg.data["exercises"][it.sub.id]
                it.result = get_grade(
                    cache, grade_key(plan.cfg, it.sub.id, ex, input, plan.model)
                )
                it.result === nothing &&
                    (it.skip = "Not in the grading cache yet (run grade to produce it).")
                it.result === nothing && (it.calls = 0)
            end
            it.flags = vcat(it.flags, item_flags(plan.cfg, it))
        end
        return plan
    end
    yes || throw(
        ArgumentError(
            "grade_class would send $(total_calls(plan)) model calls; pass yes = true to go ahead (see describe(plan)).",
        ),
    )
    cache = cache_file === nothing ? nothing : GradeCache(cache_file)
    for s in plan.students, it in s.items
        if it.calls > 0
            progress("grading $(s.student) / $(it.sub.id)")
            input = get(
                inputs,
                (s.student, it.sub.notebook, it.sub.id),
                GradeInput(
                    it.sub.kind, it.sub.answer, it.sub.run_report, it.sub.case_matches
                ),
            )
            it.result = grade_input(plan.cfg, it.sub.id, input; model=plan.model, cache)
            if plan.critique &&
                it.reaction !== nothing &&
                it.reaction.down &&
                it.result.status === :ok
                it.critique = critique_hint(
                    plan.cfg,
                    it.sub.id,
                    input.answer,
                    String(get(it.reaction.latest, "hint", "")),
                    it.result;
                    model=plan.model,
                )
            end
        end
        it.flags = vcat(it.flags, item_flags(plan.cfg, it))
    end
    return plan
end
