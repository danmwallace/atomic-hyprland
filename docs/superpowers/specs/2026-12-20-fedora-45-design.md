# Fedora 45 and the `stable` tag

## Intent

ublue stopped publishing `ghcr.io/ublue-os/base-main:44` after the 20261204 build (kernel 7.3.6-200.fc44). The image is built on that frozen base, so its Fedora packages no longer get updates, and every Renovate akmods bump fails `just check-kernel` (PR #60: base 7.3.6 vs akmods 7.3.9) because the base kernel will never catch up. Dan wants the image on Fedora 45 so the Alienware, frmwrk and hypr-test get updates again, and so a friend (Charlie) is never handed a frozen base. Vault task: "Move the Image to Fedora 45".

Two decisions came with it (Dan, 2026-12-20):

- **Machines follow a version-neutral tag.** Each machine does one `bootc switch` to `:stable` in this rollout; later Fedora rebases (45 → 46) arrive as ordinary nightly updates with no per-machine step.
- **One channel for now.** `stable` is whatever `main` publishes, as `:44` is today. A scheduled weekly `stable` with a daily `testing` (Bluefin-style) is a separate, later task ("Add a Weekly Stable Channel"), before Charlie installs.

## Goals

- The image builds on `base-main:45` and boots on all three machines.
- Every `main` build publishes `stable`, `45`, `45-<date>-<sha>` and `latest`, all signed.
- The base kernel and the NVIDIA akmods can no longer mismatch: the akmods image is chosen from the base's kernel at build time.
- Renovate keeps the base digest current and still holds Fedora major versions for Dan.
- The README, ISO configs and rebase instructions point at `:stable`.

## Non-goals

- The `testing` channel or a weekly schedule (later task).
- Changing the package set, themes or any desktop behaviour. Fedora 45 package renames or drops are fixed only as far as the build needs.
- Fedora 46 readiness beyond deriving the Fedora version from one place.

## Anti-goals

- A build that installs NVIDIA kmods for a kernel other than the image's (they install and never load).
- A `stable`, `45` or `latest` tag that ever names an unsigned digest (today's push-then-sign-then-re-point order stays).
- Moving frmwrk (Dan's daily machine) before hypr-test and the Alienware have booted the Fedora 45 image.
- Losing the way back: each machine keeps its Fedora 44 deployment as the bootc rollback until Dan is satisfied.

## Constraints and findings (2026-12-20)

- Upstream tags:
  - `base-main:45` (same as `latest`): 45.20261211, kernel `7.3.8-300.fc45.x86_64`.
  - `akmods-nvidia-open:main-45` floats ahead (kernel 7.3.9-300.fc45).
  - Per-kernel tags exist: `main-45-7.3.8-300.fc45.x86_64`, `main-45-7.3.9-300.fc45.x86_64`, etc.
  - Both images carry the kernel in the `ostree.linux` label, which `build/check-kernel-match.sh` already reads.
- The COPRs the build enables (atim/starship, atim/lazygit, lionheartp/Hyprland, scottames/ghostty) all have `fedora-45-x86_64` chroots.
- `lionheartp/Hyprland` ships the same Hyprland in both chroots: `0.57.2-3.fc44` and `0.57.2-3.fc45` (repodata, 2026-12-20). The Alienware already runs 0.57.2, so the move doesn't change the Hyprland version or the Lua config it reads.
- ublue keeps old per-kernel akmods tags. `akmods-nvidia-open` still has 36 `main-44-<kernel>` tags, back to `main-44-7.2.5-200.fc44`, so a base pinned for weeks (Renovate runs Mondays) still finds its akmods.
- Today `build/images.env` pins both images by digest. The `justfile` `build` recipe passes them as build args. `Containerfile` takes `AKMODS_IMAGE` with no default and uses it as a stage. `build/25-nvidia.sh` re-checks the installed kernel against the akmods' `KERNEL_VERSION`.
- Renovate:
  - A regex custom manager updates `NAME=image:tag@sha256:` lines in `build/images.env`.
  - A group puts base and akmods in one PR.
  - Two rules hold Fedora major bumps.
- "44" appears in:
  - `justfile` (`tag := "44"`)
  - `build/ci-tags.sh` and `build/ci-push.sh` (it tags `${image}:44`)
  - the workflow comments
  - `Containerfile` (the `ARG BASE_IMAGE` default and the header comment)
  - `build/iso.toml`, the ISO kickstart fixtures, and the README
  - tests: `test-ci-tags.sh`, `test-ci-push.sh`, `test-iso.sh`, `test-nvidia-build.sh` and `test-build-pins.sh`
- CI pushes `dev-<branch>` tags only for runs on a branch ref that isn't `main`: `workflow_dispatch` on the branch. PR runs push nothing.

## Approaches

1. **Today's mechanism on 45.** Both images are pinned by digest and Renovate bumps them as a group, with `check-kernel` as the gate. It's the simplest. But ublue rebuilds akmods per kernel within a day or two, and the base less often, so the grouped PR fails whenever akmods leads, and base package updates wait with it. #60 would keep recurring in shorter bursts.
2. **Derive the akmods image from the base at build time. Picked.** Only the base is pinned by digest. The build reads the base's `ostree.linux` kernel and uses the akmods tag built for exactly that kernel. The mismatch cannot happen, and base updates never wait on akmods. This is how ublue's own images (Bluefin) do it. Cost: an akmods rebuild for the same kernel (for example a new NVIDIA driver) reaches the nightly build without a PR. Smoke tests still run, and the akmods digest is recorded in a label.
3. **Our own nightly pin-pair job** that finds the matching akmods tag for the newest base and opens one PR with both digests. Both pins stay fixed and changes stay PRs. But it is the most machinery: PRs opened with the workflow token don't trigger CI, so it needs a PAT or GitHub App, and it replaces Renovate for these pins.

Dan picked 2.

## Design

1. **One place for the Fedora version.**
   - `build/images.env` keeps `BASE_IMAGE=ghcr.io/ublue-os/base-main:45@sha256:<digest>` and replaces the akmods pin with `AKMODS_REPO=ghcr.io/ublue-os/akmods-nvidia-open`.
   - The Fedora major version is read from the base tag (`45`), not repeated elsewhere. The akmods tag stream (`main-45`) and the published tags (`45`, `45-<version>`) derive from it. A future 45 → 46 bump is then one line in `images.env` plus anything Fedora itself changes.
   - The exact mechanism is the builder's call: a small helper `just` and the CI scripts call, or variables exported by a sourced script.
2. **Resolve the akmods image from the base.**
   - A new script, for example `build/resolve-akmods.sh`, reads the pinned base's `ostree.linux` label, forms `${AKMODS_REPO}:main-<fedora>-<kernel>` and resolves its digest with `skopeo`. It prints the full `repo:tag@sha256:` reference.
   - If that tag doesn't exist (a base published before its akmods), it fails with a clear message, so the nightly fails and publishes nothing. The machines keep the last good image. The message names the kernel, and says that the akmods may not be published yet, or that `BASE_IMAGE` needs a bump if the tag was pruned (Claude's call: ublue keeps these tags today, but the message costs nothing).
   - `just build` uses its output as `AKMODS_IMAGE`.
   - `check-kernel` keeps working as a guard on the resolved pair.
   - The resolved reference is stamped into the image as a label (name is the builder's call) next to the existing version label.
3. **Tags.**
   - `build/ci-tags.sh` prints `<fedora>-<version>`, `<fedora>`, `stable`, `latest` on `main`. The unique tag stays first, so it is pushed and signed before the others are re-pointed.
   - `ci-push.sh` and the `justfile` local tags use the derived Fedora version instead of the literal `44`.
   - `:44` is not deleted; it stays at its last build.
4. **Renovate.**
   - The regex manager still updates `BASE_IMAGE`'s digest. `AKMODS_REPO` has no digest, so it falls out of Renovate.
   - The base/akmods group rule and the major-version holds are updated to match: base-main major bumps stay disabled, and the akmods package rule goes.
   - #60 is closed with a comment pointing at this change.
5. **Docs and configs.** The README install, rebase and ISO sections, `build/iso.toml` and the ISO kickstart fixtures switch from `:44` to `:stable`. The README explains the tags: follow `stable`; `45` and `45-<date>-<sha>` are for pinning and rollback.
6. **Tests.** Update the host tests that pin `44` to the new scheme, and add tests for:
   - the resolver: a base kernel maps to the per-kernel akmods tag, and a missing tag fails non-zero with a message;
   - `ci-tags.sh` printing the four main tags in order;
   - `images.env` no longer carrying an akmods digest.

   `image-smoke.sh` keeps its NVIDIA and kernel checks. The akmods label is checked from outside the image (`just test-image`, `podman image inspect`), because labels are not visible inside the container.
7. **Rollout.**
   1. Push the branch and run the workflow by hand on it, which publishes `dev-feat-fedora-45`.
   2. On hypr-test, `bootc switch` to the dev tag and check: boot, Hyprland, the first-boot Flatpak service, and `bootc status`.
   3. Merge. `main` publishes `stable`.
   4. Switch the machines to `:stable` in this order:
      1. hypr-test.
      2. The T430: Dan brings it home (it is at his dad's and not on the tailnet). Dan: "it's OK if it breaks". It must leave `:44`, which is frozen from now on.
      3. The Alienware: check it boots, the NVIDIA driver is loaded, and a Steam game launches.
      4. frmwrk last.
   5. Each switch is `sudo bootc switch --enforce-container-sigpolicy ghcr.io/danmwallace/atomic-hyprland:stable` and a reboot.
   6. **Keep the way back (Dan, 2026-12-20).** bootc keeps only the booted and one rollback deployment, so the first nightly after a switch would push the Fedora 44 deployment out. Right after switching, before the reboot, pin the Fedora 44 deployment on that machine with `sudo ostree admin pin <index>`, taking the index from `ostree admin status`. Unpin it (`sudo ostree admin pin --unpin <index>`) only when Dan says that machine is fine.
   7. Who does what:
      - Claude runs the switch, pin and checks over SSH on hypr-test, the Alienware and the T430, which have passwordless sudo.
      - Dan runs the `sudo` steps on frmwrk.
      - Dan does each reboot, and is at the keyboard for the Alienware's LUKS passphrase.

## Left to the builder

- How the Fedora version is derived and shared (item 1).
- The label name for the resolved akmods reference.
- Whether `check-kernel` takes the resolved akmods reference as an argument or calls the resolver itself.
- Fedora 45 package fallout in `build/packages.txt` and the build scripts: renames, drops, changed defaults. Fix what breaks the build or the smoke tests, and note each change in this spec's "Changes during implementation".
- Settled: dev tags are signed (README: `gh workflow run build.yml --ref <branch>` publishes "a signed `dev-<branch>` tag"), so hypr-test's dev-tag switch also uses `--enforce-container-sigpolicy`.

## Known risks

- Fedora 45 may change defaults the image relies on (portal, SDDM, PipeWire or GTK theme packages). The smoke tests and the hypr-test boot are where this shows up.
- A nightly can now fail with "no akmods for kernel X yet" when ublue publishes a base before its akmods. That's expected and self-heals on a later nightly, but it is a new kind of red build.

## Changes during implementation

- **Akmods signature check (2026-12-20).** An automated security review pointed out that resolving akmods at build time drops the reviewed digest pin. `build/resolve-akmods.sh` now verifies ublue's cosign signature on the digest it picks (legacy format, ublue's published key committed as `build/ublue-os.pub`) and fails closed. CI installs cosign before the kernel check on every event.
- **Build packages.** No Fedora 45 package fallout: the first build passed every smoke test unchanged.
- **tuned-ppd (2026-12-20).** On hypr-test's first F45 boot, `tuned-ppd.service` failed with EACCES on `/var/log/tuned/tuned-ppd.log`. The file was created under F44 with the label `var_log_t`; F45's policy expects `tuned_log_t`. Fix: a tmpfiles `Z /var/log/tuned` line restores the context at boot. This affects every machine upgraded from F44.
- **Hermes (host, not image).** Venvs built by the Ansible `hermes_native` role point at `/usr/bin/python3.14`, which F45 replaces with 3.15, so `hermes-agent` and `hermes-dashboard` fail to exec. Rerun the role after a machine's switch. It runs on hypr-test and frmwrk, not the Alienware.
