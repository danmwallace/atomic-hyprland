# Ollama Off by Default Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Ollama ships disabled in the image and is enabled by the desktop play on `hypr_desktops`.

**Architecture:** Quadlet drop-in `[Install]` in `/etc` turns the shipped, uninstalled unit on per host.

**Spec:** `docs/superpowers/specs/2026-12-22-ollama-opt-in-design.md`

## Global Constraints

- Drop-in path: `/etc/containers/systemd/ollama.container.d/00-enable.conf`, content `[Install]\nWantedBy=multi-user.target\n`, mode 0644 root.
- The play change merges and is applied to `hypr_desktops` before the image change merges.

## Review Focus

- A host with `hypr_desktop_ollama_gpu: false` must still get the drop-in folder (it was created only for GPU hosts).
- Second run of the play: no changes.

### Task 1 (ansible-homelab-cfg): play enables Ollama

- [ ] Make the drop-in folder task unconditional; add "Ensure Ollama starts at boot" (`ansible.builtin.copy` of the drop-in, `notify: Restart ollama`) before the flush; comment why.
- [ ] `ansible-lint`; then `fedora-hypr-desktop.yml --tags ollama -l hypr-test` (Expected: drop-in created, Ollama running), rerun (Expected: changed=0).
- [ ] PR, merge on Dan's word; apply to the Alienware with Dan (`-K` now).

### Task 2 (atomic-hyprland): image stops enabling Ollama

- [ ] Smoke test first (`tests/image-smoke.sh`): `! grep -q '^\[Install\]' /usr/share/containers/systemd/ollama.container`; `test ! -e /etc/systemd/system/multi-user.target.wants/ai-images-pull.service`; keep the generator renders ollama.service check and the Wants/After check. Host test (`tests/test-agent.sh` or a new grep in `tests/test-build-pins.sh`): `40-finalize.sh` has no `enable ai-images-pull`.
- [ ] Remove `[Install]` from `ollama.container`; drop the enable line from `40-finalize.sh`; README: Ollama section says off by default, how the play / a person turns it on.
- [ ] `just test-host`; CI builds and runs the smoke test on the PR. Before merge: dispatch `build.yml` on the branch, `bootc switch` hypr-test to `dev-feat-ollama-opt-in`, reboot, check Ollama is running (drop-in) and `/api/tags` lists the models; switch hypr-test back to `testing`.
