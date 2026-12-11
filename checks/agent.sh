#!/usr/bin/env bash
# What Seizu's coding agent and push sandboxes need from the agent template,
# checked as the user that runs them: every tool on PATH in a plain and a login
# shell, and each tool runs. Runs both against the image (scripts/check-image.sh)
# and in a sandbox of a new template (scripts/build_template.py), so it checks
# nothing E2B changes: E2B's user has sudo and may own /usr/local.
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

echo "ok    agent tools, as $(id -un 2>/dev/null || id -u)"
