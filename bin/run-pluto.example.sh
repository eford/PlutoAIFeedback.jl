#!/usr/bin/env bash
# Start Pluto with the environment variables PlutoAIFeedback reads.
#
# Copy this file to bin/run-pluto.sh (which is in .gitignore, so your key is never committed), fill in the
# values, and run it:   bash bin/run-pluto.sh
# Pluto reads environment variables only when it starts, so restart it after changing anything here.

# The key and endpoint used by models that do not say otherwise (for example Claude).
export PAIF_API_KEY="PASTE-YOUR-KEY-HERE"
export PAIF_URL="https://YOUR-GATEWAY.example.edu"          # no trailing slash needed

# A second, OpenAI-style route for models listed with "env_url": "PAIF_OPENAI_URL" in the data file.
# On an Azure gateway it is the same host with /openai/v1 added.
export PAIF_OPENAI_URL="${PAIF_URL%/}/openai/v1"

# Ollama needs no key. The models it has installed are found automatically on http://127.0.0.1:11434; if yours listens
# elsewhere, uncomment one of these (OLLAMA_HOST is Ollama's own variable and may be host:port).
# export OLLAMA_PORT=11500
# export OLLAMA_HOST=127.0.0.1:11500

exec julia -e 'using Pluto; Pluto.run()'
