# PlutoAIFeedback

AI **hints** (never answers) on free-text answers in [Pluto](https://plutojl.org) notebooks.
Students tick a checkbox; a short hint appears under their answer. The questions, reference
answers and prompt live in an encrypted data file that you build and publish; hints are cached on disk
next to the notebook, so repeated answers cost nothing.

- Works with the Anthropic Messages API (directly at `api.anthropic.com`, or through a gateway), OpenAI-style chat completions (including Azure OpenAI) and local servers such as Ollama, which can offer whatever models each student has installed.
- Each student uses their own API key and endpoint URL from environment variables (`PAIF_API_KEY` and `PAIF_URL`).
- The request runs in a background task, so the notebook stays responsive.
- Includes a local mock server, so you can develop and test without a key or tokens.

> **Privacy.** Turning hints on sends the student's answer text, plus your question and reference
> answer, to the model provider. Tell students so. The encryption of the data file is
> *obfuscation, not security*: the class key is in the notebook source, so a determined student can
> decrypt the reference answers. Do not rely on it for anything that must stay secret.

