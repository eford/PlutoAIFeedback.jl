# Plain helpers of the run-mode driver (bin/collect_with_pat.jl), kept apart so they can be tested without PlutoAgentTools.

"Copy `src` to `dst` without `.git` folders."
function copy_without_git(src, dst)
    for (root, dirs, files) in walkdir(src)
        filter!(d -> d != ".git", dirs)
        rel = relpath(root, src)
        mkpath(joinpath(dst, rel))
        for f in files
            cp(joinpath(root, f), joinpath(dst, rel, f); force=true)
        end
    end
end

"Environment variables removed before a student's notebook is opened (credentials, tokens, endpoints, the package's own settings)."
const SECRET = r"(KEY|TOKEN|SECRET|PASSWORD|FOUNDRY|PAIF|ANTHROPIC|OPENAI|CREDENTIAL|SSH_AUTH)"i

"Delete every environment variable whose name looks secret. The caller sets `PAIF_COLLECT_FILE` and `PAIF_COLLECT_NONCE` afterwards."
scrub_environment!() =
    for k in collect(keys(ENV))
        occursin(SECRET, k) && delete!(ENV, k)
    end

"A fresh random per-run value (hex) that signs the records of one collection; see `PlutoAIFeedback.Grading.read_collected`."
new_nonce() = bytes2hex(rand(UInt8, 16))          # the default RNG is seeded from system entropy

"""
    wait_until_settled(file, timeout; poll = 2, quiet = 3, idle = 10) -> :ok | :timeout

Wait until `file` (the collect file) has stopped growing: `quiet` polls without change after the first submission, or `idle` polls
with nothing written at all (the notebook has no enabled hint cells), or `:timeout` after `timeout` seconds.
"""
function wait_until_settled(file, timeout; poll=2, quiet=3, idle=10)
    t0 = time()
    last_size = -1
    stable = 0
    while time() - t0 < timeout
        sleep(poll)
        size = isfile(file) ? filesize(file) : 0
        stable = size == last_size ? stable + 1 : 0
        last_size = size
        size > 0 && stable >= quiet && return :ok          # nothing new for a few polls after the first submission
        size == 0 && stable >= idle && return :ok          # nothing was written at all
    end
    return :timeout
end
