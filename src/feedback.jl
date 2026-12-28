# Student feedback on hints (thumbs up/down, a comment, optionally sharing the answer), recorded to a local
# JSON Lines file and exportable for the instructor. Nothing is ever sent over the network.
#
# Instructor switch, in the data file (per exercise it overrides `defaults`; `false` turns it off):
#   "defaults": {"feedback": {"rating": true, "comment": true, "share_answer": false, "label": "Was this hint helpful?"}}
# No "feedback" key at all means no widget and nothing recorded.

const FEEDBACK_FORMAT = 1

"""
    feedback_settings(paif_cfg, exercise_id) -> Union{Nothing,NamedTuple}

Which feedback inputs to offer for an exercise: `(rating, comment, share_answer, label)`, or `nothing` when feedback is
off. Keys of `defaults.feedback` are overridden by the exercise's own `feedback` object. Unset `rating` and `comment`
default to `true`, `share_answer` to `false` (students can only share their answer if you switch it on).
"""
function feedback_settings(cfg::AIFeedbackConfig, exercise_id)
    cfg.data === nothing && return nothing
    ex = get(cfg.data["exercises"], exercise_id, nothing)
    ex === nothing && return nothing
    d = get(cfg.data["defaults"], "feedback", nothing)
    e = get(ex, "feedback", nothing)
    (d === false || d === nothing) && !(e isa AbstractDict) && return nothing
    e === false && return nothing
    merged = Dict{String,Any}()
    d isa AbstractDict && merge!(merged, Dict{String,Any}(string(k) => v for (k, v) in d))
    e isa AbstractDict && merge!(merged, Dict{String,Any}(string(k) => v for (k, v) in e))
    on(key, default) = get(merged, key, default) === true
    return (;
        rating=on("rating", true),
        comment=on("comment", true),
        share_answer=on("share_answer", false),
        label=String(get(merged, "label", "Was this hint helpful?")),
    )
end

# --- the widget -------------------------------------------------------------------------------------

struct AIFeedbackWidget
    rating::Bool
    comment::Bool
    share_answer::Bool
    label::String
end

"""
    ai_feedback_widget(paif_cfg, exercise_id)

A small input for use with `@bind`: thumbs up / thumbs down buttons, a comment box, and a checkbox to include the
student's answer, each shown only if the instructor enabled it. Pass the bound value to `@ai_hint(...; feedback = ai_fb_1)`.
Shows nothing (and the bound value stays `missing`) when the exercise has no `feedback` setting or no model is available.

    @bind ai_fb_1 ai_feedback_widget(paif_cfg, "my-exercise-id")
"""
function ai_feedback_widget(cfg::AIFeedbackConfig, exercise_id)
    s = feedback_settings(cfg, exercise_id)
    (s === nothing || !ai_features_shown(cfg)) && return Base.Docs.HTML("")
    return AIFeedbackWidget(s.rating, s.comment, s.share_answer, s.label)
end

function Base.show(io::IO, ::MIME"text/html", w::AIFeedbackWidget)
    print(
        io,
        """<div class="paif-feedback" role="group" aria-label="$(html_escape(w.rating ? w.label : "Feedback on this hint"))" style="display:flex;flex-wrap:wrap;gap:.5em 1em;align-items:center;margin:.4em 0;font-size:.9em">""",
    )
    w.rating && print(
        io,
        """<span>$(html_escape(w.label))</span><span>
<button type="button" data-r="1" aria-pressed="false" aria-label="Helpful" title="Helpful" style="cursor:pointer;min-width:2.4em;min-height:2.4em">👍<span class="paif-mark" aria-hidden="true"></span></button>
<button type="button" data-r="-1" aria-pressed="false" aria-label="Not helpful" title="Not helpful" style="cursor:pointer;min-width:2.4em;min-height:2.4em">👎<span class="paif-mark" aria-hidden="true"></span></button></span>""",
    )
    w.comment && print(
        io,
        """<label>Comment (optional) <input type="text" class="paif-comment" size="32"></label><small>Press Enter to save the comment</small>""",
    )
    w.share_answer && print(
        io,
        """<label><input type="checkbox" class="paif-share" style="width:24px;height:24px;min-width:24px;min-height:24px;margin:.2em"> Include my answer when I export my feedback</label>""",
    )
    return print(
        io,
        """<span role="status" class="paif-saved"></span><script>
  const root = currentScript.parentElement
  const state = { rating: 0, comment: "", share_answer: false }
  const saved = root.querySelector(".paif-saved")
  let timer = null
  const send = () => {
    root.value = { ...state }; root.dispatchEvent(new CustomEvent("input"))
    saved.textContent = "Saved"; clearTimeout(timer); timer = setTimeout(() => { saved.textContent = "" }, 3000)
  }
  root.querySelectorAll("button[data-r]").forEach(b => b.addEventListener("click", () => {
    const r = Number(b.dataset.r)
    state.rating = state.rating === r ? 0 : r                      // clicking again withdraws the rating
    root.querySelectorAll("button[data-r]").forEach(o => {
      const on = Number(o.dataset.r) === state.rating
      o.setAttribute("aria-pressed", String(on))
      o.style.outline = on ? "3px solid currentColor" : ""; o.style.outlineOffset = "2px"   // not colour alone
      o.querySelector(".paif-mark").textContent = on ? " ✓" : ""
    })
    send()
  }))
  const c = root.querySelector(".paif-comment")
  if (c) c.addEventListener("change", () => { state.comment = c.value; send() })
  const sh = root.querySelector(".paif-share")
  if (sh) sh.addEventListener("change", () => { state.share_answer = sh.checked; send() })
</script></div>""",
    )
end

"""
    coerce_rating(x) -> Int

A rating from the widget (or from a file) as `-1`, `0` or `1`. Anything else (a tampered value, `missing`, a string, `2`, `NaN`) is `0`.
"""
coerce_rating(x::Integer) = x in (-1, 0, 1) && !(x isa Bool) ? Int(x) : 0
coerce_rating(x::AbstractFloat) = x in (-1.0, 0.0, 1.0) ? Int(x) : 0
coerce_rating(x) = 0

"A comment as text: anything that is not a string (for example `null` in a file) is empty."
comment_text(x) = x isa AbstractString ? String(strip(x)) : ""

shared_text(response) = string(response)
shared_text(p::CodePayload) = p.source

# --- recording --------------------------------------------------------------------------------------

"""
    record_feedback!(paif_cfg, exercise_id, key, hint, response, value) -> Bool

Append one feedback line for the displayed `hint` (cache key `key`) if `value` (what the widget sent) has anything
new in it. Fields the instructor did not enable are ignored, whatever `value` says. The student's answer is written only
when `share_answer` is enabled *and* the student ticked the box. Returns whether a line was written.
"""
function record_feedback!(
    cfg::AIFeedbackConfig, exercise_id, key, hint::AIHint, response, value
)
    value isa AbstractDict || return false
    s = feedback_settings(cfg, exercise_id)
    s === nothing && return false
    rating = s.rating ? coerce_rating(get(value, "rating", 0)) : 0
    comment = s.comment ? comment_text(get(value, "comment", "")) : ""
    share = s.share_answer && get(value, "share_answer", false) === true
    signature = (rating, comment, share)
    lock(cfg.lock) do
        # Record only when the widget's value *changed* since we last saw it for this exercise. The widget keeps its value when the
        # student edits their answer and a new hint arrives, and that old rating must not be attributed to the new, unrated hint.
        previous = get(cfg.ratings_last, String(exercise_id), nothing)
        previous == signature && return false
        cfg.ratings_last[String(exercise_id)] = signature
        # A rating the student took back is recorded as an empty row, so that the newest line for this hint says "nothing"
        # (see `latest_lines`). Only a well-formed empty value counts (not garbage that merely coerces to nothing), and only
        # when there was something to take back.
        empty_value = rating == 0 && isempty(comment)
        withdrawn =
            empty_value &&
            get(value, "rating", 0) isa Real &&
            get(value, "comment", "") isa AbstractString
        had_content = previous !== nothing && (previous[1] != 0 || !isempty(previous[2]))
        empty_value && !(withdrawn && had_content) && return false
        line = (;
            t=time(),
            id=String(exercise_id),
            model=hint.model,
            k=key,
            rating,
            comment,
            classification=hint.classification,
            met=hint.met,
            points=hint.points,
            hint=hint.text,
            answer=share && !withdrawn ? first(shared_text(response), MAX_RESPONSE_CHARS) : nothing,
            data_version=data_version(cfg),
            prompt_hash=PROMPT_HASH,
            pkg=string(pkgversion(@__MODULE__)),
        )
        try
            append_jsonl(cfg.ratings_file, (; format=FEEDBACK_FORMAT, type="ratings"), line)
            return true
        catch e
            @debug "could not write the ratings file" cfg.ratings_file exception = e
            return false
        end
    end
end

"`record_feedback!` for use inside a hint cell: a bad widget value (or any other failure) must never crash the cell, so it is swallowed."
function safe_record_feedback!(args...)
    try
        return record_feedback!(args...)
    catch e
        e isa InterruptException && rethrow()
        @debug "could not record feedback" exception = e
        return false
    end
end

# --- export -----------------------------------------------------------------------------------------

struct AIFeedbackExport
    text::String
    n::Int
    note::String
end
AIFeedbackExport(text, n) = AIFeedbackExport(text, n, "")

"""
    latest_lines(lines) -> Vector

The lines of a ratings file reduced to the newest line for each (exercise, hint) pair, in file order, without the pairs whose newest
line is a withdrawn rating (no rating and no comment). A student who changes their mind therefore has one line per hint, the final one.
Lines that are not ratings (the header), that cannot be read, or that name no hint (`k`) are kept as they are.
"""
function latest_lines(lines)
    parsed = map(lines) do l
        d = try
            JSON.parse(l)
        catch
            nothing
        end
        d isa AbstractDict &&
            get(d, "id", nothing) isa AbstractString &&
            get(d, "k", nothing) isa AbstractString &&
            haskey(d, "rating") ? d : nothing
    end
    newest = Dict{Tuple{String,String},Int}()
    for (i, d) in enumerate(parsed)
        d === nothing || (newest[(d["id"], d["k"])] = i)
    end
    empty_row(d) = coerce_rating(d["rating"]) == 0 && isempty(comment_text(get(d, "comment", "")))
    return [
        l for (i, (l, d)) in enumerate(zip(lines, parsed)) if
        d === nothing || (newest[(d["id"], d["k"])] == i && !empty_row(d))
    ]
end

"Rows of a ratings file, as opposed to its header line."
function count_rating_rows(lines)
    return count(lines) do l
        d = try
            JSON.parse(l)
        catch
            nothing
        end
        d isa AbstractDict && haskey(d, "rating")
    end
end

"""
Replace `file` by `lines` without ever leaving it half written: the new text goes to a temporary file in the same folder, which is then
moved on top of `file` (a rename, which replaces the file in one step).
"""
function replace_file_atomically(file::AbstractString, lines)
    tmp = tempname(dirname(abspath(file)); cleanup=false)
    try
        open(tmp, "w") do io
            for l in lines
                write(io, l, '\n')
            end
        end
        mv(tmp, file; force=true)
    catch
        rm(tmp; force=true)
        rethrow()
    end
    return file
end

"""
    ai_feedback_export(paif_cfg, clicks, hints...; latest = true, compact = false)

Shows the feedback recorded so far as text the student can review, copy, and hand in. Bind a button to `clicks`:

    @bind ai_export ai_button("Export my feedback")
    ai_feedback_export(paif_cfg, ai_export, fb_1, fb_2)

Nothing is shown until the button is clicked (or when no feedback was recorded). Nothing is sent anywhere.
The optional `hints` (the values of the `@ai_hint` cells) are not used; naming them makes Pluto run this cell after
those cells and again whenever they record new feedback, so the export stays current after the first click.

The ratings file only ever grows while the student works, so a student who changes their mind has several lines for one hint.
- `latest = true` (the default) shows only the newest line for each hint, and leaves out ratings the student took back.
- `compact = true` also rewrites the ratings file to exactly that (through a temporary file that is then moved over it, so the file
  is never left half written), so what is shown is what is stored and what would be shared. Without it the file keeps every line.
"""
function ai_feedback_export(
    cfg::AIFeedbackConfig, clicks, hints...; latest::Bool=true, compact::Bool=false
)
    clicks isa Integer && clicks > 0 || return Base.Docs.HTML("")
    isfile(cfg.ratings_file) ||
        return Markdown.parse("_No feedback has been recorded yet._")
    # the lock keeps a rating that is being recorded from landing between the read and the rewrite
    return lock(cfg.lock) do
        all_lines = filter(l -> !isempty(strip(l)), readlines(cfg.ratings_file))
        lines = latest ? latest_lines(all_lines) : all_lines
        note = ""
        if compact && lines != all_lines
            replace_file_atomically(cfg.ratings_file, lines)
            note = "Your feedback file now holds exactly this: $(length(all_lines) - length(lines)) older or withdrawn line(s) were removed."
        end
        AIFeedbackExport(join(lines, "\n"), count_rating_rows(lines), note)
    end
end

function Base.show(io::IO, ::MIME"text/html", e::AIFeedbackExport)
    id = "paif-export-" * string(rand(UInt32); base=16)
    return print(
        io,
        """<div class="paif-export"><p>$(e.n) feedback entr$(e.n == 1 ? "y" : "ies"). This is exactly what would be shared; nothing has been sent anywhere.
Copy it into your submission or save it as a file.</p>$(isempty(e.note) ? "" : "\n<p>" * html_escape(e.note) * "</p>")
<label for="$id">Your feedback, exactly as it would be shared</label>
<textarea id="$id" readonly rows="8" style="display:block;width:100%;font-family:monospace;font-size:.8em">$(html_escape(e.text))</textarea>
<button type="button" class="paif-copy">Copy</button> <span role="status" class="paif-copied"></span>
<script>
  const root = currentScript.parentElement
  const area = root.querySelector("textarea"), note = root.querySelector(".paif-copied")
  root.querySelector(".paif-copy").addEventListener("click", () => {
    area.select()
    const fallback = () => { note.textContent = "Press Ctrl+C (or Cmd+C) to copy the selected text" }
    navigator.clipboard ? navigator.clipboard.writeText(area.value).then(() => { note.textContent = "Copied" }, fallback) : fallback()
  })
</script></div>""",
    )
end

# --- instructor analysis ----------------------------------------------------------------------------

# Fields of a feedback row that are shown as text; anything else (null, a number) becomes "".
const RATING_TEXT_FIELDS = (
    "k", "model", "hint", "classification", "prompt_hash", "data_version", "pkg"
)

"""
Validate one feedback row (as parsed from a line) and repair what can be repaired: `id` must be a string (else the row is
dropped); `rating` is coerced to -1, 0 or 1 (anything else counts as 0); `comment` must be text (else ""); `t` must be a number
(else 0); text fields that are not text become "". A row with no rating and no comment records nothing and is dropped.
Returns the cleaned `Dict`, or `nothing`.
"""
function clean_rating_row(d)
    d isa AbstractDict && get(d, "id", nothing) isa AbstractString && haskey(d, "rating") ||
        return nothing
    row = Dict{String,Any}(string(k) => v for (k, v) in d)
    row["id"] = String(row["id"])
    row["rating"] = coerce_rating(row["rating"])
    row["comment"] = comment_text(get(row, "comment", ""))
    t = get(row, "t", 0)
    row["t"] = t isa Real && isfinite(t) && !(t isa Bool) ? Float64(t) : 0.0
    for f in RATING_TEXT_FIELDS
        haskey(row, f) &&
            !(row[f] isa AbstractString) &&
            (row[f] = row[f] isa Number ? string(row[f]) : "")
    end
    row["rating"] == 0 && isempty(row["comment"]) && return nothing
    return row
end

"""
    ai_ratings_load(paths...; latest = false) -> Vector{Dict}

Read feedback lines from files or folders. With `latest = true`, each file is first reduced to the newest line for each (exercise, hint) pair
and ratings that were taken back are dropped (see [`latest_lines`](@ref)), so a student who changed their mind counts once; files are reduced
separately, so different students never replace each other. A folder is searched (recursively) for `ai_feedback_ratings.jsonl`;
a file may be a ratings file or text a student exported. Header and unreadable lines are skipped, and rows are validated and
repaired (`id` text, `rating` one of -1, 0, 1, `comment` text, see `clean_rating_row`); rows that are beyond repair are dropped.
"""
function ai_ratings_load(paths...; latest::Bool=false)
    files = String[]
    for p in paths
        if isdir(p)
            for (root, _, names) in walkdir(p), n in names
                n == "ai_feedback_ratings.jsonl" && push!(files, joinpath(root, n))
            end
        elseif isfile(p)
            push!(files, p)
        end
    end
    rows = Dict{String,Any}[]
    for f in files, line in (latest ? latest_lines(readlines(f)) : eachline(f))
        row = try
            clean_rating_row(JSON.parse(line))
        catch
            nothing
        end
        row === nothing || push!(rows, row)
    end
    return rows
end

"""
    ai_ratings_summary(paths...; by = (:id, :model), latest = false) -> Vector{NamedTuple}

Group the feedback by exercise, model, prompt version, classification, ... (any of `:id`, `:model`, `:prompt_hash`,
`:data_version`, `:classification`) and count thumbs up and down. Each row: the grouping fields plus
`n` (ratings), `up`, `down`, `up_rate` (`NaN` if only comments), `comments` (the comment texts). Sorted by `up_rate`,
lowest first, so the hints that most need a better prompt come first. `latest = true` counts only each student's newest rating of each hint
(see [`ai_ratings_load`](@ref)).
"""
function ai_ratings_summary(paths...; by=(:id, :model), latest::Bool=false)
    groups = Dict{Any,Vector{Dict{String,Any}}}()
    for r in ai_ratings_load(paths...; latest)
        push!(
            get!(
                groups, Tuple(string(get(r, string(k), "")) for k in by), Dict{String,Any}[]
            ),
            r,
        )
    end
    rows = map(collect(groups)) do (key, rs)
        up = count(r -> coerce_rating(get(r, "rating", 0)) == 1, rs)
        down = count(r -> coerce_rating(get(r, "rating", 0)) == -1, rs)
        return merge(
            NamedTuple{Tuple(by)}(key),
            (;
                n=up + down,
                up,
                down,
                up_rate=up + down == 0 ? NaN : up / (up + down),
                comments=String[
                    comment_text(get(r, "comment", "")) for
                    r in rs if !isempty(comment_text(get(r, "comment", "")))
                ],
            ),
        )
    end
    return sort!(rows; by=r -> (isnan(r.up_rate) ? 2.0 : r.up_rate, string(r[1])))
end
