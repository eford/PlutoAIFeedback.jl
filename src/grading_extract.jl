# Grading, step 1: find students' notebooks and read their answers WITHOUT running any of their code.
# A Pluto notebook is a plain Julia file; we split it into cells, parse each cell, and look for @ai_hint and
# @ai_code_hint calls. Both macro forms are understood: the package form `@ai_hint(paif_cfg, "id", response, ...)` and the
# older pasted-in form `@ai_hint("id", response, enabled)` (the exercise id is the first string-literal argument).

"""
    Submission

One answer found in one notebook: `student` (folder name), `notebook` (path), `id` (exercise id), `kind` (`:text` or `:code`),
`answer` (the text, or for code the source of the cell defining the function), `status` and `cell` (id of the cell holding the call).
`status` is `:ok`, `:unanswered` (`missing` or empty), or `:needs_run` (the answer is computed, so it can only be read by running the notebook).
`cases` and `expected` hold the source text of those macro arguments for code exercises (display only; nothing is evaluated).
`run_report` and `case_matches` are filled in only by run mode (see `read_collected`); `warnings` then lists why the run-mode record
looks unreliable (missing or wrong signature, duplicate ids, inconsistent matches). Run-mode results are advisory.
"""
struct Submission
    student::String
    notebook::String
    id::String
    kind::Symbol
    answer::String
    status::Symbol
    cell::String
    cases::String
    expected::String
    run_report::Union{Nothing,String}
    case_matches::Vector{Bool}
    warnings::Vector{String}
end
function Submission(student, notebook, id, kind, answer, status, cell, cases, expected)
    return Submission(
        student,
        notebook,
        id,
        kind,
        answer,
        status,
        cell,
        cases,
        expected,
        nothing,
        Bool[],
        String[],
    )
end

"Copy of `s` with some fields replaced (used to fill in run-mode results)."
function with_fields(s::Submission; kw...)
    return Submission((get(kw, f, getfield(s, f)) for f in fieldnames(Submission))...)
end

"Cells of a Pluto notebook file as `id => code`, in file order. Disabled cells are skipped; the trailing package and order blocks are dropped. A plain Julia file counts as a single cell."
function notebook_cells(path::AbstractString)
    text = read(path, String)
    cells = Pair{String,String}[]
    parts = split(text, r"^# ╔═╡ "m)
    length(parts) == 1 && return ["file" => String(strip(text))]      # not a Pluto notebook: the whole file is one cell
    for part in parts[2:end]
        id, _, body = partition(part, '\n')
        id = String(strip(id))
        (id == "Cell order:" || startswith(id, "00000000-0000-0000-0000-")) && continue
        code = replace(body, r"^# ╠═╡ .*$"m => "")                       # cell metadata lines
        code = strip(code)
        startswith(code, "#=╠═╡") && continue                              # disabled cell
        push!(cells, id => String(code))
    end
    return cells
end

function partition(s::AbstractString, c::Char)
    return (
        i=findfirst(c, s);
        i === nothing ? (s, "", "") : (s[1:prevind(s, i)], string(c), s[nextind(s, i):end])
    )
end

function macro_name(x)
    return if x isa Symbol
        x
    else
        (x isa Expr && x.head === :. && x.args[2] isa QuoteNode ? x.args[2].value : nothing)
    end
end

# every macro call named `name` inside `expr`
function find_macrocalls!(out, expr, names)
    if expr isa Expr
        if expr.head === :macrocall && macro_name(expr.args[1]) in names
            push!(out, expr)
        end
        for a in expr.args
            find_macrocalls!(out, a, names)
        end
    end
    return out
end

# positional arguments of a macro call (after the macro name and line number), and its keyword options
macro_args(call::Expr) = split_macro_args(call.args[3:end]; strict=false)

# The text of a literal answer expression, or `nothing` when the expression computes something.
function literal_text(expr)
    expr isa AbstractString && return String(expr)
    if expr isa Expr &&
        expr.head === :macrocall &&
        macro_name(expr.args[1]) in
        (Symbol("@md_str"), Symbol("@html_str"), Symbol("@raw_str"), Symbol("@text_str"))
        lit = expr.args[end]
        return lit isa AbstractString ? String(lit) : nothing
    end
    if expr isa Expr && expr.head === :string && all(a -> a isa AbstractString, expr.args)
        return String(join(expr.args))
    end
    return nothing
end

# The right-hand side of the top-level assignment `name = rhs` in a parsed cell, if any.
function assigned_value(parsed, name::Symbol)
    exprs = parsed isa Expr && parsed.head in (:toplevel, :block) ? parsed.args : [parsed]
    for e in exprs
        e isa Expr && e.head === :(=) && e.args[1] === name && return Some(e.args[2])
    end
    return nothing
end

# Does the cell define a function `name` (function f(...), f(...) = ..., or f = ...)?
function defines_function(parsed, name::Symbol)
    exprs = parsed isa Expr && parsed.head in (:toplevel, :block) ? parsed.args : [parsed]
    for e in exprs
        e isa Expr || continue
        if e.head === :function
            sig = e.args[1]
            while sig isa Expr && sig.head in (:where, :(::))
                sig = sig.args[1]
            end
            sig isa Expr && sig.head === :call && sig.args[1] === name && return true
        elseif e.head === :(=)
            lhs = e.args[1]
            while lhs isa Expr && lhs.head in (:where, :(::))
                lhs = lhs.args[1]
            end
            (
                lhs === name || (lhs isa Expr && lhs.head === :call && lhs.args[1] === name)
            ) && return true
        end
    end
    return false
end

parse_cell(code) =
    try
        Meta.parseall(code)
    catch
        nothing
    end

"""
    extract_submissions(notebook; student = basename(dirname(notebook))) -> Vector{Submission}

All `@ai_hint` / `@ai_code_hint` calls in a notebook with the answers they refer to, read statically (see [`Submission`](@ref)).
"""
function extract_submissions(
    notebook::AbstractString; student::AbstractString=basename(dirname(abspath(notebook)))
)
    cells = [(id, code, parse_cell(code)) for (id, code) in notebook_cells(notebook)]
    out = Submission[]
    for (cell_id, code, parsed) in cells
        parsed === nothing && continue
        for call in
            find_macrocalls!(Expr[], parsed, (Symbol("@ai_hint"), Symbol("@ai_code_hint")))
            kind = macro_name(call.args[1]) === Symbol("@ai_code_hint") ? :code : :text
            pos, kws = macro_args(call)
            i = findfirst(a -> a isa AbstractString, pos)          # the exercise id: first string literal (old or new macro form)
            i === nothing && continue
            id = String(pos[i])
            if kind === :text
                response = i < length(pos) ? pos[i + 1] : nothing
                answer, status = read_response(cells, response)
                push!(
                    out,
                    Submission(
                        String(student),
                        String(notebook),
                        id,
                        :text,
                        answer,
                        status,
                        cell_id,
                        "",
                        "",
                    ),
                )
            else
                f = i < length(pos) ? pos[i + 1] : nothing
                src, status = read_function_source(cells, f)
                cases = i + 1 < length(pos) ? string(pos[i + 2]) : ""
                expected = haskey(kws, :expected) ? string(kws[:expected]) : ""
                push!(
                    out,
                    Submission(
                        String(student),
                        String(notebook),
                        id,
                        :code,
                        src,
                        status,
                        cell_id,
                        cases,
                        expected,
                    ),
                )
            end
        end
    end
    return out
end

function read_response(cells, response)
    response === nothing && return ("", :needs_run)
    response === :missing && return ("", :unanswered)
    text = literal_text(response)
    if text === nothing && response isa Symbol
        for (_, _, parsed) in cells
            parsed === nothing && continue
            rhs = assigned_value(parsed, response)
            rhs === nothing && continue
            rhs = something(rhs)
            rhs === :missing && return ("", :unanswered)
            text = literal_text(rhs)
            text === nothing || break
            return ("", :needs_run)
        end
    end
    text === nothing && return ("", :needs_run)
    text = String(strip(text))
    return (text, isempty(text) ? :unanswered : :ok)
end

function read_function_source(cells, f)
    f isa Symbol || return ("", :needs_run)
    for (_, code, parsed) in cells
        parsed === nothing && continue
        defines_function(parsed, f) && return (code, :ok)
    end
    return ("", :unanswered)                                   # the function is not defined in the notebook
end

# --- discovery ---------------------------------------------------------------------------------------

function glob_regex(g::AbstractString)
    r = replace(g, "." => "\\.")
    r = replace(r, "**/" => "\u0002", "**" => "\u0001", "*" => "[^/]*", "?" => "[^/]")
    return Regex("^" * replace(r, "\u0002" => "(?:.*/)?", "\u0001" => ".*") * "\$")
end

"""
    find_notebooks(student_dir; include = String[], exclude = String[]) -> Vector{String}

Notebook files (`*.jl` mentioning `@ai_hint` or `@ai_code_hint`) under `student_dir`, skipping `.git` and other hidden folders.
`include` and `exclude` are globs relative to `student_dir` (`*`, `**`, `?`); with `include` set, only matching files are kept.
"""
function find_notebooks(dir::AbstractString; include=String[], exclude=String[])
    inc = glob_regex.(include)
    exc = glob_regex.(exclude)
    found = String[]
    for (root, dirs, files) in walkdir(dir)
        filter!(d -> !startswith(d, ".") && d != "node_modules", dirs)
        for f in files
            endswith(f, ".jl") || continue
            path = joinpath(root, f)
            rel = replace(relpath(path, dir), "\\" => "/")
            isempty(inc) || any(r -> occursin(r, rel), inc) || continue
            any(r -> occursin(r, rel), exc) && continue
            text = try
                read(path, String)
            catch
                ""
            end
            (occursin("@ai_hint", text) || occursin("@ai_code_hint", text)) &&
                push!(found, path)
        end
    end
    return sort!(found)
end

"""
    find_students(class_dir) -> Vector{Pair{String,String}}

`student id => folder` pairs. If `class_dir` itself is one repository (has a `.git` entry or notebooks directly inside) it is a single student;
otherwise each non-hidden subfolder is one student, named by its folder.
"""
function find_students(dir::AbstractString)
    dir = abspath(dir)
    if ispath(joinpath(dir, ".git")) || any(f -> endswith(f, ".jl"), readdir(dir))
        return [basename(dir) => dir]
    end
    return [
        d => joinpath(dir, d) for
        d in sort(readdir(dir)) if isdir(joinpath(dir, d)) && !startswith(d, ".")
    ]
end
