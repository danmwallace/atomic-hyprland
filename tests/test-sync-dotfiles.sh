#!/usr/bin/bash
# Runs INSIDE the built image (just test). Exercises the login-time scripts
# against a throwaway HOME and a throwaway copy of /usr/share/atomic-hyprland.
#
# Host variant (before an image exists):
#   SYNC_HOST=1 PATH="$PWD/files/usr/bin:$PATH" bash tests/test-sync-dotfiles.sh
# uses the scripts from files/ and the fixture share; the unit-file checks are
# skipped there and proven at the next image build.
set -euo pipefail

if [[ -n "${SYNC_HOST:-}" ]]; then
    export PATH="$PWD/files/usr/bin:$PATH"
    sync="$PWD/files/usr/libexec/atomic-hyprland/sync-dotfiles"
    ensure="$PWD/files/usr/libexec/atomic-hyprland/ensure-theme"
    src_share="$PWD/tests/fixtures/sync/share"
else
    sync=/usr/libexec/atomic-hyprland/sync-dotfiles
    ensure=/usr/libexec/atomic-hyprland/ensure-theme
    src_share=/usr/share/atomic-hyprland
fi
share="$(mktemp -d)"
export HOME="$(mktemp -d)"
# hypr-theme writes GTK themes under XDG_DATA_HOME; keep them in the throwaway HOME.
export XDG_DATA_HOME="$HOME/.local/share"
export ATOMIC_HYPRLAND_SHARE="${share}"
cp -a "${src_share}/." "${share}/"
# A managed executable to prove modes are preserved (the image's skel has none we rely on).
install -D -m 0755 /dev/stdin "${share}/skel/.config/test-exec.sh" <<< '#!/bin/sh'
echo '.config/test-exec.sh' >> "${share}/managed-files.txt"

fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
unit_expect() { if [[ -n "${SYNC_HOST:-}" ]]; then echo "skip  $1 (host run)"; else expect "$1" "$2"; fi; }

# 1. first run populates managed files and writes the stamp
"${sync}"
expect "hyprland.lua synced" 'test -f "$HOME/.config/hypr/hyprland.lua"'
expect "stamp recorded" 'cmp -s "$share/stamp" "$HOME/.config/atomic-hyprland/stamp"'
expect "local.lua not in managed list" '! grep -qx ".config/hypr/local.lua" "$share/managed-files.txt"'
expect "local.lua listed in skel.local" 'grep -qx ".config/hypr/local.lua" "$share/skel.local"'

# 2. same stamp: no-op, user edits survive
echo "# user edit" >> "$HOME/.config/hypr/hyprland.lua"
printf 'hl.monitor({ output = "Virtual-1" })\n' > "$HOME/.config/hypr/local.lua"
out="$("${sync}")"
expect "second run reports up to date" '[[ "$out" == *"up to date"* ]]'
expect "user edit kept when stamp unchanged" 'grep -q "# user edit" "$HOME/.config/hypr/hyprland.lua"'

# 3. new stamp: managed files refreshed, local.lua untouched
echo "newer-build" > "${share}/stamp"
"${sync}"
expect "managed file refreshed after stamp change" '! grep -q "# user edit" "$HOME/.config/hypr/hyprland.lua"'
expect "local.lua survives resync" 'grep -q "Virtual-1" "$HOME/.config/hypr/local.lua"'
expect "new stamp recorded" 'grep -qx newer-build "$HOME/.config/atomic-hyprland/stamp"'

# 4. mode preserved for executables
expect "managed executable stays executable" 'test -x "$HOME/.config/test-exec.sh"'

# 5. a home that predates the image (no local.lua, e.g. after bootc switch)
#    gets local.lua exactly once; it is never rewritten afterwards
export HOME="$(mktemp -d)"
"${sync}"
expect "local.lua created for a pre-existing home" 'test -f "$HOME/.config/hypr/local.lua"'
printf 'hl.env("SENTINEL", "1")\n' > "$HOME/.config/hypr/local.lua"
echo "newest-build" > "${share}/stamp"
"${sync}"
expect "existing local.lua untouched on resync" 'grep -q SENTINEL "$HOME/.config/hypr/local.lua"'

# 5b. a home still holding the pre-Lua .conf files: untouched, local.lua still created
export HOME="$(mktemp -d)"
mkdir -p "$HOME/.config/hypr"
echo "# old" > "$HOME/.config/hypr/hyprland.conf"
echo "# old" > "$HOME/.config/hypr/local.conf"
"${sync}"
expect "old hyprland.conf left in place" 'grep -q "^# old" "$HOME/.config/hypr/hyprland.conf"'
expect "old local.conf left in place" 'grep -q "^# old" "$HOME/.config/hypr/local.conf"'
expect "local.lua created beside the old files" 'test -f "$HOME/.config/hypr/local.lua"'

# 5c. symlinks in skel (mako config, gtk.css, btop theme) land as symlinks with the same relative target,
#     even though the target does not exist yet at sync time (the theme render comes later)
mkdir -p "${share}/skel/.config/mako"; ln -sfn ../atomic-hyprland/current/theme/mako.ini "${share}/skel/.config/mako/config"
echo '.config/mako/config' >> "${share}/managed-files.txt"
export HOME="$(mktemp -d)"; "${sync}"
expect "skel symlink synced as a symlink" 'test -L "$HOME/.config/mako/config"'
expect "symlink target kept relative" 'test "$(readlink "$HOME/.config/mako/config")" = ../atomic-hyprland/current/theme/mako.ini'
echo newer3 > "${share}/stamp"; "${sync}"
expect "symlink survives a resync" 'test -L "$HOME/.config/mako/config"'

# 6. units enabled for every user
unit_expect "dotfiles unit enabled globally" 'test -L /etc/systemd/user/default.target.wants/atomic-hyprland-dotfiles.service'

# 7. local files are created once and never rewritten
printf '.config/hypr/local.lua\n.config/waybar/local.jsonc\n.config/ghostty/local\n' > "${share}/skel.local"
mkdir -p "${share}/skel/.config/waybar" "${share}/skel/.config/ghostty"
echo '{}' > "${share}/skel/.config/waybar/local.jsonc"; : > "${share}/skel/.config/ghostty/local"
export HOME="$(mktemp -d)"; "${sync}"
expect "local.jsonc created" 'test "$(cat "$HOME/.config/waybar/local.jsonc")" = "{}"'
expect "empty ghostty local created" 'test -f "$HOME/.config/ghostty/local"'
echo '{"custom/x":{}}' > "$HOME/.config/waybar/local.jsonc"; echo newer2 > "${share}/stamp"; "${sync}"
expect "local.jsonc never rewritten" 'grep -q custom/x "$HOME/.config/waybar/local.jsonc"'
expect "local files not in managed list" '! grep -q "local.jsonc" "$share/managed-files.txt"'

# 8. retired paths are removed; user files beside them survive (Review Focus 4)
#    and the managed file that replaced the retired one (waybar/config.jsonc) is installed
printf '# written by earlier images\n.config/waybar/config\n.config/hypr/conf/\n.config/nwg-drawer/\n' > "${share}/skel.retired"
printf '{"layer": "top"}\n' > "${share}/skel/.config/waybar/config.jsonc"
grep -qx '.config/waybar/config.jsonc' "${share}/managed-files.txt" || echo '.config/waybar/config.jsonc' >> "${share}/managed-files.txt"
export HOME="$(mktemp -d)"; mkdir -p "$HOME/.config/waybar" "$HOME/.config/hypr/conf" "$HOME/.config/nwg-drawer"
echo old > "$HOME/.config/waybar/config"; echo old > "$HOME/.config/hypr/conf/look.lua"; echo old > "$HOME/.config/nwg-drawer/drawer.css"
echo mine > "$HOME/.config/waybar/local.jsonc"; mine="$(mktemp)"; cp "$HOME/.config/waybar/local.jsonc" "${mine}"
"${sync}"
expect "old waybar/config removed" '! test -e "$HOME/.config/waybar/config"'
expect "old conf dir removed" '! test -e "$HOME/.config/hypr/conf"'
expect "old nwg-drawer removed" '! test -e "$HOME/.config/nwg-drawer"'
expect "user local.jsonc untouched by retirement" 'cmp -s "${mine}" "$HOME/.config/waybar/local.jsonc"'
expect "managed config.jsonc installed beside the retired config" 'cmp -s "$share/skel/.config/waybar/config.jsonc" "$HOME/.config/waybar/config.jsonc"'
expect "a retired file entry never removes a directory" 'printf ".config/waybar\n" > "$share/skel.retired"; mkdir -p "$HOME/.config/waybar"; echo x > "$share/stamp"; "$sync"; test -d "$HOME/.config/waybar"'

# 8b. a retired directory that is a symlink: the link is removed, its target is untouched
export HOME="$(mktemp -d)"; real="$(mktemp -d)"; echo keep > "${real}/mine.lua"
mkdir -p "$HOME/.config/hypr"; ln -s "${real}" "$HOME/.config/hypr/conf"
printf '.config/hypr/conf/\n' > "${share}/skel.retired"; echo r1 > "${share}/stamp"; "${sync}"
expect "retired symlinked dir: link removed" '! test -L "$HOME/.config/hypr/conf"'
expect "retired symlinked dir: target untouched" 'test -f "${real}/mine.lua"'
# 8c. malformed retire entries are refused and nothing is removed
export HOME="$(mktemp -d)"; mkdir -p "$HOME/.config/keep"; echo x > "$HOME/.config/keep/f"
printf '/\n.config/\n.config/../.bashrc\n/etc/passwd\nnotdotconfig/x\n' > "${share}/skel.retired"; echo r2 > "${share}/stamp"
rc=0; out="$("${sync}" 2>&1)" || rc=$?
expect "malformed retire entries are rejected" '[[ "$out" == *"refusing retired path"* ]]'
expect "home untouched after rejected entries" 'test -f "$HOME/.config/keep/f" && test -d "$HOME/.config"'
printf '' > "${share}/skel.retired"
# 8d. a deleted local file comes back on the next login even when the stamp is unchanged
export HOME="$(mktemp -d)"; "${sync}"; rm "$HOME/.config/waybar/local.jsonc"; "${sync}"
expect "deleted local file recreated without a stamp change" 'test -f "$HOME/.config/waybar/local.jsonc"'

# 9. theme unit ordered before the compositor and enabled for every user
unit_expect "theme unit enabled for every uwsm session instance" 'test -L /etc/systemd/user/wayland-session-pre@.target.wants/atomic-hyprland-theme@.service'
unit_expect "theme unit runs after dotfiles" 'grep -q "^After=atomic-hyprland-dotfiles.service" /usr/lib/systemd/user/atomic-hyprland-theme@.service'
unit_expect "theme unit runs before the session instance" 'grep -q "^Before=wayland-session-pre@%i.target" /usr/lib/systemd/user/atomic-hyprland-theme@.service'

# 10. ensure-theme renders on first login and is a no-op afterwards
export HOME="$(mktemp -d)" HYPR_THEME_SHARE="${share}" HYPR_THEME_NO_APPLY=1
# This section tests ensure-theme's logic, not the image's templates: use one toy template only.
rm -rf "${share}/themed"; mkdir -p "${share}/themes/t/backgrounds" "${share}/themed"
printf 'background = "#000000"\n' > "${share}/themes/t/colors.toml"; : > "${share}/themes/t/backgrounds/a.png"
echo 'x={{ background }}' > "${share}/themed/x.tpl"
HYPR_THEME_DEFAULT=t "${ensure}"
expect "ensure-theme rendered the default theme" 'test -f "$HOME/.config/atomic-hyprland/current/theme/x"'
expect "ensure-theme recorded the stamp" 'cmp -s "$share/stamp" "$HOME/.config/atomic-hyprland/current/.stamp"'
out="$(HYPR_THEME_DEFAULT=t "${ensure}")"
expect "ensure-theme no-op on same stamp" '[[ "$out" == *"up to date"* ]]'
# a chosen theme that no longer exists falls back to the default instead of failing every login
echo gone > "$HOME/.config/atomic-hyprland/current/theme.name"; echo again > "${share}/stamp"
rc=0; out="$(HYPR_THEME_DEFAULT=t "${ensure}" 2>&1)" || rc=$?
expect "ensure-theme falls back when the chosen theme is gone" 'test $rc = 0 && [[ "$out" == *"falling back"* ]]'
expect "ensure-theme fallback records the default" 'test "$(cat "$HOME/.config/atomic-hyprland/current/theme.name")" = t'
# a chosen theme that still exists is kept (hypr-theme list marks it as current)
mkdir -p "${share}/themes/u/backgrounds"; printf 'background = "#111111"\n' > "${share}/themes/u/colors.toml"
echo u > "$HOME/.config/atomic-hyprland/current/theme.name"; echo again-u > "${share}/stamp"
out="$(HYPR_THEME_DEFAULT=t "${ensure}" 2>&1)"
expect "ensure-theme keeps a chosen non-default theme" 'test "$(cat "$HOME/.config/atomic-hyprland/current/theme.name")" = u && [[ "$out" != *"falling back"* ]]'
echo t > "$HOME/.config/atomic-hyprland/current/theme.name"
echo other > "${share}/stamp"; echo 'y={{ background }}' > "${share}/themed/y.tpl"
HYPR_THEME_DEFAULT=t "${ensure}"
expect "ensure-theme re-renders when the image stamp changes" 'test -f "$HOME/.config/atomic-hyprland/current/theme/y"'
expect "ensure-theme keeps the chosen theme name" 'test "$(cat "$HOME/.config/atomic-hyprland/current/theme.name")" = t'
# ...and pushes the desktop settings before the compositor starts (session bus only)
bin="$(mktemp -d)"; printf '#!/bin/sh\necho "$@" >> %s/gs.log\n' "$bin" > "$bin/gsettings"; chmod +x "$bin/gsettings"
echo again2 > "${share}/stamp"
( unset HYPR_THEME_NO_APPLY; export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent PATH="$bin:$PATH"; HYPR_THEME_DEFAULT=t "${ensure}" >/dev/null 2>&1 )
expect "ensure-theme applies gsettings before the session" 'grep -q "color-scheme prefer-dark" "$bin/gs.log"'

# 11. a user file at a path the image starts managing is moved aside, not overwritten
#     (to ~/.config/atomic-hyprland/backup/<stamp>/<path>); paths the image already
#     managed, and files identical to the image's, are never backed up.
bak() { echo "$HOME/.config/atomic-hyprland/backup/$(cat "$share/stamp")/$1"; }
echo "b1" > "${share}/stamp"
export HOME="$(mktemp -d)"                       # first sync ever: a home from before the image
mkdir -p "$HOME/.config/hypr"; echo "# mine" > "$HOME/.config/hypr/hyprland.lua"
install -D -m 0755 "${share}/skel/.config/test-exec.sh" "$HOME/.config/test-exec.sh"   # same as the image's
"${sync}" >/dev/null
expect "11a first sync backs up a differing user file" 'grep -qx "# mine" "$(bak .config/hypr/hyprland.lua)"'
expect "11a the image's file is installed in its place" 'cmp -s "$share/skel/.config/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua"'
expect "11b an identical file is not backed up" '! test -e "$(bak .config/test-exec.sh)"'
expect "11 the synced list is recorded" 'cmp -s "$share/managed-files.txt" "$HOME/.config/atomic-hyprland/managed-files.txt"'
# 11c. a new image: the user's edit to an already-managed file is replaced as before, no backup
echo "# edited" >> "$HOME/.config/hypr/hyprland.lua"; echo "b2" > "${share}/stamp"
"${sync}" >/dev/null
expect "11c an already-managed path is not backed up" '! test -e "$HOME/.config/atomic-hyprland/backup/b2"'
# 11d. a later image manages a new path where the user has a file, and one where they have a symlink
install -D -m 0644 /dev/stdin "${share}/skel/.config/newapp/config" <<< 'image=1'
install -D -m 0644 /dev/stdin "${share}/skel/.config/linkapp/config" <<< 'image=1'
printf '.config/newapp/config\n.config/linkapp/config\n' >> "${share}/managed-files.txt"
install -D -m 0600 /dev/stdin "$HOME/.config/newapp/config" <<< 'mine=1'
mkdir -p "$HOME/dotfiles" "$HOME/.config/linkapp"; echo 'mine=2' > "$HOME/dotfiles/linkapp.conf"
ln -s ../../dotfiles/linkapp.conf "$HOME/.config/linkapp/config"
echo "b3" > "${share}/stamp"
out="$("${sync}")"
expect "11d a newly managed path's user file is backed up" 'grep -qx "mine=1" "$(bak .config/newapp/config)"'
expect "11d the backup keeps its mode" 'test "$(stat -c %a "$(bak .config/newapp/config)")" = 600'
expect "11d the image's file replaces it" 'grep -qx "image=1" "$HOME/.config/newapp/config"'
expect "11d a user symlink is moved as a link, its target untouched" 'test -L "$(bak .config/linkapp/config)" && grep -qx "mine=2" "$HOME/dotfiles/linkapp.conf" && ! test -L "$HOME/.config/linkapp/config"'
expect "11d the sync says what it backed up" '[[ "$out" == *"backed up"*".config/newapp/config"* ]]'
# 11e. a home last synced by an image from before this change (stamp, no recorded list): no backups that once
export HOME="$(mktemp -d)"
mkdir -p "$HOME/.config/atomic-hyprland" "$HOME/.config/hypr"
echo "old-image" > "$HOME/.config/atomic-hyprland/stamp"; echo "# written by an older image" > "$HOME/.config/hypr/hyprland.lua"
echo "b4" > "${share}/stamp"
"${sync}" >/dev/null
expect "11e an upgrade from an older image backs nothing up" '! test -e "$HOME/.config/atomic-hyprland/backup"'
expect "11e ...and records the list for next time" 'test -f "$HOME/.config/atomic-hyprland/managed-files.txt"'

exit "$fail"
