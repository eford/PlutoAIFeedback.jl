# Run mode (the writing side). When the environment variable PAIF_COLLECT_FILE names a file, @ai_hint and @ai_code_hint
# write each submission to it instead of asking a model (no network, no API key, no cache). The grading driver
# (bin/collect_with_pat.jl) runs a student's notebook in a throwaway copy with that variable set and hints switched on, and
# `PlutoAIFeedback.Grading.read_collected` reads the file back.
#
# Tamper evidence: the driver also sets PAIF_COLLECT_NONCE to a random per-run value, and every record carries `sig`, an
# HMAC-SHA256 of its content under that nonce. The reader recomputes it. This only *informs a flag*: student code runs in the same
# process and can read the environment variable, so it could forge a record. Run-mode results are advisory, never proof.

collect_file() = get(ENV, "PAIF_COLLECT_FILE", "")
collect_nonce() = get(ENV, "PAIF_COLLECT_NONCE", "")
collecting() = !isempty(collect_file())

"""
    record_signature(nonce, record) -> String

HMAC-SHA256 (hex) of the content of a collected record (`id`, `kind`, `answer`, `cases`, `expected`, `run_report`,
`case_matches`) under `nonce`. `record` is a NamedTuple or a parsed JSON object; `""` when `nonce` is empty.
"""
function record_signature(nonce::AbstractString, record)
    isempty(nonce) && return ""
    field(name) =
        record isa AbstractDict ? get(record, string(name), "") : get(record, name, "")
    matches = field(:case_matches)
    text = join(
        (
            string(field(:id)),
            string(field(:kind)),
            string(field(:answer)),
            string(field(:cases)),
            string(field(:expected)),
            string(field(:run_report)),
            if matches isa AbstractVector
                join((x === true ? "1" : "0" for x in matches), ",")
            else
                ""
            end,
        ),
        '\0',
    )
    return bytes2hex(hmac_sha256(Vector{UInt8}(nonce), Vector{UInt8}(text)))
end

"""
Append one submission to the collect file and return a harmless result. For code exercises the function is run here (in the
notebook's own process, with the usual time limit) and the run report and expected-value matches are included.
"""
function collect_submission!(exercise_id, response, key)
    record = if response isa CodePayload
        report, matches = response.f === nothing ? ("", Bool[]) : run_cases(response)
        (;
            id=String(exercise_id),
            kind="code",
            answer=response.source,
            cases=repr(response.cases),
            expected=repr(response.expected),
            run_report=report,
            case_matches=matches,
        )
    else
        (; id=String(exercise_id), kind="text", answer=String(strip(string(response))))
    end
    line = merge((; t=time()), record, (; sig=record_signature(collect_nonce(), record)))
    open(collect_file(), "a") do io
        return write(io, JSON.json(line), '\n')
    end
    return AIHint(;
        status=:ok, text="(collected for grading; no model was called)", model="collect"
    )
end
