# The Local AI Stack — Overview of the Four Repositories

A fully local, offline-capable AI infrastructure for **Debian** and **macOS (Apple Silicon)**: model serving, a chat & RAG frontend, an autonomous agent with long-term memory, and an LLM-maintained knowledge wiki. Every layer runs on your own hardware — **no cloud APIs, no API keys, no telemetry**; internet is only needed once, during provisioning (and for web searches, if you enable them). Each repository ships a manual **runbook** (with the pitfalls actually hit) plus an idempotent **Ansible playbook**.

This file is identical in all four repositories.

## The four repositories

| Repository | Layer | What it provides |
|---|---|---|
| [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) | **Models** | The model fleet, one server per model, OpenAI-compatible, **fixed ports on every platform**: Qwen 3.6 35B-A3B chat (:8084), Qwen3-Embedding-8B (:8085), verified Qwen3-Reranker-8B (:8086), further chat models (:8087–:8089), Whisper STT (:8090 Linux / mlx-whisper on macOS), Chatterbox TTS multilingual (:8091). The **chat** engine follows the platform — llama.cpp/GGUF on Linux, vllm-mlx/MLX on Apple Silicon; embeddings and reranker are llama.cpp everywhere. Hardware and memory tuning: its `PLATFORMS.md` |
| [setup-open-webui](https://github.com/sostrowsk/setup-open-webui) | **Frontend** | Open WebUI as a **Docker container** (pinned tag) on :8080 — chat on the fleet, hybrid RAG (BM25 + vectors + external reranker), built-in local Whisper STT, Chatterbox voice output, date/time via system-prompt placeholders, DuckDuckGo web search, declarative env-file config |
| [setup-hermes-honcho](https://github.com/sostrowsk/setup-hermes-honcho) | **Agent + memory** | Hermes Agent (Nous Research) with self-hosted Honcho (Theory-of-Mind memory) on native PostgreSQL/pgvector — Honcho API :8000, plus optional minimal LLM serving of its own on :8001/:8002 |
| [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki) | **Knowledge** | An LLM-maintained wiki (Karpathy pattern): `raw/` sources → condensed, cross-linked `wiki/` pages, governed by `CLAUDE.md`; Obsidian as viewer, Claude Code or a local agent (Hermes) as maintainer; deterministic lint |

## Architecture

```
                        ┌───────────────────────────────────────────────┐
                        │  Model layer (setup-local-llm) — same ports   │
  Open WebUI :8080 ────►│  on every platform:                           │
  (setup-open-webui,    │  :8084 Qwen3.6-35B-A3B   chat, 64K ctx        │
   Docker)              │        Linux: llama.cpp · macOS: vllm-mlx     │
        chat/RAG/STT    │  :8085 Qwen3-Embedding-8B  embeddings, 4096d  │
                        │  :8086 Qwen3-Reranker-8B   /v1/rerank         │
  Hermes Agent ────────►│        :8085 + :8086 are llama.cpp on BOTH    │
  (setup-hermes-honcho) │  :8087–:8089 further chat models              │
        │               │  :8090 whisper-server (Linux, STT)            │
        │               │  :8091 Chatterbox TTS (multilingual, DE)      │
        │               └───────────────────────────────────────────────┘
        │ memory                    ▲
        ▼                           │ retrieval / maintainer LLM
  Honcho API :8000                  │
  PostgreSQL :5432 (pgvector)   LLM wiki vault ~/llm-wiki + Obsidian
                                (setup-obsidian-llm-wiki)
```

All model endpoints are OpenAI-compatible (`/v1/...`). **The model name is engine-dependent** — and that string is needed in every downstream config:

- llama.cpp → the value of `--alias` (e.g. `Qwen3.6-35B-A3B-Q8_0`)
- vllm-mlx → the HF repo id (e.g. `unsloth/Qwen3.6-35B-A3B-MLX-8bit`)

When in doubt, ask the server: `curl -s http://HOST:8084/v1/models` and take `.data[0].id`. API-key fields take any dummy value — neither engine checks them — but leaving them *empty* breaks some clients, so use a placeholder like `local` or `sk-local` consistently.

## How the layers compose

- **Open WebUI → fleet:** chat backends `:8084` (+ :8087–:8089 when served), RAG embeddings `:8085`, external reranker `:8086/v1/rerank` (full URL required), voice output via Chatterbox `:8091/v1` — identical on both platforms, no OS switch anywhere in its config. Because the frontend runs in Docker, on macOS the backends are addressed as `host.docker.internal` and must bind `0.0.0.0`.
- **Hermes → LLM serving, two options:** (a) the minimal serving that setup-hermes-honcho provisions itself (chat `:8001`, embeddings `:8002` — deliberately *off* the fleet ports so both can coexist); or (b) point Hermes/Honcho at the fleet instead (`model.base_url http://HOST:8084/v1`, embedding blocks → `:8085`) and skip the duplicate serving. **Prefer (b) when the fleet already runs** — these models are large enough that loading them twice decides whether everything fits in RAM. Hermes' hard requirements hold either way: **≥ 64K context** and working **tool calling** on the chat endpoint.
- **Honcho ↔ embeddings:** `embedding_vector_dimensions` must exactly match the serving model and must be set **before** the first DB migration. Reusing the fleet (option b) means **4096** (Qwen3-Embedding-8B) on every platform; the repo's own minimal serving (option a) uses smaller models at **1024**. Mixing the two after the migration does not work — the deriver refuses to start with a dimension mismatch.
- **LLM wiki → everything:** Obsidian plugins (Copilot/Smart Connections) use the chat and embedding endpoints for in-vault retrieval; the wiki *maintainer* is Claude Code (cloud) or Hermes (fully local). Open WebUI is the chat/RAG frontend, not the wiki maintainer.

## What each layer hands to the next

Every layer owes the next one a contract. Check it before starting the next repo — most "the frontend is broken" reports are an unmet contract one layer down. Each runbook has an **Acceptance** section with the concrete commands.

| From → to | Contract (must hold before the next layer is wired up) |
|---|---|
| models → frontend | `:8084/v1/models` answers · a chat completion returns text · `:8085/v1/embeddings` returns a vector (dimension noted) · `:8086/v1/rerank` scores plausibly |
| models → agent | the chat endpoint has **≥ 64K context** and returns `finish_reason: "tool_calls"` · the embedding **dimension** is known — it must be configured before Honcho's first migration |
| frontend → knowledge | Open WebUI reachable on `:8080` · models from `:8084` appear in the picker · web search returns source links |
| knowledge → agent | vault `~/llm-wiki` exists with `CLAUDE.md` and the slash commands · the lint reports no `VERWAIST`/`FRONTMATTER`/`SOURCES` findings |

The knowledge layer only loosely depends on the frontend — the wiki works without Open WebUI. Conversely the agent layer is what makes the wiki's maintainer fully local, which is why it comes last.

## Check the whole chain

```bash
HOST=127.0.0.1
for p in 8084 8085 8086 8087 8088 8089 8091; do
  printf '%-6s %s\n' ":$p" "$(curl -s -m3 -o /dev/null -w '%{http_code}' http://$HOST:$p/v1/models)"
done
curl -s -m3 -o /dev/null -w 'Open WebUI :8080  %{http_code}\n' http://$HOST:8080/health
curl -s -m3 -o /dev/null -w 'Honcho     :8000  %{http_code}\n' http://$HOST:8000/health
python3 ~/llm-wiki/scripts/lint_wiki.py || echo "lint: findings, or the knowledge layer is not set up yet"
```

`200` = running, `000` = nothing reachable. Ports deliberately left unused (e.g. 8087–8089 without a second model) may return `000`; 8084/8085/8086 may not. The same check works on both platforms — that is the point of the uniform port map. The lint script derives the vault root from its own location, so it can be called from anywhere — an older copy resolving `wiki/` relatively would report a false `LINT CLEAN` here (see the knowledge repo's runbook).

## Recommended install order

1. **setup-local-llm** — models + endpoints (verify: `verify_endpoints.sh`, incl. the reranker sanity check and tool-calling test). Read `PLATFORMS.md` first if the hardware is new: on AMD the GPU memory limit needs tuning before anything works well.
2. **setup-open-webui** — frontend on the fleet (verify: `verify_openwebui.sh`).
3. **setup-hermes-honcho** — agent + memory; decide serving option (a) or (b) above before running.
4. **setup-obsidian-llm-wiki** — vault + Obsidian; bootstrap ingest is LLM work (Claude Code or Hermes).

1–2 and 3–4 are independent pairs; only the model endpoints must exist before their consumers.

## Shared conventions

- **The engine follows the platform, the ports never move.** macOS (Apple Silicon) → vllm-mlx for chat, Linux → llama.cpp; embeddings and reranker are llama.cpp on both. Everything downstream is therefore platform-agnostic — same ports, same embedding model, same 4096 dimensions. If you ever deviate, deviate on one machine only and write it down.
- `127.0.0.1` = machine-local, `0.0.0.0` = LAN exposure (then add auth where supported — e.g. Honcho `USE_AUTH`). A container on macOS counts as "not local": it needs `0.0.0.0` on the model side.
- Services: **systemd user units** + `loginctl enable-linger` (Debian) / **launchd agents** (macOS) / `--restart unless-stopped` (the Docker frontend).
- Ansible: OS switch via `ansible_facts['os_family']`, idempotent, `ansible.builtin` only; existing data (vaults, databases, downloads, the Open WebUI volume) is never overwritten.
- **No secrets in any repo** — dummy API keys throughout; the only real secret (Honcho DB password) is supplied at runtime.
- **One owner per concern:** the frontend lives only in setup-open-webui, model serving only in setup-local-llm. Where a repo needs a neighbour's component, it points at the neighbour instead of shipping a second copy.

## Port map

| Port | Service | Repo |
|---|---|---|
| 5432 | PostgreSQL (pgvector) | setup-hermes-honcho |
| 8000 | Honcho API | setup-hermes-honcho |
| 8001 / 8002 | Hermes' own minimal chat / embedding serving (option a, both platforms) | setup-hermes-honcho |
| 8080 | Open WebUI (Docker) | setup-open-webui |
| **8084** | Chat (main) — llama.cpp on Linux, vllm-mlx on macOS | setup-local-llm |
| **8085 / 8086** | Embeddings / reranker — **llama.cpp on both platforms** | setup-local-llm |
| 8087–8089 | Further chat models (same engine as :8084) | setup-local-llm |
| 8090 | whisper-server (Debian, STT) | setup-local-llm |
| 8091 | Chatterbox TTS (multilingual) | setup-local-llm |

On macOS there is **no** STT server on :8090 — Whisper runs there as the `mlx_whisper` CLI, or inside Open WebUI. That is the only platform-dependent gap in the port map.

## Reference deployment (verified 2026-07-25)

The versions this stack was last verified against, on a MacBook Pro M5 Max (40-core GPU bin, 614 GB/s) with 128 GB unified memory, macOS 26.5.2:

| Component | Version | Installed via |
|---|---|---|
| `vllm-mlx` / `mlx-lm` | 0.4.0 / 0.31.3 | `uv tool` |
| `llama.cpp` | build 10050 (`b15ca938a`) | Homebrew |
| `open-webui` | 0.10.2 | Docker image `ghcr.io/open-webui/open-webui:v0.10.2` |
| PostgreSQL | 18 + pgvector | Homebrew |
| Open WebUI schema | Alembic `42e2978c7933`, ~381 per-key config rows | — |

Debian-side figures come from a 2026-07-25 run on Debian 13.5 (kernel 6.12.90) with an AMD Ryzen AI MAX+ PRO 395 on Vulkan; the AMD specifics live in [PLATFORMS.md](https://github.com/sostrowsk/setup-local-llm/blob/main/PLATFORMS.md) of the model repo.
