# Grading, run mode (the reading side): read back what `@ai_hint` / `@ai_code_hint` wrote in a collect run (see ../collect.jl),
# and check it for signs of tampering. Run-mode results are ADVISORY: student code runs in the same process as the driver, so it could
# read the nonce and forge records. The checks below only raise a flag for the instructor.

"Where a notebook's collected submissions live under `collected_dir`."
function collected_file(collected_dir, student, notebook_rel)
    return joinpath(
        collected_dir, student, replace(notebook_rel, r"[\\/]" => "__") * ".jsonl"
    )
end

"Sidecar written by the trusted driver next to a collect file: `{\"nonce\": ..., \"collected_at\": <unix time>, \"status\": ...}`."
collected_meta_file(file) = file * ".meta"

"The driver's sidecar of a collect file as a `Dict`, or `nothing` when it is missing or unreadable."
function collected_meta(file::AbstractString)
    f = collected_meta_file(file)
    isfile(f) || return nothing
    try
        d = JSON.parse(read(f, String))
        return if d isa AbstractDict
            Dict{String,Any}(string(k) => v for (k, v) in d)
        else
            nothing
        end
    catch
        return nothing
    end
end

"""
    collected_at(file) -> Union{Nothing,Float64}

When a collect file was written (unix time): from the driver's sidecar, else the file's modification time, else `nothing`.
"""
function collected_at(file::AbstractString)
    meta = collected_meta(file)
    t = meta === nothing ? nothing : get(meta, "collected_at", nothing)
    t isa Real && return Float64(t)
    return isfile(file) ? mtime(file) : nothing
end

"""
Do the recorded `case_matches` agree with the recorded run report? Each case with an expected value either printed
"matches the instructor's expected value: yes/NO" or FAILED, so the counts must fit.
"""
function matches_consistent(report::AbstractString, matches)
    isempty(matches) && return true
    yes = count(
        _ -> true, eachmatch(r"matches the instructor's expected value: yes", report)
    )
    no = count(_ -> true, eachmatch(r"matches the instructor's expected value: NO", report))
    failed = count(_ -> true, eachmatch(r"^  FAILED:"m, report))
    trues = count(identity, matches)
    falses = length(matches) - trues
    return trues == yes && falses >= no && falses <= no + failed
end

"""
    load_collected(file; nonce = nothing) -> (records, problems)

`records`: the submissions a collect run wrote, by exercise id (a later line replaces an earlier one). `problems`: for ids that look
unreliable, the reasons: no or wrong signature (against `nonce`, by default the one in the driver's sidecar), the id written more
than once, or `case_matches` that disagree with the recorded run report. Advisory only: see the note at the top of this file.
"""
function load_collected(file::AbstractString; nonce=nothing)
    records = Dict{String,Dict{String,Any}}()
    problems = Dict{String,Vector{String}}()
    isfile(file) || return (records, problems)
    if nonce === nothing
        meta = collected_meta(file)
        nonce = meta === nothing ? "" : String(get(meta, "nonce", ""))
    end
    seen = Dict{String,Int}()
    for line in eachline(file)
        d = try
            JSON.parse(line)
        catch
            continue
        end
        d isa AbstractDict && haskey(d, "id") || continue
        rec = Dict{String,Any}(string(k) => v for (k, v) in d)
        id = String(rec["id"])
        seen[id] = get(seen, id, 0) + 1
        why = String[]
        sig = get(rec, "sig", "")
        if isempty(nonce)
            push!(
                why,
                "no integrity data for this collection (not collected by the trusted driver, or its record of the run is missing)",
            )
        elseif !(sig isa AbstractString) || isempty(sig)
            push!(why, "the record has no signature")
        elseif sig != record_signature(nonce, rec)
            push!(why, "the signature does not match the record's content")
        end
        if get(rec, "kind", "") == "code"
            matches = Bool[x === true for x in get(rec, "case_matches", Bool[])]
            matches_consistent(string(get(rec, "run_report", "")), matches) || push!(
                why,
                "the recorded test-case matches disagree with the recorded run report",
            )
        end
        records[id] = rec
        problems[id] = why                         # the latest line decides
    end
    for (id, n) in seen
        n > 1 && push!(problems[id], "the id was recorded $n times in one run")
    end
    filter!(p -> !isempty(last(p)), problems)
    return (records, problems)
end

"""
    read_collected(file; nonce = nothing) -> Dict{String,Dict}

The submissions a collect run wrote, by exercise id (a later line replaces an earlier one). See [`load_collected`](@ref) for the
integrity checks, which are reported separately.
"""
read_collected(file::AbstractString; nonce=nothing) = first(load_collected(file; nonce))
