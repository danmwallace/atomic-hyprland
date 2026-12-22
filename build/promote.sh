#!/usr/bin/bash
# Usage: promote.sh IMAGE [TAG]
# Re-points <fedora>, latest and stable at an existing, signed build; run by
# .github/workflows/promote.yml. No image is built or pulled: tags are copied
# by digest, so the build's one signature covers them.
#
# Without TAG (the weekly run): the newest new-format dated tag
# (<fedora>-YYYYMMDD-HHMM-<sha>) dated at least 7 days before today (UTC),
# and only if it is newer than what stable names now. PROMOTE_HOLD, when
# non-empty, holds it: nothing moves.
# With TAG (a manual run): that dated tag, old format allowed, no age check,
# hold ignored. Moving stable to an older build (a rollback) needs the hold
# set, so the next weekly run cannot move stable straight back.
#
# PROMOTE_TODAY (YYYYMMDD) and PROMOTE_RETRY_SLEEP (seconds, default 10)
# exist for the tests. Exits 0 when it promoted, was held or had nothing to do.
set -euo pipefail
image="${1:?image}"; tag="${2:-}"
hold="${PROMOTE_HOLD:-}"
today="${PROMOTE_TODAY:-$(date -u +%Y%m%d)}"
: "${PROMOTE_RETRY_SLEEP:=10}"
key="$(dirname "${BASH_SOURCE[0]}")/../cosign.pub"

new_re='^([0-9]+)-([0-9]{8})-([0-9]{4})-[0-9a-f]+$'
old_re='^([0-9]+)-([0-9]{8})-[0-9a-f]{7,}$'

# order TAG -> YYYYMMDDHHMM for a dated tag (old format: 0000); fails otherwise
order() {
    if [[ "$1" =~ $new_re ]]; then
        echo "${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
    elif [[ "$1" =~ $old_re ]]; then
        echo "${BASH_REMATCH[2]}0000"
    else
        return 1
    fi
}

if [ -z "$tag" ]; then
    if [ -n "$hold" ]; then
        echo "held: ${hold} (gh variable delete PROMOTE_HOLD to resume)"
        exit 0
    fi
    cutoff="$(date -u -d "${today} -7 days" +%Y%m%d)"
    # Command substitution, not < <(...), so a registry error fails the run.
    tags="$(skopeo list-tags "docker://${image}" | jq -r '.Tags[]')"
    candidate="" corder=""
    while read -r t; do
        [[ "$t" =~ $new_re ]] || continue
        [ "${BASH_REMATCH[2]}" -le "$cutoff" ] || continue
        o="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
        if [ -z "$candidate" ] || [ "$o" -gt "$corder" ]; then
            candidate="$t" corder="$o"
        fi
    done <<< "$tags"
    if [ -z "$candidate" ]; then
        echo "nothing to promote: no dated build from ${cutoff} or earlier"
        exit 0
    fi
else
    corder="$(order "$tag")" || { echo "not a dated tag: ${tag}" >&2; exit 1; }
    candidate="$tag"
fi

# The version label is <date>-<time>-<sha> (or the old <date>-<sha>); the 0-
# prefix lets order() parse it like a tag. No label, no guess.
label="$(skopeo inspect "docker://${image}:stable" --format '{{index .Labels "org.opencontainers.image.version"}}')"
sorder="$(order "0-${label}")" || { echo "cannot read the version stable names: '${label}'" >&2; exit 1; }
if [ -z "$tag" ]; then
    if [ "$corder" -le "$sorder" ]; then
        echo "stable is already ${label}; ${candidate} is not newer"
        exit 0
    fi
# Old-format builds of one day all order as 00:00, so the same order is not
# the same build: anything not newer is a rollback unless it is the very
# build stable names (re-promoting it repairs latest or <fedora>).
elif [ "$corder" -le "$sorder" ] && [ "${candidate#*-}" != "$label" ] && [ -z "$hold" ]; then
    echo "${candidate} is older than stable (${label}). Set the hold first" \
        "(gh variable set PROMOTE_HOLD --body <reason>) so the next weekly run" \
        "does not move stable straight back." >&2
    exit 1
fi

digest="$(skopeo inspect "docker://${image}:${candidate}" --format '{{.Digest}}')" \
    || { echo "no such tag: ${candidate}" >&2; exit 1; }
cosign verify --new-bundle-format=false --key "$key" "${image}@${digest}" >/dev/null \
    || { echo "signature check failed for ${candidate} (${digest})" >&2; exit 1; }

# stable last: a failure part-way leaves it where it was.
for t in "${candidate%%-*}" latest stable; do
    copied=0
    for i in 1 2 3; do
        if skopeo copy --all --preserve-digests "docker://${image}@${digest}" "docker://${image}:${t}"; then
            copied=1
            break
        fi
        sleep $((PROMOTE_RETRY_SLEEP * i))
    done
    [ "$copied" = 1 ] || { echo "copy to ${image}:${t} failed after 3 attempts" >&2; exit 1; }
    # ghcr can serve the tag's previous digest for a moment after the copy.
    got=""
    for i in 1 2 3 4 5; do
        got="$(skopeo inspect "docker://${image}:${t}" --format '{{.Digest}}' 2>/dev/null)" || got=""
        [ "$got" = "$digest" ] && break
        [ "$i" = 5 ] || sleep $((PROMOTE_RETRY_SLEEP * i))
    done
    [ "$got" = "$digest" ] || { echo "digest mismatch for ${t}: registry ${got:-none}, wanted ${digest}" >&2; exit 1; }
    echo "${t} ${digest}"
done
echo "promoted ${candidate} ${digest}"
