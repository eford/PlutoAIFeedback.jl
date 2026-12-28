# Error explainer: `@bind ai_err ai_error_button(paif_cfg)` plus `@explain_error(paif_cfg, ai_err)`. Nothing else in the package
# depends on this file. On a click the browser sends every cell's code, error text and dependencies to the notebook's own
# Julia process. Julia then picks the cell to explain and sends the model only that cell and the cells it depends on.

const EXPLAIN_MAX_TOKENS = 1500
const EXPLAIN_MAX_CALLS = 20            # default for "max_calls": model calls per session
const EXPLAIN_COOLDOWN = 10.0           # default for "cooldown": seconds between model calls
const EXPLAIN_CODE_CHARS = 6000         # the failing cell
const EXPLAIN_ERROR_CHARS = 6000        # message and stack trace; the end is cut, because the first frames matter most
const EXPLAIN_CONTEXT_CHARS = 12_000    # the cells it depends on (about 3000 tokens, the size Pluto's own AI prompt aims for)

"""
`explain_error` in the data file's `defaults` (or the keyword of `AIFeedbackConfig`): `false` switches the explainer off, and
`{"max_calls": 40, "cooldown": 5}` changes the limits.
"""
function explain_settings(cfg::AIFeedbackConfig)
    s = cfg.data === nothing ? true : get(cfg.data["defaults"], "explain_error", true)
    limits = s isa AbstractDict ? s : Dict{String,Any}()
    return (;
        enabled=s !== false,
        max_calls=get(limits, "max_calls", EXPLAIN_MAX_CALLS),
        cooldown=get(limits, "cooldown", EXPLAIN_COOLDOWN),
    )
end
explain_enabled(cfg::AIFeedbackConfig) = explain_settings(cfg).enabled
function ai_features_shown(cfg::AIFeedbackConfig, feature::Symbol)
    feature === :explain_error ||
        throw(ArgumentError("unknown feature :$feature; the only one is :explain_error"))
    return explain_enabled(cfg) && ai_features_shown(cfg)
end

# --- the button -------------------------------------------------------------------------------------

struct AIErrorButton
    label::String
    second_label::String    # empty: no second button
end

"""
    ai_error_button(paif_cfg; label = "Explain my error", second_opinion = false, second_label = "Ask another model")

The button for [`@explain_error`](@ref): `@bind ai_err ai_error_button(paif_cfg)`. Nothing is sent to a model until it is
clicked. Shows nothing when the instructor has switched the explainer off (`"explain_error": false` in `defaults`) or when no
model is available (see `show_without_model` in [`AIFeedbackConfig`](@ref)).

With `second_opinion = true` and at least two models in the list, a second button asks the next model in the list about the
same error. Its answer appears below the first one. With a single model the second button is left out.
"""
function ai_error_button(
    cfg::AIFeedbackConfig;
    label="Explain my error",
    second_opinion::Bool=false,
    second_label="Ask another model",
)
    ai_features_shown(cfg, :explain_error) || return Base.Docs.HTML("")
    has_second = second_opinion && length(model_options(cfg)) > 1
    return AIErrorButton(String(label), has_second ? String(second_label) : "")
end
Base.get(::AIErrorButton) = nothing

# `window.editor_state` is not a documented Pluto API, so each value read from it has a fallback that uses the page itself.
# When the dependencies are missing (`null`), `report_cells` works them out from the code.
# "Working…" appears at once, because the first click takes a few seconds while Julia compiles. It goes away when the result of
# this click (marked with `data-click`) is on the page, or after a minute if no `@explain_error` cell uses the button.
function Base.show(io::IO, ::MIME"text/html", w::AIErrorButton)
    second = if isempty(w.second_label)
        ""
    else
        """ <button type="button" style="cursor:pointer;min-height:2.4em">$(html_escape(w.second_label))</button>"""
    end
    return print(
        io,
        """<span class="paif-button"><button type="button" style="cursor:pointer;min-height:2.4em">$(html_escape(w.label))</button>$second <span role="status" class="paif-working"></span><script>
  const root = currentScript.parentElement
  root.value = null
  const describe = (cell, nb) => {
    const errored = cell.classList.contains("errored")
    const deps = nb?.cell_dependencies?.[cell.id]
    const body = nb?.cell_results?.[cell.id]?.output?.body
    return {
      id: cell.id,
      code: nb?.cell_inputs?.[cell.id]?.code ?? cell.querySelector("pluto-input .cm-editor")?.CodeMirror?.getValue() ?? cell.querySelector("pluto-input")?.innerText ?? "",
      errored,
      error: errored ? (body?.plain_error ?? cell.querySelector("pluto-output")?.innerText ?? "") : "",
      upstream: deps ? [...new Set(Object.values(deps.upstream_cells_map ?? {}).flat())] : null,
      uses: deps ? Object.keys(deps.upstream_cells_map ?? {}) : null,
      defines: deps ? Object.keys(deps.downstream_cells_map ?? {}) : null,
    }
  }
  const working = root.querySelector(".paif-working")
  let stop = () => {}
  const show_working = (click) => {
    stop()
    working.textContent = "Working…"
    const done = () => { observer.disconnect(); clearTimeout(timer); working.textContent = "" }
    const observer = new MutationObserver(() => {
      if (document.querySelector('.paif-result[data-click^="' + click + ' "]')) done()
    })
    observer.observe(document.querySelector("pluto-notebook") ?? document.body, { childList: true, subtree: true })
    const timer = setTimeout(done, 60000)
    stop = done
  }
  invalidation.then(() => stop())
  let other = 0    // which other model: 1 is the next in the list after the chosen one
  const ask = () => {
    const nb = window.editor_state?.notebook
    const time = String(Date.now())
    const button = root.closest("pluto-cell")?.id ?? ""
    show_working(button + " " + time)
    root.value = {
      time,
      button,
      other,
      cells: Array.from(document.querySelectorAll("pluto-cell"), c => describe(c, nb)),
    }
    root.dispatchEvent(new CustomEvent("input"))
  }
  const [main, second] = root.querySelectorAll("button")
  main.addEventListener("click", () => { other = 0; ask() })
  second?.addEventListener("click", () => { other += 1; ask() })
</script></span>""",
    )
end

# --- reading what the button sent -------------------------------------------------------------------

"One notebook cell as reported by the browser. `upstream` holds positions in the cell list."
struct ReportCell
    id::String
    code::String
    errored::Bool
    error::String
    upstream::Vector{Int}
    uses::Vector{String}
    defines::Vector{String}
end

string_field(d, name) = (x=get(d, name, ""); x isa AbstractString ? String(x) : "")
function strings_field(d, name)
    x = get(d, name, nothing)
    return x isa AbstractVector ? String[s for s in x if s isa AbstractString] : nothing
end

"The cells in a button value, in notebook order. A widget value is untrusted, so anything malformed is skipped."
function report_cells(value::AbstractDict)
    raw = get(value, "cells", nothing)
    raw isa AbstractVector || return ReportCell[]
    raw = [d for d in raw if d isa AbstractDict && !isempty(string_field(d, "id"))]
    index = Dict(string_field(d, "id") => i for (i, d) in enumerate(raw))
    parsed = [Meta.parseall(string_field(d, "code")) for d in raw]
    uses = [
        @something(strings_field(d, "uses"), code_symbols(p)) for (d, p) in zip(raw, parsed)
    ]
    defines = [
        @something(strings_field(d, "defines"), code_definitions(p)) for
        (d, p) in zip(raw, parsed)
    ]
    cells = ReportCell[]
    for (i, d) in enumerate(raw)
        ids = strings_field(d, "upstream")
        upstream = if ids === nothing       # Pluto's dependency graph was not available
            [j for j in eachindex(raw) if !isdisjoint(uses[i], defines[j])]
        else
            [index[id] for id in ids if haskey(index, id)]
        end
        cell = ReportCell(
            string_field(d, "id"),
            string_field(d, "code"),
            get(d, "errored", false) === true,
            string_field(d, "error"),
            sort!(setdiff(upstream, i)),
            uses[i],
            defines[i],
        )
        push!(cells, cell)
    end
    return cells
end

"Every symbol in an expression: a generous stand-in for \"variables this cell uses\"."
function code_symbols(ex)
    names = String[]
    visit(x::Symbol) = push!(names, String(x))
    visit(x::Expr) = foreach(visit, x.args)
    visit(x) = nothing
    visit(ex)
    return unique!(names)
end

"Names a cell defines at top level (variables, functions, types, macros and `@bind` variables)."
function code_definitions(ex)
    names = String[]
    target(x::Symbol) = push!(names, String(x))
    target(x) = nothing
    function target(x::Expr)
        x.head in (:tuple, :parameters) && return foreach(target, x.args)
        x.head in (:call, :where, :(::), :curly, :<:, :...) && return target(x.args[1])
        return nothing
    end
    visit(x) = nothing
    function visit(x::Expr)
        if x.head in (:toplevel, :block, :const, :global)
            foreach(visit, x.args)
        elseif x.head in (:(=), :function, :macro, :abstract, :primitive)
            target(x.args[1])
        elseif x.head === :struct
            target(x.args[2])
        elseif x.head === :macrocall
            x.args[1] === Symbol("@bind") && length(x.args) > 2 && return target(x.args[3])
            visit(last(x.args))
        end
        return nothing
    end
    visit(ex)
    return unique!(names)
end

# --- choosing the cell ------------------------------------------------------------------------------

"All cells that cell `i` depends on, directly or not, in notebook order."
function all_upstream(cells, i)
    seen = Set{Int}()
    todo = copy(cells[i].upstream)
    while !isempty(todo)
        j = pop!(todo)
        j in seen && continue
        push!(seen, j)
        append!(todo, cells[j].upstream)
    end
    return sort!(collect(delete!(seen, i)))
end

"""
    find_target(cells, button, cell) -> Int or String

Position of the cell the `cell` option of [`@explain_error`](@ref) refers to, or a message for the student when there is
nothing to explain. `button` is the id of the button's cell.
"""
function find_target(cells, button, cell)
    here = something(findfirst(c -> c.id == button, cells), length(cells) + 1)
    if cell === :above
        i = findlast(c -> c.errored, view(cells, 1:(here - 1)))
        return something(i, "No cell above this button has an error.")
    elseif cell === :notebook
        i = findfirst(c -> c.errored, cells)
        return something(i, "No cell in this notebook has an error.")
    end
    i = if cell isa Integer && !(cell isa Bool) && cell < 0
        here + cell
    elseif cell isa Symbol
        findfirst(c -> String(cell) in c.defines, cells)
    elseif cell isa AbstractString
        findfirst(c -> c.id == cell, cells)
    else
        throw(
            ArgumentError(
                "@explain_error: `cell` must be :above, :notebook, a negative number, a cell id or a variable name such as :x, got $(repr(cell))",
            ),
        )
    end
    (i === nothing || !checkbounds(Bool, cells, i)) &&
        return "Could not find the cell this button is meant to explain ($(repr(cell)))."
    return cells[i].errored ? Int(i) : "The cell this button explains has no error."
end

"""
Where the error of cell `i` started. One failure makes the cells that depend on it fail too, so this is the first errored
cell upstream that has no errored cell upstream of its own, or `i` itself.
"""
function error_origin(cells, i)
    errored_upstream(j) = filter(k -> cells[k].errored, all_upstream(cells, j))
    candidates = errored_upstream(i)
    first_origin = findfirst(j -> isempty(errored_upstream(j)), candidates)
    return first_origin === nothing ? i : candidates[first_origin]
end

# --- the message to the model -----------------------------------------------------------------------

"Replace string literals assigned to something named like a key, token, secret or password."
function hide_secrets(s::AbstractString)
    return replace(
        s,
        r"((?:key|token|secret|password)\w*\"?\s*\]?\s*(?:=>|=)\s*)\"[^\"\n]*\""i =>
            s"\1\"[removed]\"",
    )
end

"Pluto's internal names and the student's home folder say nothing about the error, so take them out. `id` is the failing cell."
function clean_error(s::AbstractString, id::AbstractString="")
    s = replace(s, r"(?:Main\.)?var\"workspace#\d+\"\.?" => "", r"\bworkspace#\d+\.?" => "")
    s = replace(
        s,
        r"[^\s@]*#==#([0-9a-f-]{36})" =>
            m -> endswith(m, "#==#" * id) ? "this cell" : "another cell",
    )
    return replace(s, homedir() => "~")
end

prompt_text(s, n) = neutralize(trunc_str(hide_secrets(s), n))

"The module holding the notebook's current variables, or `nothing`. The `workspace#` names are internal to Pluto."
function notebook_workspace()
    found = Pair{Int,Symbol}[]
    for name in names(Main; all=true)
        m = match(r"^workspace#(\d+)$", String(name))
        m === nothing || push!(found, parse(Int, m[1]) => name)
    end
    return isempty(found) ? nothing : getglobal(Main, last(maximum(found)))
end

"`name: type, size` for the notebook variables a cell uses. Never their values."
function variable_types(cells, i, workspace)
    workspace isa Module || return String[]
    from_cells = Set(n for c in cells for n in c.defines)
    lines = String[]
    for name in cells[i].uses
        s = Symbol(name)
        (name in from_cells && isdefined(workspace, s)) || continue
        x = getglobal(workspace, s)
        x isa Union{Function,Module,Type} && continue
        type = clean_error(trunc_str(string(typeof(x)), 200))
        push!(lines, "$name: $type" * (x isa AbstractArray ? ", size $(size(x))" : ""))
    end
    return lines
end

"`Name version` for the packages the notebook asked for (not their dependencies)."
function notebook_packages()
    project = Base.active_project()
    (project === nothing || !isfile(project)) && return String[]
    wanted = keys(get(TOML.parsefile(project), "deps", Dict{String,Any}()))
    return sort!([
        "$(id.name) $(something(pkgversion(m), ""))" for
        (id, m) in Base.loaded_modules if id.name in wanted
    ])
end

# Extra information that must never stop an explanation: it depends on Julia and Pluto internals. `invokelatest`, because the
# notebook's variables are newer than the code that is running.
function optional_lines(f)
    try
        return Base.invokelatest(f)
    catch e
        e isa InterruptException && rethrow()
        @debug "left out of the error explanation request" exception = e
        return String[]
    end
end

"The user message for explaining the error of cell `i`."
function explain_user_prompt(
    cells, i; workspace=notebook_workspace, packages=notebook_packages
)
    cell = cells[i]
    function describe(j)
        c = cells[j]
        c.errored || return c.code
        return "$(c.code)\n# This cell has an error: $(clean_error(c.error, c.id))"
    end
    upstream = all_upstream(cells, i)
    note = ""
    if sum(j -> length(describe(j)), upstream; init=0) > EXPLAIN_CONTEXT_CHARS
        if length(upstream) > length(cell.upstream)
            note = "\n(Cells it depends on only indirectly were left out for length.)"
        end
        upstream = cell.upstream
    end
    code = prompt_text(join((describe(j) for j in upstream), "\n\n"), EXPLAIN_CONTEXT_CHARS)
    types = optional_lines(() -> variable_types(cells, i, workspace()))
    pkgs = optional_lines(packages)
    return """
    <error_report>
    Failing cell:
    $(prompt_text(cell.code, EXPLAIN_CODE_CHARS))

    Error:
    $(prompt_text(clean_error(cell.error, cell.id), EXPLAIN_ERROR_CHARS))
    </error_report>

    <notebook_context>
    Pluto notebook, Julia $VERSION. Packages: $(isempty(pkgs) ? "unknown" : join(pkgs, ", "))

    Types of the variables the failing cell uses:
    $(isempty(types) ? "(not available)" : neutralize(join(types, "\n")))

    Cells the failing cell depends on:
    $(isempty(upstream) ? "(none)" : code)$note
    </notebook_context>"""
end

"""
A short name for a cell: its first line that says something. Skips blank lines, `begin`, `let` and a bare opening `md\"\"\"`, because
many cells start that way. Adds the second line when the first is very short.
"""
function cell_label(code::AbstractString; max_chars::Integer=60, short::Integer=12)
    body = replace(code, r"\A\s*(?:begin|let)\b[ \t;]*" => "")
    opener = r"^(?:(?:begin|let|end)\b[ \t;]*|md\"{1,3}|html\"{1,3}|\"{1,3}|[()\[\]{},;]+)$"
    lines = [String(strip(l)) for l in split(body, r"\r?\n")]
    filter!(l -> !isempty(l) && !occursin(opener, l), lines)
    isempty(lines) && return "(empty cell)"
    label = lines[1]
    length(label) < short && length(lines) > 1 && (label *= " … " * lines[2])
    return length(label) <= max_chars ? label : rstrip(first(label, max_chars - 1)) * "…"
end

# --- requests ---------------------------------------------------------------------------------------

"""
What `@explain_error` returns; it displays itself as a box. `hint` is an [`AIHint`](@ref) (`status`, `text`, `message`,
`model`), `cell` the id of the explained cell, `moved` whether the error started in an earlier cell than the one asked about,
`error` the message that was explained, and `click` identifies the click it answers.
"""
Base.@kwdef struct ErrorExplanation
    hint::AIHint
    cell::String = ""
    label::String = ""
    moved::Bool = false
    error::String = ""
    click::String = ""
    other::Bool = false                         # asked with the second button
    earlier::Union{Nothing,AIHint} = nothing    # then: what the first model said about the same error
end

# Once the explained cell runs without an error, or fails with another one, the explanation no longer applies. This cell does not
# depend on that cell, so Pluto does not re-run it: the page watches instead. Pluto numbers its workspace modules anew on every run,
# so those names are ignored in the comparison. Without `window.editor_state` only the end of the error is noticed.
const EXPLANATION_SCRIPT = raw"""<script>
  const root = currentScript.parentElement
  const cell = document.getElementById(root.dataset.cell)
  const content = root.querySelector(".paif-explained")
  const note = root.querySelector(".paif-outdated")
  const message = (s) => s.split("\nStacktrace:")[0].replace(/(Main\.)?var"workspace#\d+"\.?/g, "").trim()
  const update = () => {
    if (cell == null || cell.matches(".running, .queued")) return
    const now = window.editor_state?.notebook?.cell_results?.[cell.id]?.output?.body?.plain_error
    const text = !cell.classList.contains("errored") ? "That cell no longer has an error."
      : now != null && message(now) !== message(root.dataset.error) ? "That cell now has a different error. Click the button again to explain it."
      : ""
    content.hidden = text !== ""
    if (note != null && note.textContent !== text) note.textContent = text
  }
  if (cell != null) {
    let timer = null
    const observer = new MutationObserver(() => { clearTimeout(timer); timer = setTimeout(update, 100) })
    observer.observe(cell, { attributes: true, attributeFilter: ["class"] })
    invalidation.then(() => { observer.disconnect(); clearTimeout(timer) })
    update()
  }
</script>"""

function Base.show(io::IO, ::MIME"text/html", x::ErrorExplanation)
    x.hint.hidden && return print(io, HIDDEN_HTML)
    print(
        io,
        """<div role="status" class="paif-result" data-click="$(html_escape(x.click))" data-cell="$(html_escape(x.cell))" data-error="$(html_escape(x.error))"><div class="paif-explained">""",
    )
    if !isempty(x.cell)
        x.moved && print(
            io, "<p>This error started in an earlier cell, so fix that one first.</p>"
        )
        print(
            io,
            """<p>Explaining the cell <a href="#$(html_escape(x.cell))"><code>$(html_escape(x.label))</code></a></p>""",
        )
    end
    title = "AI explanation"
    x.earlier === nothing || print(io, hint_html(x.earlier; what="explanation", title))
    x.other && (title = "Explanation by another model ($(x.hint.model))")
    print(io, hint_html(x.hint; what="explanation", title))
    print(io, """</div><p class="paif-outdated"></p>""")
    (x.hint.status === :ok || x.earlier !== nothing) &&
        !isempty(x.cell) &&
        print(io, EXPLANATION_SCRIPT)
    return print(io, "</div>")
end
function Base.show(io::IO, x::ErrorExplanation)
    return print(io, "ErrorExplanation(:", x.hint.status, ")")
end

# What to do for one click. `reply_id` identifies the model call and is empty when nothing is to be sent.
struct ExplainRequest
    result::ErrorExplanation    # shown until (or instead of) a reply
    click::String
    reply_id::String
    user::String
    model::String
end
function ExplainRequest(message::AbstractString, click="")
    return ExplainRequest(
        ErrorExplanation(; hint=AIHint(; message), click), click, "", "", ""
    )
end

# Each notebook has its own process, so module-level state is per notebook session. Memory only: no student code on disk.
mutable struct ExplainState
    const lock::ReentrantLock
    const clicks::Dict{String,ExplainRequest}
    const replies::Dict{String,AIHint}
    const resets::Set{String}
    calls::Int
    last_call::Float64
end
function ExplainState()
    return ExplainState(
        ReentrantLock(),
        Dict{String,ExplainRequest}(),
        Dict{String,AIHint}(),
        Set{String}(),
        0,
        -Inf,
    )
end
const EXPLAIN_STATE = ExplainState()

"""
The request for one click. The macro's cell also re-runs when a reply arrives or the model picker changes, so the first
answer for a click is kept: only a new click can cause a new model call.
"""
function explain_request(cfg, value, cell, model; state=EXPLAIN_STATE, now=time())
    explain_enabled(cfg) ||
        return ExplainRequest("The instructor has switched off error explanations.")
    ai_features_shown(cfg) || return ExplainRequest(
        ErrorExplanation(; hint=AIHint(; hidden=true)), "", "", "", ""
    )
    (value isa AbstractDict && !collecting()) || return ExplainRequest("")
    click = join((string_field(value, "button"), get(value, "time", ""), repr(cell)), ' ')
    lock(state.lock) do
        get!(state.clicks, click) do
            return new_request(cfg, value, cell, model, click, state, now)
        end
    end
end

function new_request(cfg, value, cell, model, click, state, now)
    cells = report_cells(value)
    asked = find_target(cells, string_field(value, "button"), cell)
    asked isa Integer || return ExplainRequest(asked, click)
    i = error_origin(cells, asked)
    user = explain_user_prompt(cells, i)
    primary = resolve_model(cfg, "", model)
    n = get(value, "other", 0)
    second = n isa Integer && n > 0 ? alternate_model(cfg, "", primary, n) : nothing
    model_ = something(second, primary)
    reply_id = explain_reply_id(model_, user)
    # Stays on the page above the second model's answer.
    earlier = if second === nothing
        nothing
    else
        get(state.replies, explain_reply_id(primary, user), nothing)
    end
    explanation(hint) = ErrorExplanation(;
        hint,
        cell=cells[i].id,
        label=cell_label(cells[i].code),
        moved=i != asked,
        error=error_message(cells[i]),
        click,
        other=second !== nothing,
        earlier,
    )
    function not_sent(message)
        earlier === nothing && return ExplainRequest(message, click)
        return ExplainRequest(explanation(AIHint(; message)), click, "", "", "")
    end
    if !haskey(state.replies, reply_id)
        limits = explain_settings(cfg)
        state.calls >= limits.max_calls && return not_sent(
            "Nothing was sent to the AI model, because you have used all $(limits.max_calls) requests for error explanations in this session. To allow more, use the reset button if this notebook has one, or restart the notebook.",
        )
        remaining = state.last_call + limits.cooldown - now
        remaining > 0 && return not_sent(
            "Please wait $(ceil(Int, remaining)) s, then click the button again."
        )
        state.calls += 1
        state.last_call = now
    end
    return ExplainRequest(
        explanation(AIHint(; status=:pending)), click, reply_id, user, model_
    )
end

function explain_reply_id(model, user)
    return bytes2hex(sha256(join((model, EXPLAIN_PROMPT, user), '\0')))
end
error_message(c::ReportCell) = String(first(split(c.error, "\nStacktrace:")))

known_reply(state, r) = lock(() -> get(state.replies, r.reply_id, nothing), state.lock)

function fetch_explanation(cfg, r::ExplainRequest; state=EXPLAIN_STATE)
    isempty(r.reply_id) && return nothing
    hit = known_reply(state, r)
    hit === nothing || return hit
    reply = call_model(cfg, r.model, EXPLAIN_PROMPT, r.user, EXPLAIN_MAX_TOKENS)
    reply[1] === :err && return error_hint(reply[2]; model=r.model)
    h = AIHint(; status=:ok, text=with_truncation(reply[2], reply[3]), model=r.model)
    lock(() -> state.replies[r.reply_id] = h, state.lock)
    return h
end

function explanation_of(r::ExplainRequest, task; state=EXPLAIN_STATE)
    isempty(r.reply_id) && return r.result
    hint = state_of(true, known_reply(state, r), task)
    x = r.result
    return ErrorExplanation(;
        hint, x.cell, x.label, x.moved, x.error, x.click, x.other, x.earlier
    )
end

"""
    @explain_error(paif_cfg, ai_err; cell = :above, model = ai_model)

Explain a Julia error in plain language when the student clicks the button bound to `ai_err`. Use two cells:

    @bind ai_err ai_error_button(paif_cfg)

    @explain_error(paif_cfg, ai_err)

The explanation traces the error to its origin and hints at a fix, without writing the corrected code. `cell` says which error:

- `:above` (default): the nearest cell above the button that has an error.
- `:notebook`: the first cell in the notebook that has an error.
- a negative number: that many cells above the button (`-1` is the cell just above it).
- a cell id, as a string.
- a variable or function name such as `:my_function`: the cell that defines it.

When that cell failed because of an error in a cell it depends on, the earlier error is explained instead.

`model` is a model id, usually the student's choice; `missing` or an unlisted id means the instructor's default.

A click sends the model the failing cell, its error, the code of the cells it depends on, the types (and array sizes) of the
variables it uses, the Julia version and the package list. Values of variables are not sent, except where the code or the
error message shows them. Text assigned to names like `class_key` or `API_KEY` is removed. Nothing is written to disk.
There is a short wait between requests and a limit per session. Both can be changed with `explain_error` in `defaults` or in
[`AIFeedbackConfig`](@ref), and [`ai_error_reset_button`](@ref) lets the student start a new count.
"""
macro explain_error(args...)
    pos, kws = split_macro_args(args)
    length(pos) == 2 ||
        error("@explain_error expects (paif_cfg, ai_err; cell = :above, model = ...)")
    for k in keys(kws)
        k in (:cell, :model) || error("@explain_error: unknown option $k")
    end
    return quote
        let
            cfg_ = $(esc(pos[1]))
            request = $explain_request(
                cfg_,
                $(esc(pos[2])),
                $(esc(get(kws, :cell, QuoteNode(:above)))),
                $(esc(get(kws, :model, nothing))),
            )
            task = $(PlutoLinks).@use_task([request.click, request.reply_id]) do
                $fetch_explanation(cfg_, request)
            end
            $explanation_of(request, task)
        end
    end
end

# --- showing what is sent ---------------------------------------------------------------------------

struct SentText
    text::String
    cell::String
    error::String
end

"""
    ai_error_sent(ai_err; cell = :above)

The text that a click on the button bound to `ai_err` sends to the model, for a cell that shows students what leaves their
computer. Use the same `cell` as in [`@explain_error`](@ref). Disappears once the error is fixed. This only displays: it makes
no request and does not count towards the limit.
"""
function ai_error_sent(value; cell=:above)
    ismissing(value) && return Base.Docs.HTML("")      # the button is hidden
    value isa AbstractDict ||
        return SentText("Nothing yet: click the button first.", "", "")
    cells = report_cells(value)
    asked = find_target(cells, string_field(value, "button"), cell)
    asked isa Integer || return SentText(asked, "", "")
    c = cells[error_origin(cells, asked)]
    return SentText(
        explain_user_prompt(cells, error_origin(cells, asked)), c.id, error_message(c)
    )
end

Base.show(io::IO, x::SentText) = print(io, x.text)
function Base.show(io::IO, ::MIME"text/html", x::SentText)
    isempty(x.cell) && return print(io, "<p><em>$(html_escape(x.text))</em></p>")
    return print(
        io,
        """<div data-cell="$(html_escape(x.cell))" data-error="$(html_escape(x.error))"><div class="paif-explained"><pre style="white-space:pre-wrap">$(html_escape(x.text))</pre></div>""",
        EXPLANATION_SCRIPT,
        "</div>",
    )
end

# --- starting a new count ---------------------------------------------------------------------------

struct AIErrorResetButton
    label::String
end

"""
    ai_error_reset_button(paif_cfg; label = "Allow more explanations")

A button that sets the number of explanations used in this session back to zero. Use two cells:

    @bind ai_more ai_error_reset_button(paif_cfg)

    ai_error_reset(paif_cfg, ai_more)
"""
function ai_error_reset_button(cfg::AIFeedbackConfig; label="Allow more explanations")
    return if ai_features_shown(cfg, :explain_error)
        AIErrorResetButton(String(label))
    else
        Base.Docs.HTML("")
    end
end
Base.get(::AIErrorResetButton) = nothing

# The value is the time of the click, not a count: a count would start again when the page is reloaded.
function Base.show(io::IO, ::MIME"text/html", w::AIErrorResetButton)
    return print(
        io,
        """<span class="paif-button"><button type="button" style="cursor:pointer;min-height:2.4em">$(html_escape(w.label))</button><script>
  const root = currentScript.parentElement
  root.value = null
  root.querySelector("button").addEventListener("click", () => {
    root.value = String(Date.now())
    root.dispatchEvent(new CustomEvent("input"))
  })
</script></span>""",
    )
end

"""
    ai_error_reset(paif_cfg, ai_more)

Start a new count of error explanations when the button bound to `ai_more` is clicked (see [`ai_error_reset_button`](@ref)).
The wait between requests stays. A click counts once, however often the cell runs.
"""
function ai_error_reset(cfg::AIFeedbackConfig, clicked; state=EXPLAIN_STATE)
    limits = explain_settings(cfg)
    (limits.enabled && clicked isa AbstractString && !collecting()) ||
        return Base.Docs.HTML("")
    lock(state.lock) do
        clicked in state.resets && return nothing
        push!(state.resets, clicked)
        state.calls = 0
        return nothing
    end
    return Base.Docs.HTML(
        """<p role="status">New count started: up to $(limits.max_calls) more requests for error explanations. Click the explain button again.</p>""",
    )
end
