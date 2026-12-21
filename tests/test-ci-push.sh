#!/usr/bin/bash
# Host-side: bash tests/test-ci-push.sh (repo root). Exercises build/ci-push.sh
# with stub podman/skopeo so the push path is tested before it ever runs on
# main. The stubs read their behaviour from STUB_MODE.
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
cat > "$stubs/podman" <<'STUB'
#!/usr/bin/bash
# STUB_MODE: fail | ok | flaky (fails twice, then ok) | stale (ok, registry differs)
case "$1" in
    tag) echo "tag $2" >> "$STUB_LOG"; exit 0 ;;
    push)
        echo push >> "$STUB_LOG"
        n=$(grep -c push "$STUB_LOG")
        case "$STUB_MODE" in
            fail) exit 1 ;;
            flaky) [ "$n" -ge 3 ] || exit 1 ;;
        esac
        # --digestfile FILE is the second and third argument
        echo "sha256:new" > "$3"
        exit 0 ;;
esac
exit 0
STUB
cat > "$stubs/skopeo" <<'STUB'
#!/usr/bin/bash
# STUB_MODE: stale (always the old digest) | unknown (manifest unknown twice,
# then ok: ghcr right after a push) | missing (manifest unknown forever)
echo inspect >> "$STUB_LOG"
n=$(grep -c inspect "$STUB_LOG")
case "$STUB_MODE" in
    stale) echo "sha256:old" ;;
    unknown) [ "$n" -ge 3 ] || { echo "manifest unknown" >&2; exit 1; }; echo "sha256:new" ;;
    missing) echo "manifest unknown" >&2; exit 1 ;;
    *) echo "sha256:new" ;;
esac
STUB
chmod +x "$stubs"/*

run() { # run MODE TAG...
    local mode="$1"; shift
    : > "$stubs/log"
    STUB_MODE="$mode" STUB_LOG="$stubs/log" CI_PUSH_RETRY_SLEEP=0 PATH="$stubs:$PATH" \
        bash build/ci-push.sh ghcr.io/example/img "$@"
}
attempts() { grep -c push "$stubs/log"; }
inspects() { grep -c inspect "$stubs/log"; }
export -f run
export stubs

# The source is the local IMAGE:<fedora> that `just build` tags, not a literal 44.
run ok 45-x >/dev/null 2>&1
check grep -qx "tag ghcr.io/example/img:$(build/fedora-version.sh)" "$stubs/log"
check bash -c "! grep -q 'img:44\$' '$stubs/log'"

check bash -c '! run fail 44-x >/dev/null 2>&1'
check bash -c 'run fail 44-x 2>&1 | grep -q "failed after 3 attempts"'
run fail 44-x >/dev/null 2>&1; check test "$(attempts)" = 3
check bash -c 'run ok 44-x | grep -qx "44-x sha256:new"'
check bash -c 'run flaky 44-x >/dev/null'
run flaky 44-x >/dev/null 2>&1; check test "$(attempts)" = 3
check bash -c '! run stale 44-x >/dev/null 2>&1'
check bash -c 'run stale 44-x 2>&1 | grep -q "digest mismatch"'
# The registry can 404 a tag for a moment after the push that created it.
check bash -c 'run unknown 44-x | grep -qx "44-x sha256:new"'
run unknown 44-x >/dev/null 2>&1; check test "$(inspects)" = 3
check bash -c '! run missing 44-x >/dev/null 2>&1'
check bash -c 'run missing 44-x 2>&1 | grep -q "not visible in the registry"'
run stale 44-x >/dev/null 2>&1; check test "$(inspects)" = 5
check bash -c 'run ok 44 latest | grep -c sha256:new | grep -qx 2'
check bash -c '! run ok >/dev/null 2>&1'
check bash -c 'run ok 2>&1 | grep -q "no tags"'

exit "$fail"
