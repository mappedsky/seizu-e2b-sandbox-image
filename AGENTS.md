# Agent Guidelines

This repository builds the images Seizu's E2B sandbox templates are made from:
the coding agent's (the `agent` target: git, gh, curl, Node.js, uv and the agent
CLIs) and the credential proxy's (the `proxy` target: LiteLLM's proxy server),
and `scripts/build_template.py`, which turns a published image into an E2B
template. What the templates must provide is defined by Seizu
(`reporting/services/sandbox_agent.py` and `sandbox_remediation.py` in
mappedsky/seizu); a change to what Seizu runs in them is a change to Seizu
first.

## Layout

| Path | What it is |
|---|---|
| `Dockerfile` | Both targets. No default target |
| `checks/` | What each template must do, as a shell script run as an unprivileged user: in the image by `scripts/check-image.sh`, and in a sandbox of a new build by `scripts/build_template.py` |
| `scripts/build_template.py` | Builds an E2B template from an image named by digest, checks it, prints Seizu's setting |
| `scripts/check-image.sh` | Runs a built image's check locally, with no network |
| `agent/` | `package.json` and `package-lock.json` for the CLIs the `agent` target installs with `npm ci` |
| `tests/` | Unit tests for the builder |

## Rules

- **The proxy image holds only the proxy.** It runs with the real provider
  key: nothing goes into it that the proxy does not need.
- **Neither image sets `USER` or creates a user.** E2B provisions `user` when it
  builds a template; `scripts/check-image.sh` fails an image that sets one.
- **Templates are built from digests, never tags**, and in CI only after the
  image's attestation verifies.
- **The E2B API key stays in the `e2b` environment** and reaches only the step
  that builds a template. No job that runs on pull requests may need it.
- **Pin everything.** Actions by commit SHA with a `# vX.Y.Z` comment,
  pre-commit hooks by SHA with `# frozen: vX.Y.Z`, images by digest, Python
  packages through `uv.lock`, the agent CLIs through `agent/package-lock.json`,
  release tarballs by `ADD --checksum`, apt packages at exact versions from a
  dated `snapshot.debian.org` archive. Pick releases at least seven days old,
  matching `exclude-newer` in `pyproject.toml`.
- **The snapshot is for this Dockerfile's own apt runs only**
  (`APT_CONFIG=/etc/apt/snapshot.conf`). Never write it into
  `/etc/apt/sources.list.d`: E2B provisions every template with a plain
  `apt-get update` against the image's sources, and a snapshot's Release files
  expire within days, so every template build fails. `scripts/check-image.sh`
  runs that provisioning as a dry run.
- **Workflows** start from `permissions: {}`, grant per job, and check out with
  `persist-credentials: false`. `zizmor` and `actionlint` run in pre-commit.

## Commands

```bash
make test     # uv run pytest
make lint     # pre-commit on every file
make check    # build both targets for linux/amd64, then scripts/check-image.sh
make template TARGET=agent IMAGE=<image>@sha256:... TAG=<tag>   # needs E2B_API_KEY
```

After editing `pyproject.toml`, run `uv lock` and commit both files together.
The `proxy` and `build` groups resolve separately (`conflicts` in
`pyproject.toml`): LiteLLM's exact pins are incompatible with a current e2b SDK.
