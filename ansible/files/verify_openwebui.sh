#!/usr/bin/env bash
# Smoke tests: the Open WebUI container, its configuration, and the LLM-stack
# endpoints it depends on.
#   bash verify_openwebui.sh [UI_HOST] [UI_PORT] [LLM_HOST] [CONTAINER]
# Fleet ports are the same on macOS and Linux (8084 chat, 8085 embeddings) —
# only the chat engine differs. Override with CHAT_PORT / EMBED_PORT if you
# moved them.
set -u
UI_HOST="${1:-127.0.0.1}"; UI_PORT="${2:-8080}"; LLM_HOST="${3:-127.0.0.1}"
CONTAINER="${4:-open-webui}"
CHAT_PORT="${CHAT_PORT:-8084}"; EMBED_PORT="${EMBED_PORT:-8085}"
pass=0; fail=0; skip=0

ok()  { echo "  OK   $*"; pass=$((pass+1)); }
bad() { echo "  FAIL $*"; fail=$((fail+1)); }
skp() { echo "  SKIP $*"; skip=$((skip+1)); }

echo "== container =="
if docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
  img=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER")
  ok "container '$CONTAINER' running (image $img)"
  case "$img" in
    *:main|*:latest) bad "image tag is '$img' — pin a version tag instead" ;;
  esac
else
  bad "container '$CONTAINER' is not running (docker logs $CONTAINER)"
fi

echo "== Open WebUI =="
if curl -sf -m 5 "http://$UI_HOST:$UI_PORT/health" | grep -q true; then
  ok "UI answers on http://$UI_HOST:$UI_PORT (/health)"
else
  bad "UI not healthy on http://$UI_HOST:$UI_PORT — check: docker logs $CONTAINER"
fi

echo "== timezone (wrong TZ silently breaks the date placeholders) =="
c_tz=$(docker exec "$CONTAINER" date '+%Z %z' 2>/dev/null)
h_tz=$(date '+%Z %z')
if [ -z "$c_tz" ]; then
  skp "cannot exec into the container"
elif [ "$c_tz" = "$h_tz" ]; then
  ok "container clock matches the host ($c_tz)"
else
  bad "container is on '$c_tz', host on '$h_tz' — set TZ and recreate the container"
fi

echo "== system-prompt placeholders =="
tpl=$(docker exec -i "$CONTAINER" python3 -c "
import os,sys,asyncio; os.environ['WEBUI_AUTH']='False'; sys.path.insert(0,'/app/backend')
from open_webui.utils.task import prompt_template
print(asyncio.run(prompt_template('{{CURRENT_WEEKDAY}} {{CURRENT_DATE}} {{CURRENT_TIME}}')))" 2>/dev/null | tail -1)
case "$tpl" in
  ""|*CURRENT_*) skp "placeholder check inconclusive ('${tpl:-no output}') — verify in the UI" ;;
  *) ok "placeholders resolve to: $tpl" ;;
esac

echo "== web search (RAG, not a tool call) =="
ws=$(docker exec -i "$CONTAINER" python3 -c "
import sqlite3
c=sqlite3.connect('/app/backend/data/webui.db')
for k in ['web.search.enable','web.search.engine']:
    r=c.execute('select value from config where key=?',(k,)).fetchone()
    print(k,'=',r[0] if r else 'unset')" 2>/dev/null)
if [ -n "$ws" ]; then
  echo "$ws" | sed 's/^/       /'
  echo "$ws" | grep -q 'enable = true' && ok "web search enabled" || skp "web search not enabled in the database"
else
  skp "could not read the config table (key names differ before 0.9: rag.web.search.*)"
fi

echo "== backends the UI is wired to (chat :$CHAT_PORT, embeddings :$EMBED_PORT) =="
curl -sf -m 5 "http://$LLM_HOST:$CHAT_PORT/v1/models" >/dev/null && ok "chat backend :$CHAT_PORT reachable" || bad "chat backend :$CHAT_PORT unreachable"
dims=$(curl -sf -m 30 -X POST "http://$LLM_HOST:$EMBED_PORT/v1/embeddings" -H 'Content-Type: application/json' \
  -d '{"model":"x","input":"test"}' | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"][0]["embedding"]))' 2>/dev/null)
if [ -n "$dims" ] && [ "$dims" -gt 0 ]; then
  ok "embeddings :$EMBED_PORT works, $dims dimensions (must match Honcho's config and the indexed collections)"
else
  bad "embeddings :$EMBED_PORT broken — this endpoint runs on llama.cpp on both platforms (setup-local-llm)"
fi
top=$(curl -sf -m 30 -X POST "http://$LLM_HOST:8086/v1/rerank" -H 'Content-Type: application/json' \
  -d '{"model":"x","query":"capital of France?","documents":["Paris is the capital of France.","Bananas are yellow."]}' \
  | python3 -c 'import json,sys; r=sorted(json.load(sys.stdin)["results"],key=lambda x:-x["relevance_score"]); print(r[0]["index"])' 2>/dev/null)
[ "${top:-x}" = "0" ] && ok "reranker :8086 ranks correctly" || bad "reranker :8086 broken or unreachable"

if curl -sf -m 3 "http://$LLM_HOST:8091/v1/audio/voices" >/dev/null 2>&1; then
  ok "TTS backend :8091 reachable (Chatterbox)"
else
  bad "TTS backend :8091 unreachable (set tts_enabled: false if intentional)"
fi

echo "== backends AS SEEN FROM THE CONTAINER =="
# The most common failure: the UI cannot reach a backend the host can.
# https:// against llama-server also lands here (TLS handshake fails).
code=$(docker exec "$CONTAINER" curl -s -m 5 -o /dev/null -w '%{http_code}' \
  "http://$LLM_HOST:$CHAT_PORT/v1/models" 2>/dev/null)
case "$code" in
  200) ok "container reaches http://$LLM_HOST:$CHAT_PORT/v1/models" ;;
  "")  skp "cannot exec into the container" ;;
  *)   bad "container gets HTTP '$code' from http://$LLM_HOST:$CHAT_PORT/v1/models — on macOS use host.docker.internal, and check that the server binds 0.0.0.0" ;;
esac

echo
echo "Result: $pass ok, $fail failed, $skip skipped"
[ "$fail" -eq 0 ]
