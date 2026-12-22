#!/usr/bin/env julia
# Grading assistant. Usage (from the PlutoAIFeedback folder):
#   julia --project=. bin/paif-grade.jl plan   CLASS_DIR --exercises exercises.json [options]
#   julia --project=. bin/paif-grade.jl grade  CLASS_DIR --exercises exercises.json --yes [options]
#   julia --project=. bin/paif-grade.jl report CLASS_DIR --exercises exercises.json [options]      (cached grades only; never calls a model)
# Options:
#   --out DIR             where reports, the grading cache and collected run-mode data go (default ./grading-out)
#   --model ID            grading model (default: defaults.grading_model, else defaults.model, in exercises.json)
#   --backend NAME        anthropic (default) or openai;  --env-key NAME / --env-url NAME  names of the key and URL variables
#                         (default PAIF_API_KEY / PAIF_URL; the older FOUNDRY_API_KEY / FOUNDRY_URL are still read when those are unset)
#   --timeout SECONDS     per model request (default 120)
#   --include GLOB        only notebooks matching (repeatable);  --exclude GLOB  skip notebooks matching (repeatable)
#   --feedback-glob GLOB  exported student feedback files (default **/*feedback*.txt)
#   --class-key KEY       key for the students' ai_feedback_data.bin cross-check (default: read from their notebooks)
#   --critique            also ask the AI to review the hint a student saw, where they gave a thumbs down
#   --run                 run mode: execute each notebook in a throwaway copy to read computed answers and run code exercises
#                         (needs --pat-env, the PlutoAgentTools folder of pluto-skills; options --enable-bond NAME, --run-timeout SECONDS).
#                         Run-mode results are advisory, and the run is not sandboxed: see the grading guide (docs/src/grading.md) before using it on code you do not trust.
#   --use-collected       also read run-mode data left in OUT/collected by an earlier `grade --run` (printed with its collection date).
#                         Without --run or --use-collected, collected data is never merged. Records the trusted driver did not sign, that
#                         were edited, repeated or inconsistent are flagged as possibly tampered with.
#   --yes                 actually send answers to the model (without it, `grade` only prints the plan)
using PlutoAIFeedback
using PlutoAIFeedback.Grading

const FLAG_OPTIONS = Set(["critique", "run", "yes", "help", "use-collected"])
const VALUE_OPTIONS = Set([
    "exercises",
    "out",
    "model",
    "backend",
    "env-key",
    "env-url",
    "timeout",
    "include",
    "exclude",
    "feedback-glob",
    "class-key",
    "pat-env",
    "enable-bond",
    "run-timeout",
])

"Split `args` into positional arguments and options (a `Dict`; `include` and `exclude` are lists). Throws `ArgumentError` for unknown options or a missing value."
function parse_args(args)
    opts = Dict{String,Any}("include" => String[], "exclude" => String[])
    positional = String[]
    i = 1
    while i <= length(args)
        a = args[i]
        if startswith(a, "--")
            name = a[3:end]
            if name in FLAG_OPTIONS
                opts[name] = true
            elseif name in VALUE_OPTIONS
                i += 1
                i <= length(args) || throw(ArgumentError("option --$name needs a value"))
                if name in ("include", "exclude")
                    push!(opts[name], args[i])
                else
                    (opts[name] = args[i])
                end
            else
                throw(ArgumentError("unknown option --$name"))
            end
        else
            push!(positional, a)
        end
        i += 1
    end
    return positional, opts
end

"Unix time as `YYYY-MM-DD HH:MM` (local time)."
format_time(t) = Libc.strftime("%Y-%m-%d %H:%M", t)

"Print when the run-mode data in `collected` was collected; returns whether there is any."
function describe_collected(collected)
    files = if isdir(collected)
        [
            joinpath(r, f) for (r, _, fs) in walkdir(collected) for
            f in fs if endswith(f, ".jsonl")
        ]
    else
        String[]
    end
    if isempty(files)
        println(
            "  run-mode data: none found in ",
            collected,
            " (run `grade --yes --run` to collect it)",
        )
        return false
    end
    times = [t for t in (collected_at(f) for f in files) if t !== nothing]
    span = if isempty(times)
        "date unknown"
    elseif minimum(times) == maximum(times)
        "collected " * format_time(first(times))
    else
        "collected " * format_time(minimum(times)) * " to " * format_time(maximum(times))
    end
    println(
        "  run-mode data: ",
        length(files),
        " notebook",
        length(files) == 1 ? "" : "s",
        ", ",
        span,
        " (",
        collected,
        "); advisory, flagged where unverified",
    )
    return true
end

function main(args)
    positional, o = try
        parse_args(args)
    catch e
        e isa ArgumentError || rethrow()
        println(e.msg)
        return 2
    end
    if isempty(positional) || haskey(o, "help") || length(positional) < 2
        println(
            "usage: paif-grade (plan|grade|report) CLASS_DIR --exercises exercises.json [options]   (see the top of bin/paif-grade.jl)",
        )
        return haskey(o, "help") ? 0 : 2
    end
    command, class_dir = positional[1], positional[2]
    command in ("plan", "grade", "report") ||
        (println("unknown command $command"); return 2)
    haskey(o, "exercises") || (println("--exercises exercises.json is required"); return 2)
    out = abspath(get(o, "out", "grading-out"))
    kwargs = Dict{Symbol,Any}(
        :backend => Symbol(get(o, "backend", "anthropic")),
        :timeout => parse(Int, get(o, "timeout", "120")),
    )
    haskey(o, "env-key") && (kwargs[:env_key] = o["env-key"])
    haskey(o, "env-url") && (kwargs[:env_url] = o["env-url"])
    cfg = grading_config(o["exercises"]; kwargs...)
    collected = joinpath(out, "collected")
    common = (;
        model=get(o, "model", nothing),
        include=o["include"],
        exclude=o["exclude"],
        feedback_glob=get(o, "feedback-glob", "**/*feedback*.txt"),
        critique=haskey(o, "critique"),
        class_key=get(o, "class-key", nothing),
    )
    if command == "grade" && get(o, "yes", false) && haskey(o, "run")
        haskey(o, "pat-env") || (
            println(
                "--run needs --pat-env PATH (the PlutoAgentTools folder of pluto-skills)",
            );
            return 2
        )
        run_collection(class_dir, collected, o, common)
    end
    # run-mode data is merged only on request: --run or --use-collected (never just because an old folder is lying around)
    merge_collected_data = haskey(o, "run") || haskey(o, "use-collected")
    merge_collected_data = merge_collected_data && describe_collected(collected)
    plan = plan_class(
        class_dir, cfg; common..., collected_dir=merge_collected_data ? collected : nothing
    )
    cache_file = joinpath(out, "grading_cache.jsonl")
    if command == "plan" || (command == "grade" && !get(o, "yes", false))
        print(describe(plan))
        haskey(o, "run") && println(
            "  run mode: during `grade --yes --run` each notebook would be executed in a throwaway copy (to read computed answers and run code exercises).",
        )
        command == "grade" && println("\nNothing was sent. Add --yes to grade.")
        return 0
    end
    plan = if command == "report"
        grade_class(plan; cache_file, cache_only=true)
    else
        grade_class(plan; yes=true, cache_file, progress=msg -> println(stderr, msg))
    end
    files = write_report(plan, out)
    println(
        "Wrote ",
        length(files),
        " files to ",
        out,
        " (open index.html; scores are in scores_long.csv and scores_by_student.csv).",
    )
    return 0
end

# Run mode: hand the list of notebooks to the pluto-skills driver in a separate Julia process (so API keys and the grading
# configuration never reach the students' code), one throwaway copy per notebook.
function run_collection(class_dir, collected, o, common)
    list = tempname() * ".tsv"
    open(list, "w") do io
        for (student, dir) in find_students(class_dir),
            nb in find_notebooks(dir; include=common.include, exclude=common.exclude)

            println(
                io,
                join(
                    (
                        student,
                        dir,
                        relpath(nb, dir),
                        collected_file(collected, student, relpath(nb, dir)),
                    ),
                    '\t',
                ),
            )
        end
    end
    driver = joinpath(@__DIR__, "collect_with_pat.jl")
    cmd = `$(Base.julia_cmd()) --project=$(o["pat-env"]) $driver $list --timeout $(get(o, "run-timeout", "300")) --enable-bond $(get(o, "enable-bond", "ai_feedback_on"))`
    println(
        stderr,
        "run mode: executing notebooks in throwaway copies (",
        countlines(list),
        " notebooks)",
    )
    return run(cmd)
end

abspath(PROGRAM_FILE) == (@__FILE__) && exit(main(ARGS))
