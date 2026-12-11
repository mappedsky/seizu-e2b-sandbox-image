# seizu-e2b-sandbox-image

Images for the [E2B](https://e2b.dev) sandbox templates that
[Seizu](https://github.com/mappedsky/seizu)'s CVE remediation runs on.

Seizu's remediation workflow runs a coding agent (Claude Code, Codex or
opencode) in one sandbox, pushes its change from a second, fresh one, and can
keep the real model provider key out of both in a third: a short-lived
[LiteLLM](https://github.com/BerriAI/litellm) credential proxy. On E2B, each of
those sandboxes is created from a template, and this repository builds them:

| Target | Image | E2B template | Seizu setting |
|---|---|---|---|
| `agent` | `ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent` | `seizu-agent` | `SANDBOX_AGENT_E2B_TEMPLATE` (the agent and push sandboxes) |
| `proxy` | `ghcr.io/mappedsky/seizu-e2b-sandbox-image-proxy` | `seizu-litellm-proxy` | `SANDBOX_AGENT_CREDENTIAL_PROXY_E2B_TEMPLATE` |

Seizu's chat sandbox is not built here: on E2B it runs E2B's code interpreter
template. The images for Amazon Bedrock AgentCore Runtime are in
[seizu-bedrock-sandbox-image](https://github.com/mappedsky/seizu-bedrock-sandbox-image).

## What is in the images

Both are `linux/amd64`, which is what E2B runs, built on
`python:3.13-slim-trixie` pinned by digest. Neither sets a user: E2B adds its
runtime and the sandbox's `user` account (home `/home/user`) when it builds a
template from the image, and Seizu runs every command as that user.

**`agent`** carries what a remediation run needs, so Seizu's install step finds
every tool present and installs nothing:

| Tool | Version | Pinned by |
|---|---|---|
| `git` | 2.47.3 | Exact version, from the Debian archive as of `DEBIAN_SNAPSHOT` (`snapshot.debian.org`) |
| `curl` | 8.14.1 | The same |
| `gh` | 2.105.0 | Release tarball, SHA-256 |
| Node.js and `npm` | 26.13.1 (LTS) | Release tarball, SHA-256 |
| `uv` | 0.13.13 | Image digest |
| `claude` (Claude Code) | 2.1.330 | `agent/package-lock.json` integrity hashes |
| `codex` (Codex CLI) | 0.172.0 | `agent/package-lock.json` integrity hashes |
| `opencode` | 1.19.6 | `agent/package-lock.json` integrity hashes |

In the image, every tool is root-owned and the CLIs' self-updates are off
(`DISABLE_AUTOUPDATER`, `OPENCODE_DISABLE_AUTOUPDATE`; Codex, installed from
npm, does not update itself), so a run uses the versions the image was built
with. Because `gh` is present, Seizu's `REMEDIATION_GH_VERSION` and
`REMEDIATION_GH_SHA256` do not apply.

A repository whose tests need another toolchain (Go, a JDK, a different
Python) needs it in the image too: build your own image `FROM` this one,
pinned the same way, and run `scripts/check-image.sh` against it.

**`proxy`** carries LiteLLM's proxy server and `curl`, which Seizu's start-up
script polls the proxy's health with, and nothing else, because this sandbox
holds the real provider key. LiteLLM and every dependency come from the `proxy`
group in `uv.lock`, wheels only, each checked against its hash. The build fails
unless `litellm.proxy.proxy_server` imports.

## Using it with Seizu

E2B templates belong to a team. Build the templates into yours from the
published images, **by digest**, with this repository's builder and your E2B API
key. It builds the template, starts a sandbox from the new build, runs the same
check the image passed in CI there as `user`, and prints the setting to give
Seizu:

```bash
git clone https://github.com/mappedsky/seizu-e2b-sandbox-image && cd seizu-e2b-sandbox-image
git checkout v0.1.0

VERSION=0.1.0
IMAGE=ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent
DIGEST="$(crane digest "${IMAGE}:${VERSION}")"
gh attestation verify "oci://${IMAGE}@${DIGEST}" --repo mappedsky/seizu-e2b-sandbox-image

export E2B_API_KEY=e2b_...
make template TARGET=agent IMAGE="${IMAGE}@${DIGEST}" TAG="${VERSION}"
```

```
SANDBOX_AGENT_E2B_TEMPLATE=seizu-agent:<build id>
```

The proxy is built the same way, from
`ghcr.io/mappedsky/seizu-e2b-sandbox-image-proxy` with `TARGET=proxy`, and
goes into `SANDBOX_AGENT_CREDENTIAL_PROXY_E2B_TEMPLATE`. Seizu needs it only
with `SANDBOX_AGENT_CREDENTIAL_PROXY_ENABLED=true`.

**Pin the build, not a tag.** The builder prints `<name>:<build id>`. A tag
(`seizu-agent:0.1.0`) works too, but anyone holding your team's API key can move
it to another build; a build id cannot be moved. Seizu's own API key is one of
those, so a tag is only as fixed as that key is safe.

The rest of the setup is in Seizu's CVE remediation docs.

### Verifying an image

Each published image carries a signed build-provenance attestation, plus
BuildKit provenance and an SBOM:

```bash
gh attestation verify \
  oci://ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent:0.1.0 \
  --repo mappedsky/seizu-e2b-sandbox-image
```

### Tags

| Tag | Published from |
|---|---|
| `0.1.0`, `0.1`, `latest` | A `v0.1.0` release tag |
| `edge` | The latest commit on `main` |
| `sha-<commit>` | Every commit on `main`, and every release |

Both images take the same tags from the same commits. When the `e2b`
environment of this repository holds an E2B API key, the `Publish` workflow also
builds each template into that key's team, from the digest it just published
and attested, with the same tags, and checks it.

## Security model

- **The proxy sandbox holds the real provider key, so its image holds only the
  proxy.** No agent CLI, no git, no compiler: a fixed, hash-checked set of
  wheels and `curl`.
- **Every input is pinned:** the base image and uv by digest, Python packages
  by hash, release tarballs by SHA-256, the CLIs by the lockfile's integrity
  hashes, this image's apt packages from a dated Debian snapshot at exact
  versions, GitHub
  Actions and pre-commit hooks by commit. Dependencies resolve only to releases
  at least seven days old. The image itself ships Debian's ordinary sources,
  so the runtime E2B installs into it when building a template (systemd,
  openssh-server, sudo and others) comes with current security fixes, and the
  build id pins what it got.
- **A template is built only from an attested digest.** The builder refuses an
  image named by tag, and the publish workflow verifies the image's attestation
  (this repository, this commit, the publish workflow) before E2B pulls it.
- **The E2B API key reaches one job.** It lives in the `e2b` environment,
  which only `main` and release tags can deploy to, and only the template build
  step receives it. Pull requests, including from forks, build and check the
  images with no secrets at all.
- **The agent image runs third-party code at build time.** `npm ci` runs the
  install scripts of Claude Code and opencode, which copy each package's native
  binary into place; they run in the build only, from the locked packages.
  Codex has none: its binary is a locked platform package.
- **E2B adds to the image.** Its runtime and the `user` account, which has
  passwordless `sudo` in every E2B sandbox, come from E2B, not from this
  repository. Seizu treats a sandbox as untrusted once the agent has run in it.

Report vulnerabilities as described in [SECURITY.md](SECURITY.md).

## Development

Needs [uv](https://docs.astral.sh/uv/) and Docker.

```bash
make test     # unit tests for the template builder
make lint     # pre-commit: ruff, mypy, shellcheck, actionlint, zizmor
make check    # build both images for linux/amd64 and check them
make check-agent / make check-proxy   # one of them
```

`make check` runs `checks/<target>.sh` in each image as an unprivileged user
with no network: every agent tool runs and none can be replaced by that user;
the proxy starts from a configuration shaped like Seizu's, becomes healthy, and
refuses requests without its master key.

**Updating the proxy's LiteLLM.** Change the pins in the `proxy` group of
`pyproject.toml`, run `uv lock`, then `make check-proxy`. FastAPI is pinned
beside LiteLLM as a ceiling (see the comment there); raise both together. Then
prove the proxy path with Seizu's `make remediation_smoke SMOKE_PROXY=1`.

**Updating the agent image's tools.** Use releases at least seven days old.

- *The CLIs:* change the versions in `agent/package.json`, then
  `cd agent && npm install --package-lock-only --ignore-scripts`.
- *Node.js or gh:* change the version in the URLs in the `Dockerfile`, and the
  `--checksum` to the `linux-x64` / `linux_amd64` value in the release's
  `SHASUMS256.txt` (Node.js) or `gh_<version>_checksums.txt` (gh).
- *apt packages:* move `DEBIAN_SNAPSHOT` to a newer timestamp, and the exact
  versions to what that snapshot holds (`APT_CONFIG=/etc/apt/snapshot.conf
  apt-get update && APT_CONFIG=/etc/apt/snapshot.conf apt-cache policy git curl
  libatomic1` in the built image, as root).

Then `make check-agent`.

**Releasing.** Tag a commit on `main` as `v<major>.<minor>.<patch>`; the
`Publish` workflow builds and publishes it.

## License

Apache 2.0; see [LICENSE](LICENSE).
