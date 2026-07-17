#!/usr/bin/env bash
# Smoke tests: Open WebUI itself + the LLM-stack endpoints it depends on.
#   bash verify_openwebui.sh [UI_HOST] [UI_PORT] [LLM_HOST]
set -u
UI_HOST="${1:-127.0.0.1}"; UI_PORT="${2:-8080}"; LLM_HOST="${3:-127.0.0.1}"
pass=0; fail=0

ok()  { echo "  OK   $*"; pass=$((pass+1)); }
bad() { echo "  FAIL $*"; fail=$((fail+1)); }

echo "== Open WebUI =="
if curl -sf -m 5 "http://$UI_HOST:$UI_PORT/health" | grep -q true; then
  ok "UI answers on http://$UI_HOST:$UI_PORT (/health)"
else
  bad "UI not healthy on http://$UI_HOST:$UI_PORT — check the service log"
fi

echo "== Backends the UI is wired to =="
curl -sf -m 5 "http://$LLM_HOST:8084/v1/models" >/dev/null && ok "chat backend :8084 reachable" || bad "chat backend :8084 unreachable"
curl -sf -m 30 -X POST "http://$LLM_HOST:8085/v1/embeddings" -H 'Content-Type: application/json' \
  -d '{"model":"x","input":"test"}' | grep -q embedding && ok "embeddings :8085 works" || bad "embeddings :8085 broken"
top=$(curl -sf -m 30 -X POST "http://$LLM_HOST:8086/v1/rerank" -H 'Content-Type: application/json' \
  -d '{"model":"x","query":"capital of France?","documents":["Paris is the capital of France.","Bananas are yellow."]}' \
  | python3 -c 'import json,sys; r=sorted(json.load(sys.stdin)["results"],key=lambda x:-x["relevance_score"]); print(r[0]["index"])' 2>/dev/null)
[ "${top:-x}" = "0" ] && ok "reranker :8086 ranks correctly" || bad "reranker :8086 broken or unreachable"

if curl -sf -m 3 "http://$LLM_HOST:8091/v1/audio/voices" >/dev/null 2>&1; then
  ok "TTS backend :8091 reachable (Chatterbox)"
else
  bad "TTS backend :8091 unreachable (set tts_enabled: false if intentional)"
fi

echo
echo "Result: $pass ok, $fail failed"
[ "$fail" -eq 0 ]
