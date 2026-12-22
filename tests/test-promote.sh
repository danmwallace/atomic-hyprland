#!/usr/bin/bash
# Host-side: bash tests/test-promote.sh (repo root). Exercises build/promote.sh
# against stub skopeo and cosign, so the weekly promotion is tested before its
# first real run. The skopeo stub serves a fake registry from a fixture dir:
# tags (one per line), digest/<tag>, label/stable. copy writes the source
# digest to digest/<dest> (a wrong one with STUB_MODE=stale) and logs it.
set -uo pipefail

fail=0
check() {
    if "$@" >/dev/null 2>&1; then
        echo "ok    $*"
    else
        echo "FAIL  $*"
        fail=1
    fi
}

stubs="$(mktemp -d)"
trap 'rm -rf "$stubs"' EXIT
fx="$stubs/fx"
cat > "$stubs/skopeo" <<'STUB'
#!/usr/bin/bash
case "$1" in
    list-tags)
        jq -Rn '{Repository: "ghcr.io/example/img", Tags: [inputs]}' < "$FX/tags" ;;
    inspect)
        tag="${2##*:}"
        if [[ "$4" == *Labels* ]]; then
            if [ -f "$FX/label/$tag" ]; then cat "$FX/label/$tag"; else echo "<no value>"; fi
        else
            [ -f "$FX/digest/$tag" ] || { echo "manifest unknown" >&2; exit 1; }
            cat "$FX/digest/$tag"
        fi ;;
    copy)
        src="${*: -2:1}"; dst="${*: -1}"
        tag="${dst##*:}"
        echo "copy $tag" >> "$FX/log"
        if [ "${STUB_MODE:-}" = stale ] || [ "${STUB_MODE:-}" = "stale-$tag" ]; then
            echo "sha256:wrong" > "$FX/digest/$tag"
        else echo "${src##*@}" > "$FX/digest/$tag"; fi ;;
    *) echo "unexpected skopeo $*" >&2; exit 2 ;;
esac
STUB
cat > "$stubs/cosign" <<'STUB'
#!/usr/bin/bash
echo "verify ${*: -1}" >> "$FX/log"
[ "${STUB_COSIGN:-}" != fail ]
STUB
chmod +x "$stubs/skopeo" "$stubs/cosign"

# setup STABLE_LABEL TAG...: a registry holding TAG... plus a stable whose
# version label is STABLE_LABEL (empty: no label). Each tag's digest is
# sha256:d-<tag>, so a copy's source is visible in its destination.
setup() {
    local label="$1"; shift
    rm -rf "$fx"; mkdir -p "$fx/digest" "$fx/label"
    : > "$fx/log"
    printf '%s\n' "$@" stable > "$fx/tags"
    for t in "$@"; do echo "sha256:d-$t" > "$fx/digest/$t"; done
    echo "sha256:d-old-stable" > "$fx/digest/stable"
    [ -z "$label" ] || echo "$label" > "$fx/label/stable"
}
# run [TAG]: promote.sh with the fake registry; output in $fx/out, rc in $fx/rc
run() {
    FX="$fx" PROMOTE_TODAY=20261229 PROMOTE_RETRY_SLEEP=0 PATH="$stubs:$PATH" \
        bash build/promote.sh ghcr.io/example/img "$@" > "$fx/out" 2>&1
    echo $? > "$fx/rc"
}
rc() { cat "$fx/rc"; }
copies() { sed -n 's/^copy //p' "$fx/log" | paste -sd' '; }
# shellcheck disable=SC2329  # called through check
stable_is() { [ "$(cat "$fx/digest/stable")" = "sha256:d-$1" ]; }
# shellcheck disable=SC2329  # called through check
out_has() { grep -qF -- "$1" "$fx/out"; }
export -f rc copies stable_is out_has
export fx

week=(45-20261221-0300-aaaaaaa 45-20261222-0300-bbbbbbb 45-20261222-1415-ccccccc 45-20261223-0300-ddddddd)

# Newest tag dated at least 7 days before 20261229 (cutoff 20261222); the later
# time wins on the same day; 20261223 is too new. Re-pointed <fedora>, latest,
# then stable, all to the candidate's digest.
setup 20261214-0300-1234567 "${week[@]}"; run
check test "$(rc)" = 0
check test "$(copies)" = "45 latest stable"
check stable_is 45-20261222-1415-ccccccc
check test "$(cat "$fx/digest/latest")" = "sha256:d-45-20261222-1415-ccccccc"
check out_has "promoted 45-20261222-1415-ccccccc sha256:d-45-20261222-1415-ccccccc"
check grep -qx "verify ghcr.io/example/img@sha256:d-45-20261222-1415-ccccccc" "$fx/log"

# Signature tags, dev tags, channel tags and old-format dated tags are never
# scheduled candidates, even when they would sort later.
setup 20261214-0300-1234567 "${week[@]}" sha256-abc.sig dev-fix-x testing 45 45-20261201-eeeeeee 45-20261222-zzzz-ccccccc; run
check test "$(rc)" = 0
check stable_is 45-20261222-1415-ccccccc

# The later time wins whatever order the registry lists tags in.
setup 20261214-0300-1234567 45-20261222-1415-ccccccc 45-20261222-0300-bbbbbbb; run
check stable_is 45-20261222-1415-ccccccc

# Nothing old enough: no move, not a failure.
setup 20261214-0300-1234567 45-20261228-0300-aaaaaaa; run
check test "$(rc)" = 0
check out_has "nothing to promote"
check test -z "$(copies)"

# The candidate is not newer than stable: the scheduled run never goes back.
setup 20261222-1415-ccccccc "${week[@]}"; run
check test "$(rc)" = 0
check out_has "stable is already"
check test -z "$(copies)"

# Today's stable has an old-format label: no time, so 00:00 that day.
setup 20261222-ccccccc 45-20261222-0300-bbbbbbb; run
check test "$(rc)" = 0
check stable_is 45-20261222-0300-bbbbbbb

# Held: a run with no tag moves nothing and says why.
setup 20261214-0300-1234567 "${week[@]}"; PROMOTE_HOLD="bad mesa" run
check test "$(rc)" = 0
check out_has "held: bad mesa"
check test -z "$(copies)"

# Held, but with a tag: promoted anyway, with no age check.
setup 20261214-0300-1234567 "${week[@]}" 45-20261228-0300-fffffff; PROMOTE_HOLD=x run 45-20261228-0300-fffffff
check test "$(rc)" = 0
check stable_is 45-20261228-0300-fffffff

# Rolling back needs the hold, so next week's run cannot undo it.
setup 20261222-1415-ccccccc "${week[@]}"; run 45-20261221-0300-aaaaaaa
check test "$(rc)" != 0
check out_has PROMOTE_HOLD
check test -z "$(copies)"
setup 20261222-1415-ccccccc "${week[@]}"; PROMOTE_HOLD=x run 45-20261221-0300-aaaaaaa
check test "$(rc)" = 0
check stable_is 45-20261221-0300-aaaaaaa

# Old-format builds of one day all order as 00:00, so "same order" is not
# "same build": an earlier same-day build is still a rollback.
setup 20261221-ae0e884 45-20261221-ac11fd8 45-20261221-ae0e884; run 45-20261221-ac11fd8
check test "$(rc)" != 0
check out_has PROMOTE_HOLD
check test -z "$(copies)"
# Re-promoting the build stable already names (to repair latest or <fedora>)
# is not a rollback.
setup 20261221-ae0e884 45-20261221-ac11fd8 45-20261221-ae0e884; run 45-20261221-ae0e884
check test "$(rc)" = 0
check stable_is 45-20261221-ae0e884

# A manual run may name an old-format build (a rollback target before any
# new-format build exists).
setup 20261222-1415-ccccccc "${week[@]}" 45-20261201-eeeeeee; PROMOTE_HOLD=x run 45-20261201-eeeeeee
check test "$(rc)" = 0
check stable_is 45-20261201-eeeeeee

# A manual tag must be a dated tag that exists.
setup 20261214-0300-1234567 "${week[@]}"; run testing
check test "$(rc)" != 0
check out_has "not a dated tag"
check test -z "$(copies)"
setup 20261214-0300-1234567 "${week[@]}"; run 45-20261224-0300-9999999
check test "$(rc)" != 0
check test -z "$(copies)"

# A bad signature moves nothing.
setup 20261214-0300-1234567 "${week[@]}"; STUB_COSIGN=fail run
check test "$(rc)" != 0
check test -z "$(copies)"

# What stable names now must be readable; no guessing.
setup "" "${week[@]}"; run
check test "$(rc)" != 0
check test -z "$(copies)"
setup garbage "${week[@]}"; run
check test "$(rc)" != 0
check test -z "$(copies)"

# A tag that does not land fails before stable moves.
setup 20261214-0300-1234567 "${week[@]}"; STUB_MODE=stale run
check test "$(rc)" != 0
check out_has "digest mismatch"
check test "$(copies)" = "45"
check stable_is old-stable
# ...including when it is latest, after <fedora> has already moved.
setup 20261214-0300-1234567 "${week[@]}"; STUB_MODE=stale-latest run
check test "$(rc)" != 0
check test "$(copies)" = "45 latest"
check stable_is old-stable

# The Fedora tag is the candidate's own, so a Fedora move re-points the new one.
setup 20261214-0300-1234567 46-20261222-0300-bbbbbbb; run
check test "$(rc)" = 0
check test "$(copies)" = "46 latest stable"

exit "$fail"
