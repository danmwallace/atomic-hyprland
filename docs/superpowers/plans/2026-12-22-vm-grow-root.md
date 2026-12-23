# VM Grow Root Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** VMs booted from the image grow their root partition and filesystem to fill the virtual disk at every boot.

**Architecture:** A bash helper `/usr/libexec/atomic-hyprland/growfs` finds the partition behind `/sysroot`, runs `growpart`, then grows the filesystem through `/var` (btrfs/xfs) or the device (ext4). A oneshot system unit gated on `ConditionVirtualization=vm` runs it each boot; bare metal and encrypted/LVM roots are never touched.

**Tech Stack:** bash, systemd, `cloud-utils-growpart`, host tests with PATH stubs.

**Spec:** `docs/superpowers/specs/2026-12-22-vm-grow-root-design.md`

## Global Constraints

- Script path `/usr/libexec/atomic-hyprland/growfs`; unit `atomic-hyprland-growfs.service`.
- Only `lsblk TYPE` `part` is grown; anything else (crypt, lvm, disk, loop) logs and exits 0.
- `growpart` exit 1 with `NOCHANGE` in its output is success; any other non-zero exit fails the script.
- btrfs: `btrfs filesystem resize max /var`; xfs: `xfs_growfs /var`; ext4: `resize2fs <partition>`; other types log and exit 0.
- Unit: `Type=oneshot`, `ConditionVirtualization=vm`, `After=local-fs.target`, `WantedBy=multi-user.target`, enabled in `build/40-finalize.sh`.
- New package `cloud-utils-growpart` in `build/packages.txt` (mention in the commit body).
- 4-space indent in shell; comments say why.

## Review Focus

- NVMe/virtio naming (`nvme0n1p4`, `vda4`): partition number must come from `/sys/class/block/<p>/partition`, never from parsing the name. Test: an `nvme0n1p4` stub grows with `growpart /dev/nvme0n1 4`.
- `/sysroot` not a mount (non-ostree system, findmnt exits 1): log and exit 0, never fail boot. Test: findmnt stub exits 1.
- growpart grows but the filesystem resize fails: the script must exit non-zero so the unit shows failed. Test: btrfs stub exits 1.
- growpart exit 2 (real error) or exit 1 without `NOCHANGE`: fail, and no filesystem resize attempted. Test covers exit 1 without NOCHANGE.
- A real resize must log what it did (old/new is growpart's `CHANGED:` line) so `journalctl -u` shows it. Test: stdout contains `CHANGED`.

---

### Task 1: growfs helper

**Files:**
- Create: `files/usr/libexec/atomic-hyprland/growfs` (mode 0755)
- Create: `tests/test-growfs.sh`
- Modify: `justfile` (add `bash tests/test-growfs.sh` to `test-host`, after `test-binds.sh`)

**Interfaces:**
- Produces: executable `growfs`, no arguments; exit 0 on grown/nothing-to-do/skipped, non-zero on failure. Env override `SYS_BLOCK_ROOT` (default `/sys/class/block`), same pattern as `battery-warn`'s `POWER_SUPPLY_ROOT`.

- [ ] **Step 1: Write `tests/test-growfs.sh`**

Same `expect`/`fail` style as `tests/test-resolve-akmods.sh`. Stubs are written into `$tmp/bin`, prepended to PATH; each appends `"$0 $*"` (basename) to `$tmp/calls` and behaves from env:
- `findmnt`: prints `$STUB_SOURCE` (e.g. `/dev/vda4[/root]`), or exits 1 when `STUB_SOURCE=none`.
- `lsblk`: for `-no TYPE` prints `$STUB_TYPE`; for `-no PKNAME` prints `$STUB_PKNAME`; for `-no FSTYPE` prints `$STUB_FSTYPE`.
- `growpart`: prints `$STUB_GROW_OUT`, exits `$STUB_GROW_RC`.
- `btrfs`, `xfs_growfs`, `resize2fs`: exit `${STUB_FS_RC:-0}`.
- `$tmp/sys/<name>/partition` holds the partition number; `SYS_BLOCK_ROOT=$tmp/sys`.

Cases (each asserts exit code and the exact contents of `$tmp/calls`, reset per case):
1. `plain btrfs partition grows`: source `/dev/vda4[/root]`, type part, pkname vda, partition 4, fstype btrfs, growpart rc 0 out `CHANGED: partition=4 start=... old: size=... new: size=...` → rc 0; calls include `growpart /dev/vda 4` then `btrfs filesystem resize max /var`; stdout contains `CHANGED`.
2. `NOCHANGE is a quiet success`: growpart rc 1 out `NOCHANGE: partition 4 is size ...` → rc 0; no `btrfs` call.
3. `dm-crypt root is left alone`: type crypt → rc 0; calls contain no `growpart`.
4. `growpart failure fails`: growpart rc 1 out `FAILED: ...` → rc non-zero; no `btrfs` call.
5. `unknown filesystem is skipped`: fstype `f2fs` → rc 0; growpart called, no fs tool called.
6. `subvol suffix is stripped`: source `/dev/vda4[/root]` → lsblk calls name `/dev/vda4` (no `[`).
7. `nvme partition number comes from sysfs`: source `/dev/nvme0n1p4`, pkname `nvme0n1`, partition 4 → `growpart /dev/nvme0n1 4`.
8. `no /sysroot mount is skipped`: `STUB_SOURCE=none` → rc 0; no `lsblk` or `growpart` call.
9. `filesystem resize failure fails`: btrfs case with `STUB_FS_RC=1` → rc non-zero.
10. `xfs grows through /var`: fstype xfs → `xfs_growfs /var`.
11. `ext4 grows the device`: fstype ext4 → `resize2fs /dev/vda4`.

Ends with `exit "$fail"`.

- [ ] **Step 2: Run it, watch it fail**

Run: `bash tests/test-growfs.sh`
Expected: every case FAIL (script missing), exit 1.

- [ ] **Step 3: Implement `growfs`**

`#!/usr/bin/bash`, `set -euo pipefail`. Steps 1–5 from the spec's Design section in order. Log lines go to stdout prefixed `growfs: ` (journald tags them by unit). Capture growpart's output and rc with `out="$(growpart "$disk" "$n" 2>&1)" || rc=$?`, print `$out`, then treat `rc=1 && out ~ NOCHANGE` as done.

- [ ] **Step 4: Run it, watch it pass; lint**

Run: `bash tests/test-growfs.sh && shellcheck files/usr/libexec/atomic-hyprland/growfs tests/test-growfs.sh`
Expected: 11 `ok` lines, exit 0, shellcheck silent.

- [ ] **Step 5: Commit**

```bash
git add files/usr/libexec/atomic-hyprland/growfs tests/test-growfs.sh justfile
git commit -m "feat: add growfs helper for VM root partitions"
```

### Task 2: Unit, package and pins

**Files:**
- Create: `files/usr/lib/systemd/system/atomic-hyprland-growfs.service`
- Modify: `build/packages.txt` (add `cloud-utils-growpart` with a one-line why comment)
- Modify: `build/40-finalize.sh` (add `systemctl enable atomic-hyprland-growfs.service` with a comment, after the tailscaled line)
- Modify: `tests/test-build-pins.sh` (before the final `exit`)
- Modify: `tests/image-smoke.sh` (before the final `exit`)

**Interfaces:**
- Consumes: `/usr/libexec/atomic-hyprland/growfs` from Task 1.

- [ ] **Step 1: Write the pins**

In `tests/test-build-pins.sh`, with `u=files/usr/lib/systemd/system/atomic-hyprland-growfs.service`:
```bash
check grep -qx 'cloud-utils-growpart' build/packages.txt
check grep -qx 'systemctl enable atomic-hyprland-growfs.service' build/40-finalize.sh
check grep -qx 'ConditionVirtualization=vm' "$u"
check grep -qx 'Type=oneshot' "$u"
check grep -qx 'ExecStart=/usr/libexec/atomic-hyprland/growfs' "$u"
check grep -qx 'WantedBy=multi-user.target' "$u"
```
In `tests/image-smoke.sh`:
```bash
check command -v growpart
check test -x /usr/libexec/atomic-hyprland/growfs
check bash -c '[ "$(systemctl is-enabled atomic-hyprland-growfs.service)" = enabled ]'
```

- [ ] **Step 2: Run pins, watch them fail**

Run: `bash tests/test-build-pins.sh`
Expected: exactly the 6 new checks FAIL.

- [ ] **Step 3: Add the unit, package and enable line**

Unit has `[Unit]` Description, `ConditionVirtualization=vm`, `After=local-fs.target`; `[Service]` `Type=oneshot`, `ExecStart=/usr/libexec/atomic-hyprland/growfs`; `[Install]` `WantedBy=multi-user.target`. Header comment: why it runs every boot.

- [ ] **Step 4: Run pins and the whole host suite**

Run: `bash tests/test-build-pins.sh` then the parallel host suite (every script in `just --show test-host`).
Expected: pins exit 0; every host test exits 0.

- [ ] **Step 5: Commit**

```bash
git add files/usr/lib/systemd/system/atomic-hyprland-growfs.service build/packages.txt build/40-finalize.sh tests/test-build-pins.sh tests/image-smoke.sh
git commit -m "feat: grow the root filesystem on VMs at boot"   # body: new dependency cloud-utils-growpart
```

### Task 3: Live test on hypr-test

No code; this proves the image change on the VM the spec names.

- [ ] **Step 1: Push the branch, wait for the dev build**

Run: `git push -u origin feat/vm-growfs`; watch the build run (`gh run watch`).
Expected: success, including `just test-image` (the smoke checks), tag `dev-feat-vm-growfs` published.

- [ ] **Step 2: Switch hypr-test and boot it**

`bootc switch ghcr.io/danmwallace/atomic-hyprland:dev-feat-vm-growfs`, reboot.
Expected: `systemctl status atomic-hyprland-growfs` succeeded with `NOCHANGE` (disk already fills 80G); 0 failed units.

- [ ] **Step 3: Grow the disk on srv01 by 10 GiB and reboot**

Check pool free space first (`virsh pool-info`/`df` on the image path, needs ≥ 10 GiB), then `virsh blockresize <domain> <disk> +10G` via `ansible srv01 -b`, reboot hypr-test.
Expected: `lsblk` shows vda 90G, vda4 ≈ 88.5G; `/var` size +10 GiB; unit journal shows `CHANGED` and the btrfs resize.

- [ ] **Step 4: Reboot again**

Expected: unit logs `NOCHANGE`, exit success.

- [ ] **Step 5: Switch back to testing**

`bootc switch ghcr.io/danmwallace/atomic-hyprland:testing`, reboot; 0 failed units. Then open the PR.
