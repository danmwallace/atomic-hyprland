# The SDDM greeter follows the chosen theme (design, 2026-12-23)

## Why

The login screen shows monochrome-green on every machine, whatever theme its
user chose (Dan, 2026-12-23, on the Alienware and frmwrk, both tokyo-night).
`build/20-desktop.sh` renders `/usr/share/sddm/themes/atomic-hyprland/theme.conf`
once, at image build, from monochrome-green. `hypr-theme set` writes only
under the user's home, and the greeter runs before anyone logs in. Done when
the greeter shows the last chosen theme after a reboot.

## Approaches

1. **A root oneshot before SDDM, at boot (chosen by Dan).** It reads the user
   SDDM will preselect (`/var/lib/sddm/state.conf`, `[Last] User=`), takes
   that user's rendered greeter colours and plain background, checks them and
   writes them under `/var/lib`. No new permission, nothing a user can write
   outside their home, and the colours match the name on the greeter. The
   greeter changes at the next boot, not at log-out.
2. `hypr-theme set` starts the root copy at once through a narrow polkit rule.
   Follows at the next log-out, but adds a polkit rule, and with several users
   the last one to set a theme wins over the one the greeter preselects.

## Design

- **SDDM override:** SDDM 0.21 reads `<ConfigFile>.user` on top of
  `ConfigFile` (the UTF-16 `.user` literal is in `sddm-greeter-qt6`; confirm
  with the offscreen greeter). The image ships
  `/usr/share/sddm/themes/atomic-hyprland/theme.conf.user` as a symlink to
  `/var/lib/atomic-hyprland/greeter/theme.conf`. Missing target: today's
  monochrome-green `theme.conf` applies, so first boot and any failure look
  as they do now.
- **Template:** `themed/greeter.conf.tpl` renders the same colour keys as
  `theme.conf.tpl` into `current/theme/greeter.conf` for every user on every
  `set`/`refresh` (so OLED mode carries through). It has no `background` line:
  the root side sets that.
- **`/usr/libexec/atomic-hyprland/greeter-theme`** (bash, root):
  1. Read `User=` under `[Last]` from the SDDM state file. Stop if empty, not
     a local account (`getent passwd`), or UID < 1000.
  2. Read `~/.config/atomic-hyprland/current/theme/greeter.conf` and
     `.../theme/backgrounds/00-plain.png` **as that user** (`setpriv
     --reuid --regid --init-groups`), so a symlink in their home can't make
     root copy a file only root can read.
  3. Keep only the known keys (`background_color background_alt surface
     foreground foreground_dim accent critical`), each `#rrggbb`; all must be
     present. Keep the background only if it starts with the PNG signature
     and is under 32 MiB.
  4. Write `theme.conf` (validated keys plus `background=` the copied
     `background.png`, or `background=` empty for the plain colour) and the
     PNG into `/var/lib/atomic-hyprland/greeter/` (0755 dir, 0644 files), each
     through a temp file and `mv`.
  5. Any failure: log one line, leave the last good files, exit 0. The greeter
     is never held up.
  Paths (state file, output dir) are overridable by environment for tests.
- **Unit `atomic-hyprland-greeter-theme.service`:** oneshot,
  `Before=display-manager.service`, `After=local-fs.target`, a short
  `TimeoutStartSec`, `WantedBy=graphical.target`, enabled in
  `build/40-finalize.sh`.
- **Docs:** README "Apps that follow the theme" gains the greeter (at next
  boot, the preselected user's theme).

## Not in scope

- Updating at log-out (approach 2).
- A user's rotated or own wallpaper (`~/Pictures/Wallpapers`): the greeter
  takes the theme's plain background, as it does today.
- A non-default `XDG_CONFIG_HOME`: root reads the default path only.

## Builder's calls

- Font stays from `theme.conf` (not per user).
- Tests: a host test for `greeter-theme` (good input, each rejection, symlink
  to a root-only file, missing user), `hypr-theme` renders `greeter.conf`,
  image smoke for the symlink and unit, and the offscreen greeter on
  hypr-test showing the override.
