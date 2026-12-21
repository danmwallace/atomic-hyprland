#!/usr/bin/bash
# Usage: resolve-akmods.sh [BASE_IMAGE]   (default: build/images.env)
# Prints the NVIDIA akmods image built for the base's kernel, pinned by digest:
#   ${AKMODS_REPO}:main-<fedora>-<kernel>@sha256:...
# ublue publishes one akmods tag per kernel; reading the kernel from the base's
# ostree.linux label means the two can never mismatch. The digest is not pinned
# in a reviewed file, so it must carry ublue's cosign signature (their published
# key, build/ublue-os.pub) or nothing is printed. SKOPEO and COSIGN override
# the binaries (tests stub them).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=images.env
source "${here}/images.env"
base="${1:-${BASE_IMAGE}}"
skopeo="${SKOPEO:-skopeo}"
cosign="${COSIGN:-cosign}"

fedora="$(sed -nE 's#^[^@]*:([0-9]+)@sha256:[0-9a-f]{64}$#\1#p' <<< "$base")"
[ -n "$fedora" ] || { echo "resolve-akmods.sh: base must be <repo>:<fedora number>@sha256:<digest>, got '${base}'" >&2; exit 2; }

# skopeo refuses "name:tag@sha256:..." (podman accepts it); drop the tag.
base_ref="$(sed -E 's#:[^:/@]+@sha256:#@sha256:#' <<< "$base")"
kernel="$("$skopeo" inspect --no-tags "docker://${base_ref}" 2>/dev/null | jq -r '.Labels["ostree.linux"] // empty' 2>/dev/null || true)"
[ -n "$kernel" ] || { echo "resolve-akmods.sh: could not read the ostree.linux label of ${base}" >&2; exit 2; }

tag="main-${fedora}-${kernel}"
digest="$("$skopeo" inspect --no-tags "docker://${AKMODS_REPO}:${tag}" 2>/dev/null | jq -r '.Digest // empty' 2>/dev/null || true)"
if [ -z "$digest" ]; then
    echo "resolve-akmods.sh: no akmods image for kernel ${kernel} (${AKMODS_REPO}:${tag})." >&2
    echo "ublue may not have published it yet (retry on a later build); if the tag was pruned, bump BASE_IMAGE in build/images.env." >&2
    exit 1
fi
# Legacy simple-signing format, as ublue publishes it (cosign 3 needs the flag).
if ! "$cosign" verify --new-bundle-format=false --key "${here}/ublue-os.pub" "${AKMODS_REPO}@${digest}" >/dev/null 2>&1; then
    echo "resolve-akmods.sh: ${AKMODS_REPO}:${tag}@${digest} has no valid ublue signature (key build/ublue-os.pub); refusing to build with it." >&2
    exit 1
fi
echo "${AKMODS_REPO}:${tag}@${digest}"
