#!/usr/bin/bash
# Usage: fedora-version.sh [IMAGES_ENV]   (default: build/images.env)
# Prints the Fedora major version: the tag of the pinned BASE_IMAGE
# (base-main:45@sha256:... -> 45). Every Fedora-numbered tag derives from it.
set -euo pipefail
env_file="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/images.env}"
line="$(grep -m1 '^BASE_IMAGE=' "$env_file" || true)"
version="$(sed -nE 's#^BASE_IMAGE=[^@]*:([0-9]+)@sha256:[0-9a-f]{64}$#\1#p' <<< "$line")"
if [ -z "$version" ]; then
    echo "fedora-version.sh: BASE_IMAGE in ${env_file} must be <repo>:<fedora number>@sha256:<digest>, got '${line}'" >&2
    exit 1
fi
echo "$version"
