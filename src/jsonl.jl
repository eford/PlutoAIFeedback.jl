# Append-only JSON Lines files, shared by the hint cache, the ratings file and the grading cache: a header line first, then one
# JSON value per line, never rewritten. A new entry always starts on its own line (a crash can leave a half-written last line).

"""
    append_jsonl(file, header, line; create_dir = false) -> file

Append `line` (anything `JSON.json` accepts) to `file` as one line. If the file is new or empty, `header` is written first (`nothing`
for none). A last line left unterminated by a crash is closed first, so it cannot swallow the new entry. With `create_dir`, a
missing folder is created. Throws on I/O errors: callers decide whether a file that cannot be written is fatal.
"""
function append_jsonl(file::AbstractString, header, line; create_dir::Bool=false)
    create_dir && mkpath(dirname(file))
    new_file = !isfile(file) || filesize(file) == 0
    unterminated = !new_file && open(file) do io
        seekend(io)
        skip(io, -1)
        return read(io, UInt8) != UInt8('\n')
    end
    open(file, "a") do io
        new_file && header !== nothing && write(io, JSON.json(header), '\n')
        unterminated && write(io, '\n')
        return write(io, JSON.json(line), '\n')
    end
    return file
end

"""
    read_appended(file, pos) -> (lines, new_pos)

The complete lines appended to `file` after byte offset `pos` (a trailing partial line is left for next time). A file that is
smaller than `pos` was replaced or truncated: reading starts over from the beginning.
"""
function read_appended(file::AbstractString, pos::Integer)
    isfile(file) || return (String[], Int(pos))
    size = filesize(file)
    size < pos && (pos = 0)
    size == pos && return (String[], Int(pos))
    data = open(file) do io
        seek(io, pos)
        return read(io, String)
    end
    last_newline = findlast('\n', data)
    last_newline === nothing && return (String[], Int(pos))
    complete = data[1:last_newline]
    return (
        String[String(l) for l in split(complete, '\n'; keepempty=false)],
        Int(pos) + ncodeunits(complete),
    )
end
