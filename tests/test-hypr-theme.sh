#!/usr/bin/bash
# Host-side: bash tests/test-hypr-theme.sh (from the repo root)
# Exercises the theme engine against the fixture share in tests/fixtures/hypr-theme.
set -uo pipefail

fail=0
check() {
    if "$@" >/dev/null 2>&1; then
        echo "ok    $*"
    else
        echo "FAIL  $*"
        fail=1
    fi
}

export PATH="$PWD/files/usr/bin:$PATH"
export HYPR_THEME_SHARE="$PWD/tests/fixtures/hypr-theme/share"
export HYPR_THEME_STATE="$(mktemp -d)"
export HYPR_THEME_NO_APPLY=1
# A throwaway HOME so a real ~/Pictures/Wallpapers never joins the rotation.
export HOME="$(mktemp -d)"
# hypr-theme honours XDG_DATA_HOME (GTK themes); never let a run write into the real one.
export XDG_DATA_HOME="$HOME/.local/share"
unset HYPRLAND_INSTANCE_SIGNATURE

# list exits 0 with no user themes directory (the usual case): ensure-theme
# runs it under pipefail, and a failure there reset the user's theme on every
# image update
check hypr-theme list
check bash -c 'hypr-theme list | grep -qx "fixture"'
check hypr-theme set fixture
# list marks the current theme, and only that one
check bash -c 'hypr-theme list | grep -qx "fixture \*"'
check test "$(hypr-theme list | grep -c " \*$")" = 1
# swap_in exchanges theme/ and next-theme/ in one rename when a theme is already there
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\necho \"\$*\" >> %s/mv.log\nexec /usr/bin/mv \"\$@\"\n" "$bin" > "$bin/mv"; chmod +x "$bin/mv"; PATH="$bin:$PATH" hypr-theme set fixture && grep -q -- "--exchange" "$bin/mv.log" && grep -qx "bg=#0a0a0a strip=39ff14 rgb=57,255,20 cur=breeze_cursors" "$HYPR_THEME_STATE/current/theme/sample.conf" && ! test -e "$HYPR_THEME_STATE/current/next-theme"'
# ...and falls back to remove-and-rename where the filesystem cannot exchange
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\ncase \"\$*\" in *--exchange*) exit 1;; esac\nexec /usr/bin/mv \"\$@\"\n" > "$bin/mv"; chmod +x "$bin/mv"; echo stale > "$HYPR_THEME_STATE/current/theme/stale"; PATH="$bin:$PATH" hypr-theme set fixture && ! test -e "$HYPR_THEME_STATE/current/theme/stale" && test -f "$HYPR_THEME_STATE/current/theme/sample.conf" && ! test -e "$HYPR_THEME_STATE/current/next-theme"'
check grep -qx 'bg=#0a0a0a strip=39ff14 rgb=57,255,20 cur=breeze_cursors' "$HYPR_THEME_STATE/current/theme/sample.conf"
check test "$(cat "$HYPR_THEME_STATE/current/theme.name")" = fixture
check test "$(hypr-theme current)" = fixture
check test "$(readlink "$HYPR_THEME_STATE/current/background")" = "$HYPR_THEME_SHARE/themes/fixture/backgrounds/00-a.png"
check grep -q 'hand-written' "$HYPR_THEME_STATE/current/theme/hand.theme"      # theme file beats template
check bash -c '! test -e "$HYPR_THEME_STATE/current/next-theme"'               # atomic swap left nothing behind
check bash -c 'hypr-theme bg next; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 01-b.png'
check bash -c 'hypr-theme bg next; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 00-a.png'   # wraps
check bash -c 'hypr-theme bg next; hypr-theme set fixture --keep-background; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 01-b.png'
check bash -c 'hypr-theme set fixture; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 00-a.png'   # plain set resets to the first
check bash -c 'hypr-theme bg set "$HYPR_THEME_SHARE/themes/fixture/backgrounds/01-b.png"; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 01-b.png'
# overlay precedence: user copy of the theme wins over the shipped one
check bash -c 'mkdir -p "$HYPR_THEME_STATE/themes/fixture" && printf "background = \"#111111\"\naccent = \"#39ff14\"\ncursor_theme = \"x\"\n" > "$HYPR_THEME_STATE/themes/fixture/colors.toml" && hypr-theme set fixture && grep -q "bg=#111111" "$HYPR_THEME_STATE/current/theme/sample.conf"'
# user template wins over the shipped template
check bash -c 'mkdir -p "$HYPR_THEME_STATE/themed" && echo "mine={{ accent }}" > "$HYPR_THEME_STATE/themed/sample.conf.tpl" && hypr-theme refresh && grep -qx "mine=#39ff14" "$HYPR_THEME_STATE/current/theme/sample.conf"'
# refresh is idempotent: checksum unchanged, no rewrite
check bash -c 'before=$(stat -c %Y "$HYPR_THEME_STATE/current/theme/sample.conf"); sleep 1; hypr-theme refresh; test "$(stat -c %Y "$HYPR_THEME_STATE/current/theme/sample.conf")" = "$before"'
# unresolved placeholder is an error naming theme, template and key, exit 2, current theme untouched
check bash -c 'echo "x={{ nope }}" > "$HYPR_THEME_STATE/themed/bad.tpl"; hypr-theme refresh 2>&1 | grep -q "theme fixture: bad.tpl: unresolved placeholder {{ nope }}"; rc=("${PIPESTATUS[@]}"); rm "$HYPR_THEME_STATE/themed/bad.tpl"; test "${rc[0]}" = 2 && test "${rc[1]}" = 0'
check grep -qx 'mine=#39ff14' "$HYPR_THEME_STATE/current/theme/sample.conf"
check bash -c '! test -e "$HYPR_THEME_STATE/current/next-theme"'
# bad names (Review Focus 1)
for bad in "../x" "a/b" "Fixture" "has space" ""; do
    check bash -c "! hypr-theme set '$bad' >/dev/null 2>&1"
done
check test "$(hypr-theme current)" = fixture
check bash -c 'hypr-theme set nonexistent 2>&1 | grep -q "unknown theme: nonexistent"'
check bash -c '! hypr-theme set nonexistent >/dev/null 2>&1'
check test "$(hypr-theme render "$HYPR_THEME_SHARE/themed/sample.conf.tpl" "$HYPR_THEME_SHARE/themes/fixture/colors.toml")" = 'bg=#0a0a0a strip=39ff14 rgb=57,255,20 cur=breeze_cursors'
# user themes with a name of their own appear in list and can be set
check bash -c 'mkdir -p "$HYPR_THEME_STATE/themes/mine/backgrounds"; cp "$HYPR_THEME_SHARE/themes/fixture/colors.toml" "$HYPR_THEME_STATE/themes/mine/"; hypr-theme list | grep -qx mine; hypr-theme set mine; test "$(hypr-theme current)" = mine; hypr-theme set fixture'
# no session (Review Focus 3): unset the signature, drop NO_APPLY, stub the apply commands to a logging PATH
check bash -c 'unset HYPR_THEME_NO_APPLY HYPRLAND_INSTANCE_SIGNATURE; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\necho called-%s >> %s\n" "$c" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme set fixture && ! test -e "$bin/log"'
# with a session the apply commands run
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\necho called-%s >> %s\n" "$c" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme set fixture && grep -q called-hyprctl "$bin/log" && grep -q called-systemctl "$bin/log" && grep -q called-gsettings "$bin/log" && grep -q called-flatpak "$bin/log"'
# hook dir runs on apply (signature set, stub PATH, no --no-apply) and gets the theme name
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\n" > "$bin/$c"; chmod +x "$bin/$c"; done; mkdir -p "$HYPR_THEME_STATE/hooks/theme-set.d"; printf "#!/bin/sh\necho \$1 > %s/hook.out\n" "$HYPR_THEME_STATE" > "$HYPR_THEME_STATE/hooks/theme-set.d/10-test"; chmod +x "$HYPR_THEME_STATE/hooks/theme-set.d/10-test"; PATH="$bin:$PATH" hypr-theme set fixture && test "$(cat "$HYPR_THEME_STATE/hook.out")" = fixture'
# hooks shipped in the image (share/hooks/theme-set.d) run too, before the user's
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\n" > "$bin/$c"; chmod +x "$bin/$c"; done; rm -f "$HYPR_THEME_STATE/shipped.out"; PATH="$bin:$PATH" hypr-theme set fixture && test "$(cat "$HYPR_THEME_STATE/shipped.out")" = "shipped fixture"'
# a user hook of the same name replaces the shipped one; a non-executable one just disables it
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\n" > "$bin/$c"; chmod +x "$bin/$c"; done; rm -f "$HYPR_THEME_STATE/shipped.out"; : > "$HYPR_THEME_STATE/hooks/theme-set.d/50-shipped"; PATH="$bin:$PATH" hypr-theme set fixture; rc=$?; rm "$HYPR_THEME_STATE/hooks/theme-set.d/50-shipped"; test $rc = 0 && ! test -e "$HYPR_THEME_STATE/shipped.out"'
# --no-apply wins over a live session
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\necho called >> %s\n" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme set fixture --no-apply && ! test -e "$bin/log"'
# GTK uses adw-gtk3-dark, which reads the theme's named colours (gtk.css); it is set
# once, with no nudge through another theme: open GTK apps don't reload gtk.css on a
# theme change anyway (measured 2026-11-27), they pick up a new theme when restarted
# Live GTK3 / Chromium: the colours live in a user theme under two names, and each apply
# switches gtk-theme to the other one; GTK reloads its theme (and the imported gtk.css) on a
# name change, never the user gtk.css (measured 2026-12-23).
gsbin="$(mktemp -d)"
for c in hyprctl systemctl flatpak pkill swaybg; do printf '#!/bin/sh\n' > "$gsbin/$c"; chmod +x "$gsbin/$c"; done
cat > "$gsbin/gsettings" <<GS
#!/bin/sh
# Remembers gtk-theme like dconf would; starts at the image default.
f="$gsbin/gtk-theme"
if [ "\$1" = get ] && [ "\$3" = gtk-theme ]; then
    if [ -f "\$f" ]; then echo "'\$(cat "\$f")'"; else echo "'adw-gtk3-dark'"; fi
elif [ "\$1" = set ] && [ "\$3" = gtk-theme ]; then
    echo "\$4" > "\$f"
fi
GS
chmod +x "$gsbin/gsettings"
gtkapply() { ( unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test PATH="$gsbin:$PATH"; hypr-theme apply >/dev/null 2>&1 ); cat "$gsbin/gtk-theme"; }
themes="$HOME/.local/share/themes"
mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
ln -sfn ../atomic-hyprland/current/theme/gtk.css "$HOME/.config/gtk-3.0/gtk.css"
ln -sfn ../atomic-hyprland/current/theme/gtk.css "$HOME/.config/gtk-4.0/gtk.css"
check test "$(gtkapply)" = AtomicHyprland-a
check test "$(gtkapply)" = AtomicHyprland-b
check test "$(gtkapply)" = AtomicHyprland-a
for n in a b; do
    check grep -qF '@import url("file:///usr/share/themes/adw-gtk3-dark/gtk-3.0/gtk.css");' "$themes/AtomicHyprland-$n/gtk-3.0/gtk.css"
    check grep -qF "@import url(\"file://$HYPR_THEME_STATE/current/theme/gtk.css\");" "$themes/AtomicHyprland-$n/gtk-3.0/gtk.css"
    check grep -qF '@import url("file:///usr/share/themes/adw-gtk3-dark/gtk-4.0/gtk.css");' "$themes/AtomicHyprland-$n/gtk-4.0/gtk.css"
    check grep -qF "@import url(\"file://$HYPR_THEME_STATE/current/theme/gtk.css\");" "$themes/AtomicHyprland-$n/gtk-4.0/gtk.css"
done
# the image's old gtk-3.0 link goes (its colours, loaded once, would beat the switched theme);
# gtk-4.0's stays for libadwaita, which ignores gtk-theme
check test ! -e "$HOME/.config/gtk-3.0/gtk.css" -a ! -L "$HOME/.config/gtk-3.0/gtk.css"
check test -L "$HOME/.config/gtk-4.0/gtk.css"
# a gtk-3.0/gtk.css of the user's own is never removed
echo '/* mine */' > "$HOME/.config/gtk-3.0/gtk.css"; gtkapply >/dev/null
check grep -q mine "$HOME/.config/gtk-3.0/gtk.css"
rm -f "$HOME/.config/gtk-3.0/gtk.css"
# apply: desktop settings only (gsettings, flatpak, hooks), no reload/restarts; needs a session
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in hyprctl systemctl gsettings flatpak pkill swaybg; do printf "#!/bin/sh\necho called-%s >> %s\n" "$c" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme apply && grep -q called-gsettings "$bin/log" && grep -q called-flatpak "$bin/log" && ! grep -q called-hyprctl "$bin/log" && ! grep -q called-systemctl "$bin/log"'
# apply needs only the session bus (it runs before the compositor too); without one it does nothing
check bash -c 'unset HYPR_THEME_NO_APPLY HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS; export XDG_RUNTIME_DIR=$(mktemp -d); bin=$(mktemp -d); for c in gsettings flatpak; do printf "#!/bin/sh\necho called >> %s\n" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme apply && ! test -e "$bin/log"'
check bash -c 'unset HYPR_THEME_NO_APPLY HYPRLAND_INSTANCE_SIGNATURE; export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent; bin=$(mktemp -d); for c in gsettings flatpak hyprctl systemctl; do printf "#!/bin/sh\necho called-%s >> %s\n" "$c" "$bin/log" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme apply && grep -q called-gsettings "$bin/log" && ! grep -qE "called-(hyprctl|systemctl)" "$bin/log"'
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in gsettings flatpak; do printf "#!/bin/sh\n" > "$bin/$c"; chmod +x "$bin/$c"; done; PATH="$bin:$PATH" hypr-theme apply && test "$(cat "$HYPR_THEME_STATE/hook.out")" = fixture'
# {{ home }} is provided by the engine: some apps (wofi) load CSS as a string, so imports must be absolute
check bash -c 'd=$(mktemp -d); printf "accent = \"#39ff14\"\n" > $d/c.toml; echo "@import \"{{ home }}/x.css\";" > $d/t.tpl; test "$(hypr-theme render $d/t.tpl $d/c.toml)" = "@import \"$HOME/x.css\";"'
# a colors.toml without a trailing newline keeps its last key
check bash -c 'd=$(mktemp -d); printf "background = \"#0a0a0a\"\naccent = \"#39ff14\"" > $d/c.toml; echo "a={{ accent }}" > $d/t.tpl; test "$(hypr-theme render $d/t.tpl $d/c.toml)" = "a=#39ff14"'
# the Flatpak override must expose the theme directory the gtk.css symlink points into
check bash -c 'unset HYPR_THEME_NO_APPLY; export HYPRLAND_INSTANCE_SIGNATURE=test; bin=$(mktemp -d); for c in gsettings; do printf "#!/bin/sh\n" > "$bin/$c"; chmod +x "$bin/$c"; done; printf "#!/bin/sh\necho \"\$@\" > %s/fp\n" "$bin" > "$bin/flatpak"; chmod +x "$bin/flatpak"; PATH="$bin:$PATH" hypr-theme apply && grep -q -- "--filesystem=xdg-config/atomic-hyprland/current/theme:ro" "$bin/fp"'
# OLED mode: true black backgrounds for whatever theme is set, black wallpaper first
# (start from the shipped fixture: drop the overlay and user template earlier tests added)
rm -rf "$HYPR_THEME_STATE/themes/fixture" "$HYPR_THEME_STATE/themed/sample.conf.tpl"
check bash -c 'hypr-theme set fixture && test "$(hypr-theme oled)" = off'
check hypr-theme oled on
check test "$(hypr-theme oled)" = on
check grep -qx 'bg=#000000 strip=39ff14 rgb=57,255,20 cur=breeze_cursors' "$HYPR_THEME_STATE/current/theme/sample.conf"
check test "$(readlink "$HYPR_THEME_STATE/current/background")" = "$HYPR_THEME_SHARE/backgrounds/oled-black.png"
check grep -q '^background = "#000000"' "$HYPR_THEME_STATE/current/theme/colors.toml"
# it sticks across theme changes
check bash -c 'hypr-theme set fixture && grep -q "^bg=#000000" "$HYPR_THEME_STATE/current/theme/sample.conf"'
# the theme's own wallpapers stay in the rotation after the black one
check bash -c 'hypr-theme bg next; test "$(basename "$(readlink "$HYPR_THEME_STATE/current/background")")" = 00-a.png'
# off: the theme's own background colour and first wallpaper again
check hypr-theme oled off
check test "$(hypr-theme oled)" = off
check grep -qx 'bg=#0a0a0a strip=39ff14 rgb=57,255,20 cur=breeze_cursors' "$HYPR_THEME_STATE/current/theme/sample.conf"
check test "$(readlink "$HYPR_THEME_STATE/current/background")" = "$HYPR_THEME_SHARE/themes/fixture/backgrounds/00-a.png"
# refresh notices the mode changed (it is part of the checksum)
check bash -c 'touch "$HYPR_THEME_STATE/oled"; hypr-theme refresh | grep -q refreshed; grep -q "^bg=#000000" "$HYPR_THEME_STATE/current/theme/sample.conf"; rc=$?; hypr-theme oled off >/dev/null; exit $rc'
check bash -c '! hypr-theme oled sideways >/dev/null 2>&1'
# usage errors
check bash -c '! hypr-theme >/dev/null 2>&1'
check bash -c '! hypr-theme bogus >/dev/null 2>&1'

exit "$fail"
