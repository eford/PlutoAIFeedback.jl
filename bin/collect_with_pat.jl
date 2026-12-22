# Run-mode driver for `paif-grade --run`. Run it with the PlutoAgentTools environment of pluto-skills:
#   julia --project=<pluto-skills>/PlutoAgentTools bin/collect_with_pat.jl LIST.tsv [--timeout S] [--enable-bond NAME]
# LIST.tsv has one notebook per line: student<TAB>student_dir<TAB>notebook_relative_path<TAB>collect_file.
# For each notebook: copy the student's folder (without .git) to a throwaway directory, remove secrets from the environment,
# set PAIF_COLLECT_FILE (so @ai_hint/@ai_code_hint write their submissions there and call no model) and a random per-run
# PAIF_COLLECT_NONCE (every record is signed with it), open the notebook headlessly, switch hints on, wait for it to settle, and
# close it. The nonce, the time and the outcome are written to `<collect file>.meta`. Failures and timeouts are recorded, never fatal.
#
# This is NOT a security boundary. The notebook runs in this very process: its code can read the home directory (credential files),
# other students' clones, the instructor's exercises file and the network, and it can read the nonce and forge records. The signature
# only lets the grader flag records that were not written by the package (see docs/src/grading.md). Do not run notebooks you do not trust on a
# machine with secrets; use a container or `bwrap --unshare-net` with a read-only bind of the class folder.
using PlutoAgentTools
const PAT = PlutoAgentTools
include(joinpath(@__DIR__, "collect_helpers.jl"))

function collect_one(student, dir, rel, file, timeout, bond)
    mkpath(dirname(file))
    rm(file; force=true)
    tmp = mktempdir()
    status = "ok"
    nonce = new_nonce()
    h = nothing
    try
        copy_without_git(dir, joinpath(tmp, student))
        withenv("PAIF_COLLECT_FILE" => file) do
            scrub_environment!()
            ENV["PAIF_COLLECT_FILE"] = file
            ENV["PAIF_COLLECT_NONCE"] = nonce
            h = PAT.open_session(joinpath(tmp, student, rel); copy=false)
            r = PAT.set_bonds!(h, Symbol(bond) => true)
            r.ok || (
                status =
                    "could not switch hints on (bond $bond): " *
                    join((i.message for i in r.issues), "; ")
            )
            return wait_until_settled(file, timeout) === :timeout &&
                   (status = "timed out after $timeout s")
        end
    catch e
        status = "failed: " * sprint(showerror, e)
    finally
        h === nothing || try
            PAT.close_session(h)
        catch
        end
        rm(tmp; recursive=true, force=true)
    end
    write(file * ".status", status * "\n")
    # JSON by hand: the PlutoAgentTools environment need not contain JSON.jl
    quoted = replace(status, "\\" => "\\\\", "\"" => "\\\"", r"[\r\n\t]" => " ")
    write(
        file * ".meta",
        "{\"nonce\": \"$nonce\", \"collected_at\": $(time()), \"status\": \"$quoted\"}\n",
    )
    return println(
        stderr,
        student,
        " / ",
        rel,
        ": ",
        status,
        isfile(file) ? " ($(countlines(file)) submissions)" : " (no submissions)",
    )
end

function main(args)
    list = args[1]
    opts = Dict(zip(args[2:2:end], args[3:2:end]))
    timeout = parse(Float64, get(opts, "--timeout", "300"))
    bond = get(opts, "--enable-bond", "ai_feedback_on")
    for line in eachline(list)
        student, dir, rel, file = split(line, '\t')
        collect_one(String(student), String(dir), String(rel), String(file), timeout, bond)
    end
end

abspath(PROGRAM_FILE) == (@__FILE__) && main(ARGS)
