# The value `@ai_hint` returns: it renders itself as a hint box, and other cells can read its fields.

"""
    AIHint

Result of one hint request. Fields:
- `status`: `:off`, `:pending`, `:ok` or `:error`. `:off` means no request was made: hints are off, or (with `message` "Write an answer first.") they are on but the answer is empty.
- `text`: the hint text (`message` holds the error text when `status === :error`, or the reason for an `:off` result).
- `model`: the model that wrote it.
- `classification`: `""`, or `"RESP_ATTEMPT"`, `"RESP_QUESTION"`, `"RESP_GAVEUP"`, `"RESP_OTHER"` when the exercise is graded.
- `met`: one `Bool` per rubric item (empty when not graded); `points`: the weight of each item.
- `cached`: whether it came from the cache.
- `hidden`: `true` when nothing is shown because no model is available (see `show_without_model` in [`AIFeedbackConfig`](@ref)); `status` is then `:off`.
- `alt`: a second opinion from another model (an `AIHint`), or `nothing`; see the `second_opinion` option of [`@ai_hint`](@ref).

`h.score` and `h.max` are *computed* from `met` and `points` (`nothing` when not graded); they are not stored.

Rubric wording is never stored here, because students can read anything this object holds. Use
`met[i]` and `score` in other cells, for example to show a follow-up when `fb.met[2]` is false.
The score is only *displayed* when the data file sets `show_scores`.
"""
Base.@kwdef struct AIHint
    status::Symbol = :off
    text::String = ""
    message::String = ""
    model::String = ""
    classification::String = ""
    met::Vector{Bool} = Bool[]
    points::Vector{Float64} = Float64[]
    show_score::Bool = false
    cached::Bool = false
    alt::Union{Nothing,AIHint} = nothing
    hidden::Bool = false
end

function graded(h::AIHint)
    return !isempty(getfield(h, :met)) &&
           length(getfield(h, :met)) == length(getfield(h, :points))
end

function Base.getproperty(h::AIHint, name::Symbol)
    if name === :score
        return graded(h) ? sum(getfield(h, :points)[getfield(h, :met)]; init=0.0) : nothing
    elseif name === :max
        return graded(h) ? sum(getfield(h, :points); init=0.0) : nothing
    end
    return getfield(h, name)
end
Base.propertynames(h::AIHint, private::Bool=false) = (fieldnames(AIHint)..., :score, :max)

fields_of(h::AIHint) = (; (name => getfield(h, name) for name in fieldnames(AIHint))...)
"Copy of `h` with some fields replaced."
with_fields(h::AIHint; kwargs...) = AIHint(; merge(fields_of(h), NamedTuple(kwargs))...)
with_cached(h::AIHint, cached=true) = with_fields(h; cached)

# One hint as an HTML box. Our own styling (not Pluto's admonition colours, which fail contrast checks): the border and text use
# `currentColor`, so contrast follows the page's light or dark theme, and errors are dashed and say "unavailable" (not colour alone).
markdown_html(text) = sprint(Markdown.html, Markdown.parse(text))

function box_html(title, body_html; error=false)
    return """<div class="paif-box" style="border:2px $(error ? "dashed" : "solid") currentColor;border-radius:4px;padding:.25em .75em;margin:.5em 0"><p style="font-weight:600;margin:.25em 0">$(html_escape(title))</p>$body_html</div>"""
end

# HTML for one hint; `what` names it in the pending and error boxes.
function hint_html(h::AIHint; what="hint", title="AI hint")
    h.status === :off && return isempty(h.message) ? "" : "<p>$(html_escape(h.message))</p>"
    h.status === :pending &&
        return """<p><span aria-hidden="true">⏳ </span>Fetching $what…</p>"""
    h.status === :error && return box_html(
        "AI $what unavailable",
        markdown_html(h.message * " The lab still works without it.");
        error=true,
    )
    shown = if h.show_score && graded(h) && h.classification == "RESP_ATTEMPT"
        "$title ($(round(Int, h.score)) / $(round(Int, h.max)) points)"
    else
        title
    end
    return box_html(shown, markdown_html(h.text))
end

function result_html(h::AIHint)
    out = hint_html(h)
    if h.alt !== nothing
        a = h.alt
        out *= hint_html(
            a;
            what="second opinion",
            title=isempty(a.model) ? "Second opinion" : "Second opinion ($(a.model))",
        )
    end
    return out
end

# Pluto outlines each cell whose macro uses PlutoHooks (class `hooked_up`, colour and "run" area always visible). It decides that when
# it expands the macro, before the configuration is known, so a result with nothing to show removes the outline with a style.
const HIDDEN_HTML = """<span class="paif-hidden"></span><style>
pluto-cell.hooked_up:has(.paif-hidden) { --pluto-cell-force-color: transparent }
pluto-cell.hooked_up:not(:hover, :focus-within):has(.paif-hidden) > pluto-runarea { opacity: 0 }
</style>"""

# The wrapper is a polite live region, so "Fetching hint…", the hint and errors are announced by screen readers.
function Base.show(io::IO, mime::MIME"text/html", h::AIHint)
    h.hidden && return print(io, HIDDEN_HTML)
    print(io, """<div role="status" class="paif-result">""")
    print(io, result_html(h))
    return print(io, "</div>")
end
function Base.show(io::IO, mime::MIME"text/plain", h::AIHint)
    if h.status === :ok
        print(io, h.text)
    elseif h.status === :error
        print(io, "AI hint unavailable: ", h.message)
    else
        print(io, "AIHint(:", h.status, ")")
    end
end
function Base.show(io::IO, h::AIHint)
    return print(
        io, "AIHint(:", h.status, graded(h) ? ", score $(h.score)/$(h.max)" : "", ")"
    )
end

# --- cache entries (see cache.jl): the payload of one JSON line

function entry_of(h::AIHint)
    return (;
        text=h.text,
        model=h.model,
        classification=h.classification,
        met=h.met,
        points=h.points,
        show_score=h.show_score,
    )
end

function hint_from_entry(d)
    return AIHint(;
        status=:ok,
        text=String(d["text"]),
        model=String(get(d, "model", "")),
        classification=String(get(d, "classification", "")),
        met=Bool[x === true for x in get(d, "met", Bool[])],
        points=Float64[x for x in get(d, "points", Float64[])],
        show_score=get(d, "show_score", false) === true,
        cached=true,
    )
end
