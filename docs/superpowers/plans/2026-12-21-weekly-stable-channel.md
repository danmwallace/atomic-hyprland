# Weekly Stable Channel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every `main` build publishes a signed `testing` tag; a weekly job promotes a signed build at least 7 days old to `stable`, `latest` and `<fedora>`, with a `PROMOTE_HOLD` switch and manual promotion.

**Architecture:** `build/ci-tags.sh` stops emitting `stable`/`latest`/`<fedora>` and emits `testing` instead. A new `build/promote.sh` (bash, `skopeo` + `cosign`, no local image) picks and re-points by digest; `.github/workflows/promote.yml` runs it weekly and on dispatch. The version gains `HHMM` so dated tags are unique.

**Tech Stack:** bash, just, GitHub Actions, skopeo, cosign v3.1.7 (legacy bundle flags), jq, python3 + PyYAML (tests only).

**Spec:** `docs/superpowers/specs/2026-12-21-weekly-stable-channel-design.md`

## Global Constraints

- Version: `YYYYMMDD-HHMM-<sha>`, UTC. Dated tag: `<fedora>-<version>`.
- New-format tag regex: `^[0-9]+-[0-9]{8}-[0-9]{4}-[0-9a-f]+$`. Old-format: `^[0-9]+-[0-9]{8}-[0-9a-f]{7,}$`.
- `main` builds push `<fedora>-<version>` then `testing`; nothing else. Only promotion moves `stable`, `latest`, `<fedora>`.
- Promotion re-points in the order `<fedora>`, `latest`, `stable`, copying by digest with `skopeo copy --all --preserve-digests`.
- Signature check: `cosign verify --new-bundle-format=false --key cosign.pub IMAGE@DIGEST`.
- Schedule: `cron: "0 10 * * 2"` (Tuesday 10:00 UTC). Hold: repository variable `PROMOTE_HOLD`, non-empty = held.
- Workflow inputs reach shell only through `env:`, never `${{ }}` inside `run:` (script injection).
- Shell scripts: 4-space indent, `set -euo pipefail`, header comment with usage, like `build/ci-push.sh`.
- Commits: Conventional Commits, ≤72-char subject, with the session's Co-Authored-By and Claude-Session trailers.

## Review Focus

- A `.sig` tag (`sha256-<hex>.sig`) or a `dev-*` tag in the tag list must never be a candidate: pinned by the "ignores non-dated tags" case in Task 3.
- Two tags on the same date with different `HHMM`: the later one wins: pinned in Task 3.
- `stable` currently carries an old-format label (`20261221-ae0e884`): comparison must treat it as 00:00 that day: pinned in Task 3.
- A part-way failure (digest mismatch on `latest`) must leave `stable` untouched: pinned in Task 3.
- `PROMOTE_HOLD` is set but the run passes a `tag`: must promote anyway: pinned in Task 3.

---

### Task 1: Spec and plan committed

**Files:** `docs/superpowers/specs/2026-12-21-weekly-stable-channel-design.md`, this plan.

- [ ] **Step 1: Commit**

```bash
git add docs/superpowers/specs/2026-12-21-weekly-stable-channel-design.md docs/superpowers/plans/2026-12-21-weekly-stable-channel.md
git commit -m "docs: design and plan for the weekly stable channel"
```

### Task 2: Version format and the tags `main` pushes

**Files:**
- Modify: `.github/workflows/build.yml` (Version step; comments at the Tags step and above "Push version tag" that name `stable`/`latest`/`<fedora>`)
- Modify: `justfile` (`version` default)
- Modify: `build/ci-tags.sh` (main branch output and header comment)
- Test: `tests/test-ci-tags.sh`, `tests/test-justfile.sh`, `tests/test-workflow.sh`

**Interfaces:**
- Produces: dated tags `<fedora>-YYYYMMDD-HHMM-<sha>` and the `testing` tag, which Task 3 reads.

- [ ] **Step 1: Write the failing tests**
  - `tests/test-ci-tags.sh`: `v=20261005-0300-abc1234`; `main="${f}-${v}"$'\ntesting'` for push, schedule and dispatch; unique tag still first. Add `expect "main pushes no stable" "" bash -c '"$0" "$@" | grep -x stable' "$s" push refs/heads/main "$v"`, likewise for `latest` and `${f}` alone.
  - `tests/test-justfile.sh`: IMAGE_VERSION passthrough uses `20261005-0300-abc1234`; local regex becomes `^[0-9]{8}-[0-9]{4}-[0-9a-f]{7,}(-dirty)?$`.
  - `tests/test-workflow.sh`: `check bash -c "step 'Version' run | grep -q 'date -u +%Y%m%d-%H%M'"`.

- [ ] **Step 2: Run to verify they fail**

Run: `bash tests/test-ci-tags.sh; bash tests/test-justfile.sh; bash tests/test-workflow.sh`
Expected: FAIL lines for the push/nightly/dispatch cases, the local version regex and the Version step.

- [ ] **Step 3: Implement**
  - Version step: `echo "IMAGE_VERSION=$(date -u +%Y%m%d-%H%M)-$(git rev-parse --short HEAD)" >> "$GITHUB_ENV"`.
  - `justfile`: `date -u +%Y%m%d-%H%M` in the computed default.
  - `ci-tags.sh` main branch: `printf '%s\n' "${fedora}-${version}" testing`. Header: main gets `<fedora>-<version>` and `testing`; `stable`, `latest` and `<fedora>` move only by `build/promote.sh`.
  - `build.yml` comments: "rest = testing on main"; "Push the unique tag first and sign it; testing is re-pointed only after…". Step names unchanged.

- [ ] **Step 4: Run to verify they pass**

Run: `just test-host > .superpowers/th.log 2>&1; grep -c FAIL .superpowers/th.log`
Expected: `0`

- [ ] **Step 5: Commit** — `feat(ci): publish testing from main builds, add HHMM to the version`

### Task 3: `build/promote.sh`

**Files:**
- Create: `build/promote.sh`
- Create: `tests/test-promote.sh`
- Modify: `justfile` (`test-host`: add `bash tests/test-promote.sh` after `test-ci-push.sh`)

**Interfaces:**
- Consumes: dated tags from Task 2; `cosign.pub` at the repo root.
- Produces: `build/promote.sh IMAGE [TAG]`. Env: `PROMOTE_HOLD` (reason; empty = not held), `PROMOTE_TODAY` (YYYYMMDD; default `date -u +%Y%m%d`, tests set it), `PROMOTE_RETRY_SLEEP` (seconds, default 10; tests set 0). Exit 0 for promoted, held and nothing-to-do; non-zero for every failure. On success prints one `<tag> <digest>` line per moved tag, then `promoted <candidate> <digest>`. Task 4 calls it as `build/promote.sh "$IMAGE" "$TAG"`.

Registry calls (the stub implements exactly these):
- `skopeo list-tags docker://IMAGE` → `{"Repository":…,"Tags":[…]}` (parse with jq)
- `skopeo inspect docker://IMAGE:TAG --format '{{.Digest}}'`
- `skopeo inspect docker://IMAGE:stable --format '{{index .Labels "org.opencontainers.image.version"}}'`
- `skopeo copy --all --preserve-digests docker://IMAGE@DIGEST docker://IMAGE:TAG`
- `cosign verify --new-bundle-format=false --key <repo>/cosign.pub IMAGE@DIGEST`

Ordering key: a version or tag's `YYYYMMDDHHMM` (old format: `HHMM` = `0000`).

- [ ] **Step 1: Write the failing test** `tests/test-promote.sh`, in the style of `tests/test-ci-push.sh` (stubs in a temp dir on `PATH`, `check`). The skopeo stub reads a fixture dir: `tags` (one per line), `digest/<tag>`, `label/stable`; `copy` writes the source digest to `digest/<dest>` (or a wrong one when `STUB_MODE=stale`) and logs `copy <dest>`. The cosign stub exits 1 when `STUB_COSIGN=fail`. `PROMOTE_TODAY=20261229` throughout. Cases, each asserting exit status and the copy log:
  - picks newest eligible: tags `45-20261221-0300-aaaaaaa`, `45-20261222-0300-bbbbbbb`, `45-20261222-1415-ccccccc`, `45-20261223-0300-ddddddd`, stable label `20261214-0300-zzzzzzz` → copies to `45`, `latest`, `stable` in that order, all with `ccccccc`'s digest (20261222 ≤ cutoff 20261222; 20261223 is too new; 1415 beats 0300).
  - ignores non-dated tags: add `sha256-abc.sig`, `dev-fix-x`, `testing`, `stable`, `45`, and old-format `45-20261201-eeeeeee` → same result as above.
  - no candidate: only `45-20261228-0300-aaaaaaa` → exit 0, prints `nothing to promote`, no copies.
  - not newer: stable label `20261222-1415-ccccccc` → exit 0, `stable is already`, no copies.
  - old-format stable label: label `20261222-ccccccc` with candidate `45-20261222-0300-…` → promotes (0300 > 0000).
  - held, no tag: `PROMOTE_HOLD="bad mesa"` → exit 0, output contains `held: bad mesa`, no copies.
  - held, with tag: `PROMOTE_HOLD=x`, TAG `45-20261228-0300-aaaaaaa` → promotes (no age check).
  - rollback without hold: stable label `20261222-1415-ccccccc`, TAG `45-20261221-0300-aaaaaaa`, hold empty → non-zero, stderr contains `PROMOTE_HOLD`, no copies.
  - rollback with hold: same with `PROMOTE_HOLD=x` → promotes.
  - manual old-format tag: TAG `45-20261201-eeeeeee` with hold set → promotes.
  - malformed tag: TAG `testing` → non-zero, `not a dated tag`.
  - signature fails: `STUB_COSIGN=fail` → non-zero, no copies.
  - stable label missing or `garbage` → non-zero, no copies.
  - stale copy: `STUB_MODE=stale` → non-zero, `digest mismatch`, log has `copy 45` but no `copy stable`.
  - Fedora prefix: candidate `46-20261222-0300-…` copies to `46`, not `45`.

- [ ] **Step 2: Run to verify it fails**

Run: `bash tests/test-promote.sh`
Expected: FAIL on every case (`build/promote.sh` missing).

- [ ] **Step 3: Implement `build/promote.sh`.** Order: parse args/env → if no TAG and held, print `held: <reason>` and exit 0 → pick candidate (scheduled: max key among new-format tags with date ≤ `PROMOTE_TODAY` − 7 days; manual: TAG must match either regex) → read stable's label (fail if missing/unparseable) → compare (scheduled: not newer → exit 0; manual: older and not held → fail naming `PROMOTE_HOLD`) → digest → cosign verify → copy and verify each of `<fedora>`, `latest`, `stable`, polling the registry digest up to 5 times with `PROMOTE_RETRY_SLEEP * i` like `ci-push.sh`.

- [ ] **Step 4: Run to verify it passes**

Run: `bash tests/test-promote.sh && shellcheck build/promote.sh tests/test-promote.sh`
Expected: all `ok`, exit 0; shellcheck silent (skip shellcheck if not installed and say so).

- [ ] **Step 5: Commit** — `feat(ci): add build/promote.sh to promote a testing build to stable`

### Task 4: `.github/workflows/promote.yml`

**Files:**
- Create: `.github/workflows/promote.yml`
- Test: `tests/test-workflow.sh` (new section for promote.yml)

**Interfaces:**
- Consumes: `build/promote.sh IMAGE [TAG]` and its env (Task 3).

- [ ] **Step 1: Write the failing test.** Append to `tests/test-workflow.sh`, reading `.github/workflows/promote.yml` with PyYAML (note: PyYAML loads the `on:` key as `True`):
  - schedule cron is exactly `0 10 * * 2`; `workflow_dispatch.inputs.tag` exists and is not required.
  - `permissions` is `{contents: read, packages: write}`.
  - concurrency `cancel-in-progress` is `false`.
  - the cosign-installer `uses:` and `cosign-release` equal build.yml's.
  - a `Login to ghcr` step with both `podman login` and `docker login`.
  - the `Promote` step's `run` calls `build/promote.sh`, contains no `${{`, and its `env` has `TAG: ${{ inputs.tag }}` and `PROMOTE_HOLD: ${{ vars.PROMOTE_HOLD }}`.

- [ ] **Step 2: Run to verify it fails**

Run: `bash tests/test-workflow.sh`
Expected: FAIL lines for promote.yml (file missing).

- [ ] **Step 3: Write `promote.yml`.** Header comment: what it does, how to hold/resume/promote by hand. Job `promote` on `ubuntu-latest`: Checkout (same pinned action as build.yml), Install cosign (same pin, `cosign-release: v3.1.7`), Login to ghcr (copy of build.yml's step), Promote (`build/promote.sh "$IMAGE" "$TAG"`). `env: IMAGE: ghcr.io/danmwallace/atomic-hyprland`. Concurrency group `promote`.

- [ ] **Step 4: Run to verify it passes**

Run: `bash tests/test-workflow.sh && just lint-ci`
Expected: all `ok`; actionlint and renovate-config-validator clean.

- [ ] **Step 5: Commit** — `feat(ci): add the weekly promote workflow`

### Task 5: `just qcow2` from `testing`, README

**Files:**
- Modify: `justfile` (qcow2 uses `testing`; iso keeps `channel` = `stable`; update the `channel` comment)
- Modify: `README.md` (Publishing paragraph ~line 17, Tags ~24–30, CI section ~259–270, `just qcow2` comment ~383)
- Test: `tests/test-justfile.sh`

- [ ] **Step 1: Write the failing test** in `tests/test-justfile.sh`: `just --show qcow2 | grep -q ':testing'` and `just --show iso | grep -q '{{channel}}'` with `just --evaluate channel` = `stable`.

- [ ] **Step 2: Run to verify it fails** — `bash tests/test-justfile.sh` → FAIL on the qcow2 check.

- [ ] **Step 3: Implement** the qcow2 change, then the README: both channels and who follows which; the promotion rule (weekly Tuesday 10:00 UTC, newest dated build ≥ 7 days old, never backwards on schedule); hold `gh variable set PROMOTE_HOLD --body "<reason>"` / resume `gh variable delete PROMOTE_HOLD`; manual `gh workflow run promote.yml -f tag=<tag>`; rollback = set the hold, then run with the older tag; `latest` and `45` now move weekly with `stable`; the version format. Prose only where the README already explains; no new sections beyond what the Tags section needs.

- [ ] **Step 4: Run to verify it passes** — `just test-host > .superpowers/th.log 2>&1; grep -c FAIL .superpowers/th.log` → `0`.

- [ ] **Step 5: Commit** — `docs: document the testing and stable channels`

### Task 6: Final check

- [ ] `just test-host` (0 FAIL) and `just lint-ci` clean on the branch tip; then the whole-branch review per executing-plans.
