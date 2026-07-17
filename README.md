# Open WebUI on a Fully Local LLM Stack — Native, No Docker, No Cloud

**Open WebUI as the chat & RAG frontend for a 100 % local model fleet: Qwen 3.6 / Gemma 4 chat, large Qwen3 embeddings, a verified external reranker, and built-in local Whisper speech-to-text. Installed natively via uv (Python 3.11 venv), configured declaratively, run as a service — for Debian and macOS, as a manual runbook and as an Ansible playbook.**

Companion to [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) (provides the model endpoints) and [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki).

## What you get

```
Browser ──► Open WebUI :8080
              │  chat        ──► llama-server :8084 (Qwen 3.6 35B-A3B; optional :8087–:8089 Gemma 4)
              │  RAG embed   ──► llama-server :8085 (Qwen3-Embedding-8B)
              │  RAG rerank  ──► llama-server :8086 (Qwen3-Reranker-8B, /v1/rerank)
              │  TTS         ──► Chatterbox :8091 (multilingual incl. German, voice cloning)
              └  speech-to-text: built-in local Whisper (large-v3-turbo)
```

- **Native install, no Docker:** uv creates a Python 3.11 venv (Open WebUI's hard requirement) without touching the system Python.
- **Declarative config:** one env file, `ENABLE_PERSISTENT_CONFIG=false` — the Ansible-rendered configuration is authoritative on every start instead of drifting into the app database.
- **Hybrid RAG done right:** BM25 + vector search + external reranking against the *verified* Qwen3-Reranker GGUF (most community conversions silently return near-zero scores).
- **Service on both platforms:** systemd user unit (Debian) / launchd agent (macOS), auto-restart included.

## Quick start with Ansible

```bash
cd ansible
ansible-playbook -i inventory.ini playbook.yml
bash files/verify_openwebui.sh
```

Then open `http://127.0.0.1:8080` — **the first account created becomes admin**.

Key variables (`ansible/group_vars/all.yml`): `llm_host` (where the model stack runs; default same machine), `chat_backends` (list of OpenAI-compatible URLs; Gemma ports commented out ready to enable), `ui_host`/`ui_port`, `embedding_model`, `reranker_url`, `whisper_model`, `tts_*` (Chatterbox voice output on :8091; `tts_enabled: false` to skip).

The playbook is idempotent; config changes re-render the env file and restart the service.

## Requirements

- Ansible ≥ 2.14, `curl`, ~4 GB disk (venv + Whisper model)
- The model endpoints from [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) reachable (same machine or LAN)
- macOS: Apple Silicon tested; Debian: 12/13

## Repository layout

```
SETUP-OPEN-WEBUI.md             runbook (manual steps, pitfalls, verification)
ansible/
├── playbook.yml                entry point, OS switch
├── inventory.ini               default: localhost
├── group_vars/all.yml          endpoints, ports, models
├── tasks/{common,debian,macos}.yml
├── templates/                  openwebui.env, run.sh, systemd unit, launchd plist
└── files/verify_openwebui.sh   health + backend smoke tests
```

No real API keys anywhere: llama.cpp ignores keys, so dummy values (`local`) are used throughout. Nothing leaves your network at runtime.

## The Local AI Stack

This repository is one of four building blocks of a fully local, offline-capable AI stack — overview: [SETUP-LOCAL-AI-STACK.md](SETUP-LOCAL-AI-STACK.md).

| Repo | Layer |
|---|---|
| [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) | Model fleet: llama.cpp servers — Qwen 3.6, Gemma 4, embeddings, reranker, Whisper (:8084–:8090) |
| [setup-open-webui](https://github.com/sostrowsk/setup-open-webui) **(this repo)** | Chat & RAG frontend on the fleet (:8080, native, no Docker) |
| [setup-hermes-honcho](https://github.com/sostrowsk/setup-hermes-honcho) | Autonomous agent + Theory-of-Mind memory (Honcho :8000 on PostgreSQL/pgvector) |
| [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki) | LLM-maintained knowledge wiki (Obsidian viewer, Claude Code/Hermes maintainer) |

## License

[MIT](LICENSE)
