#!/usr/bin/env bash
# Check a built image the way Seizu uses its E2B template: run its target's
# check (checks/<target>.sh) as an unprivileged user with no network, which is
# what scripts/build_template.py runs again in a real sandbox after a build.
# The target is read from the image's label.
#
#   scripts/check-image.sh IMAGE
set -euo pipefail

image="${1:?usage: scripts/check-image.sh IMAGE}"
root="$(cd "$(dirname "$0")/.." && pwd)"

target="$(docker image inspect --format '{{index .Config.Labels "com.mappedsky.seizu.e2b-template"}}' "$image")"
case "$target" in
  agent | proxy) ;;
  *)
    echo "FAIL  ${image} has no com.mappedsky.seizu.e2b-template label of agent or proxy (got '${target}')" >&2
    exit 1
    ;;
esac
echo "ok    ${image} is the ${target} image"

user="$(docker image inspect --format '{{.Config.User}}' "$image")"
if [ -n "$user" ] && [ "$user" != "root" ] && [ "$user" != "0" ]; then
  # E2B creates the sandbox's user itself, on top of the image.
  echo "FAIL  the image sets USER ${user}; E2B provides the sandbox user" >&2
  exit 1
fi

# E2B builds a template by installing its runtime into the image with a plain
# apt-get, as root, from the sources the image ships. Do the same, as a dry run:
# this fails if those sources cannot be read (an expired snapshot, say) or the
# packages cannot be resolved. The list is E2B's provisioning list as of
# 2026-12; it needs the network.
docker run --rm --user 0 "$image" bash -c '
  set -euo pipefail
  apt-get -q update
  apt-get install --simulate --no-install-recommends --yes \
    systemd systemd-sysv openssh-server sudo chrony socat curl ca-certificates \
    fuse3 iptables git nfs-common less nftables iputils-ping jq iproute2 >/dev/null
'
echo "ok    E2B can install its runtime from the sources ${image} ships"

# The image as built leaves no tool writable by an unprivileged user, so a
# self-update cannot replace one. Checked here only: in an E2B sandbox the user
# has sudo, and E2B may hand it /usr/local.
if [ "$target" = agent ]; then
  docker run --rm --network none --user 1000:1000 "$image" bash -c '
    for tool in git gh node npm uv uvx claude codex opencode; do
      bin="$(readlink -f "$(command -v "$tool")")"
      if [ -w "$bin" ]; then
        echo "FAIL  $tool ($bin) is writable by uid 1000 in the image" >&2
        exit 1
      fi
    done
  '
  echo "ok    no tool in ${image} is writable by an unprivileged user"
fi

# uid 1000 stands in for E2B's `user`, which is not root.
docker run --rm --network none --user 1000:1000 --env HOME=/tmp/home --workdir /tmp \
  --volume "${root}/checks/${target}.sh:/opt/check.sh:ro" \
  "$image" bash /opt/check.sh
