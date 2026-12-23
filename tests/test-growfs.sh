#!/usr/bin/bash
# Host-side: bash tests/test-growfs.sh (run from the repo root)
# growfs grows the partition behind /sysroot and its filesystem on VMs. Every
# tool it calls is a stub on PATH that logs its arguments, so this touches no
# disk.
# Stub bodies are single-quoted on purpose (they expand when the stub runs),
# and the checks are called through ok, which shellcheck cannot follow.
# shellcheck disable=SC2016,SC2329
set -uo pipefail

script="$PWD/files/usr/libexec/atomic-hyprland/growfs"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

stub() {
    # stub NAME BODY   writes an executable stub that logs "NAME ARGS" first
    printf '#!/usr/bin/bash\necho "%s $*" >> "$STUB_CALLS"\n%s\n' "$1" "$2" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
}
stub findmnt '[ "$STUB_SOURCE" = none ] && exit 1; echo "$STUB_SOURCE"'
stub lsblk 'case "$2" in TYPE) echo "$STUB_TYPE" ;; PKNAME) echo "$STUB_PKNAME" ;; FSTYPE) echo "$STUB_FSTYPE" ;; *) exit 9 ;; esac'
stub growpart 'echo "$STUB_GROW_OUT"; exit "$STUB_GROW_RC"'
for t in btrfs xfs_growfs resize2fs; do
    stub "$t" 'exit "${STUB_FS_RC:-0}"'
done

fail=0
run() {
    # run: resets the call log, runs growfs with the current STUB_* settings,
    # leaves rc, out and calls for the checks
    : > "$tmp/calls"
    mkdir -p "$tmp/sys/$STUB_PART"
    echo "$STUB_PARTNO" > "$tmp/sys/$STUB_PART/partition"
    rc=0
    out="$(PATH="$tmp/bin:$PATH" STUB_CALLS="$tmp/calls" SYS_BLOCK_ROOT="$tmp/sys" \
        bash "$script" 2>&1)" || rc=$?
    calls="$(cat "$tmp/calls")"
}
ok() {
    # ok DESC CMD...   CMD is a test against rc/out/calls
    local desc="$1"
    shift
    if "$@"; then
        echo "ok    $desc"
    else
        echo "FAIL  $desc"
        printf '  rc=%s\n  out=%q\n  calls=%q\n' "$rc" "$out" "$calls"
        fail=1
    fi
}
has() { [[ "$calls" == *"$1"* ]]; }
lacks() { [[ "$calls" != *"$1"* ]]; }
rc0() { [ "$rc" = 0 ]; }
rcfail() { [ "$rc" != 0 ]; }
logged() { [[ "$out" == *"$1"* ]]; }
no_fs_tool() { lacks btrfs && lacks xfs_growfs && lacks resize2fs; }
subvol_stripped() { has "lsblk -no TYPE /dev/vda4" && lacks "["; }
untouched() { lacks lsblk && lacks growpart; }
plain_btrfs_calls() {
    rc0 && [ "$calls" = "$(printf '%s\n' "findmnt -no SOURCE /sysroot" \
        "lsblk -no TYPE /dev/vda4" "lsblk -no PKNAME /dev/vda4" "growpart /dev/vda 4" \
        "lsblk -no FSTYPE /dev/vda4" "btrfs filesystem resize max /var")" ]
}

defaults() {
    export STUB_SOURCE='/dev/vda4[/root]' STUB_PART=vda4 STUB_PARTNO=4
    export STUB_TYPE=part STUB_PKNAME=vda STUB_FSTYPE=btrfs STUB_FS_RC=0
    export STUB_GROW_RC=0
    export STUB_GROW_OUT='CHANGED: partition=4 start=3328000 old: size=164433887 end=167761887 new: size=185405407 end=188733407'
}

defaults; run
ok "plain btrfs partition grows" plain_btrfs_calls
ok "a grow is logged" logged CHANGED

defaults; STUB_GROW_RC=1 STUB_GROW_OUT='NOCHANGE: partition 4 is size 185405407. it cannot be grown'; run
ok "NOCHANGE is a quiet success" rc0
# A filesystem grow that failed on an earlier boot is retried: after the
# partition grew, growpart only ever says NOCHANGE again.
ok "NOCHANGE still grows the filesystem" has "btrfs filesystem resize max /var"

defaults; STUB_GROW_RC=1 STUB_GROW_OUT=$'WARN: GPT PMBR size mismatch\nNOCHANGE: partition 4 is size 185405407. it cannot be grown'; run
ok "NOCHANGE after a warning line is still success" rc0

defaults; STUB_TYPE=crypt; run
ok "dm-crypt root exits 0" rc0
ok "dm-crypt root is left alone" lacks growpart

defaults; STUB_GROW_RC=1 STUB_GROW_OUT='FAILED: failed to resize'; run
ok "growpart failure fails" rcfail
ok "growpart failure resizes no filesystem" lacks btrfs

defaults; STUB_GROW_RC=2 STUB_GROW_OUT='FAILED: disk=/dev/vda partition=4: no such partition'; run
ok "growpart exit 2 fails" rcfail

defaults; STUB_FSTYPE=f2fs; run
ok "unknown filesystem exits 0" rc0
ok "unknown filesystem is skipped" no_fs_tool

defaults; run
ok "subvol suffix is stripped" subvol_stripped

defaults; STUB_SOURCE=/dev/nvme0n1p4 STUB_PART=nvme0n1p4 STUB_PKNAME=nvme0n1 STUB_PARTNO=4; run
ok "nvme partition number comes from sysfs" has "growpart /dev/nvme0n1 4"

defaults; STUB_PART=vda4 STUB_PARTNO=7; run
ok "partition number is read, not parsed" has "growpart /dev/vda 7"

defaults; STUB_SOURCE=none; run
ok "no /sysroot mount exits 0" rc0
ok "no /sysroot mount touches nothing" untouched

defaults; STUB_FS_RC=1; run
ok "filesystem resize failure fails" rcfail

defaults; STUB_FSTYPE=xfs; run
ok "xfs grows through /var" has "xfs_growfs /var"

defaults; STUB_FSTYPE=ext4; run
ok "ext4 grows the device" has "resize2fs /dev/vda4"

exit "$fail"
