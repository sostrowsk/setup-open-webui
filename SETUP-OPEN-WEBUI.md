# SETUP: Open WebUI on the Local LLM Stack — Debian & macOS

Reproducible runbook for running **Open WebUI natively (no Docker)** as the chat/RAG frontend for a fully local model fleet: chat via Qwen 3.6 / Gemma 4, RAG embeddings via Qwen3-Embedding-8B, hybrid search with an external Qwen3-Reranker, and built-in local Whisper speech-to-text. Companion to `setup-local-llm` (which provides the endpoints, ports 8084–8090) and `SETUP-OBSIDIAN-LLM-WIKI.md`.

**To Claude:** Work through the steps in order. Detect the OS (`uname`) and use part B (Debian) or C (macOS). Ask first via AskUserQuestion: (1) UI port (default 8080), (2) LLM host (same machine or LAN host), (3) which chat backends to wire up (default: Qwen 3.6 only).

> **Automation:** everything below is available as an Ansible playbook under `ansible/`.

---

## Architecture

```
Browser ──► Open WebUI :8080 (native venv, systemd/launchd)
              │  chat        ──► llama-server :8084 Qwen3.6-35B-A3B-Q8_0  (+ optional :8087–:8089 Gemma 4)
              │  RAG embed   ──► llama-server :8085 Qwen3-Embedding-8B-Q8_0
              │  RAG rerank  ──► llama-server :8086 Qwen3-Reranker-8B-f16   (/v1/rerank)
              │  TTS         ──► Chatterbox TTS :8091 (multilingual, /v1/audio/speech)
              └  speech-to-text: built-in local Whisper (faster-whisper, large-v3-turbo)
```

## Part A — Common steps

### Step 1 — Install natively via uv (Python 3.11 required)

```bash
command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh
export PATH="$HOME/.local/bin:$PATH"
mkdir -p ~/open-webui/data
uv venv ~/open-webui/venv --python 3.11      # uv downloads the interpreter itself
uv pip install --python ~/open-webui/venv/bin/python open-webui
```

Open WebUI requires Python 3.11.x — with 3.12+/3.13 installs break; uv pins it cleanly per venv.

### Step 2 — Configuration (env file, declarative)

Write `~/open-webui/openwebui.env` (full template: `ansible/templates/openwebui.env.j2`):

```ini
DATA_DIR=~/open-webui/data
ENABLE_PERSISTENT_CONFIG=false          # env is authoritative on EVERY start — see pitfalls
ENABLE_VERSION_UPDATE_CHECK=false

ENABLE_OPENAI_API=true
ENABLE_OLLAMA_API=false                  # deliberately off — llama.cpp/MLX only, no Ollama
OPENAI_API_BASE_URLS=http://LLMHOST:8084/v1     # more backends: append ;http://LLMHOST:8087/v1;…
OPENAI_API_KEYS=local                            # one dummy key per URL, semicolon-separated

RAG_EMBEDDING_ENGINE=openai
RAG_OPENAI_API_BASE_URL=http://LLMHOST:8085/v1
RAG_OPENAI_API_KEY=local
RAG_EMBEDDING_MODEL=Qwen3-Embedding-8B-Q8_0      # = server alias
RAG_EMBEDDING_BATCH_SIZE=1

ENABLE_RAG_HYBRID_SEARCH=true
RAG_RERANKING_ENGINE=external
RAG_EXTERNAL_RERANKER_URL=http://LLMHOST:8086/v1/rerank   # FULL URL incl. path!
RAG_EXTERNAL_RERANKER_API_KEY=local

AUDIO_STT_ENGINE=                        # empty = built-in local Whisper
WHISPER_MODEL=large-v3-turbo

AUDIO_TTS_ENGINE=openai                  # Chatterbox speaks OpenAI's TTS API
AUDIO_TTS_OPENAI_API_BASE_URL=http://LLMHOST:8091/v1
AUDIO_TTS_OPENAI_API_KEY=local
AUDIO_TTS_MODEL=chatterbox-multilingual
AUDIO_TTS_VOICE=Emily.wav                # = file name in the server's voices/ dir
```

### Step 3 — Run script

`~/open-webui/run.sh` (the services in part B/C call this):

```bash
#!/usr/bin/env bash
set -euo pipefail
set -a; source ~/open-webui/openwebui.env; set +a
exec ~/open-webui/venv/bin/open-webui serve --host 127.0.0.1 --port 8080
```

## Part B — Debian: systemd user service

`~/.config/systemd/user/open-webui.service` with `ExecStart=%h/open-webui/run.sh`, `Restart=on-failure`, then:

```bash
systemctl --user daemon-reload && systemctl --user enable --now open-webui
loginctl enable-linger
```

## Part C — macOS: launchd agent

`~/Library/LaunchAgents/com.local-llm.open-webui.plist` with `ProgramArguments = [/bin/bash, ~/open-webui/run.sh]`, `RunAtLoad`, `KeepAlive`; load with:

```bash
launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/com.local-llm.open-webui.plist
# after config changes: bootout + bootstrap again
```

## First start & verification

1. Open `http://127.0.0.1:8080` — **the first account created becomes admin** (create it immediately; afterwards disable signup in the admin panel if the UI is LAN-exposed).
2. First startup is slow: the built-in Whisper model (~1.6 GB) and the frontend cache are set up once.
3. `bash ansible/files/verify_openwebui.sh` — checks `/health` plus the three backend endpoints (chat, embeddings, rerank sanity).
4. In a chat, `Qwen3.6-35B-A3B-Q8_0` must appear in the model picker (name = server alias). Upload a document into a knowledge collection and query it — hybrid search + reranking should reorder results.
5. TTS: click the speaker icon under any assistant reply — Chatterbox on :8091 must speak it (German prosody comes from the server's `generation_defaults.language: de`).

## Pitfalls

- **`PORT` env is ignored by `open-webui serve`** — only the `--port` CLI flag counts (hence the run script).
- **ConfigVar persistence:** most settings are seeded from env only on *first* start, then live in the DB and ignore env changes. This setup sets `ENABLE_PERSISTENT_CONFIG=false`, making the env file authoritative on every start — the tradeoff: changes to these settings via the admin UI don't survive a restart; edit the env file (or `group_vars/all.yml`) instead.
- **Reranker URL must be complete** (`…/v1/rerank`): Open WebUI does not append the path — a bare base URL fails silently (results stay unranked).
- **Embedding model switch ⇒ re-index:** changing `RAG_EMBEDDING_MODEL` (or its dimensions) invalidates existing knowledge collections — delete and re-upload them.
- **`RAG_EMBEDDING_BATCH_SIZE=1`** is the safe value for llama.cpp's `/v1/embeddings`; raise it only after verifying batching works on your build.
- **Python 3.11 only** for native installs; uv solves this without touching the system Python (PEP 668).
- **TTS voice must exist on the server:** `AUDIO_TTS_VOICE` is a file name from Chatterbox's `voices/` directory (`GET :8091/v1/audio/voices` lists them). Open WebUI sends no language parameter — the output language follows the *text* plus the server-side default (`generation_defaults.language: de` in setup-local-llm).
- **Air-gapped operation:** after the first successful start (Whisper model cached), you can set `OFFLINE_MODE=true` and `HF_HUB_OFFLINE=1` — enabling them on a *fresh* install aborts startup (no embedding model loadable).
- Native ARM64 macOS and Debian both work; if `open-webui` fails on startup with torch/CUDA errors on Debian, install the CPU torch wheel first (`uv pip install --python … torch --index-url https://download.pytorch.org/whl/cpu`).

## Consumers / neighbors

- Model endpoints: repo `setup-local-llm` (fleet, ports, verified reranker GGUF — most community reranker GGUFs return broken near-zero scores; the verify script there catches it).
- The LLM wiki (`setup-obsidian-llm-wiki`) stays Claude-Code/Hermes-maintained — Open WebUI is the *chat/RAG* frontend, not the wiki maintainer.
