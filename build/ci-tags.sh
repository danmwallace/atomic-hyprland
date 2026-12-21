#!/usr/bin/bash
# Usage: ci-tags.sh EVENT REF VERSION
# Prints the tags CI pushes, one per line. pull_request pushes nothing.
# main (push, nightly, dispatch) gets the release tags: <fedora>-<version>,
# <fedora>, stable and latest, the Fedora version being the base image's tag
# (build/fedora-version.sh). Machines follow stable. Any other branch gets
# a single dev-<branch> tag so a branch can be tried on the VM before merging.
# Anything else (a dispatch on a tag) is an error, not a dev-refs-tags-* tag.
set -euo pipefail
event="${1:?event}"; ref="${2:?ref}"; version="${3:?version}"

[ "$event" = pull_request ] && exit 0

if [ "$ref" = refs/heads/main ]; then
    fedora="$("$(dirname "${BASH_SOURCE[0]}")/fedora-version.sh")"
    # Unique tag first: CI pushes and signs it before re-pointing the others.
    printf '%s\n' "${fedora}-${version}" "${fedora}" stable latest
elif [[ "$ref" == refs/heads/?* ]]; then
    branch="${ref#refs/heads/}"
    printf 'dev-%s\n' "${branch//\//-}"
else
    echo "ci-tags.sh: not a branch ref: $ref" >&2
    exit 1
fi
