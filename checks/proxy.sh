#!/usr/bin/env bash
# What Seizu's credential proxy does with the proxy template, as the user that
# runs it: start LiteLLM from a config shaped like Seizu's (a wildcard route,
# keys from the environment, a spend cap, a master key), wait for its health
# endpoint with curl, and check that the master key is required. Needs no
# network and no real provider key.
set -euo pipefail

port="${PROXY_CHECK_PORT:-4000}"
work="$(mktemp -d)"
cat >"${work}/litellm.yaml" <<'CONFIG'
model_list:
  - model_name: "*"
    litellm_params:
      model: "anthropic/*"
      api_key: os.environ/PROXY_REAL_KEY
litellm_settings:
  max_budget: 1
general_settings:
  master_key: os.environ/PROXY_MASTER_KEY
CONFIG

PROXY_REAL_KEY="not-a-real-key"
PROXY_MASTER_KEY="sk-check-$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
export PROXY_REAL_KEY PROXY_MASTER_KEY

litellm --version
litellm --config "${work}/litellm.yaml" --port "$port" >"${work}/litellm.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; rm -rf "$work"' EXIT

for _ in $(seq 1 90); do
  if curl -sf "http://localhost:${port}/health/liveliness" >/dev/null 2>&1; then
    break
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    break
  fi
  sleep 2
done
if ! curl -sf "http://localhost:${port}/health/liveliness" >/dev/null 2>&1; then
  echo "FAIL  the proxy did not become healthy; its log:" >&2
  tail -n 60 "${work}/litellm.log" >&2
  exit 1
fi
echo "ok    proxy healthy on port ${port}"

# Without a database LiteLLM refuses an unknown key with a 400 or 500 rather
# than a 401; what matters is that it is refused.
for key in "" "sk-wrong-key"; do
  status="$(curl -s -o /dev/null -w '%{http_code}' ${key:+-H "Authorization: Bearer ${key}"} \
    "http://localhost:${port}/v1/models")"
  if [ "${status:0:1}" = "2" ]; then
    echo "FAIL  a request ${key:+with a wrong key}${key:-without a key} got HTTP ${status}" >&2
    exit 1
  fi
done
status="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${PROXY_MASTER_KEY}" \
  "http://localhost:${port}/v1/models")"
if [ "$status" != "200" ]; then
  echo "FAIL  a request with the master key got HTTP ${status}, not 200" >&2
  exit 1
fi
echo "ok    the master key is required, as $(id -un 2>/dev/null || id -u)"
