# Optional: Cloudflare Worker proxy (legacy, not used by the package)

An earlier design kept the API key and the reference answers on a small Cloudflare Worker instead of
in an encrypted data file: the notebook posted `{exercise, response}` to the Worker, which added
the prompt, called the model, and logged usage to a D1 table (see `schema.sql`).

PlutoAIFeedback does **not** talk to this Worker. The package calls the model endpoint directly
with each student's own API key, and reads questions and reference answers from the encrypted data file.
The Worker is kept here for instructors who want hidden reference answers (real security rather
than obfuscation) or per-student usage logs. Using it would need a different client request format
than the package sends, so treat this folder as a starting point, not a drop-in backend.

Files: `src/index.js` (Worker), `src/exercises.js` (private exercise table), `wrangler.toml`
(config; replace every `REPLACE_ME`), `schema.sql` (D1 usage log), `.dev.vars.example`.
Never commit real exercise text, tokens, or `.dev.vars`.
