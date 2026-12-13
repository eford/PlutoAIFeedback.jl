# Troubleshooting and development

## Troubleshooting

| Message | Fix |
|---|---|
| "Hint data not found" / "could not be read" | check `data_url`, internet, and that `class_key` matches the key used in `build_data` |
| "Set the `PAIF_API_KEY` ..." | set the variable *before* starting Julia (Pluto reads it at start-up) |
| "API key was rejected" | wrong key, or wrong `auth` style for the gateway |
| "did not reply within N s" | raise `timeout` in `AIFeedbackConfig` (local models are slow) |
| "replied, but not in the expected ... format" | the URL points at something that is not the chosen API: check `backend` and the endpoint URL (the direct Anthropic API is `https://api.anthropic.com`) |
| "Hint service error (status 400)" | wrong `backend`, or gateway wants `anthropic_version` / `token_param = "max_tokens"` |
| "No hint is set up for this question" | the id in `@ai_hint` is not in `exercises.json`; run `check_notebook` |

## Development

`julia --project=. -e 'using Pkg; Pkg.test()'` (the Pluto integration tests take several minutes;
set `PLUTOAIFEEDBACK_SKIP_PLUTO=1` to skip them). See `AGENTS.md`.

`extras/worker/` holds an unused legacy Cloudflare Worker design; see its README.
