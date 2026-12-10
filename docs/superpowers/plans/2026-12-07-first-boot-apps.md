# First-boot apps Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The image installs nine base Flatpaks from Flathub on boot through `flatpak preinstall`, and Dan's Ansible list shrinks to his own extras.

**Architecture:** A vendor `.preinstall` file lists the apps. A system oneshot unit runs `flatpak preinstall -y --noninteractive` on every boot after the network is up, and it is enabled in `build/40-finalize.sh`. A host test pins the list and the unit. The behaviour that only shows up on a live machine (installing, honouring a removal, offline boots, apps Ansible already installed) is checked on hypr-test before merge, by putting the same two files under `/etc`. The ansible-homelab-cfg change ships after the image is published.

**Tech Stack:** Flatpak 1.18 `preinstall`, systemd, bash host tests, Ansible group/host vars.

**Spec:** `docs/superpowers/specs/2026-12-07-first-boot-apps-design.md`

## Global Constraints

- List file: `files/usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall`, one `[Flatpak Preinstall <id>]` group per app, `Branch=stable`.
- The nine apps, exactly: `org.libreoffice.LibreOffice`, `org.kde.okular`, `org.mozilla.thunderbird_esr`, `md.obsidian.Obsidian`, `com.bitwarden.desktop`, `com.spotify.Client`, `dev.vencord.Vesktop`, `org.gnome.Boxes`, `com.valvesoftware.Steam`.
- Not in the image: Nod (`io.n8n.Nod`), and Dan's own `com.slack.Slack`, `org.remmina.Remmina`, `com.rustdesk.RustDesk`, `dev.zed.Zed`, `com.jgraph.drawio.desktop`.
- Unit: `files/usr/lib/systemd/system/atomic-hyprland-flatpak-preinstall.service`, `Wants=` and `After=network-online.target`, `ExecStart=/usr/bin/flatpak preinstall -y --noninteractive`, enabled in `build/40-finalize.sh`.
- Nothing may delay `graphical.target` or login.
- Edits under `/etc` on hypr-test: show Dan the files before copying them (user CLAUDE.md).
- Conventional Commits; commit trailers per the session's attribution reminder.

## Review Focus

1. **First boot offline or before Wi-Fi joins:** the unit fails and the desktop comes up anyway; it retries later without a reboot. Pinned by `Restart=on-failure` / `RestartSec=` in the host test (Task 2), checked live in Task 3.
2. **A multi-GB first download:** systemd must not kill it at the default 90 s start timeout. Pinned by `TimeoutStartSec=0` (Task 2).
3. **One bad app ID:** a typo could fail the whole preinstall transaction. Every ID is checked against Flathub with `flatpak remote-info` in Task 3, and the host test pins the exact set (Task 1).
4. **Apps already installed by Ansible:** they must not be reinstalled, duplicated or later removed. Checked live in Task 3.
5. **A user uninstalls an app:** it must stay gone across a reboot. Checked live in Task 3.

---

### Task 1: The app list

**Files:**
- Create: `files/usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall`
- Create: `tests/test-first-boot-apps.sh`
- Modify: `justfile` (test-host list, after `bash tests/test-game-profile.sh`)

**Interfaces:**
- Produces: the list file path above; `tests/test-first-boot-apps.sh`, which Task 2 extends. Use the same `check` helper as `tests/test-game-profile.sh`.

- [ ] **Step 1: Write the failing test.** `tests/test-first-boot-apps.sh` (host-side, run from the repo root) asserts:
  - the list file exists;
  - the sorted group names (`sed -n 's/^\[Flatpak Preinstall \(.*\)\]$/\1/p'`) equal the sorted nine IDs from Global Constraints, so there are no duplicates and nothing extra;
  - the count of `Branch=stable` lines equals the number of groups (9), and no line is `IsRuntime=true`;
  - each excluded ID (Nod and Dan's five) is absent;
  - every group name matches `^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}$`;
  - `justfile` has the line `    bash tests/test-first-boot-apps.sh`.
- [ ] **Step 2: Run it.** `bash tests/test-first-boot-apps.sh`. Expected: FAIL lines for the missing file and the justfile entry; exit 1.
- [ ] **Step 3: Write the list file and the justfile line.** The file opens with a two-line comment: why these apps are installed by preinstall rather than baked in (bootc copies `/var` only at install), and that removing a group uninstalls that app on every machine at its next boot.
- [ ] **Step 4: Run it.** Same command. Expected: all `ok`, exit 0.
- [ ] **Step 5: Commit.** `feat: list the base Flatpaks for flatpak preinstall`

### Task 2: The boot unit, smoke checks, README

**Files:**
- Create: `files/usr/lib/systemd/system/atomic-hyprland-flatpak-preinstall.service`
- Modify: `build/40-finalize.sh` (after `systemctl enable ai-images-pull.service`)
- Modify: `tests/test-first-boot-apps.sh`, `tests/image-smoke.sh`, `README.md:316-321`

**Interfaces:**
- Consumes: the list file from Task 1.
- Produces: the unit name `atomic-hyprland-flatpak-preinstall.service`, which Task 3 copies to hypr-test.

- [ ] **Step 1: Extend the failing test.** In `tests/test-first-boot-apps.sh`, `grep -qx` on the unit for each of:
  - `Wants=network-online.target`
  - `After=network-online.target`
  - `Type=oneshot`
  - `ExecStart=/usr/bin/flatpak preinstall -y --noninteractive`
  - `TimeoutStartSec=0`
  - `Restart=on-failure`
  - `RestartSec=10min`
  - `WantedBy=multi-user.target`

  Also: the unit has no `Before=` line (it must not order itself ahead of the login path), and `build/40-finalize.sh` contains `systemctl enable atomic-hyprland-flatpak-preinstall.service`.
- [ ] **Step 2: Run it.** Expected: FAIL for the unit lines and the finalize line.
- [ ] **Step 3: Write the unit and the enable line.** Model it on `ai-images-pull.service`. Comment why: Fedora's flatpak package ships no unit that runs preinstall; `TimeoutStartSec=0` because the first run downloads several GB; `Restart=on-failure` because an offline boot fails and should catch up without a reboot.
- [ ] **Step 4: Run it.** Expected: all `ok`.
- [ ] **Step 5: Smoke checks.** Add to `tests/image-smoke.sh`, next to the other systemd checks:
  - `check test -f /usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall`
  - `check test "$(systemctl is-enabled atomic-hyprland-flatpak-preinstall.service 2>/dev/null)" = enabled`
  - `check flatpak preinstall --help`
- [ ] **Step 6: README.** Rewrite the opening of "Steam and controllers" (`README.md:318-321`): Steam now comes from the image's first-boot list. Add a short "Apps on first boot" paragraph before it covering the nine apps, that they install in the background after the first boot with network, opting out by uninstalling, and the list-removal consequence. Also correct the stale `desktop_flatpaks` reference in `build/90-cleanup.sh:5`: Firefox is not in either list, and Chromium is the RPM browser.
- [ ] **Step 7: Full host suite.** Run each test-host script directly: `for t in $(sed -n 's/^    bash \(tests\/test-.*\.sh\)$/\1/p' justfile | sort -u); do bash "$t" >/dev/null 2>&1 || echo "FAIL $t"; done`. This avoids the ugrep `-I` log issue. Expected: no output.
- [ ] **Step 8: Commit.** `feat: install the base Flatpaks on boot with flatpak preinstall`

### Task 3: Verify on hypr-test (192.168.70.14) before merge

No PR images are published (`build.yml` skips the push on `pull_request`), so the live check uses the admin directories, which preinstall and systemd both read. Use `ssh -o BatchMode=yes`. Every step here is a check against real output; record what you find in the ledger.

- [ ] **Step 1: Check the IDs against Flathub.** `for id in <nine>; do flatpak remote-info flathub "$id//stable" >/dev/null || echo "MISSING $id"; done`. Run it locally or on hypr-test. Expected: no output.
- [ ] **Step 2: Record the starting state.** `flatpak list --system --app --columns=application` and `flatpak --version` on hypr-test, to see which apps Ansible already installed (Review Focus 4).
- [ ] **Step 3: Show Dan the copy.** Present the plan, `sudo install -m 0644` of the list to `/etc/flatpak/preinstall.d/` and of the unit to `/etc/systemd/system/`, then `daemon-reload` and `systemctl start`, and wait for his OK. These are `/etc` edits with sudo.
- [ ] **Step 4: Run it.** `sudo systemctl start atomic-hyprland-flatpak-preinstall.service`, then check `systemctl status` and `journalctl -u` for the unit. Expected: exit 0; all nine installed (`flatpak list`). Note for each app Ansible installed earlier whether it was left alone, and whether the remote resolved without `CollectionID`. If it didn't, add `CollectionID=org.flathub.Stable` to every group, add it to Task 1's test, and ledger a ruling.
- [ ] **Step 5: Removal sticks.** `sudo flatpak uninstall -y org.gnome.Boxes`, then run the unit again. Expected: Boxes stays uninstalled.
- [ ] **Step 6: Offline.** Block Flathub (for example, `sudo nmcli networking off` from the serial console, or run with no route). Start the unit. Expected: it fails, `systemctl list-jobs` shows the restart pending, and nothing else is affected. Restore the network. Expected: the retry succeeds within `RestartSec`. If it gets stuck instead, fix the unit test-first and ledger it.
- [ ] **Step 7: Clean up.** Remove the two `/etc` copies, `daemon-reload`, and reinstall Boxes if Dan wants it back. Report the findings to Dan before pushing.

### Task 4: ansible-homelab-cfg (after the image PR merges and publishes)

**Files:**
- Modify: `inventories/lab/group_vars/atomic_desktops/flatpaks.yml`: keep Slack, Remmina, RustDesk, Zed, drawio; add a comment that the base apps come from the image's preinstall list.
- Modify: `inventories/lab/host_vars/alienware/flatpaks.yml`: drop `com.valvesoftware.Steam`, leaving `desktop_flatpaks_extra: []` or removing the file (and say which in the commit).

- [ ] **Step 1:** Branch `feat/flatpaks-from-image`, make the edits, run `ansible-lint` and the playbook syntax check. Expected: clean.
- [ ] **Step 2:** `ansible-playbook playbooks/fedora-hypr-desktop.yml --limit hypr-test --tags flatpaks --check`. Expected: no task wants to remove anything. The Flatpak task only ensures `present`, so dropping apps from the list uninstalls nothing.
- [ ] **Step 3:** Commit `chore(flatpaks): leave the base apps to the image's preinstall list`. Push and open the PR only when Dan says so.
