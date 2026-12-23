# Grow the root filesystem on VMs (design, 2026-12-22)

## Why

The bootc qcow2 does not grow its root partition to the VM's disk. hypr-test
filled its 40 GiB disk in November, and `bootc-fetch-apply-updates` failed
quietly for a month ("Insufficient free space") until it was grown by hand on
2026-12-20 (`sfdisk -N 4`, `partx -u`, `btrfs filesystem resize max /var`).
cloud-init is in the base but not enabled, and only knows `/`, which is the
composefs overlay, not the disk.

## Approaches

1. **A unit in the image that grows the root partition and its filesystem
   (chosen by Dan).** Every VM made from the qcow2, existing ones included,
   fills its disk, and a later `virsh blockresize` takes effect at the next
   boot. Costs one package (`cloud-utils-growpart`).
2. Document the manual steps in the VM runbook. No image change, but every
   VM starts small and a full `/var` blocks updates silently.
3. `systemd-repart` with a `repart.d` grow rule. Not packaged in the image
   (`systemd-repart` is a separate RPM), and repart matches partitions by
   type and position, a bigger change for one grow step.

## Design

- **`/usr/libexec/atomic-hyprland/growfs`** (bash):
  1. Find the block device behind `/sysroot` (`findmnt -no SOURCE`, minus a
     btrfs `[/subvol]` suffix).
  2. Stop, with a log line, unless it is a plain partition (`lsblk TYPE
     part`); dm-crypt/LVM roots (frmwrk, the Alienware) are never touched.
  3. Find its disk and partition number (`lsblk PKNAME`, `/sys/class/block/<p>/partition`).
  4. `growpart <disk> <n>`: exit 1 with `NOCHANGE` means nothing to do (exit 0);
     anything else non-zero is a failure.
  5. Grow the filesystem by type: btrfs `btrfs filesystem resize max /var`
     (`/sysroot` is mounted read-only; `/var` is the same filesystem, rw),
     xfs `xfs_growfs /var`, ext4 `resize2fs <partition>`; any other type is
     logged and skipped.
- **`atomic-hyprland-growfs.service`**: `Type=oneshot`,
  `ConditionVirtualization=vm` (bare metal never runs it), after
  `local-fs.target`, `WantedBy=multi-user.target`, enabled in
  `build/40-finalize.sh`. It runs on every boot, not only the first, so a
  disk grown later is picked up by a reboot; with nothing to grow it costs
  one `growpart` call.
- **Package:** `cloud-utils-growpart` in `build/packages.txt`.

## Tests

- Host test `tests/test-growfs.sh`, with stub `findmnt`, `lsblk`,
  `growpart`, `btrfs`, `xfs_growfs`, `resize2fs` on PATH: plain partition
  grows (growpart + btrfs on `/var`); `NOCHANGE` is a quiet success; a
  dm-crypt root does nothing; a growpart failure fails the unit; unknown
  filesystem is skipped; the `[/subvol]` suffix is stripped.
- `test-build-pins.sh`: the package is listed and the unit is enabled with
  `ConditionVirtualization=vm`.
- `image-smoke.sh`: `growpart` exists and the unit is enabled.
- On hypr-test: dev build, `bootc switch`, grow the disk on srv01 by 10 GiB
  (`virsh blockresize`), reboot, `/var` is 10 GiB bigger and the unit
  succeeded; a second reboot leaves it at `NOCHANGE`. Then back to `testing`.

## Not doing

Growing `/boot` (fixed 1 GiB in the qcow2 layout, a disk-builder setting) and
a disk-space alert for full `/var`: separate follow-ups.
