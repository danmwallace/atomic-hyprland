# Weekly Stable Channel: Design

Date: 2026-12-21. Vault task: Projects/Atomic Hyprland/Tasks/Add a Weekly Stable Channel.

## Why

Today every `main` build (merge, 03:00 UTC nightly, manual dispatch) re-points `stable`, `latest` and `<fedora>` at once. Machines follow `stable` and pick up a new build within about 8 hours (`bootc-fetch-apply-updates.timer`: 8 h after the last run, up to 2 h random delay). A bad build reaches every machine the same day, including friends' machines once the image is shared ([[Share the Image With Friends]] depends on this task).

Dan wants two channels, Bluefin-style: his own machines run each build first, and friends get a build only after it has had about a week on his machines, with no manual step he could forget.

## Goals

- Every `main` build publishes a signed `testing` tag. Machines that should see builds first follow it: hypr-test (VM) and the Alienware (the only NVIDIA hardware Dan has).
- Once a week, `stable` moves to a build that has already been published as `testing` and is at least 7 days old. The digest friends get is one Dan's machines have run, and its existing signature covers it.
- Dan can hold promotion while a problem is open, and can promote a specific build by hand (urgent fix, or rolling `stable` back), including while held.
- Dated tags name exactly one build (closes the same-day tag collision).

## Non-goals

- No new image variants and no extra channels (no `gts`, `beta`).
- No change to `dev-<branch>` tags or the update timer.
- No automatic hold driven by test results or telemetry. Holding is Dan's call.

## Anti-goals

- `stable` must never name an unsigned digest, or a digest that was never published as a `testing` build.
- The scheduled job must never move `stable` backwards (only a manual run may).
- A weekday merge or nightly must not move `stable`.

## Approaches considered

1. **Weekly rebuild of `main`** (the 2026-12-20 wording). Simplest, matches Bluefin. Rejected: it pulls that day's Fedora packages, so friends would get a digest nobody has booted; only the repo changes would have had the week.
2. **Weekly promotion of an existing build** (chosen by Dan, 2026-12-21). Re-points `stable` at an existing signed digest. Trade-off: a security fix reaches `stable` about a week late, unless promoted by hand.

Within promotion, two shapes:

- **A separate workflow, `.github/workflows/promote.yml`** (chosen by Dan). Builds nothing, so it is short; disabling it holds promotion without stopping nightly builds.
- One more schedule inside `build.yml`. Rejected: every build step would need a skip, and a hold would mean disabling builds too.

## Design

### Version and tags

- `IMAGE_VERSION` becomes `YYYYMMDD-HHMM-<sha>` (UTC, from the workflow's Version step), so a nightly after a same-day merge gets its own dated tag. `justfile`'s local default follows the same shape (keeps `-dirty`).
- `build/ci-tags.sh` for `refs/heads/main` prints `<fedora>-<version>` then `testing`. The unique tag stays first: CI still pushes and signs it before re-pointing `testing`. Branch refs are unchanged (`dev-<branch>`); non-branch refs still error.
- `stable`, `latest` and `<fedora>` are moved only by promotion. Anything following `latest` or `45` now updates weekly. `44` stays frozen.

### Promotion

New script `build/promote.sh` (tested like `ci-push.sh`, with stub `skopeo` and `cosign` on `PATH`), run by `promote.yml`:

1. **Pick the candidate.**
   - Scheduled run: list the repo's tags, keep only new-format dated tags (`^[0-9]+-[0-9]{8}-[0-9]{4}-[0-9a-f]+$`), and take the newest whose date is at least 7 days before the run's UTC date. Tags in the old `<fedora>-<date>-<sha>` format are never candidates.
   - Manual run (`workflow_dispatch` with input `tag`, a full dated tag): that tag, with no age check. Old-format tags are accepted here, so a rollback has a target before any new-format build exists. (my call: those builds were published as `stable`, which is a stronger record than `testing`)
   - A manual run with no `tag` behaves exactly like a scheduled run, no-backwards check included. (my call)
   - No candidate (for example, in the first week after this ships): exit 0 with a notice and move nothing.
2. **Don't go backwards.** Scheduled runs and manual runs with no `tag`: read the version (the `org.opencontainers.image.version` label) of what `stable` names now. if the candidate is not newer, exit 0 and move nothing. A manual run with an older `tag` follows the hold rule below. Compare on the date and time; an old-format version has no time and counts as 00:00 that day. A missing or unparseable label on `stable` fails the job. (my call)
3. **Check the signature.** `cosign verify --key cosign.pub` on the candidate's digest (same flags as the `sign` recipe's verify, cosign v3.1.7). If it fails, the job fails and moves nothing.
4. **Re-point the tags.** Copy the candidate by digest to `<fedora>` (the candidate's own Fedora prefix), `latest`, then `stable`. Use `skopeo copy --preserve-digests` so the digest, and therefore the signature, is unchanged. Check each tag afterwards against the registry, polling as `ci-push.sh` does, and fail on a mismatch. `stable` goes last so a failure part-way leaves it where it was.
5. Print what moved: the tag, the version and the digest.

`promote.yml`:

- Triggers: `schedule` weekly on Tuesday at 10:00 UTC, after the 03:00 nightly (Dan, 2026-12-21), and `workflow_dispatch` with the optional `tag` input.
- Permissions: `contents: read`, `packages: write`.
- Its own concurrency group, not cancelled in progress.
- Cosign pinned to the same version as `build.yml`.

### Holding promotion

The hold is a repository variable, `PROMOTE_HOLD` (Dan, 2026-12-21). Disabling the workflow was rejected: GitHub refuses to start a disabled workflow, so it would also block a manual rollback or urgent fix during a hold.

- Hold: `gh variable set PROMOTE_HOLD --body "<reason>"`. Resume: `gh variable delete PROMOTE_HOLD`.
- `promote.yml` passes `${{ vars.PROMOTE_HOLD }}` to `promote.sh`. Any non-empty value means held.
- While held, a scheduled run, or a manual run with no `tag`, exits 0, prints the reason and moves nothing.
- A manual run with a `tag` ignores the hold.
- A manual run whose `tag` is older than what `stable` names now (a rollback) fails unless the hold is set, so the next scheduled run cannot move `stable` straight back onto the build Dan backed out. The workflow cannot set the hold itself: `GITHUB_TOKEN` cannot write repository variables.
- A revert on `main` does not stop promotion: the bad build still turns 7 days old. That is why holding is a switch.
- Urgent fix: `gh workflow run promote.yml -f tag=45-YYYYMMDD-HHMM-<sha>`. Rollback: set the hold, then the same command with the older tag.

### Machines

- hypr-test and the Alienware move to `testing`. Dan runs `sudo bootc switch --enforce-container-sigpolicy ghcr.io/danmwallace/atomic-hyprland:testing` on each.
- frmwrk (and the T430 when it moves) stay on `stable`.
- `just qcow2` builds from `testing`, since the VM it makes is hypr-test; `just iso` stays on `stable`, since ISOs are for installing new machines. (my call)

### Docs

- README: the Tags section and the Publishing paragraph describe both channels, the promotion rule, hold and resume, manual promotion, and which tag to `bootc switch` to.
- The CI section in the README is updated to match (nightly moves `testing` only).
- Vault: close [[Fix Same-Day Version Tag Collision]] and this task when done.

## Accepted consequences

- Nothing records that a digest was re-pointed as `testing`. A new-format dated tag is the proxy: only `main` builds make them, and only after the image passed its tests and was signed. The gap is a build whose dated tag was pushed and signed but whose `testing` push then failed; it can still be promoted. (my call: rare, the push retries, and it is still a tested, signed `main` build)

- After this ships, `stable` stays on the last pre-change build until the first new-format build is 7 days old. Machines on `stable` (frmwrk) see no update for about a week.
- The promoted digest was the newest `testing` build for about a day (the next nightly replaces it). The week is the window for noticing a problem and holding, not a week of that exact digest on one machine.
- A Fedora version move reaches `stable` a week after it reaches `testing`, and the new `<fedora>` tag appears only at that promotion.

## Left to the builder

- How the scheduled run's "7 days" is counted: by UTC date, so a tag dated 7 or more days before the run date qualifies. (my call)
- How the tests stub the registry, and the exact log lines.
- Wording of the README changes.
