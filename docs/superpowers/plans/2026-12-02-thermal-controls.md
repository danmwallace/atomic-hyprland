# Thermal Controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let Dan switch power profiles from Waybar, have Steam games switch to performance automatically, and see CPU and GPU temperatures plus fan speeds on the bar and in a terminal.

**Architecture:**
- Waybar's built-in `power-profiles-daemon` module talks to the tuned-ppd service already in the image.
- A bash listener, `game-profile`, reads Hyprland's event socket and flips the profile over D-Bus with `busctl`. It runs as a systemd user unit bound to `graphical-session.target`, like waybar and swaybg.
- The existing `waybar/gpu` script grows a multi-sensor tooltip, a heat class and an `alt` field. Hosts that want text on the bar point `format` at `{alt}` in their own config.

**Tech Stack:** bash, jq, socat, busctl (systemd), Waybar JSONC/CSS, Hyprland socket2 IPC, systemd user units, Fedora packages.

**Spec:** `docs/superpowers/specs/2026-12-02-thermal-controls-design.md`

## Global Constraints

**Scope and dependencies**
- New packages: `lm_sensors` and `nvtop` only. Both are Fedora 44 base repos; no new repo.
- Never write `/sys/firmware/acpi/platform_profile`. Profile changes go only through `net.hadess.PowerProfiles` (tuned-ppd).

**Profiles and D-Bus**
- Profile names: `power-saver`, `balanced`, `performance`.
- Read the profile: `busctl --system get-property net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile`. It prints `s "performance"`.
- Set the profile: `busctl --system set-property net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile s <profile>`.

**Game detection**
- Game window class regex: `^steam_app_[0-9]+$`. It is the same class as the `rules.lua` fullscreen rule.
- Hyprland socket2 lines: `openwindow>>ADDR,WORKSPACE,CLASS,TITLE` (the title may contain commas) and `closewindow>>ADDR`. The socket is `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock`.

**Temperatures**
- Heat class comes from the hotter of CPU and GPU: `critical` at 80 °C or above, `warm` at 70 °C or above, otherwise `normal`. `unknown` when nothing is readable.
- Hosts without the hardware must still get valid JSON from `waybar/gpu`, and no fan line in the tooltip.

**Conventions**
- The bar stays glyph-only in the shipped config. Text temperatures happen only through a host's `~/.config/waybar/local.jsonc`.
- Shell style: 4-space indent, `set -uo pipefail`, and a header comment explaining why.
- Git: Conventional Commits with a first line of 72 characters or fewer. Commit on `feat/thermal-controls`; don't push until Dan asks.

**Two changes from the spec, made by following repo patterns**
- The listener is a systemd user unit, not `hl.exec_cmd`. `autostart.lua` is "session plumbing only", and `tests/test-waybar.sh:139` enforces that daemons stay out of it.
- Bar styles live in `files/etc/skel/.config/waybar/style.css`, where `#custom-gpu.critical` already is, not in `themed/waybar.css.tpl`.

Task 4 updates the spec to match both.

## Review Focus

1. **A game with two `steam_app_N` windows** (launcher plus game): the profile is restored only when the last one closes. Test in Task 4.
2. **The profile is already `performance` before the game:** nothing is remembered and nothing is restored on close. Test in Task 4.
3. **Close events for non-game or unknown addresses** (most closes): ignored, with no D-Bus calls. Test in Task 4.
4. **tuned-ppd unreachable** (hypr-test VM, service stopped), where `busctl` exits 1: the listener keeps processing events and doesn't exit early. Test in Task 4.
5. **No fan sensors** (Framework), or **a fan at 0 rpm** (idle fans report 0): no fan line in the first case, `0 rpm` shown in the second. Test in Task 2.

---

### Task 1: Ship lm_sensors and nvtop

**Files:**
- Modify: `build/packages.txt`, appended next to `btop` (line 97)
- Test: `tests/image-smoke.sh`

**Interfaces:**
- Produces: `/usr/bin/sensors` and `/usr/bin/nvtop` in the image.

- [ ] **Step 1: Add smoke checks.** In `tests/image-smoke.sh`, near the other package checks, add:

```bash
# Temperature tools for the second-screen terminal: sensors (fans + all hwmon), nvtop (GPU)
check rpm -q lm_sensors nvtop
check sensors -v
```

- [ ] **Step 2: Add the packages.** In `build/packages.txt`, below `btop`, add a comment line (`# lm_sensors: sensors CLI incl. fan RPM; nvtop: GPU temp/load TUI`), then `lm_sensors` and `nvtop`, one per line.

- [ ] **Step 3: Verify.** Run `bash tests/test-build-pins.sh`. Expected: no FAIL lines, and exit 0. The image smoke checks run in CI (`just test-image`).

- [ ] **Step 4: Commit.** `git add build/packages.txt tests/image-smoke.sh && git commit -m "feat(image): add lm_sensors and nvtop for temperature monitoring"`

---

### Task 2: Multi-sensor temperature widget

**Files:**
- Modify: `files/usr/libexec/atomic-hyprland/waybar/gpu`
- Modify: `files/etc/skel/.config/waybar/style.css` (line 63, the warning selector list)
- Test: `tests/test-waybar.sh` (extend the block at lines 78–92)

**Interfaces:**
- Produces JSON with these keys:
  - `text`: still the single glyph `󰢮`.
  - `tooltip`: one line per reading, joined by `\n`, in this order:
    - `cpu N °C`
    - `gpu N °C`, or `gpu asleep` when the card is runtime-suspended
    - one `<label> N rpm` per fan. `<label>` is `fanK_label` if that file exists, otherwise `fanK`.
  - `class`: `normal`, `warm`, `critical` or `unknown`.
  - `percentage`: the hotter temperature.
  - `alt`: `󰻠 C°` for the CPU, plus `  󰢮 G°` when a GPU reading exists. Example: `󰻠 45°  󰢮 71°`.
- Existing environment overrides are unchanged: `GPU_PROC_ROOT`, `HWMON_ROOT`, `PCI_ROOT`.
- Fans are read from every hwmon whose `name` is `dell_smm` or `alienware_wmi`, using `fan*_input`.

- [ ] **Step 1: Write the failing tests.** Append these after line 92. They reuse `$bin`, `$fakeproc`, `$fakesys` and `$pci` from the existing block, and `$pci` must be `active` at this point.

```bash
# CPU and GPU both in the tooltip; class from the hotter one; alt carries both numbers
printf '#!/bin/sh\necho 71\n' > "$bin/nvidia-smi"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"cpu 45 °C\")) and (.tooltip | test(\"gpu 71 °C\")) and .class == \"warm\" and .percentage == 71 and (.alt | test(\"45°\")) and (.alt | test(\"71°\"))"'
# hot CPU, cool GPU: still critical
hot=$(mktemp -d); mkdir -p "$hot/hwmon0"; echo coretemp > "$hot/hwmon0/name"; echo 86000 > "$hot/hwmon0/temp1_input"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$hot"'" '"$libexec"'/waybar/gpu | jq -e ".class == \"critical\" and .percentage == 86"'
# fans: labelled and unlabelled, 0 rpm is a real reading
fans=$(mktemp -d); cp -r "$fakesys/hwmon0" "$fans/"; mkdir -p "$fans/hwmon1" "$fans/hwmon2"
echo dell_smm > "$fans/hwmon1/name"; echo 2400 > "$fans/hwmon1/fan1_input"; echo "Processor Fan" > "$fans/hwmon1/fan1_label"
echo alienware_wmi > "$fans/hwmon2/name"; echo 0 > "$fans/hwmon2/fan1_input"
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$fans"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"Processor Fan 2400 rpm\")) and (.tooltip | test(\"fan1 0 rpm\"))"'
# no fan hwmon (Framework): no rpm line at all
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"rpm\")) | not"'
# sleeping card: says so instead of hiding it
echo suspended > "$pci/0000:01:00.0/power/runtime_status"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"gpu asleep\")) and (.alt | test(\"71\") | not)"'
echo active > "$pci/0000:01:00.0/power/runtime_status"
# a warm style exists next to critical
check grep -q '#custom-gpu.warm' $skel/waybar/style.css
```

- [ ] **Step 2: Run the tests and check they fail.** Run `bash tests/test-waybar.sh | grep FAIL`. Expected: the new checks FAIL (no `warm` class, no fan lines, no `alt`). The existing checks still pass.

- [ ] **Step 3: Implement.**
  - Rework `waybar/gpu` so it reads the CPU from the existing `coretemp|k10temp|zenpower|cpu_thermal` loop **always**, not only as a fallback.
  - Read the GPU as before, keeping `nvidia_asleep` so a sleeping card is never woken. A suspended card adds the `gpu asleep` line.
  - Add the fan lines.
  - Compute the class and percentage from the maximum temperature.
  - Build the tooltip and `alt`. Emit the JSON with `jq -nc --arg …`, so labels containing spaces or quotes stay valid JSON.
  - Keep the "temperature unavailable" `unknown` output for when no temperature is readable.
  - Update the header comment.
  - In `style.css`, add `#custom-gpu.warm` to the line 63 selector list (the `@warning` colour).

- [ ] **Step 4: Run the tests and check they pass.** Run `bash tests/test-waybar.sh | grep -c FAIL`. Expected: `0`. Also run `bash tests/test-waybar.sh | grep 'waybar/gpu'` and confirm every line starts with `ok`.

- [ ] **Step 5: Commit.** `git add files/usr/libexec/atomic-hyprland/waybar/gpu files/etc/skel/.config/waybar/style.css tests/test-waybar.sh && git commit -m "feat(waybar): show CPU, GPU and fan readings in the temperature widget"`

---

### Task 3: Power-profile switch on the bar

**Files:**
- Modify: `files/usr/share/atomic-hyprland/waybar/config.jsonc` (`modules-right` and a new module block)
- Modify: `files/etc/skel/.config/waybar/style.css` (lines 50–51 padding list, line 63 warning list)
- Test: `tests/test-waybar.sh` (line 25 assertion, plus new checks)

**Interfaces:**
- Produces Waybar module `power-profiles-daemon`. Its CSS id is `#power-profiles-daemon`, and its classes are the profile names.

- [ ] **Step 1: Update and add the tests.**
  - On line 25, insert `\"power-profiles-daemon\",` between `\"custom/agent\"` and `\"battery\"` in the expected list.
  - Add:

```bash
# power profiles: tuned-ppd speaks the PPD D-Bus API; glyph-only, profile in the tooltip, click cycles (module default)
check bash -c 'jq -e ".\"power-profiles-daemon\" | .format == \"{icon}\" and .tooltip == true and (.\"tooltip-format\" | test(\"{profile}\")) and (.\"format-icons\" | has(\"performance\") and has(\"balanced\") and has(\"power-saver\"))" '"$cfg"
check grep -q '#power-profiles-daemon.performance' $skel/waybar/style.css
```

- [ ] **Step 2: Run the tests and check they fail.** Run `bash tests/test-waybar.sh | grep FAIL`. Expected: the line 25 assertion and the two new checks FAIL.

- [ ] **Step 3: Implement.**
  - Add `"power-profiles-daemon"` to `modules-right` before `"battery"`.
  - Add a module block with these settings:
    - `"format": "{icon}"`
    - `"tooltip": true`
    - `"tooltip-format": "Power profile: {profile}\nDriver: {driver}"`
    - `format-icons` for `default`, `performance`, `balanced` and `power-saver`, using Nerd Font glyphs (builder's choice)
  - In `style.css`, add `#power-profiles-daemon` to the padding selector list. Add `#power-profiles-daemon.performance` to the `@warning` list. Performance means loud fans and higher power draw, so it should stand out while it's on.

- [ ] **Step 4: Run the tests and check they pass.** Run `bash tests/test-waybar.sh | grep -c FAIL`. Expected: `0`.

- [ ] **Step 5: Commit.** `git add files/usr/share/atomic-hyprland/waybar/config.jsonc files/etc/skel/.config/waybar/style.css tests/test-waybar.sh && git commit -m "feat(waybar): add a power-profile switch backed by tuned-ppd"`

---

### Task 4: Game auto-switch listener

**Files:**
- Create: `files/usr/libexec/atomic-hyprland/game-profile`, mode 0755
- Create: `files/usr/lib/systemd/user/atomic-hyprland-game-profile.service`
- Modify: `build/40-finalize.sh:44`, adding the unit to the `systemctl --global enable` line
- Modify: `justfile` (`test-host`: add `bash tests/test-game-profile.sh`)
- Modify: `README.md` ("Steam and controllers" section)
- Modify: `docs/superpowers/specs/2026-12-02-thermal-controls-design.md`, recording both pattern changes from Global Constraints
- Create: `tests/test-game-profile.sh`
- Modify: `tests/image-smoke.sh`

**Interfaces:**
- `game-profile` takes no arguments. It connects with `socat -U - UNIX-CONNECT:<socket2>` and pipes the output into its event loop.
- `game-profile --stdin` reads event lines from stdin instead. Tests use this.
- Either way it exits 0 at end of input. In socket mode, systemd restarts it (`Restart=always`).
- Missing `HYPRLAND_INSTANCE_SIGNATURE` in socket mode: exit 1 with a message on stderr.
- Every switch and restore logs `game-profile: <from> -> <to>` via `logger -t game-profile`. Tests stub `logger`.

**Event loop:**

```
games = {} ; saved = ""
openwindow ADDR,WS,CLASS,...  : if CLASS matches ^steam_app_[0-9]+$:
                                  if games empty: cur = get_profile
                                                  if cur != "" and cur != performance: saved = cur; set_profile performance
                                  games += ADDR
closewindow ADDR              : if ADDR in games: games -= ADDR
                                  if games empty and saved != "":
                                     if get_profile == performance: set_profile saved
                                     saved = ""
other lines                   : ignore
```

- If `get_profile` or `set_profile` fails, the loop logs the failure and carries on. It never exits on a busctl error.
- `get_profile` strips `s "…"` down to the bare name.

- [ ] **Step 1: Write the failing tests** in `tests/test-game-profile.sh`. Use the `check` helper copied from `test-waybar.sh`. Write a `busctl` stub in a temp `bin`:
  - `get-property` prints `s "$(cat $state)"`.
  - `set-property … s X` writes `X` to `$state` and appends `set X` to `$log`.
  - If `$busfail` exists, the stub exits 1. Don't call it `$fail`, because the `check` helper already uses `fail`.

  A `logger` stub exits 0. A helper `run() { PATH="$bin:$PATH" files/usr/libexec/atomic-hyprland/game-profile --stdin; }` feeds the listener. Cases:

```bash
# 1 basic: balanced -> performance on open, back to balanced on close
echo balanced > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1174180,Red Dead Redemption 2\nclosewindow>>a1\n' | run
check grep -qx 'set performance' "$log"; check bash -c "tail -1 $log | grep -qx 'set balanced'"; check grep -qx balanced "$state"
# 2 launcher + game: restore only after the last window
echo balanced > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1,Launcher\nopenwindow>>a2,1,steam_app_1,Game, with comma\nclosewindow>>a1\n' | run
check grep -qx performance "$state"; check test "$(grep -c '^set' "$log")" -eq 1
# 3 already performance: no calls at all
echo performance > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1,G\nclosewindow>>a1\n' | run
check test ! -s "$log"
# 4 Dan changed it mid-game: his choice stands
echo balanced > "$state"; : > "$log"
( printf 'openwindow>>a1,1,steam_app_1,G\n'; sleep 0.5; echo power-saver > "$state"; printf 'closewindow>>a1\n' ) | run
check grep -qx power-saver "$state"; check test "$(grep -c '^set' "$log")" -eq 1
# 5 non-game windows and unknown closes: ignored
echo balanced > "$state"; : > "$log"
printf 'openwindow>>b1,1,Alacritty,term\nclosewindow>>b1\nclosewindow>>zz\nworkspace>>2\n' | run
check test ! -s "$log"
# 6 busctl failing (no tuned-ppd): keeps going, exits 0, then works once it is back
echo balanced > "$state"; : > "$log"; touch "$busfail"
check bash -c "printf 'openwindow>>a1,1,steam_app_1,G\nclosewindow>>a1\n' | PATH=$bin:\$PATH files/usr/libexec/atomic-hyprland/game-profile --stdin"
rm -f "$busfail"
printf 'openwindow>>a1,1,steam_app_1,G\n' | run; check grep -qx performance "$state"
# 7 socket mode without a Hyprland instance: clear failure
check bash -c '! env -u HYPRLAND_INSTANCE_SIGNATURE files/usr/libexec/atomic-hyprland/game-profile'
# 8 unit: bound to the session like waybar, restarts, runs the script
u=files/usr/lib/systemd/user/atomic-hyprland-game-profile.service
check grep -qx 'PartOf=graphical-session.target' $u; check grep -qx 'Requisite=graphical-session.target' $u
check grep -qx 'ExecStart=/usr/libexec/atomic-hyprland/game-profile' $u; check grep -qx 'Restart=always' $u
check grep -qx 'WantedBy=graphical-session.target' $u
check grep -q 'atomic-hyprland-game-profile.service' build/40-finalize.sh
check grep -qx '    bash tests/test-game-profile.sh' justfile
```

  End the file with `exit $fail`, as `test-waybar.sh` does.

- [ ] **Step 2: Run the tests and check they fail.** Run `bash tests/test-game-profile.sh | grep -c FAIL`. Expected: a non-zero count, because the script and unit don't exist yet.

- [ ] **Step 3: Implement the script.**
  - Follow the event loop above, using a bash associative array for `games`.
  - Socket mode builds the path from `XDG_RUNTIME_DIR` and `HYPRLAND_INSTANCE_SIGNATURE`.
  - The header comment explains why it exists: Proton games want the performance platform profile, the profile is restored on the last close, and a manual change wins.

- [ ] **Step 4: Implement the unit.** Model it on `swaybg.service`:
  - `Description=Switch to the performance power profile while a Steam game is open`
  - `PartOf=`, `After=` and `Requisite=graphical-session.target`
  - `ExecStart=/usr/libexec/atomic-hyprland/game-profile`
  - `Restart=always` and `RestartSec=2`
  - `WantedBy=graphical-session.target`
  - Then append the unit to the `systemctl --global enable` line at `build/40-finalize.sh:44`, and add the test to the justfile's `test-host`.

- [ ] **Step 5: Run the tests and check they pass.** Run `bash tests/test-game-profile.sh | grep -c FAIL`. Expected: `0`. Then run `just test-host`. Expected: exit 0.

- [ ] **Step 6: Add the image checks and docs.**
  - In `tests/image-smoke.sh`, add:
    - `check test -x /usr/libexec/atomic-hyprland/game-profile`
    - `check test -L /etc/systemd/user/graphical-session.target.wants/atomic-hyprland-game-profile.service`
  - In the README's "Steam and controllers" section, add one short paragraph:
    - what the listener does
    - that a manual change mid-game wins
    - how to turn it off: `systemctl --user mask atomic-hyprland-game-profile.service`
    - how to check it: `journalctl --user -t game-profile`
  - In the spec, record the systemd-unit and `style.css` changes in a short "Changes during planning" section.

- [ ] **Step 7: Commit.** `git add files/usr/libexec/atomic-hyprland/game-profile files/usr/lib/systemd/user/atomic-hyprland-game-profile.service build/40-finalize.sh justfile tests/test-game-profile.sh tests/image-smoke.sh README.md docs/superpowers/specs/2026-12-02-thermal-controls-design.md && git commit -m "feat: switch to the performance profile while a Steam game is open"`

---

### Task 5: Ship and verify on the Alienware (after Dan approves the push)

These steps aren't in the repo. Dan runs the `sudo` steps.

- [ ] **Step 1: Branch-level checks.** Run `just test-host`. Expected: exit 0. Then push and open the PR, but only when Dan says so. Watch CI's `just test-image`.
- [ ] **Step 2: After merge and the main publish build, upgrade.** Dan runs `sudo bootc upgrade` and `systemctl reboot` on the Alienware.
- [ ] **Step 3: Alienware text override.** Add a `custom/gpu` block to the Alienware's `~/.config/waybar/local.jsonc`. This is per host, outside Ansible and the image, so back up the file first. Copy the shipped `custom/gpu` block, because the first definition wins across includes and a partial block would drop `exec`. Then set `"format": "{alt}"`.
- [ ] **Step 4: Verify on the hardware.**
  - `systemctl --user is-active atomic-hyprland-game-profile` → `active`.
  - The bar shows the profile icon, and clicking it cycles the mode. `busctl … ActiveProfile` changes with each click.
  - The laptop panel shows `󰻠 NN°  󰢮 NN°`, and the tooltip lists the fans.
  - Start RDR2: `journalctl --user -t game-profile` shows `balanced -> performance`. Quit RDR2: it shows `performance -> balanced`.
  - `sensors` shows the `dell_smm` fans. `nvtop` shows the RTX 2070. In btop, the GPU box appears, toggled with `5`.
- [ ] **Step 5: Vault.** Add a progress note to the Atomic Hyprland project. Use the `add-task` skill if anything is left open.
