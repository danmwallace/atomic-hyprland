#!/usr/bin/bash
# Host-side: bash tests/test-resolve-akmods.sh (run from the repo root)
# The Fedora version comes from the BASE_IMAGE pin, and the akmods image is the
# one built for the base's kernel (ostree.linux label), resolved to a digest.
# skopeo is stubbed through SKOPEO, so this needs no network.
set -uo pipefail

fail=0
expect() {
    # expect DESC WANT CMD...   compares CMD's stdout+stderr to WANT exactly
    local desc="$1" want="$2"
    shift 2
    local got
    got="$("$@" 2>&1)"
    if [ "$got" = "$want" ]; then
        echo "ok    $desc"
    else
        echo "FAIL  $desc"
        printf '  want: %q\n  got:  %q\n' "$want" "$got"
        fail=1
    fi
}
expect_fail() {
    # expect_fail DESC NEEDLE CMD...   CMD must exit non-zero, print nothing on
    # stdout, and its stderr must contain NEEDLE
    local desc="$1" needle="$2"
    shift 2
    local out err rc=0
    out="$("$@" 2>"$tmp/stderr")" || rc=$?
    err="$(cat "$tmp/stderr")"
    if [ "$rc" -ne 0 ] && [ -z "$out" ] && [[ "$err" == *"$needle"* ]]; then
        echo "ok    $desc"
    else
        echo "FAIL  $desc"
        printf '  want: non-zero exit, no stdout, stderr containing %q\n  got:  rc=%s out=%q err=%q\n' "$needle" "$rc" "$out" "$err"
        fail=1
    fi
}
check() {
    if "$@" >/dev/null 2>&1; then
        echo "ok    $*"
    else
        echo "FAIL  $*"
        fail=1
    fi
}

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
base=ghcr.io/ublue-os/base-main:45@sha256:$(printf 'a%.0s' {1..64})
digest=sha256:$(printf 'b%.0s' {1..64})
kernel=7.3.8-300.fc45.x86_64

# Stub skopeo: `inspect [--no-tags] docker://REF`. STUB_LABEL is the base's
# ostree.linux label (empty = missing); STUB_AKMODS=missing makes every akmods
# lookup fail the way ghcr does for an unknown tag.
cat > "$tmp/skopeo" <<EOF
#!/usr/bin/bash
ref="\${@: -1}"
case "\$ref" in
    docker://ghcr.io/ublue-os/akmods-nvidia-open:main-45-${kernel})
        [ "\${STUB_AKMODS:-}" = missing ] && { echo "manifest unknown" >&2; exit 1; }
        [ "\${STUB_AKMODS:-}" = error ] && { echo "received unexpected HTTP status: 503 Service Unavailable" >&2; exit 1; }
        [ "\${STUB_AKMODS:-}" = baddigest ] && { echo '{"Digest":"sha256:not-a-digest"}'; exit 0; }
        printf '{"Digest":"%s","Labels":{"ostree.linux":"%s"}}\n' "${digest}" "${kernel}" ;;
    docker://ghcr.io/ublue-os/akmods-nvidia-open@${digest})
        printf '{"Digest":"%s","Labels":{"ostree.linux":"%s"}}\n' "${digest}" "${kernel}" ;;
    docker://ghcr.io/ublue-os/akmods-nvidia-open:*)
        echo "manifest unknown" >&2; exit 1 ;;
    docker://ghcr.io/ublue-os/base-main*)
        if [ -n "\${STUB_LABEL:-}" ]; then
            printf '{"Digest":"sha256:%s","Labels":{"ostree.linux":"%s"}}\n' "$(printf 'a%.0s' {1..64})" "\$STUB_LABEL"
        else
            echo '{"Labels":{}}'
        fi ;;
    *) echo "stub: unexpected ref \$ref" >&2; exit 3 ;;
esac
EOF
chmod +x "$tmp/skopeo"
export SKOPEO="$tmp/skopeo"

# Stub cosign: logs its arguments; STUB_COSIGN=fail makes verification fail.
cat > "$tmp/cosign" <<EOF
#!/usr/bin/bash
echo "\$*" >> "$tmp/cosign.log"
[ "\${STUB_COSIGN:-}" = fail ] && { echo "no matching signatures" >&2; exit 1; }
exit 0
EOF
chmod +x "$tmp/cosign"
export COSIGN="$tmp/cosign"

# Fedora version: from the BASE_IMAGE tag in build/images.env (or a given env file)
expect "fedora version of the repo's images.env" 45 build/fedora-version.sh
printf 'BASE_IMAGE=ghcr.io/ublue-os/base-main:46@sha256:%s\n' "$(printf 'c%.0s' {1..64})" > "$tmp/46.env"
expect "fedora version of another env file" 46 build/fedora-version.sh "$tmp/46.env"
printf 'BASE_IMAGE=ghcr.io/ublue-os/base-main:latest@sha256:%s\n' "$(printf 'c%.0s' {1..64})" > "$tmp/latest.env"
expect_fail "a non-numeric base tag is an error" "BASE_IMAGE" build/fedora-version.sh "$tmp/latest.env"

# Resolver: base kernel -> main-<fedora>-<kernel>, pinned by digest
expect "resolves the akmods image for the base's kernel" \
    "ghcr.io/ublue-os/akmods-nvidia-open:main-45-${kernel}@${digest}" \
    env STUB_LABEL="$kernel" build/resolve-akmods.sh "$base"
expect_fail "no akmods for the base's kernel names the kernel" \
    "no akmods image for kernel ${kernel}" \
    env STUB_LABEL="$kernel" STUB_AKMODS=missing build/resolve-akmods.sh "$base"
expect_fail "no akmods for the base's kernel suggests a base bump" \
    "bump BASE_IMAGE" \
    env STUB_LABEL="$kernel" STUB_AKMODS=missing build/resolve-akmods.sh "$base"
expect_fail "a base without the ostree.linux label is an error, not a bad ref" \
    "ostree.linux" \
    env STUB_LABEL= build/resolve-akmods.sh "$base"
printf '#!/usr/bin/bash\necho "connection refused" >&2\nexit 1\n' > "$tmp/skopeo-down"; chmod +x "$tmp/skopeo-down"
expect_fail "an unreachable registry is an error, not a bad ref" \
    "ostree.linux" \
    env SKOPEO="$tmp/skopeo-down" build/resolve-akmods.sh "$base"

# The resolved digest must carry ublue's signature (their published cosign key,
# committed as build/ublue-os.pub); the resolver fails closed without it.
: > "$tmp/cosign.log"
env STUB_LABEL="$kernel" build/resolve-akmods.sh "$base" >/dev/null 2>&1
check grep -q -- "verify --new-bundle-format=false --key $(pwd)/build/ublue-os.pub ghcr.io/ublue-os/akmods-nvidia-open@${digest}" "$tmp/cosign.log"
expect_fail "an unsigned akmods digest is an error" \
    "signature" \
    env STUB_LABEL="$kernel" STUB_COSIGN=fail build/resolve-akmods.sh "$base"
# The key is ublue's (github.com/ublue-os/akmods cosign.pub, same as ublue-os/main).
check bash -c '[ "$(sha256sum build/ublue-os.pub | cut -d" " -f1)" = af78ecfda6eb21c35195af3739341715e9cfc3f2f5911dd9c10b0670547bf6e8 ]'

# The tools' own errors reach the log, so an outage isn't misread as a missing
# or unsigned image (final review, 2026-12-20).
expect_fail "cosign's own error is shown" \
    "no matching signatures" \
    env STUB_LABEL="$kernel" STUB_COSIGN=fail build/resolve-akmods.sh "$base"
expect_fail "a registry error on the akmods lookup is shown" \
    "503 Service Unavailable" \
    env STUB_LABEL="$kernel" STUB_AKMODS=error build/resolve-akmods.sh "$base"
expect_fail "a registry error on the base lookup is shown" \
    "connection refused" \
    env SKOPEO="$tmp/skopeo-down" build/resolve-akmods.sh "$base"

# Values read from the registry are checked before they go into a tag or a
# digest reference (Fedora 45 review minors, 2026-12-20).
expect_fail "a malformed kernel label is refused" \
    "unexpected ostree.linux label" \
    env STUB_LABEL="7.3.8 300/fc45" build/resolve-akmods.sh "$base"
expect_fail "a malformed akmods digest is refused" \
    "unexpected digest" \
    env STUB_LABEL="$kernel" STUB_AKMODS=baddigest build/resolve-akmods.sh "$base"

# check-kernel defaults its akmods side to the resolver
expect "check-kernel compares the base with the resolved akmods" \
    "check-kernel: ok ${kernel}" \
    env STUB_LABEL="$kernel" build/check-kernel-match.sh "$base"
expect_fail "check-kernel fails when the resolver fails" \
    "no akmods image for kernel" \
    env STUB_LABEL="$kernel" STUB_AKMODS=missing build/check-kernel-match.sh "$base"

# images.env pins only the base; akmods is a repository, resolved per build
check bash -c '! grep -q "^AKMODS_IMAGE=" build/images.env'
check grep -qx 'AKMODS_REPO=ghcr.io/ublue-os/akmods-nvidia-open' build/images.env
check grep -Eqx 'BASE_IMAGE=ghcr.io/ublue-os/base-main:45@sha256:[0-9a-f]{64}' build/images.env
check grep -qx '    bash tests/test-resolve-akmods.sh' justfile

exit "$fail"
