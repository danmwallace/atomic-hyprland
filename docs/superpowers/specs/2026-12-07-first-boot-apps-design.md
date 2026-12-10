# First-boot apps: base Flatpaks from the image

## Intent

Dan wants to share atomic-hyprland with friends (Charlie first) and wants setup to be "a little turnkey". Today the desktop apps come from Ansible (`desktop_flatpaks` in ansible-homelab-cfg), so someone without Dan's control repo boots into a desktop with only a browser. The base apps should arrive with the image itself. This is the first of three projects from the 2026-12-07 sharing sweep. The second moves the personal pieces (monitor rules, Ollama, the Claude status line offer, Tailscale enablement) out of the image. The third, a dotfiles and Claude config role, is tracked in the vault as a future follow-up.

## Goals

- A fresh install or `bootc switch` installs the base apps from Flathub at boot, without Ansible.
- An app a user uninstalls stays uninstalled.
- Works on any GPU: Flatpak pulls the matching GL extension (Mesa by default, `GL.nvidia-<ver>` on NVIDIA hosts).
- Dan's Ansible list shrinks to his own extras.

## Non-goals

- Nod. It isn't on Flathub. It ships as a roughly 4 GiB split bundle with no update repo, installs per user and needs `/dev/kvm`. It stays in Ansible.
- Per-user Flatpaks, and a progress UI for the first install.
- The setup script and the personal-settings move (the later projects).

## Anti-goals

- Apps baked into image layers. bootc copies `/var` only at install, so they would never update, and every image pull would grow by gigabytes.
- Blocking boot or login while apps download.
- Reinstalling something the user removed.

## Constraints and findings

- The image ships Flatpak 1.18.4 (Fedora 44), which has `flatpak preinstall` (since 1.16). It reads `.preinstall` files from `/usr/share/flatpak/preinstall.d/` (vendor) and `/etc/flatpak/preinstall.d/` (admin).
- From `flatpak-preinstall(1)`:
  - Plain `flatpak preinstall` synchronises: it installs and removes to match the vendor's set.
  - "Users can opt out of preinstalled flatpaks by simply uninstalling them, at which point they won't get automatically reinstalled again."
  - The OS is expected to run `flatpak preinstall -y` at startup. Fedora's package ships no unit for that, so the image must.
- The ublue base configures the system `flathub` remote (no collection ID).
- The browser is the `chromium` RPM, so it is not part of this list.

## Approaches

1. **Flatpak's built-in preinstall, picked.** A `.preinstall` file in the image plus a small boot unit that runs `flatpak preinstall`. It's upstream's mechanism, it keeps removed apps removed, and changes to the list roll out with image updates. The catch is the sync semantics: dropping an app from the list uninstalls it everywhere on the next boot.
2. **Our own first-boot unit, the fallback.** A list file plus `flatpak install` and a marker file. Full control, but we would own the "don't reinstall what was removed" logic.
3. **Per-user install at first login, dropped.** Visible progress, but every account downloads its own copy.

Dan picked 1.

## Design

1. **App list.** `files/usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall` has one `[Flatpak Preinstall <id>]` group per app with `Branch=stable`. The base set (Dan, 2026-12-07):
   - `org.libreoffice.LibreOffice`
   - `org.kde.okular`
   - `org.mozilla.thunderbird_esr`
   - `md.obsidian.Obsidian`
   - `com.bitwarden.desktop`
   - `com.spotify.Client`
   - `dev.vencord.Vesktop`
   - `org.gnome.Boxes`
   - `com.valvesoftware.Steam`
2. **Boot unit.** `atomic-hyprland-flatpak-preinstall.service` is a system oneshot:
   - `Wants=` and `After=network-online.target`
   - `ExecStart=/usr/bin/flatpak preinstall -y --noninteractive`
   - enabled in `build/40-finalize.sh`

   It runs every boot. Once in sync it's a quick check, and it doesn't block login.
3. **Ansible (ansible-homelab-cfg).**
   - `desktop_flatpaks` keeps Slack, Remmina, RustDesk, Zed and drawio.
   - The Alienware's `desktop_flatpaks_extra` drops Steam.
   - Nod is unchanged.
4. **Tests.**
   - Host test: the `.preinstall` file parses, every group name is a valid app ID, each has `Branch=stable`, and the unit has the lines above.
   - `image-smoke.sh`: the file is present and the unit is enabled. CI has no network for Flathub.
5. **README.** A short note: what installs on first boot, how to opt out (uninstall the app), and that removing an app from the list uninstalls it on every machine.

## Verify on hypr-test before merge (left to the builder)

- Whether the groups need `CollectionID` or a remote name when the `flathub` remote has no collection ID.
- What preinstall does with apps Ansible already installed on Dan's machines. Does it adopt them, ignore them, or later remove them?
- No network at boot: does the unit fail cleanly and catch up on a later boot? Add `Restart=on-failure` with a back-off if not.
- A fresh boot installs all nine; uninstall one, reboot, and it stays gone.

## Known gaps

- The first boot after install is slow and silent while several GB download. A notification can come later.
- AMD is unverified on real hardware. Charlie's machine may be the first test.

## Changes during implementation

- Checked live on hypr-test (2026-12-07, with a trimmed list because `/var` was nearly full):
  - The groups resolve from the `flathub` remote without `CollectionID`.
  - Apps Ansible already installed are "marked as already preinstalled" and skipped, not reinstalled.
  - An uninstalled app stays gone.
- Offline, `flatpak preinstall` logs "Failed to download optional summary index", prints "Nothing to do" and exits 0, so `Restart=on-failure` could never fire. Instead, `atomic-hyprland-flatpak-preinstall.timer` re-runs the service 15 minutes after boot and then hourly. When everything is in sync, a run skips without touching the network.
