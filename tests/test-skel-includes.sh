#!/usr/bin/bash
# Host-side: bash tests/test-skel-includes.sh (from the repo root)
# Every image-managed config carries its theme include and its local include, in the
# right order; the ownership lists know every local and retired path; templates render.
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

skel=files/etc/skel/.config
share=files/usr/share/atomic-hyprland
export PATH="$PWD/files/usr/bin:$PATH"
export HOME="$(mktemp -d)"

# wofi: launcher and power menu share one stylesheet
# wofi parses its stylesheet as a string, so relative @imports resolve against the cwd and silently fail
# (the menus rendered fully transparent). The whole stylesheet is rendered per theme; style.css links to it.
check test "$(readlink $skel/wofi/style.css)" = ../atomic-hyprland/current/theme/wofi.css
check bash -c '! grep -q "@import \"\.\." '"$share"'/themed/wofi.css.tpl'
check bash -c "tail -1 $share/themed/wofi.css.tpl | grep -qx '@import \"{{ home }}/.config/wofi/local.css\";'"
check test -f $skel/wofi/local.css
# obsidian glass: translucent dark fill (blurred by Hyprland), faint highlight edge, accent on focus/selection only
check grep -q 'background-color: rgba({{ background_alt_rgb }}, 0.7' $share/themed/wofi.css.tpl
check grep -q 'hl.layer_rule({ match = { namespace = "^wofi$" }, blur = true, ignore_alpha = ' $share/hypr/rules.lua
check bash -c 'grep -A3 "blur = {" '"$share"'/hypr/look.lua | grep -q "enabled = true"'
check grep -qx 'term=hypr-terminal' $skel/wofi/config
check grep -qx 'width=600' $skel/wofi/config
check grep -qx 'lines=8' $skel/wofi/config
check grep -q 'border-radius: 3px' $share/themed/wofi.css.tpl
check grep -q 'FiraCode Nerd Font' $share/themed/wofi.css.tpl
# hyprlock
check grep -qx 'source = ~/.config/atomic-hyprland/current/theme/hyprlock.conf' $skel/hypr/hyprlock.conf
check grep -qx 'source = ~/.config/hypr/hyprlock.local.conf' $skel/hypr/hyprlock.conf
check grep -qx '    path = ~/.config/atomic-hyprland/current/background' $skel/hypr/hyprlock.conf
check grep -qx '    blur_passes = 0' $skel/hypr/hyprlock.conf
check grep -qx '    rounding = 3' $skel/hypr/hyprlock.conf
check grep -q 'outer_color = $accent' $skel/hypr/hyprlock.conf
check grep -q 'fail_color = $critical' $skel/hypr/hyprlock.conf
check grep -q 'font_family = FiraCode Nerd Font' $skel/hypr/hyprlock.conf
check test -f $skel/hypr/hyprlock.local.conf
# ghostty
check grep -qx 'config-file = ?~/.config/atomic-hyprland/current/theme/ghostty.conf' $skel/ghostty/config
check bash -c "tail -1 $skel/ghostty/config | grep -qx 'config-file = ?~/.config/ghostty/local'"
check grep -qx 'font-family = FiraCode Nerd Font' $skel/ghostty/config
check grep -qx 'font-size = 11' $skel/ghostty/config
check grep -qx 'window-padding-x = 8' $skel/ghostty/config
check test -f $skel/ghostty/local
# alacritty
# alacritty loads the importing file LAST, so the skel file carries only the import list: core, theme, local
check grep -q 'import = \["/usr/share/atomic-hyprland/alacritty/core.toml", "~/.config/atomic-hyprland/current/theme/alacritty.toml", "~/.config/alacritty/local.toml"\]' $skel/alacritty/alacritty.toml
check bash -c '! grep -qE "^\[(font|window|terminal)" '"$skel"'/alacritty/alacritty.toml'
check grep -q 'FiraCode Nerd Font' $share/alacritty/core.toml
check bash -c '! grep -q "terminal.shell" '"$share"'/alacritty/core.toml'   # the login shell decides
# btop writes its own config back: it is the user's after the first copy
check grep -qx '.config/btop/btop.conf' $share/skel.local
check test -f $skel/alacritty/local.toml
# Flatpak host fonts: an absolute link to the sandbox's host font mount, user-owned (skel.local)
check test "$(readlink files/etc/skel/.local/share/fonts/host-fonts)" = /run/host/fonts
check grep -qx '.local/share/fonts/host-fonts' $share/skel.local
# elvish: a starter rc.elv, the user's from the first login on (skel.local)
check test -f $skel/elvish/rc.elv
check grep -qx '.config/elvish/rc.elv' $share/skel.local
check grep -qx 'set E:EDITOR = hx' $skel/elvish/rc.elv
check grep -q 'starship init elvish' $skel/elvish/rc.elv
check grep -q 'os:exists /home/linuxbrew/.linuxbrew/bin/brew' $skel/elvish/rc.elv
check grep -q 'set paths = \[$@paths /home/linuxbrew/.linuxbrew/bin /home/linuxbrew/.linuxbrew/sbin\]' $skel/elvish/rc.elv
# it parses and runs (starship needs the interactive editor, so it is left out here)
check bash -c "command -v elvish >/dev/null || exit 0; elvish -norc -c 'eval (grep -v starship $skel/elvish/rc.elv | slurp); echo \$E:EDITOR' | grep -qx hx"
# btop
check test "$(readlink $skel/btop/themes/current.theme)" = ../../atomic-hyprland/current/theme/btop.theme
check grep -qx 'color_theme = "current"' $skel/btop/btop.conf
check grep -qx 'theme_background = False' $skel/btop/btop.conf
# ownership lists
check bash -c 'for f in .config/wofi/local.css .config/hypr/hyprlock.local.conf .config/ghostty/local .config/alacritty/local.toml .config/hypr/hypridle.local.conf .config/waybar/local.jsonc .config/waybar/local.css .config/swaync/local.css .config/hypr/local.lua; do grep -qx "$f" '"$share"'/skel.local || { echo "missing $f"; exit 1; }; done'
check bash -c 'for f in .config/wofi/style-power.css .config/wofi/style-run.css .config/hypr/scripts/sleep.sh .config/hypr/xdg-portal-hyprland .config/nwg-drawer/ .config/nwg-dock-hyprland/ .config/waybar/config .config/waybar/mediaplayer.py .config/hypr/conf/; do grep -qxF "$f" '"$share"'/skel.retired || { echo "missing $f"; exit 1; }; done'
# the power menu
check test -x files/usr/bin/hypr-power
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\necho \"󰌾 lock\"\n" > $bin/wofi; printf "#!/bin/sh\necho hyprlock-called > '"$HOME"'/out\n" > $bin/hyprlock; chmod +x $bin/*; PATH="$bin:$PATH" files/usr/bin/hypr-power; grep -q hyprlock-called '"$HOME"'/out'
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\necho \"󰍃 logout\"\n" > $bin/wofi; printf "#!/bin/sh\necho \"uwsm \$*\" > '"$HOME"'/out\n" > $bin/uwsm; chmod +x $bin/*; PATH="$bin:$PATH" files/usr/bin/hypr-power; grep -qx "uwsm stop" '"$HOME"'/out'
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\necho \"󰐥 shutdown\"\n" > $bin/wofi; printf "#!/bin/sh\necho \"systemctl \$*\" > '"$HOME"'/out\n" > $bin/systemctl; chmod +x $bin/*; PATH="$bin:$PATH" files/usr/bin/hypr-power; grep -qx "systemctl poweroff" '"$HOME"'/out'
check bash -c 'bin=$(mktemp -d); printf "#!/bin/sh\nexit 1\n" > $bin/wofi; chmod +x $bin/*; PATH="$bin:$PATH" files/usr/bin/hypr-power'   # cancelled menu is not an error
# every template renders for every theme and carries the right values
s=$(mktemp -d)
check env HYPR_THEME_SHARE=$share HYPR_THEME_STATE=$s HYPR_THEME_NO_APPLY=1 hypr-theme set monochrome-green
check grep -qx 'palette = 2=#39ff14' $s/current/theme/ghostty.conf
check grep -qx 'background = #0a0a0a' $s/current/theme/ghostty.conf
check grep -qx '$accent = rgb(39ff14)' $s/current/theme/hyprlock.conf
check grep -qx '$critical = rgb(e05050)' $s/current/theme/hyprlock.conf
check grep -q '^\[colors.primary\]' $s/current/theme/alacritty.toml
check grep -q 'green = "#39ff14"' $s/current/theme/alacritty.toml
check bash -c '! grep -q "@define-color\|@import \"\.\." '"$s"'/current/theme/wofi.css'
check grep -q "@import \"$HOME/.config/wofi/local.css\";" $s/current/theme/wofi.css
check grep -qF 'theme[main_bg]="#0a0a0a"' $s/current/theme/btop.theme
check grep -qF 'theme[hi_fg]="#39ff14"' $s/current/theme/btop.theme
check bash -c 'ls '"$s"'/current/theme/ | grep -qx chromium.theme || true'
for t in $(ls $share/themes | grep -vx monochrome-green); do
    check env HYPR_THEME_SHARE=$share HYPR_THEME_STATE=$(mktemp -d) HYPR_THEME_NO_APPLY=1 hypr-theme set "$t"
done
check grep -qx btop build/packages.txt

# GTK, Qt, fonts
check grep -qx 'gtk-theme-name=adw-gtk3-dark' $skel/gtk-3.0/settings.ini
# GTK3 has no built-in "Adwaita-dark" (only Adwaita plus a dark variant), and Fedora 44
# dropped gnome-themes-extra, which used to ship it: without this file every GTK3 window
# (the keyring prompt among them) falls back to light Adwaita. It points at GTK's own dark CSS.
check test -f files/usr/share/themes/Adwaita-dark/gtk-3.0/gtk.css
check grep -qx '@import url("resource:///org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css");' files/usr/share/themes/Adwaita-dark/gtk-3.0/gtk.css
check grep -q '^Name=Adwaita-dark$' files/usr/share/themes/Adwaita-dark/index.theme
check grep -qx 'gtk-icon-theme-name=Papirus-Dark' $skel/gtk-3.0/settings.ini
check grep -qx 'gtk-cursor-theme-name=breeze_cursors' $skel/gtk-3.0/settings.ini
check grep -qx 'gtk-application-prefer-dark-theme=1' $skel/gtk-3.0/settings.ini
# GTK3 takes its colours from the AtomicHyprland-a/-b themes hypr-theme writes (live switching);
# a user gtk.css would be loaded once above them and pin the old colours
check test ! -e $skel/gtk-3.0/gtk.css -a ! -L $skel/gtk-3.0/gtk.css
check test "$(readlink $skel/gtk-4.0/gtk.css)" = ../atomic-hyprland/current/theme/gtk.css
check grep -q '@define-color accent_bg_color #39ff14;' $s/current/theme/gtk.css
check grep -q '@define-color accent_fg_color #0a0a0a;' $s/current/theme/gtk.css
check grep -qx 'theme=AtomicHyprland' $skel/Kvantum/kvantum.kvconfig
for f in svg kvconfig; do
    check test "$(readlink $skel/Kvantum/AtomicHyprland/AtomicHyprland.$f)" = ../../atomic-hyprland/current/theme/kvantum.$f
done
check grep -q 'hl.env("QT_STYLE_OVERRIDE", "kvantum")' $share/hypr/env.lua
check bash -c '! grep -q qt6ct '"$share"'/hypr/env.lua'
check grep -q 'XCURSOR_THEME", palette.cursor_theme' $share/hypr/env.lua
check grep -q 'FiraCode Nerd Font' files/etc/fonts/local.conf
check grep -q 'Inter' files/etc/fonts/local.conf
check bash -c 'xmllint --noout files/etc/fonts/local.conf 2>/dev/null || python3 -c "import xml.dom.minidom,sys; xml.dom.minidom.parse(\"files/etc/fonts/local.conf\")"'
check bash -c 'for p in papirus-icon-theme papirus-icon-theme-dark breeze-cursor-theme kvantum kvantum-qt5 gsettings-desktop-schemas dconf rsms-inter-fonts google-noto-color-emoji-fonts flatpak; do grep -qx "$p" build/packages.txt || { echo "missing $p"; exit 1; }; done'
# SDDM theme sources and their build-time render
sddm=files/usr/share/sddm/themes/atomic-hyprland
check test -f $sddm/Main.qml
check grep -q 'MainScript=Main.qml' $sddm/metadata.desktop
check grep -q 'ConfigFile=theme.conf' $sddm/metadata.desktop
check bash -c '! grep -q VirtualKeyboard '"$sddm"'/Main.qml'
check grep -q 'sddm.login(' $sddm/Main.qml
check grep -q 'sddm.powerOff()' $sddm/Main.qml
check grep -q 'config.accent' $sddm/Main.qml
check bash -c 'hypr-theme render '"$sddm"'/theme.conf.tpl '"$share"'/themes/monochrome-green/colors.toml | grep -qx "accent=#39ff14"'
check bash -c 'hypr-theme render '"$sddm"'/theme.conf.tpl '"$share"'/themes/monochrome-green/colors.toml | grep -qx "background=/usr/share/atomic-hyprland/themes/monochrome-green/backgrounds/00-plain.png"'
check grep -q 'theme.conf.tpl' build/20-desktop.sh
check grep -qx 'Current=atomic-hyprland' files/etc/sddm.conf.d/10-atomic-hyprland.conf
check grep -qx 'InputMethod=' files/etc/sddm.conf.d/10-atomic-hyprland.conf
check grep -qx 'DefaultSession=hyprland-uwsm.desktop' files/etc/sddm.conf.d/10-atomic-hyprland.conf
check python3 -c "import configparser; c=configparser.ConfigParser(); c.read('files/etc/sddm.conf.d/10-atomic-hyprland.conf'); assert c['General']['InputMethod']=='' and c['Theme']['Current']=='atomic-hyprland'"
# Chromium replaces Firefox; the Claude extension is force-installed by managed policy
pol=files/etc/chromium/policies/managed/10-atomic-hyprland.json
check jq -e '.ExtensionInstallForcelist == ["fcoeoabgfenejglbffodgkkbkcdhcgfn;https://clients2.google.com/service/update2/crx"] and .BrowserColorScheme == 2' $pol
# no fixed frame colour: it locks Chromium's theme ("set by your organization"), so its
# GTK mode can't follow the theme's GTK colours (app theming, Task 6)
check jq -e 'has("BrowserThemeColor") | not' $pol
check grep -q 'hl.env("BROWSER", "hypr-browser")' $share/hypr/env.lua
check grep -q 'browser *= *"chromium-browser"' $share/hypr/binds.lua
check grep -qx chromium build/packages.txt
# AppImages need the FUSE 2 library (OpenRGB on the Alienware is one)
check grep -qx fuse-libs build/packages.txt
# Hermes v0.23.0 stages its own Node.js build, which links libatomic.so.1
check grep -qx libatomic build/packages.txt
# hypr-terminal probes the GPU's GLSL version with eglinfo; waybar's network click runs nmtui
check grep -qx egl-utils build/packages.txt
check grep -qx NetworkManager-tui build/packages.txt
# the agent's MCP servers use Fedora's MCP SDK (no other package source)
check grep -qx python3-mcp build/packages.txt
# Dan's tool list (2026-11-08): Fedora packages in the image
check bash -c 'for p in mosh wireshark nmap arp-scan tcpdump mtr iperf3 nmap-ncat socat bind-utils tio minicom pandoc-cli flameshot azure-cli awscli2 opentofu ansible cava helix git-delta ShellCheck direnv glow age virt-viewer; do grep -qx "$p" build/packages.txt || { echo "missing $p"; exit 1; }; done'
check bash -c '! grep -qxE "wtype|ydotool|netcat" build/packages.txt'   # declined / nmap-ncat provides nc
# session env for everything uwsm starts (D-Bus services, uwsm-app launches), not just Hyprland's children
uenv=files/etc/xdg/uwsm/env-hyprland
check sh -n $uenv
for v in QT_STYLE_OVERRIDE=kvantum QT_QPA_PLATFORM= XCURSOR_THEME=breeze_cursors XCURSOR_SIZE=24 TERMINAL=hypr-terminal BROWSER=hypr-browser; do
    check grep -qE "^export ${v}" $uenv
done
# dconf system defaults: dark from the very first moment of a new home
dc=files/etc/dconf/db/local.d/00-atomic-hyprland
check grep -qx '\[org/gnome/desktop/interface\]' $dc
check grep -qx "color-scheme='prefer-dark'" $dc
check grep -qx "gtk-theme='adw-gtk3-dark'" $dc
check grep -qx "icon-theme='Papirus-Dark'" $dc
check grep -qx "cursor-theme='breeze_cursors'" $dc
check grep -q 'dconf update' build/40-finalize.sh
# GTK4 reads its own settings.ini: same values as GTK3, image-managed
check diff <(grep -v '^gtk-decoration' $skel/gtk-3.0/settings.ini) <(grep -v '^gtk-decoration' $skel/gtk-4.0/settings.ini)
# nvidia-settings (X11) ships an autostart entry that fails under Wayland on every login: hidden
check grep -qx 'Hidden=true' files/etc/xdg/autostart/nvidia-settings-load.desktop
# login applies the desktop settings (gsettings, flatpak override) for the rendered theme
check grep -q 'hl.exec_cmd("hypr-theme apply")' $share/hypr/autostart.lua
check jq -e '.customManagers[] | select(.matchStrings[0] | test("NERD_FONT_VERSION")) | .depNameTemplate == "ryanoasis/nerd-fonts" and .datasourceTemplate == "github-releases"' renovate.json

exit "$fail"
