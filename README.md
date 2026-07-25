# Open WebUI on a Fully Local LLM Stack — Docker, No Cloud

**Open WebUI as the chat & RAG frontend for a 100 % local model fleet: Qwen 3.6 / Gemma 4 chat, large Qwen3 embeddings, a verified external reranker, built-in local Whisper speech-to-text, Chatterbox voice output, correct date/time, and DuckDuckGo web search. Runs as a Docker container with a pinned image tag, configured declaratively — for Debian and macOS, as a manual runbook and as an Ansible playbook.**

Companion to [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) (provides the model endpoints) and [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki).

## What you get

```
Browser ──► Open WebUI :8080 (Docker)
              │  chat        ──► :8084 Qwen 3.6 35B-A3B (optional :8087–:8089 Gemma 4)
              │  RAG embed   ──► :8085 Qwen3-Embedding-8B
              │  RAG rerank  ──► :8086 Qwen3-Reranker-8B (/v1/rerank)
              │  TTS         ──► :8091 Chatterbox (multilingual incl. German, voice cloning)
              │  STT            built-in local Whisper (large-v3-turbo)
              │  date/time     system-prompt placeholders — no tool needed
              └  web search    DuckDuckGo (RAG, not a tool call)
```

- **Docker, pinned tag:** `ghcr.io/open-webui/open-webui:v0.10.2`, never `:main`. Autostart via `--restart unless-stopped` — no systemd unit, no launchd agent.
- **Declarative config:** one env file passed with `--env-file`, plus `ENABLE_PERSISTENT_CONFIG=false` — the Ansible-rendered configuration is authoritative on every start instead of drifting into the app database (that drift is Open WebUI's most notorious pitfall).
- **Hybrid RAG done right:** BM25 + vector search + external reranking against the *verified* Qwen3-Reranker GGUF (most community conversions silently return near-zero scores).
- **Data survives:** everything lives in the named volume `open-webui`; the playbook backs up `webui.db` and keeps the previous container before it replaces anything.

## Quick start with Ansible

```bash
cd ansible
ansible-playbook -i inventory.ini playbook.yml
bash files/verify_openwebui.sh
```

Then open `http://127.0.0.1:8080` — **the first account created becomes admin**.

Key variables (`ansible/group_vars/all.yml`): `owui_image` (pinned tag), `timezone` (**set it before the first start** — otherwise the container runs on UTC and the date placeholders lie), `llm_host` (where the model stack runs), `chat_backends` (OpenAI-compatible URLs; Gemma ports commented out ready to enable), `ui_host`/`ui_port`, `embedding_model`, `reranker_url`, `whisper_model`, `tts_*`, `web_search_*`.

The playbook is idempotent: the container carries a spec hash (image + network arguments + configuration) as a label and is recreated only when that hash changes.

## Platform differences (handled automatically)

| | Debian | macOS |
|---|---|---|
| Networking | `--network host` | `-p 8080:8080` (host networking does not work in the Docker VM) |
| Reaching the model servers | `localhost` | `host.docker.internal` — and the servers must bind `0.0.0.0` |
| Docker | Docker Engine | Docker Desktop, running, ~4 GiB assigned |

## Verification

`ansible/files/verify_openwebui.sh` checks: container state and image tag, `/health`, container clock vs. host clock, system-prompt placeholder substitution, persisted web-search keys, chat/embeddings/rerank/TTS backends — and the single most common failure, whether the chat backend is reachable **from inside the container**.

## Requirements

- Ansible ≥ 2.14, Docker (Engine on Debian, Desktop on macOS), ~4 GB disk for image + Whisper model
- The model endpoints from [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) reachable (same machine or LAN)
- macOS: Apple Silicon tested; Debian: 12/13

## Repository layout

```
SETUP-OPEN-WEBUI.md             runbook (manual steps, pitfalls, date/time, web search, updates)
ansible/
├── playbook.yml                entry point, OS switch
├── inventory.ini               default: localhost
├── group_vars/all.yml          image, endpoints, ports, models, web search
├── tasks/{debian,macos}.yml    network arguments per platform
├── tasks/common.yml            docker check, env file, spec hash
├── tasks/container.yml         pull, DB backup, recreate on change
├── templates/openwebui.env.j2  the entire declarative configuration
└── files/verify_openwebui.sh   container, config + backend smoke tests
```

No real API keys anywhere: llama.cpp ignores keys, so dummy values (`local`) are used throughout. Nothing leaves your network at runtime — except web searches, which by definition go out to the chosen search engine.

## The Local AI Stack

This repository is one of four building blocks of a fully local, offline-capable AI stack — overview: [SETUP-LOCAL-AI-STACK.md](SETUP-LOCAL-AI-STACK.md).

| Repo | Layer |
|---|---|
| [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) | Model fleet on :8084–:8091 — chat via llama.cpp (Linux) or vllm-mlx (macOS), embeddings/reranker/TTS identical on both |
| [setup-open-webui](https://github.com/sostrowsk/setup-open-webui) **(this repo)** | Chat & RAG frontend on the fleet (:8080, Docker) |
| [setup-hermes-honcho](https://github.com/sostrowsk/setup-hermes-honcho) | Autonomous agent + Theory-of-Mind memory (Honcho :8000 on PostgreSQL/pgvector) |
| [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki) | LLM-maintained knowledge wiki (Obsidian viewer, Claude Code/Hermes maintainer) |

## License

[MIT](LICENSE)
