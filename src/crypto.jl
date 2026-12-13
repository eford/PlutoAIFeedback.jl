# Obfuscation, not security: the class key sits in the notebook source, so anyone who can read
# the notebook can decrypt the data file. It only keeps the file unreadable at a casual look.

"""
    xor_stream(key, nonce, data)

XOR `data` with a SHA-256 keystream derived from `key` and `nonce`. Its own inverse.
"""
function xor_stream(
    key::AbstractString, nonce::AbstractVector{UInt8}, data::AbstractVector{UInt8}
)
    out = similar(data)
    k = collect(codeunits(key))
    for (blk, i) in enumerate(1:32:length(data))
        ks = sha256(vcat(k, nonce, reinterpret(UInt8, [UInt64(blk)])))
        for j in 0:min(31, length(data) - i)
            out[i + j] = data[i + j] ⊻ ks[j + 1]
        end
    end
    return out
end

"Encrypt a JSON string into the base64 text stored in the data file."
function ai_encode(json::AbstractString, key::AbstractString)
    nonce = rand(UInt8, 16)
    return base64encode(vcat(nonce, xor_stream(key, nonce, Vector{UInt8}(json))))
end

"Decrypt the data-file text and parse the JSON. Throws on a wrong key or corrupt file."
function ai_decode(text::AbstractString, key::AbstractString)
    bytes = base64decode(strip(text))
    return JSON.parse(String(xor_stream(key, bytes[1:16], bytes[17:end])))
end
