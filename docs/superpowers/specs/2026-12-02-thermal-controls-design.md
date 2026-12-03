# Thermal controls: power-profile switch, game auto-switch, temperature tools

## Intent

On the Alienware, RDR2 needed the firmware's `performance` platform profile (more fan, higher power limits). Today the only way to get it is `sudo tuned-adm profile throughput-performance`. Dan wants to switch modes from the bar, have games switch it on their own, and watch CPU and GPU temperatures. The usual setup is a game fullscreen on the TV and a terminal on the laptop panel that he glances at. The laptop panel's Waybar stays visible during play.

## Goals

- Switch saver, balanced and performance from Waybar with a click, without `sudo`.
- When a Steam game window opens, switch to performance. When the last one closes, restore the earlier mode.
- Show CPU temperature, GPU temperature and fan speeds on the bar and in a terminal.

## Non-goals

- All six `alienware_wmi` modes (`cool`, `quiet`, `custom` and the rest). tuned-ppd exposes three.
- Manual fan curves.
- An in-game overlay. Dan ruled this out because of anti-cheat risk.

## Anti-goals

- Anything that fights tuned over `/sys/firmware/acpi/platform_profile`.
- A bar that gets noisy on machines without the hardware. The Framework and the hypr-test VM must look the same as today, apart from the profile icon.

## Constraints and findings

- The image ships `tuned` and `tuned-ppd`.
- tuned-ppd owns `net.hadess.PowerProfiles` and `org.freedesktop.UPower.PowerProfiles` on the system bus. Its mapping in `/etc/tuned/ppd.conf` is power-saver=`powersave`, balanced=`balanced` (`balanced-battery` on battery), performance=`throughput-performance`.
- tuned sets the firmware platform profile. `throughput-performance` sets it to `performance`.
- polkit `net.hadess.PowerProfiles.switch-profile` is `implicit active: yes`, so the seat user can switch without a password. A user switching over SSH cannot.
- `powerprofilesctl` is not installed, because it ships with power-profiles-daemon. Use `busctl --system set-property net.hadess.PowerProfiles /net/hadess/PowerProfiles net.hadess.PowerProfiles ActiveProfile s <profile>`.
- `socat` and `jq` are already in the image. `btop` 1.4.7 is installed and `libnvidia-ml` is present, so btop's GPU panel should work. Verify this on the Alienware.
- `lm_sensors` 3.6.0 and `nvtop` 3.4.0 are in Fedora 44.
- Alienware hwmon: `coretemp` (CPU), `dell_smm` and `alienware_wmi` (fans), `nvme`, `pch_cometlake`. NVIDIA exposes no hwmon, so `custom/gpu` already uses `nvidia-smi`. It also skips the card while it is runtime-suspended.
- The bar is "quiet": glyph-only by default, with detail in tooltips (`tests/test-waybar.sh`). Per-user overrides go in `~/.config/waybar/local.jsonc`, and the first definition wins.

## Approaches considered

- **Fan mode A, picked.** Waybar's built-in `power-profiles-daemon` module over tuned-ppd. No new code and no `sudo`. Only three modes.
- **Fan mode B, dropped.** A custom module that writes `platform_profile` directly. It would fight tuned and need a sudo or polkit rule.
- **Auto-switch, picked.** A Hyprland event listener keyed on the `steam_app_*` window class, the same class the fullscreen rule in `rules.lua` matches.
- **Temperatures A, picked.** Terminal tools in the image: btop, which is present, plus `lm_sensors` for `sensors` and fans, plus `nvtop`.
- **Temperatures B, picked.** CPU and GPU temperatures on the bar.
- **Temperatures C, dropped.** A desktop app such as CoolerControl or psensor. Heavy, and Alienware fan control on Linux is limited.

## Design

1. **Profile module.** Add `"power-profiles-daemon"` to `modules-right` just before `battery`. It shows a glyph per profile, and the tooltip names the profile and the tuned profile behind it. Left-click cycles. Waybar hides the module when the D-Bus name is missing. Style `.performance` in `themed/waybar.css.tpl` so the icon stands out while performance is on.
2. **Game auto-switch.** Add `/usr/libexec/atomic-hyprland/game-profile` (bash), started by `hl.exec_cmd` in `autostart.lua`. It inherits Hyprland's environment and dies with the session.
   - It reads `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock` through `socat`.
   - It tracks the addresses of open windows whose class matches `^steam_app_\d+$` (`openwindow>>`, `closewindow>>`).
   - On the first game window: read `ActiveProfile`. If it isn't performance, remember it and set performance.
   - On the last close: restore the remembered profile, but only if the profile is still performance. If Dan changed it mid-game, his choice stands.
   - It logs each switch to the journal with `logger -t game-profile`.
3. **Temperatures on the bar.** Extend `waybar/gpu` (or rename it; builder's call):
   - The tooltip lists CPU package, GPU (when awake) and each fan's RPM.
   - The class comes from the hotter of CPU and GPU: `warm` at 70 °C or above, `critical` at 80 °C or above.
   - It still prints valid JSON when nothing is readable.
   - It emits the numbers in `alt` for hosts that want them as text (see "Bar display").
4. **Packages.** Add `lm_sensors` and `nvtop` to `build/packages.txt` with a one-line reason.
5. **Tests.**
   - `test-waybar.sh`: update the `modules-right` assertion and add fixture-driven tooltip and class cases (HWMON_ROOT and a fake `nvidia-smi`).
   - A host test for `game-profile`: feed it recorded socket2 lines and stub `busctl`, then assert the switch and restore sequence, including the case where Dan changes the mode mid-game.
   - `image-smoke.sh`: check `rpm -q lm_sensors nvtop`, that `sensors -v` runs, and that `game-profile` is executable and wired into `autostart.lua`.
6. **README.** Add a short note under "Steam and controllers" covering what the auto-switch does and how to stop it: delete the line in `local.lua` or set the mode by hand mid-game.

## Bar display (decided: option a)

The bar stays glyph-only by default. The icon carries CPU and GPU temperatures in its tooltip and changes colour with heat. The script also emits the numbers in `alt`. The Alienware's `~/.config/waybar/local.jsonc` defines `custom/gpu` with `"format": "{alt}"`, so the laptop panel shows ` 72°  65°` as text and other machines stay quiet. That per-host override lives in `local.jsonc` on the Alienware, not in the image. Dan rejected option b, text on every host.

## Left to the builder

- Glyph choices.
- Whether to rename `custom/gpu` to `custom/temps`. Renaming touches tests and `local.jsonc`.
- How `game-profile` reconnects if socket2 drops.
- Fixture format for the event-replay test.

## Known gaps

- If the session crashes mid-game, the profile stays on performance. The bar icon makes that visible.
- Games launched outside Steam (Lutris, Heroic) don't trigger the switch. Their window classes differ.
- On battery, the switch still goes to performance.

## Changes during planning

- The listener runs as the systemd user unit `atomic-hyprland-game-profile.service`, bound to `graphical-session.target` like waybar and swaybg, instead of `hl.exec_cmd` in `autostart.lua`. `autostart.lua` is session plumbing only, and `tests/test-waybar.sh` keeps daemons out of it. To turn it off, run `systemctl --user mask atomic-hyprland-game-profile.service`.
- Bar colours live in `files/etc/skel/.config/waybar/style.css` next to `#custom-gpu.critical`, not in `themed/waybar.css.tpl`.
