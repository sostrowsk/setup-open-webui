# SETUP: Open WebUI (Docker) on the Local LLM Stack — Debian & macOS

Reproducible runbook for **Open WebUI as a Docker container** in front of the local model fleet: chat via Qwen 3.6 / Gemma 4, hybrid RAG (BM25 + vectors + an external Qwen3-Reranker), built-in local Whisper speech-to-text, Chatterbox voice output, correct date/time in the system prompt, and DuckDuckGo web search. Companion to [setup-local-llm](https://github.com/sostrowsk/setup-local-llm) (which provides the endpoints) and [setup-obsidian-llm-wiki](https://github.com/sostrowsk/setup-obsidian-llm-wiki).

Tested 2026-07-25 on Debian 13.5 (AMD Strix Halo, Vulkan) with Open WebUI **v0.10.2**. The macOS path is the same image with two Docker Desktop specifics (see part B).

**To Claude:** Work through the steps in order. Detect the OS (`uname`) and apply part A (Debian) or B (macOS). Ask first via AskUserQuestion: (1) UI port (default 8080), (2) LLM host (same machine or LAN host), (3) which chat backends to wire up (default: Qwen 3.6 only), (4) search engine (DuckDuckGo without a key vs. your own SearXNG), (5) bind address — `127.0.0.1` only or `0.0.0.0` into the LAN. **`docker run`, `sysctl`, kernel cmdline, `update-grub` and reboots only with explicit approval** — propose the commands, do not run them silently; `sudo` belongs to the user. **Always back up the database before changing it** (see pitfalls: one wrong column type bricks the container).

> **Automation:** everything below is available as an Ansible playbook under `ansible/`.

---

## Architecture

```
Browser :8080 ── Open WebUI (Docker, pinned tag)
                    │  chat        ──► :8084 Qwen3.6-35B-A3B  (+ :8087–:8089 Gemma 4)
                    │  RAG embed   ──► :8085 Qwen3-Embedding-8B
                    │  RAG rerank  ──► :8086 Qwen3-Reranker-8B   (/v1/rerank, FULL url)
                    │  TTS         ──► :8091 Chatterbox (multilingual, /v1/audio/speech)
                    │  STT            built-in local Whisper (faster-whisper, large-v3-turbo)
                    │  date/time     system-prompt placeholders, no tool needed
                    └  web search    DuckDuckGo — RAG, NOT a tool call
                    │
                    ▼
        SQLite  /app/backend/data/webui.db   (named Docker volume `open-webui`)
```

These ports are the same on Linux and macOS: setup-local-llm serves chat through llama.cpp or vllm-mlx depending on the platform, but the port map and the embedding model never change — so nothing in this repo is OS-dependent except Docker networking.

## Prerequisites

| | **Debian** | **macOS (Apple Silicon)** |
|---|---|---|
| Docker | Docker Engine (native) | Docker Desktop (must be running) |
| Networking | `--network host` works | **not usable** → publish the port (`-p 8080:8080`) |
| Reaching the host | `localhost` is the host | `localhost` is the **VM** → `host.docker.internal` |
| Memory | VM layer absent | Docker Desktop → Settings → Resources; **4 GiB** is a sane start (the built-in Whisper model needs room) |

The model servers must have enough GPU-addressable memory before any of this matters — GTT on AMD, the wired limit on Apple Silicon. That is hardware territory and lives in the model repo: **[setup-local-llm/PLATFORMS.md](https://github.com/sostrowsk/setup-local-llm/blob/main/PLATFORMS.md)**.

> **Pitfall (experienced):** if a model is larger than the GPU memory limit, llama.cpp still loads it and then thrashes forever — 24 tokens took over 25 minutes, with **no error in the log, just slowness**. If the UI feels catatonic, check the model host before debugging Open WebUI.

## Step 1 — Configuration (env file, declarative)

Write `~/open-webui/openwebui.env` (full template: `ansible/templates/openwebui.env.j2`). It is passed to the container with `--env-file`:

```ini
TZ=Europe/Berlin                         # see pitfall — set it from the START
ENABLE_PERSISTENT_CONFIG=false           # env is authoritative on EVERY start
ENABLE_VERSION_UPDATE_CHECK=false

ENABLE_OPENAI_API=true
ENABLE_OLLAMA_API=false                  # deliberately off — llama.cpp/MLX only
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
WHISPER_LANGUAGE=de                      # built-in engine only, env-only setting

AUDIO_TTS_ENGINE=openai                  # Chatterbox speaks OpenAI's TTS API
AUDIO_TTS_OPENAI_API_BASE_URL=http://LLMHOST:8091/v1
AUDIO_TTS_OPENAI_API_KEY=local
AUDIO_TTS_MODEL=chatterbox-multilingual
AUDIO_TTS_VOICE=Emily.wav                # = file name in the server's voices/ dir

ENABLE_WEB_SEARCH=true                   # 0.8.x: ENABLE_RAG_WEB_SEARCH
WEB_SEARCH_ENGINE=duckduckgo             # 0.8.x: RAG_WEB_SEARCH_ENGINE
WEB_SEARCH_RESULT_COUNT=3
```

On macOS `LLMHOST` is **`host.docker.internal`** whenever the model servers run on the same Mac (the playbook rewrites a loopback address itself). And those servers must then bind `0.0.0.0` — a server on `127.0.0.1` is invisible from inside the VM.

## Step 2 — Start the container

### Part A — Debian

```bash
docker run -d --name open-webui \
  --network host --restart unless-stopped \
  -v open-webui:/app/backend/data \
  --env-file ~/open-webui/openwebui.env \
  ghcr.io/open-webui/open-webui:v0.10.2
```

### Part B — macOS

```bash
docker run -d --name open-webui \
  -p 8080:8080 --restart unless-stopped \
  -v open-webui:/app/backend/data \
  --env-file ~/open-webui/openwebui.env \
  ghcr.io/open-webui/open-webui:v0.10.2
```

**Use a fixed version tag**, never `:main` — otherwise nobody knows what is running. `--restart unless-stopped` is the autostart: no systemd unit, no launchd agent (on macOS the container comes back when Docker Desktop starts).

`TZ` must be set **from the start.** Without it the container runs on UTC and `{{CURRENT_TIME}}` silently reports the wrong time (2 hours off in CEST). Retrofitting means recreating the container; the volume survives. To find out what the original container was actually given:

```bash
docker inspect open-webui --format '{{range .Config.Env}}{{println .}}{{end}}' | sort > /tmp/env_c
docker image inspect IMAGE --format '{{range .Config.Env}}{{println .}}{{end}}' | sort > /tmp/env_i
comm -23 /tmp/env_c /tmp/env_i        # only THIS was passed in — the rest is image default
docker stop open-webui && docker rename open-webui open-webui-old   # rollback reserve
```

## Step 3 — First start

1. Open `http://127.0.0.1:8080` — **the first account created becomes admin** (create it immediately; afterwards disable signup in the admin panel if the UI is exposed to the LAN).
2. The first start is slow: the built-in Whisper model (~1.6 GB) and the frontend cache are set up once.
3. In a chat, `Qwen3.6-35B-A3B-Q8_0` must appear in the model picker (name = server alias).

> **Pitfall (experienced) — `https://` instead of `http://` in the connections.** llama-server speaks plain HTTP; the TLS handshake fails and the model list stays empty ("no models"). The log says `Connection error: Cannot connect to host … ssl:default`. **Careful with that diagnosis:** the `ssl:default` suffix appears in *every* aiohttp connection error, including plain HTTP against a dead port. It is **no** proof of a TLS problem. Distinguish cleanly:
> ```bash
> docker exec open-webui curl -s -m5 -o /dev/null -w '%{http_code}\n' http://HOST:8084/v1/models   # 200
> docker exec open-webui curl -s -m5 -o /dev/null -w '%{http_code}\n' https://HOST:8084/v1/models  # 000
> ```

> **Pitfall (experienced) — the database beats environment variables.** By default Open WebUI adopts `OPENAI_API_BASE_URLS` & friends into its `PersistentConfig` on the *first* start only and ignores the variable afterwards: a changed `docker run` line does nothing. **This setup avoids that with `ENABLE_PERSISTENT_CONFIG=false`**, which makes the env file authoritative on every start. The trade-off: changes made through the admin UI to those settings do not survive a restart — edit the env file (or `group_vars/all.yml`) instead. If you ever remove that flag, the admin UI becomes the source of truth again.

## Date & time (the "date tool" that is not a tool)

**No tool needed.** Open WebUI substitutes placeholders in the system prompt before it reaches the model — more reliable than a tool, because the information is always in context and the model never has to decide to fetch it.

Available in v0.10.2 (verified): `{{CURRENT_DATE}}` · `{{CURRENT_DATETIME}}` · `{{CURRENT_TIME}}` · `{{CURRENT_WEEKDAY}}` · `{{USER_NAME}}` · `{{USER_LOCATION}}`
**Not** available: `{{CURRENT_TIMEZONE}}` — write the timezone in literally.

Enter under **Workspace → Models → \<model\> → System prompt** (this is per model and cannot be set through the env file):

```
Today is {{CURRENT_WEEKDAY}}, {{CURRENT_DATE}}, {{CURRENT_TIME}} (Europe/Berlin).
```

Result: `Today is Saturday, 2026-07-25, 12:33:08 PM (Europe/Berlin).`

Notes from operation:

- The weekday comes out **in English**; models translate it themselves when answering in another language. Not a problem in practice.
- Without an explicit timezone the model **guesses** one from the language — accidentally right in a German context, wrong for users elsewhere. A fixed abbreviation like `CEST` goes stale at the end of DST (2026: from Oct 25) — prefer `Europe/Berlin`.
- Asked "do you have a date tool?", the model correctly answers **no** — it has none. Test with "what weekday is it today?" instead.

Verification without a browser (in v0.10.2 `prompt_template` is **async**):

```bash
docker exec -i open-webui python3 -c "
import os,sys,asyncio; os.environ['WEBUI_AUTH']='False'; sys.path.insert(0,'/app/backend')
from open_webui.utils.task import prompt_template
print(asyncio.run(prompt_template('{{CURRENT_WEEKDAY}} {{CURRENT_DATE}} {{CURRENT_TIME}}')))" 2>/dev/null
```

## Web search (DuckDuckGo)

Configured by the env file above; in the UI under **Admin → Settings → Web Search**. `duckduckgo` needs no API key. Engines available in v0.10.2 include: `duckduckgo searxng brave google_pse tavily bing exa kagi mojeek perplexity serpapi serper yacy yandex jina_search firecrawl linkup microsoft_web_iq`.

Check the persisted keys:

```bash
docker exec -i open-webui python3 -c "
import sqlite3; c=sqlite3.connect('/app/backend/data/webui.db')
for k in ['web.search.enable','web.search.engine','web.search.result_count']:
    print(k,'=',c.execute('select value from config where key=?',(k,)).fetchone()[0])"
```

**Using it in a chat:** the "Web Search" toggle in the input field — in 0.8.12 behind the **⁘ symbol** right of the **+** (the `+` is for file attachments only). *Not re-checked in 0.10.2; the position may differ.* A successful search is recognisable by the **source citations** under the answer.

> **Pitfall (experienced):** web search is **RAG, not a tool call**. The flow: toggle on → Open WebUI searches → loads N results → embeds them → pushes the text into the context. The model is never asked and **never learns that a search function exists**. Asked "can you use DuckDuckGo?", it therefore *always* says no — that is not a misconfiguration. Likewise "my knowledge ends in 2024" is pure training knowledge. Test it properly: toggle on, ask about something after the training cutoff, watch for source links.

Functional test without a browser:

```bash
docker exec -i open-webui python3 -c "
import os,sys; os.environ['WEBUI_AUTH']='False'; sys.path.insert(0,'/app/backend')
from open_webui.retrieval.web.duckduckgo import search_duckduckgo
for r in search_duckduckgo('llama.cpp GGUF', 3, []): print('-', r.title[:60], r.link[:50])" 2>/dev/null
```

## Verification

`bash ansible/files/verify_openwebui.sh` covers all of the following: container state and image tag, `/health`, container clock vs. host clock, placeholder substitution, persisted web-search keys, the three backends (chat, embeddings, rerank sanity), TTS, and — the most common failure — reachability of the chat backend **from inside the container**.

```bash
curl -s http://LLMHOST:8084/health                                      # {"status":"ok"} (503 while loading)
curl -s http://LLMHOST:8084/v1/models                                   # id = --alias
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/health   # 200
docker exec open-webui date '+%F %T %Z'                                 # must match host time

# Tool calling (mandatory if tools/MCP are to be used later):
curl -s http://LLMHOST:8084/v1/chat/completions -H 'Content-Type: application/json' -d '{
 "model":"MODEL","messages":[{"role":"user","content":"Weather in Berlin? Use the tool."}],
 "tools":[{"type":"function","function":{"name":"get_weather","parameters":{"type":"object",
           "properties":{"city":{"type":"string"}}}}}],"tool_choice":"auto","max_tokens":600}'
# → finish_reason MUST be "tool_calls"
```

### Acceptance

1. **UI reachable** — `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/health` → `200`.
2. **Clock is right** — `docker exec open-webui date '+%F %T %Z'` matches the host.
3. **Placeholders are substituted** — the snippet above prints weekday, date and time; `{{CURRENT_TIMEZONE}}` stays unresolved, as expected.
4. **Models appear** — Admin → Models lists the model from :8084 under the name from the model layer's acceptance criterion 1. An empty list points at `https://` in the connection, a dead port, or a server still loading.
5. **Chat answers** in the browser without an error.
6. **The date is correct** — "what weekday is it today?" is answered correctly.
7. **Web search yields sources** — toggle on, ask about something past the training cutoff → source links under the answer.
8. **RAG uses the external services** — upload a document into a knowledge collection and query it; requests to :8085 and :8086 show up in the logs, and reranking reorders the results.
9. **Voice output works** — the speaker icon under an answer makes Chatterbox speak it.
10. **Autostart holds** — after `docker restart open-webui` criterion 1 passes again within ~60 s.

### Why `--jinja` is not optional (on the model side)

As soon as a model ships its own chat template (thinking block, tool calls), llama.cpp without that flag falls back to a generic one: reasoning ends up in the normal content instead of `reasoning_content`, and tool calls do not work at all.

### llama.cpp memory behaviour

The **KV cache is reserved for the full context at load time**. Consumption is static afterwards and does not grow with long chats, which makes planning predictable. With sliding-window attention it is surprisingly cheap: 128k cost only ~6.5 GiB instead of the naively expected 24 GiB.

## Pitfalls

- **Reranker URL must be complete** (`…/v1/rerank`): Open WebUI appends nothing — a bare base URL fails silently and results stay unranked.
- **Changing the embedding model ⇒ re-index:** changing `RAG_EMBEDDING_MODEL` (or its dimensions) invalidates existing knowledge collections — delete and re-upload them.
- **`RAG_EMBEDDING_BATCH_SIZE=1`** is the safe value for llama.cpp's `/v1/embeddings`; raise it only after verifying batching works on your build.
- **Read-aloud with a cloned voice:** Open WebUI's TTS client sends only `model`, `input`, `voice`, `speed` and `response_format` — there is **no field for a reference recording**, so a cloned Qwen3-TTS voice cannot be addressed directly. Point `tts_base_url` at the voice proxy from setup-local-llm (`tools/tts_voice_proxy.py`, default :8093) and use `tts_voice: "<speaker>_<mood>"`; the proxy injects `ref_audio`/`ref_text` and returns one correctly assembled WAV. Details: [QWEN3-TTS.md](https://github.com/sostrowsk/setup-local-llm/blob/main/QWEN3-TTS.md).
- **TTS voice must exist on the server:** `AUDIO_TTS_VOICE` is a file name from Chatterbox's `voices/` directory (`GET :8091/v1/audio/voices` lists them). Open WebUI sends no language parameter — output language follows the *text* plus the server-side default (`generation_defaults.language: de` in setup-local-llm).
- **External STT needs the full model name:** if you move transcription off the container (`AUDIO_STT_ENGINE=openai` against a Whisper server), pass the complete model name — alias forms like `whisper-1` get rejected by vllm-mlx. `WHISPER_LANGUAGE` only affects the *built-in* engine; the openai engine has no language pinning, the language follows the audio.
- **Air-gapped operation:** after the first successful start (Whisper model cached in the volume) you can add `OFFLINE_MODE=true` and `HF_HUB_OFFLINE=1`; enabling them on a *fresh* install aborts startup (no embedding model loadable).
- **`docker exec … python3 - <<EOF` does nothing, exit 0:** `docker exec` only forwards stdin with **`-i`** — otherwise you run an empty program.

## Troubleshooting (all personally experienced)

| Symptom | Cause → fix |
|---|---|
| "No models" under Admin → Models | `https://` instead of `http://` in the connections, or llama-server still loading (503) |
| Changed env has no effect | `ENABLE_PERSISTENT_CONFIG` left at its default: the DB wins. Either set it to `false` (this setup) or change the value in the admin UI |
| Container restart-loops, `TypeError: fromisoformat: argument must be str` | Something wrote to the DB with the wrong column type: in ≤0.8.x `config.updated_at` is **DATETIME (text)**, but **INTEGER** in `model`. Fix: `update config set updated_at = datetime('now') where typeof(updated_at) != 'text'` |
| Time off by 1–2 h | `TZ` not set in the container (defaults to UTC) → recreate it with `TZ=…` |
| Model says "I cannot search" | Expected — web search is RAG, not a tool. Use the toggle in the input field |
| 24 tokens take >25 min, swap grows | Model larger than the GPU memory limit → see PLATFORMS.md in setup-local-llm |
| `finish_reason` never `tool_calls` | `--jinja` missing on the model server, or llama.cpp too old |
| A newly started model does not appear | Open WebUI queries its backends **at startup** → restart the container after starting another model server |
| Configuration "gone" after an update | In 0.9+ Alembic ran "reshape config to per key rows": instead of one JSON document there are now ~381 key rows, and `rag.web.search.*` is called **`web.search.*`**. Values were migrated, only the keys were renamed |
| Logged out after an update | Expected — log in again. Credentials stay in the DB |
| `Connection error … ssl:default` for unused ports | Harmless: aiohttp's standard text for "nothing reachable", not a TLS problem |
| Container cannot reach the model server (macOS) | Inside the container `localhost` is the Docker VM → use `host.docker.internal`, and bind the model server to `0.0.0.0`. `--network host` does not exist there |

## Update & rollback

```bash
# 1) back up the DB — migrations are one-way!
docker cp open-webui:/app/backend/data/webui.db ~/open-webui/backups/webui-$(date +%F-%H%M).db
# 2) pull the image, keep the old container as a rollback
docker pull ghcr.io/open-webui/open-webui:vX.Y.Z
docker stop open-webui && docker rename open-webui open-webui-old
# 3) docker run … as in step 2, with the new tag
docker logs open-webui 2>&1 | grep -iE 'alembic|error'    # check the migrations
```

**A rollback needs both:** the old container *and* the restored database backup. The old code cannot read the migrated schema, so merely switching the container back will fail. The playbook does steps 1 and 2 automatically whenever it recreates the container.

## Operations & extensions

- **Tools:** three routes — native Python tools (Workspace → Tools; the schema is generated from docstring + type hints), external OpenAPI tool servers, and the MCP client (`utils/mcp/client.py`). All require a model with working tool calling (test above).
- **Deep research:** not built in, neither in 0.8.12 nor 0.10.2 — code hits for the term are just Perplexity's model name `sonar-deep-research`. Web search stays single-pass (1 search → N results → 1 answer). Real iteration needs a **pipe function** (registers itself as its own "model" and may run arbitrary logic) or an external agent behind an OpenAI-compatible endpoint.
- **Code interpreter:** `pyodide` (browser sandbox, no host access) or `jupyter` (real execution).
- **Security:** a model server on `0.0.0.0` without an API key plus Open WebUI on `0.0.0.0` means everyone on the LAN can use the model. The critical combination is **web search + shell tool** — a manipulated web page can trigger commands via prompt injection. If terminal access is needed, confine it to its own container, not the host. For purely local operation, bind everything to `127.0.0.1`.
- **Configuration locations:** volume `open-webui` → `/app/backend/data/webui.db` (configuration, chats, users) · host-side env file `~/open-webui/openwebui.env` · DB backups `~/open-webui/backups/`.

## Consumers / neighbours

- Model endpoints: repo `setup-local-llm` (fleet, ports, verified reranker GGUF — most community reranker GGUFs return broken near-zero scores; the verify script there catches it; hardware and memory tuning in its `PLATFORMS.md`).
- `setup-hermes-honcho` uses the same endpoints as an agent backend.
- The LLM wiki (`setup-obsidian-llm-wiki`) stays Claude-Code/Hermes-maintained — Open WebUI is the *chat/RAG* frontend, not the wiki maintainer.
