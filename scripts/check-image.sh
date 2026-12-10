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

# uid 1000 stands in for E2B's `user`, which is not root.
docker run --rm --network none --user 1000:1000 --env HOME=/tmp/home --workdir /tmp \
  --volume "${root}/checks/${target}.sh:/opt/check.sh:ro" \
  "$image" bash /opt/check.sh
