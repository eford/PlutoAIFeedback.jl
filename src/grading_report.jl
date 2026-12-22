# Grading, step 4: the instructor's report. Self-contained HTML (no JavaScript, inline CSS) and CSV gradebooks.

const report_escape = Markdown.htmlesc

function csv_field(x)
    return (
        s=string(something(x, ""));
        occursin(r"[\",\n]", s) ? "\"" * replace(s, "\"" => "\"\"") * "\"" : s
    )
end
csv_row(xs...) = join(csv_field.(xs), ",")

safe_name(x) = replace(x, r"[^A-Za-z0-9._-]" => "_")

"""
File names of the students' pages, by student id. Different ids can sanitize to the same name (`a b` and `a_b`): the later one
gets a short hash of its id appended, so no page overwrites another.
"""
function student_files(p::ClassPlan)
    used = Set{String}()
    files = Dict{String,String}()
    for s in p.students
        name = "student-" * safe_name(s.student) * ".html"
        name in used && (
            name =
                "student-" *
                safe_name(s.student) *
                "-" *
                first(bytes2hex(sha256(s.student)), 6) *
                ".html"
        )
        push!(used, name)
        files[s.student] = name
    end
    return files
end

"""
Anchors of a student's items on their page, in item order. The same exercise id can appear in two notebooks, so repeats get
a numeric suffix (`item-q1`, `item-q1-2`).
"""
function item_anchors(s::StudentReport)
    seen = Dict{String,Int}()
    return map(s.items) do it
        base = "item-" * safe_name(it.sub.id)
        n = seen[base] = get(seen, base, 0) + 1
        return n == 1 ? base : "$base-$n"
    end
end

function fmt_points(x)
    return x === nothing ? "" : (isinteger(x) ? string(Int(x)) : string(round(x; digits=2)))
end
function score_text(g)
    return if g === nothing || g.score === nothing
        "not scored"
    else
        "$(fmt_points(g.score)) / $(fmt_points(g.max))"
    end
end

item_status(it::ItemReport) =
    if it.calls == 0
        "skipped"
    elseif it.result === nothing
        "not graded"
    elseif it.result.status === :error
        "error"
    else
        "graded"
    end

"CSV text: one row per submission."
function scores_long_csv(p::ClassPlan)
    io = IOBuffer()
    println(
        io,
        csv_row(
            "student",
            "notebook",
            "exercise",
            "kind",
            "status",
            "score",
            "max",
            "items_met",
            "classification",
            "student_rating",
            "flags",
            "note",
        ),
    )
    for s in p.students, it in s.items
        g = it.result
        println(
            io,
            csv_row(
                s.student,
                relpath(it.sub.notebook, s.dir),
                it.sub.id,
                it.sub.kind,
                item_status(it),
                g === nothing ? "" : fmt_points(g.score),
                g === nothing ? "" : fmt_points(g.max),
                g === nothing || isempty(g.met) ? "" : join(Int.(g.met), "|"),
                g === nothing ? "" : g.classification,
                it.reaction === nothing ? "" : it.reaction.rating,
                join(it.flags, " | "),
                it.skip,
            ),
        )
    end
    return String(take!(io))
end

"CSV text: one row per student with the total of the scored items."
function scores_by_student_csv(p::ClassPlan)
    io = IOBuffer()
    println(
        io, csv_row("student", "score", "max", "items_graded", "items_flagged", "notes")
    )
    for s in p.students
        scored = [
            it.result for it in s.items if
            it.result !== nothing && it.result.status === :ok && it.result.score !== nothing
        ]
        println(
            io,
            csv_row(
                s.student,
                fmt_points(sum((g.score for g in scored); init=0.0)),
                fmt_points(sum((g.max for g in scored); init=0.0)),
                count(it -> it.result !== nothing && it.result.status === :ok, s.items),
                count(it -> !isempty(it.flags), s.items),
                join(s.notes, " "),
            ),
        )
    end
    return String(take!(io))
end

const REPORT_CSS = """
:root { color-scheme: light dark; --fg: #1a1a1a; --bg: #ffffff; --muted: #4a4a4a; --line: #767676; --accent: #0b4f9e; --flag: #7a3b00; --flagbg: #fff4e5; }
@media (prefers-color-scheme: dark) { :root { --fg: #f2f2f2; --bg: #1b1b1b; --muted: #c8c8c8; --line: #9a9a9a; --accent: #8cc2ff; --flag: #ffd199; --flagbg: #3a2a12; } }
body { margin: 0; background: var(--bg); color: var(--fg); font: 16px/1.5 system-ui, sans-serif; }
main { max-width: 64rem; margin: 0 auto; padding: 1rem; }
a { color: var(--accent); }
table { border-collapse: collapse; width: 100%; margin: .5rem 0 1rem; }
caption { text-align: left; font-weight: 600; padding: .25rem 0; }
th, td { border: 1px solid var(--line); padding: .3rem .5rem; text-align: left; vertical-align: top; }
pre { white-space: pre-wrap; border: 1px solid var(--line); padding: .5rem; overflow-x: auto; }
.compare { display: grid; grid-template-columns: repeat(auto-fit, minmax(18rem, 1fr)); gap: 1rem; }
.compare > section { border: 1px solid var(--line); padding: 0 .75rem .5rem; }
.flags { background: var(--flagbg); color: var(--flag); border: 1px solid var(--flag); padding: .25rem .75rem; margin: .5rem 0; }
.muted { color: var(--muted); }
:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
"""

function page(title, body)
    return """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$(report_escape(title))</title><style>$REPORT_CSS</style></head>
<body><main>$body</main></body></html>
"""
end

function reaction_html(it::ItemReport)
    r = it.reaction
    r === nothing &&
        return "<p class=\"muted\">The student recorded no feedback on this exercise.</p>"
    rating = if r.rating == 1
        "Thumbs up"
    elseif r.rating == -1
        "Thumbs down"
    else
        "No thumbs (comment only)"
    end
    io = IOBuffer()
    print(
        io,
        "<p><strong>$rating</strong>",
        if r.down && r.rating != -1
            " (an earlier thumbs down was withdrawn or replaced)"
        else
            ""
        end,
        "</p>",
    )
    isempty(r.comments) || print(
        io,
        "<p>Comment",
        length(r.comments) == 1 ? "" : "s",
        ": ",
        join(("“$(report_escape(c))”" for c in r.comments), " "),
        "</p>",
    )
    hint = get(r.latest, "hint", "")
    isempty(hint) || print(
        io,
        "<h4>The hint the student saw",
        if isempty(get(r.latest, "model", ""))
            ""
        else
            " ($(report_escape(r.latest["model"])))"
        end,
        "</h4><pre>",
        report_escape(hint),
        "</pre>",
    )
    return String(take!(io))
end

function item_html(it::ItemReport, cfg::AIFeedbackConfig, anchor::AbstractString)
    ex = get(cfg.data["exercises"], it.sub.id, nothing)
    g = it.result
    io = IOBuffer()
    print(io, "<section id=\"$anchor\"><h2>", report_escape(it.sub.id), "</h2>")
    print(
        io,
        "<p class=\"muted\">",
        report_escape(basename(it.sub.notebook)),
        " · ",
        it.sub.kind === :code ? "code exercise" : "written answer",
        isempty(it.reasons) ? "" : " · graded because: " * join(it.reasons, ", "),
        "</p>",
    )
    if g !== nothing && g.status === :ok
        print(
            io,
            "<p><strong>Score: ",
            score_text(g),
            "</strong>",
            if isempty(g.classification) || g.classification == "RESP_ATTEMPT"
                ""
            else
                " · classified as " * report_escape(g.classification)
            end,
            g.cached ? " · from the grading cache" : "",
            " · model ",
            report_escape(g.model),
            "</p>",
        )
    elseif g !== nothing
        print(io, "<p><strong>Not graded:</strong> ", report_escape(g.message), "</p>")
    elseif !isempty(it.skip)
        print(io, "<p><strong>Not graded:</strong> ", report_escape(it.skip), "</p>")
    end
    if !isempty(it.flags)
        print(
            io,
            "<div class=\"flags\" role=\"note\"><h3>Look at this</h3><ul>",
            join(("<li>$(report_escape(f))</li>" for f in it.flags)),
            "</ul></div>",
        )
    end
    print(
        io,
        "<h3>",
        it.sub.kind === :code ? "The student's code" : "The student's answer",
        "</h3><pre>",
        report_escape(isempty(it.sub.answer) ? "(none found)" : it.sub.answer),
        "</pre>",
    )
    if g !== nothing && g.status === :ok && rubric_graded(g) && ex !== nothing
        items = rubric_items(ex)
        print(
            io,
            "<table><caption>Rubric verdicts</caption><thead><tr><th scope=\"col\">Item</th><th scope=\"col\">Met</th><th scope=\"col\">Points</th><th scope=\"col\">Evidence from the answer</th></tr></thead><tbody>",
        )
        for i in eachindex(items)
            print(
                io,
                "<tr><th scope=\"row\">",
                i,
                ". ",
                report_escape(items[i].text),
                "</th><td>",
                g.met[i] ? "Yes" : "No",
                "</td><td>",
                fmt_points(g.met[i] ? items[i].points : 0.0),
                " / ",
                fmt_points(items[i].points),
                "</td><td>",
                report_escape(i <= length(g.evidence) ? g.evidence[i] : ""),
                "</td></tr>",
            )
        end
        print(io, "</tbody></table>")
    elseif g !== nothing && g.status === :ok && !isempty(g.case_matches)
        print(
            io,
            "<p>Test cases matching your expected values: ",
            count(g.case_matches),
            " of ",
            length(g.case_matches),
            ".</p>",
        )
    end
    if g !== nothing && g.status === :ok
        print(
            io,
            "<div class=\"compare\"><section><h3>The student's view</h3>",
            reaction_html(it),
            "</section>",
            "<section><h3>AI feedback now</h3><pre>",
            report_escape(g.feedback),
            "</pre></section></div>",
        )
    elseif it.reaction !== nothing
        print(io, "<section><h3>The student's view</h3>", reaction_html(it), "</section>")
    end
    isempty(it.critique) || print(
        io,
        "<h3>Review of the hint the student saw</h3><pre>",
        report_escape(it.critique),
        "</pre>",
    )
    print(io, "</section>")
    return String(take!(io))
end

function student_html(s::StudentReport, cfg::AIFeedbackConfig)
    scored = [
        it.result for it in s.items if
        it.result !== nothing && it.result.status === :ok && it.result.score !== nothing
    ]
    io = IOBuffer()
    print(
        io,
        "<p><a href=\"index.html\">All students</a></p><h1>",
        report_escape(s.student),
        "</h1>",
    )
    print(
        io,
        "<p>Total ",
        fmt_points(sum((g.score for g in scored); init=0.0)),
        " / ",
        fmt_points(sum((g.max for g in scored); init=0.0)),
        " on ",
        length(scored),
        " scored exercise",
        length(scored) == 1 ? "" : "s",
        ".</p>",
    )
    isempty(s.notes) || print(
        io,
        "<div class=\"flags\" role=\"note\"><h2>Notes</h2><ul>",
        join(("<li>$(report_escape(n))</li>" for n in s.notes)),
        "</ul></div>",
    )
    print(
        io,
        "<table><caption>Exercises</caption><thead><tr><th scope=\"col\">Exercise</th><th scope=\"col\">Status</th><th scope=\"col\">Score</th><th scope=\"col\">Flags</th></tr></thead><tbody>",
    )
    anchors = item_anchors(s)
    for (it, anchor) in zip(s.items, anchors)
        print(
            io,
            "<tr><th scope=\"row\"><a href=\"#$anchor\">",
            report_escape(it.sub.id),
            "</a></th><td>",
            item_status(it),
            "</td><td>",
            score_text(it.result),
            "</td><td>",
            length(it.flags),
            "</td></tr>",
        )
    end
    print(io, "</tbody></table>")
    for (it, anchor) in zip(s.items, anchors)
        print(io, item_html(it, cfg, anchor))
    end
    return page("Grading: " * s.student, String(take!(io)))
end

function index_html(p::ClassPlan)
    io = IOBuffer()
    files = student_files(p)
    print(
        io,
        "<h1>Grading report</h1><p>",
        report_escape(p.class_dir),
        " · graded with <strong>",
        report_escape(p.model),
        "</strong> · ",
        length(p.students),
        " students. ",
        "Scores are computed from the rubric weights; the AI's verdicts and evidence are for you to check. Scores that rest on run mode are advisory.</p>",
    )
    print(
        io,
        "<table><caption>Students</caption><thead><tr><th scope=\"col\">Student</th><th scope=\"col\">Graded</th><th scope=\"col\">Score</th><th scope=\"col\">Flagged items</th><th scope=\"col\">Notes</th></tr></thead><tbody>",
    )
    for s in p.students
        scored = [
            it.result for it in s.items if
            it.result !== nothing && it.result.status === :ok && it.result.score !== nothing
        ]
        print(
            io,
            "<tr><th scope=\"row\"><a href=\"$(files[s.student])\">",
            report_escape(s.student),
            "</a></th><td>",
            count(it -> it.result !== nothing && it.result.status === :ok, s.items),
            "</td><td>",
            fmt_points(sum((g.score for g in scored); init=0.0)),
            " / ",
            fmt_points(sum((g.max for g in scored); init=0.0)),
            "</td><td>",
            count(it -> !isempty(it.flags), s.items),
            "</td><td>",
            report_escape(join(s.notes, " ")),
            "</td></tr>",
        )
    end
    print(io, "</tbody></table>")
    flagged = [
        (s, it, anchor) for s in p.students for
        (it, anchor) in zip(s.items, item_anchors(s)) if !isempty(it.flags)
    ]
    if !isempty(flagged)
        print(io, "<h2>Items to look at</h2><ul>")
        for (s, it, anchor) in flagged
            print(
                io,
                "<li><a href=\"$(files[s.student])#$anchor\">",
                report_escape(s.student),
                " / ",
                report_escape(it.sub.id),
                "</a>: ",
                report_escape(first(it.flags)),
                length(it.flags) > 1 ? " (+$(length(it.flags) - 1) more)" : "",
                "</li>",
            )
        end
        print(io, "</ul>")
    end
    return page("Grading report", String(take!(io)))
end

"""
    write_report(plan, out_dir) -> Vector{String}

Write `index.html`, one `student-<id>.html` per student, `scores_long.csv` and `scores_by_student.csv` into `out_dir`
(created if needed) and return the file names. Never touches the students' folders.
"""
function write_report(p::ClassPlan, out::AbstractString)
    mkpath(out)
    files = String[]
    write_file(name, text) = (write(joinpath(out, name), text); push!(files, name))
    write_file("index.html", index_html(p))
    files_by_student = student_files(p)
    for s in p.students
        write_file(files_by_student[s.student], student_html(s, p.cfg))
    end
    write_file("scores_long.csv", scores_long_csv(p))
    write_file("scores_by_student.csv", scores_by_student_csv(p))
    return files
end
