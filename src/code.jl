# Feedback on a student's function: run it on instructor-chosen inputs, report what happened.

using InteractiveUtils: InteractiveUtils

"What `@ai_code_hint` hands to the pipeline: the function, test cases, optional expected values, and its source text."
struct CodePayload
    f::Any
    cases::Vector{Any}
    expected::Union{Nothing,Vector{Any}}
    source::String
end

function key_text(p::CodePayload)
    return string("code\0", p.source, "\0", repr(p.cases), "\0", repr(p.expected))
end

"""
    function_source(f) -> String

Source text of the student's function, for the model. For a function defined in a Pluto cell this is
the cell's code as saved in the notebook file; for a function in an ordinary file, the first
expression starting at its line. Returns `""` when it cannot be found (pass `source = "..."` to
[`@ai_code_hint`](@ref) in that case).
"""
function function_source(f)
    ms = try
        collect(methods(f))
    catch
        return ""
    end
    isempty(ms) && return ""
    m = first(ms)
    file, line = string(m.file), Int(m.line)
    try
        if occursin("#==#", file)                       # Pluto cell: "<notebook>.jl#==#<cell id>"
            path, id = split(file, "#==#"; limit=2)
            txt = read(path, String)
            a = findfirst("# ╔═╡ $id", txt)
            a === nothing && return ""
            body = txt[(last(a) + 1):end]
            body = first(split(body, "# ╔═╡"; limit=2))
            body = lstrip(body, ['\n', '\r'])
            return first_expression(body, line)
        elseif isfile(file)
            return first_expression(read(file, String), line)
        end
    catch
    end
    return ""
end

"Text of the first complete expression that starts at line `line` of `src`."
function first_expression(src::AbstractString, line::Integer)
    lines = split(src, '\n'; keepempty=true)
    line = clamp(line, 1, length(lines))
    rest = join(lines[line:end], '\n')
    _, next = Meta.parse(rest, 1; greedy=true)
    return String(strip(rest[1:prevind(rest, next)]))
end

function normalize_case(c::NamedTuple)
    return haskey(c, :args) ? (Tuple(c.args), get(c, :kwargs, (;))) : ((c,), (;))
end
normalize_case(c::Tuple) = (c, (;))
normalize_case(c) = ((c,), (;))

trunc_str(s, n) = (s=string(s); length(s) <= n ? s : first(s, n) * "… (truncated)")

_noop(args...; kwargs...) = nothing
timed_call(f, args, kwargs) = @timed f(args...; kwargs...)

"Run one case; returns a NamedTuple describing what happened. Never throws."
function run_case(f, args, kwargs; timeout=20)
    task = Threads.@spawn try
        a1, a2, a3, a4 = deepcopy(args), deepcopy(args), deepcopy(args), deepcopy(args)   # copies are made outside the timed calls
        t1 = timed_call(f, a1, kwargs)                       # first call: includes compilation
        t2 = timed_call(f, a2, kwargs)                       # second call: steady state
        timed_call(_noop, a3, kwargs)
        base = timed_call(_noop, a4, kwargs)                 # calling overhead of this harness, subtracted below
        (;
            ok=true,
            value=t1.value,
            first_s=t1.time,
            steady_s=t2.time,
            steady_bytes=max(0, t2.bytes - base.bytes),
        )
    catch e
        (; ok=false, error=trunc_lines(sprint(showerror, e, catch_backtrace()), 12))
    end
    if timedwait(() -> istaskdone(task), timeout) === :timed_out
        return (;
            ok=false,
            error="The function was still running after $timeout s and could not be stopped; it may be in an infinite loop. Restart the notebook if Julia stays busy.",
        )
    end
    return fetch(task)
end

function trunc_lines(s, n)
    return (
        ls=split(s, '\n');
        length(ls) <= n ? s : join(ls[1:n], '\n') * "\n… ($(length(ls) - n) more lines)"
    )
end

"Named local variables whose inferred type is not concrete (iteration state like Union{Nothing,Tuple} is ignored)."
function unstable_locals(f, types)
    out = String[]
    try
        for (ci, _) in Base.code_typed(f, types; optimize=false)
            for (name, T) in zip(ci.slotnames, ci.slottypes)
                n = string(name)
                (startswith(n, "@") || startswith(n, "#")) && continue
                T = T isa Core.Const ? typeof(T.val) : T
                T isa Type &&
                    !isconcretetype(T) &&
                    !(T isa Union && Nothing <: T) &&
                    push!(out, "$n::$T")
            end
        end
    catch
    end
    return unique(out)
end

function stability(f, args, kwargs)
    isempty(kwargs) || return ("not checked (keyword arguments)", "")
    types = Base.typesof(args...)
    rts = try
        Base.return_types(f, types)
    catch
        return ("unknown", "")
    end
    locals = unstable_locals(f, types)
    concrete = !isempty(rts) && all(isconcretetype, rts) && isempty(locals)
    warn = try
        trunc_str(
            sprint(io -> InteractiveUtils.code_warntype(io, f, types; debuginfo=:none)),
            2500,
        )
    catch
        ""
    end
    detail =
        "inferred return type $(join(rts, ", "))" *
        (isempty(locals) ? "" : "; non-concrete local variables: " * join(locals, ", "))
    return (
        detail * "; " * (concrete ? "concrete" : "NOT concrete (type instability)"), warn
    )
end

function same_value(a, b)
    try
        return if a isa Number && b isa Number
            isapprox(a, b; rtol=1e-8)
        else
            (
                if a isa AbstractArray{<:Number} &&
                    b isa AbstractArray{<:Number} &&
                    size(a) == size(b)
                    isapprox(a, b; rtol=1e-8)
                else
                    isequal(a, b)
                end
            )
        end
    catch
        return false
    end
end

"""
Run every case of the payload; returns `(report_text, matches)` where `matches` has one `Bool` per case
(whether the result equals the expected value) when expected values were given, else is empty.
"""
function run_cases(p::CodePayload; timeout=20)
    out = String[]
    matches = Bool[]
    for (i, c) in enumerate(p.cases)
        args, kwargs = normalize_case(c)
        push!(
            out,
            "Case $i: arguments = $(trunc_str(repr(args), 300))" *
            (isempty(kwargs) ? "" : ", keywords = $(trunc_str(repr(kwargs), 200))"),
        )
        r = run_case(p.f, args, kwargs; timeout)
        has_expected = p.expected !== nothing && i <= length(p.expected)
        if !r.ok
            push!(out, "  FAILED: " * replace(r.error, "\n" => "\n  "))
            has_expected && push!(matches, false)
            continue
        end
        push!(out, "  returned: $(trunc_str(repr(r.value), 300)) (type $(typeof(r.value)))")
        if has_expected
            ok = same_value(r.value, p.expected[i])
            push!(matches, ok)
            push!(out, "  matches the instructor's expected value: " * (ok ? "yes" : "NO"))
        end
        push!(
            out,
            "  first call $(round(r.first_s * 1000; sigdigits = 3)) ms (includes compilation); steady state $(round(r.steady_s * 1000; sigdigits = 3)) ms, $(r.steady_bytes) bytes allocated per call",
        )
        summary, warn = stability(p.f, args, kwargs)
        push!(out, "  type stability: $summary")
        isempty(warn) ||
            push!(out, "  code_warntype:\n    " * replace(warn, "\n" => "\n    "))
    end
    return (join(out, "\n"), matches)
end

"Plain-text report of running the payload's function on every case."
run_report(p::CodePayload; timeout=20) = first(run_cases(p; timeout))

function code_prompts(cfg::AIFeedbackConfig, ex, p::CodePayload; report=nothing)
    max_words = exercise_words(cfg, ex)
    base = get(cfg.data, "code_system_prompt", DEFAULT_CODE_PROMPT)
    focus = get(ex, "focus", nothing)
    system =
        replace(base, "{max_words}" => string(max_words)) * (
            if focus === nothing
                ""
            else
                "\n- The instructor's priorities for this exercise: " *
                (focus isa AbstractString ? focus : join(focus, "; ")) *
                "."
            end
        )
    context = get(ex, "context", "")
    report = if report !== nothing
        report
    elseif p.f === nothing
        "(not run: this is a review of the source only)"
    else
        run_report(p)
    end
    user =
        (isempty(context) ? "" : "Lab context shown to the student:\n$context\n\n") *
        "Exercise: $(ex["question"])\n\nReference solution (private, never reveal): $(ex["reference"])\n\n" *
        (haskey(ex, "notes") ? "Grading notes (private): $(ex["notes"])\n\n" : "") *
        "<student_code>\n$(neutralize(isempty(p.source) ? "(source not available)" : trunc_str(p.source, 6000)))\n</student_code>\n\n" *
        "<run_report>\n$(neutralize(trunc_str(report, 8000)))\n</run_report>"
    return system, user
end
