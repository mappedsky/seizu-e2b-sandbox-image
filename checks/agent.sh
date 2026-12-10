#!/usr/bin/env bash
# What Seizu's coding agent and push sandboxes need from the agent template,
# checked as the user that runs them: every tool on PATH in a plain and a login
# shell, each tool runs, and none of the CLIs can be replaced by that user.
set -euo pipefail

tools=(git gh curl node npm uv claude codex opencode)

for shell in "bash -c" "bash -lc"; do
  for tool in "${tools[@]}"; do
    if ! $shell "command -v $tool" >/dev/null; then
      echo "FAIL  $tool is not on PATH in '$shell'" >&2
      exit 1
    fi
  done
done

git --version
gh --version | head -1
curl --version | head -1
echo "node $(node --version)"
echo "npm $(npm --version)"
uv --version
claude --version
codex --version
echo "opencode $(opencode --version)"

for tool in gh claude codex opencode; do
  bin="$(readlink -f "$(command -v "$tool")")"
  if [ -w "$bin" ]; then
    echo "FAIL  $tool ($bin) is writable by $(id -un 2>/dev/null || id -u)" >&2
    exit 1
  fi
done

echo "ok    agent tools, as $(id -un 2>/dev/null || id -u)"
