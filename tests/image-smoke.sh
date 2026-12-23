#!/usr/bin/bash
# Runs INSIDE the built image: podman run --rm -v ./tests:/tests:ro,Z IMAGE bash /tests/image-smoke.sh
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

check rpm -q hyprland hyprlock hypridle xdg-desktop-portal-hyprland
check rpm -q sddm sddm-x11 waybar wofi alacritty swaybg cliphist
check rpm -q elvish starship lazygit fzf ripgrep fd-find bat git gh jq yq uv distrobox
check rpm -q cloud-init qemu-guest-agent
# Ansible become_user to an unprivileged user (hermes) needs setfacl on the target.
check rpm -q acl
check rpm -q libatomic
check bash -c '! rpm -q fish'
# The Hyprland config lives in this repo now; Ansible left the build with it.
check bash -c '! rpm -q ansible-core python3-libdnf5 hyprpaper nwg-drawer nwg-dock-hyprland qt6ct waypaper'
check rpm -q uwsm hyprland-uwsm file
check bash -c '! rpm -q librsvg2-tools'   # build-time only
for f in env input binds rules look monitors autostart; do check test -f /usr/share/atomic-hyprland/hypr/$f.lua; done
check bash -c '! grep -rq special_scale_factor /usr/share/atomic-hyprland /etc/skel'
check grep -q 'rounding = 3' /usr/share/atomic-hyprland/hypr/look.lua
check grep -q 'gaps_out = 8' /usr/share/atomic-hyprland/hypr/look.lua
# --verify-config accepts any window-rule effect name, so pin the Steam game rule's text
check grep -qF 'hl.window_rule({ match = { class = "^steam_app_\\d+$" }, fullscreen = true })' /usr/share/atomic-hyprland/hypr/rules.lua
check test -f /etc/skel/.config/hypr/hyprland.lua
check test -f /etc/skel/.config/hypr/local.lua
check bash -c '! test -e /etc/skel/.config/hypr/conf'
check bash -c '! test -e /etc/skel/.config/hypr/hyprland.conf'
check grep -q 'package.path = "/usr/share/atomic-hyprland/hypr/?.lua;"' /etc/skel/.config/hypr/hyprland.lua
check grep -q 'pcall(require, "local")' /etc/skel/.config/hypr/hyprland.lua
check test -f /usr/share/wayland-sessions/hyprland.desktop
# 17 shipped themes (tests/test-themes.sh pins the names); every one is checked below.
check test "$(ls /usr/share/atomic-hyprland/themes | wc -l)" = 17
for t in $(ls /usr/share/atomic-hyprland/themes); do
    check test -f /usr/share/atomic-hyprland/themes/$t/colors.toml
    check test -f /usr/share/atomic-hyprland/themes/$t/backgrounds/00-plain.png
    check bash -c "file /usr/share/atomic-hyprland/themes/$t/backgrounds/00-plain.png | grep -q '3840 x 2160'"
done
check test -x /usr/bin/hypr-theme
# Helix's themes and syntax highlighting ship as separate Fedora packages, and
# adw-gtk3 is the GTK3 theme that reads the theme's named colours (app theming).
check rpm -q helix-themes helix-parsers adw-gtk3-theme
check test -f /usr/lib64/helix/runtime/themes/base16_terminal.toml
check test -f /usr/lib64/helix/runtime/queries/rust/highlights.scm
check test -f /usr/share/themes/adw-gtk3-dark/gtk-3.0/gtk.css
# every theme's mapped Helix theme ships in the image (apps.toml, hook 40-helix)
for a in /usr/share/atomic-hyprland/themes/*/apps.toml; do
    n="$(sed -nE 's/^helix = "(.*)"$/\1/p' "$a")"
    check test -f "/usr/lib64/helix/runtime/themes/$n.toml"
done
check test -x /usr/share/atomic-hyprland/hooks/theme-set.d/40-helix
check test -x /usr/share/atomic-hyprland/hooks/theme-set.d/41-vesktop
check grep -qx 'theme = "atomic-hyprland"' /etc/skel/.config/helix/config.toml
# GTK3 dark: the shipped Adwaita-dark theme imports a stylesheet that must exist in libgtk-3
check test -f /usr/share/themes/Adwaita-dark/gtk-3.0/gtk.css
check python3 -c 'import gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk, Gio; Gio.resources_lookup_data("/org/gtk/libgtk/theme/Adwaita/gtk-contained-dark.css", 0)'
check test -f /usr/share/atomic-hyprland/backgrounds/oled-black.png   # hypr-theme oled on
# RGB lighting follows the theme's led colour where OpenRGB exists (Alienware)
check test -x /usr/share/atomic-hyprland/hooks/theme-set.d/50-openrgb
# The quiet bar, notifications, wallpaper and idle daemon as session units.
check rpm -q SwayNotificationCenter libnotify
# Syncthing ships its user unit; each user opts in, so it isn't enabled for everyone
check rpm -q syncthing
check test -f /usr/lib/systemd/user/syncthing.service
check bash -c '! test -e /etc/systemd/user/default.target.wants/syncthing.service'
check bash -c '! rpm -q mako'
for u in waybar swaync swaybg hypridle; do
    check test -f /usr/lib/systemd/user/$u.service
    check test -L /etc/systemd/user/graphical-session.target.wants/$u.service
done
check test -L /etc/systemd/user/graphical-session.target.wants/atomic-hyprland-battery.timer
# Steam games switch tuned-ppd to performance while open (tests/test-game-profile.sh covers the logic)
check test -x /usr/libexec/atomic-hyprland/game-profile
check test -L /etc/systemd/user/graphical-session.target.wants/atomic-hyprland-game-profile.service
# Base Flatpaks install at boot through flatpak preinstall (tests/test-first-boot-apps.sh pins the list)
check test -f /usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall
check test "$(systemctl is-enabled atomic-hyprland-flatpak-preinstall.service 2>/dev/null)" = static
check test "$(systemctl is-enabled atomic-hyprland-flatpak-preinstall.timer 2>/dev/null)" = enabled
check flatpak preinstall --help
check test -f /etc/skel/.config/waybar/config.jsonc
check bash -c '! test -e /etc/skel/.config/waybar/config'
check jq -e . /etc/skel/.config/waybar/config.jsonc
check grep -qx '@import url("../atomic-hyprland/current/theme/swaync.css");' /etc/skel/.config/swaync/style.css
# the image's swaync config replaces the package's and uses only keys its schema knows
check python3 -c 'import json; c = json.load(open("/etc/xdg/swaync/config.json")); s = json.load(open("/etc/xdg/swaync/configSchema.json")); bad = set(c) - set(s["properties"]); assert not bad, bad'
check jq -e '."timeout-critical" == 0' /etc/xdg/swaync/config.json
check test -x /usr/libexec/atomic-hyprland/waybar/gpu
check bash -c '/usr/libexec/atomic-hyprland/waybar/gpu | jq -e .text'
# Claude usage widget: hides with no cache, renders one, and the status line that feeds it is offered at login
check bash -c 'XDG_CACHE_HOME=$(mktemp -d) /usr/libexec/atomic-hyprland/waybar/claude | jq -e ".text == \"\""'
check bash -c 'c=$(mktemp -d); echo "{\"model\":{\"display_name\":\"Opus\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":10,\"resets_at\":4102444800}}}" | XDG_CACHE_HOME=$c /usr/libexec/atomic-hyprland/claude-statusline | grep -qx "Opus · 5h 10%" && XDG_CACHE_HOME=$c /usr/libexec/atomic-hyprland/waybar/claude | jq -e ".text == \"󰚩 10% · –\""'
check test -L /etc/systemd/user/default.target.wants/atomic-hyprland-claude-statusline.service
check grep -qx .config/waybar/local.jsonc /usr/share/atomic-hyprland/skel.local
check bash -c '! grep -q local.jsonc /usr/share/atomic-hyprland/managed-files.txt'
check grep -qx .config/waybar/config /usr/share/atomic-hyprland/skel.retired
# Launcher, power menu, lock screen, terminals, btop
check rpm -q btop
# Temperature tools for the second-screen terminal: sensors (fans + all hwmon), nvtop (GPU)
check rpm -q lm_sensors nvtop
check sensors -v
check test -x /usr/bin/hypr-power
check bash -c '! rpm -q wlogout'
check test "$(readlink /etc/skel/.config/wofi/style.css)" = ../atomic-hyprland/current/theme/wofi.css
check bash -c '! test -e /etc/skel/.config/wofi/style-power.css'
check test -f /etc/skel/.config/ghostty/config
check test -f /etc/skel/.config/alacritty/alacritty.toml
check test -L /etc/skel/.config/btop/themes/current.theme
check grep -q 'source = ~/.config/atomic-hyprland/current/theme/hyprlock.conf' /etc/skel/.config/hypr/hyprlock.conf
check bash -c '! grep -rq earth_from_space /etc/skel /usr/share/atomic-hyprland'
# GTK, Qt, Flatpak, icons, cursor, fonts
check rpm -q papirus-icon-theme papirus-icon-theme-dark breeze-cursor-theme kvantum kvantum-qt5 gsettings-desktop-schemas dconf rsms-inter-fonts google-noto-color-emoji-fonts flatpak
# FiraCode Nerd Font is the default monospace; JetBrainsMono stays installed to pick per user
check bash -c 'fc-match "FiraCode Nerd Font" | grep -q FiraCode'
check bash -c 'fc-match "JetBrainsMono Nerd Font" | grep -q JetBrainsMono'
check bash -c 'fc-match monospace | grep -q FiraCode'
check bash -c 'fc-list "FiraCode Nerd Font" style | grep -q Bold'
# Terminus, patched by Nerd Fonts, ships as "Terminess" (Terminus's licence reserves the name)
check bash -c 'fc-match "Terminess Nerd Font" | grep -q Terminess'
check bash -c '! fc-list | grep -q RobotoMono'
check test -d /usr/share/icons/Papirus-Dark
check test -d /usr/share/icons/breeze_cursors
check test -d /usr/share/Kvantum/KvGnomeDark
# Qt: the palette Kvantum theme, generated from KvGnomeDark at build and linked from skel
check grep -q '{{ accent }}' /usr/share/atomic-hyprland/themed/kvantum.svg.tpl
check bash -c '! grep -qi 15539e /usr/share/atomic-hyprland/themed/kvantum.svg.tpl /usr/share/atomic-hyprland/themed/kvantum.kvconfig.tpl'
check grep -qx 'highlight.color={{ accent }}' /usr/share/atomic-hyprland/themed/kvantum.kvconfig.tpl
check test "$(readlink /etc/skel/.config/Kvantum/AtomicHyprland/AtomicHyprland.svg)" = ../../atomic-hyprland/current/theme/kvantum.svg
check test "$(readlink /etc/skel/.config/Kvantum/AtomicHyprland/AtomicHyprland.kvconfig)" = ../../atomic-hyprland/current/theme/kvantum.kvconfig
check grep -qx 'theme=AtomicHyprland' /etc/skel/.config/Kvantum/kvantum.kvconfig
check bash -c 'hypr-theme render /usr/share/atomic-hyprland/themed/kvantum.kvconfig.tpl /usr/share/atomic-hyprland/themes/monochrome-green/colors.toml | grep -qx "highlight.color=#39ff14"'
check test "$(readlink /etc/skel/.config/gtk-4.0/gtk.css)" = ../atomic-hyprland/current/theme/gtk.css
check grep -q 'QT_STYLE_OVERRIDE", "kvantum"' /usr/share/atomic-hyprland/hypr/env.lua
check bash -c '! grep -q qt6ct /usr/share/atomic-hyprland/hypr/env.lua'
check grep -q FiraCode /etc/fonts/local.conf
check bash -c 'gsettings list-schemas | grep -qx org.gnome.desktop.interface'
# SDDM greeter: our theme, coloured from the default palette at build, no virtual keyboard
check test -f /usr/share/sddm/themes/atomic-hyprland/Main.qml
check test -f /usr/share/sddm/themes/atomic-hyprland/metadata.desktop
check test -f /usr/share/sddm/themes/atomic-hyprland/theme.conf
check grep -qx 'background=/usr/share/atomic-hyprland/themes/monochrome-green/backgrounds/00-plain.png' /usr/share/sddm/themes/atomic-hyprland/theme.conf
check grep -qx 'accent=#39ff14' /usr/share/sddm/themes/atomic-hyprland/theme.conf
check bash -c '! grep -q "{{" /usr/share/sddm/themes/atomic-hyprland/theme.conf'
check grep -qx 'Current=atomic-hyprland' /etc/sddm.conf.d/10-atomic-hyprland.conf
check grep -qx 'InputMethod=' /etc/sddm.conf.d/10-atomic-hyprland.conf
check grep -qx 'DefaultSession=hyprland-uwsm.desktop' /etc/sddm.conf.d/10-atomic-hyprland.conf
check bash -c '! grep -rq abstractdark /etc/sddm.conf.d /usr/share/atomic-hyprland'
check bash -c '! grep -q VirtualKeyboard /usr/share/sddm/themes/atomic-hyprland/Main.qml'
check bash -c '! test -e /etc/sddm.conf.d/10-theme.conf'
# ...and recoloured at boot from the last user's theme (greeter-theme writes the .user target)
check test "$(readlink /usr/share/sddm/themes/atomic-hyprland/theme.conf.user)" = /var/lib/atomic-hyprland/greeter/theme.conf
check test -x /usr/libexec/atomic-hyprland/greeter-theme
check systemctl is-enabled atomic-hyprland-greeter-theme.service
check test -f /usr/share/atomic-hyprland/themed/greeter.conf.tpl
check bash -c '! test -e /var/lib/atomic-hyprland/greeter'
check test -f /usr/share/wayland-sessions/hyprland-uwsm.desktop
# Chromium with the Claude extension (managed policy); Firefox is a Flatpak concern of the control repo
check rpm -q chromium
check test -x /usr/bin/chromium-browser
check jq -e '.ExtensionInstallForcelist | length == 1' /etc/chromium/policies/managed/10-atomic-hyprland.json
check test -f /usr/lib/systemd/user/atomic-hyprland-theme@.service
check test -L /etc/systemd/user/wayland-session-pre@.target.wants/atomic-hyprland-theme@.service
check bash -c '! test -e /usr/lib/systemd/user/atomic-hyprland-theme.service'
# skel files the image manages (swaync style, gtk.css, btop theme); the user's local.css is not one
check grep -qx .config/swaync/style.css /usr/share/atomic-hyprland/managed-files.txt
check bash -c '! grep -qx .config/swaync/local.css /usr/share/atomic-hyprland/managed-files.txt'
check grep -qx .config/gtk-4.0/gtk.css /usr/share/atomic-hyprland/managed-files.txt
check grep -qx .config/btop/themes/current.theme /usr/share/atomic-hyprland/managed-files.txt
# Hyprland's own parser on the skel tree plus a rendered theme, without --config so
# its file selection picks hyprland.lua.
# verify_hypr [binds-line] [look-line] [theme]: copies the skel tree, renders the
# theme into the throwaway HOME (skipped with HV_NO_THEME=1 to exercise the
# built-in fallback palette), optionally adds a line as an extra module, wraps
# hl.config with a probe (tests/hypr-probe-pre.lua) that records every dotted
# config key and checks each with hl.get_config at the end
# (tests/hypr-probe-post.lua), because --verify-config alone ignores unknown keys.
verify_hypr() {
    export HOME=/tmp/hv XDG_RUNTIME_DIR=/tmp/hv/run
    rm -rf /tmp/hv; mkdir -p "$HOME/.config" "$XDG_RUNTIME_DIR"
    cp -a /etc/skel/.config/. "$HOME/.config/"   # the whole skel, as a first login gets it
    if [ -z "${HV_NO_THEME:-}" ]; then
        HYPR_THEME_SHARE=/usr/share/atomic-hyprland HYPR_THEME_STATE="$HOME/.config/atomic-hyprland" \
            HYPR_THEME_NO_APPLY=1 hypr-theme set "${3:-monochrome-green}" >/dev/null
    fi
    cp /tests/hypr-probe-pre.lua "$HOME/.config/hypr/probe_pre.lua"
    cp /tests/hypr-probe-post.lua "$HOME/.config/hypr/probe_post.lua"
    sed -i '1i require("probe_pre")' "$HOME/.config/hypr/hyprland.lua"
    [ -n "${1:-}" ] && { echo "$1" > "$HOME/.config/hypr/extra_binds.lua"; echo 'require("extra_binds")' >> "$HOME/.config/hypr/hyprland.lua"; }
    [ -n "${2:-}" ] && { echo "$2" > "$HOME/.config/hypr/extra_look.lua"; echo 'require("extra_look")' >> "$HOME/.config/hypr/hyprland.lua"; }
    echo 'require("probe_post")' >> "$HOME/.config/hypr/hyprland.lua"
    # Run as an unprivileged user, like a real session. Hyprland 0.57 in
    # verify mode has no instance directory and binds its event socket at
    # /.socket2.sock; as root that bind succeeds and it segfaults (exit 139)
    # before printing a verdict, as a user the bind is refused and it carries
    # on. VERIFY_EXIT makes a crash show up as a crash, not a missing string.
    chown -R nobody:nobody "$HOME"; chmod 700 "$XDG_RUNTIME_DIR"
    setpriv --reuid=nobody --regid=nobody --clear-groups Hyprland --verify-config 2>&1 \
        | sed 's/\x1b\[[0-9;]*m//g'
    echo "VERIFY_EXIT=${PIPESTATUS[0]}"
}
# expect_out <label> <present|absent> <regex>  (matches against $out)
expect_out() {
    local hit=1; grep -Eq "$3" <<< "$out" && hit=0
    if { [ "$2" = present ] && [ $hit = 0 ]; } || { [ "$2" = absent ] && [ $hit = 1 ]; }; then
        echo "ok    $1"
    else
        echo "FAIL  $1"; fail=1
    fi
}
for t in $(ls /usr/share/atomic-hyprland/themes); do
    out="$(verify_hypr '' '' "$t")"
    expect_out "hyprland verify-config exits 0 for $t" present '^VERIFY_EXIT=0$'
    expect_out "hyprland reports config ok for $t" present 'config ok'
    expect_out "no Lua or config errors for $t" absent 'attempt to|stack traceback|Config error'
    expect_out "no unresolved placeholder for $t" absent '\{\{'
done
out="$(verify_hypr)"
# The render that verify_hypr just did must have produced every app's theme file.
check grep -q "@define-color accent #39ff14;" /tmp/hv/.config/atomic-hyprland/current/theme/waybar.css
check grep -q -- "--noti-border-color: #39ff14;" /tmp/hv/.config/atomic-hyprland/current/theme/swaync.css
check test -L /tmp/hv/.config/atomic-hyprland/current/background
for f in wofi.css hyprlock.conf ghostty.conf alacritty.toml btop.theme hyprland.lua gtk.css; do
    check test -s /tmp/hv/.config/atomic-hyprland/current/theme/$f
done
# 0.56 printed "Using lua config"; 0.57 prints "Regular config at <path>/hyprland.lua".
expect_out "hyprland picked the Lua config" present 'Using lua config|Regular config at .*/hyprland\.lua'
expect_out "every hl.config key is known to this Hyprland" present 'PROBE config keys ok'
expect_out "no unknown config keys in the shipped config" absent 'PROBE unknown config key'
# The theme file is missing (fresh home before ensure-theme ran): the built-in fallback palette must carry the config.
out="$(HV_NO_THEME=1 verify_hypr)"
expect_out "hyprland verifies with the built-in fallback palette" present '^VERIFY_EXIT=0$'
expect_out "fallback palette reports config ok" present 'config ok'
# Test of the test: an unknown key must be caught, since --verify-config alone accepts it.
out="$(verify_hypr '' 'hl.config({ general = { bogus_key_for_probe = 1 } })')"
expect_out "an unknown hl.config key is detected by the probe" present 'PROBE unknown config key: general.bogus_key_for_probe'
# Error isolation: a broken module must be reported by name while the entry file still loads.
out="$(verify_hypr 'hl.bind("SUPER + Z", hl.dsp.nonexistent())')"
expect_out "broken module is reported by name" present 'extra_binds.lua'
expect_out "broken module does not fail hyprland.lua" absent 'hyprland.lua:'
# The agent's Hyprland dispatchers are valid Lua that Hyprland accepts as binds.
exprs="$(python3 -I -c 'import sys; sys.path.insert(0, "/usr/lib/atomic-hyprland/python")
from atomic_agent.servers.hyprland import dispatch_expr
for t, a in (("focus_window", {"address": "0xabc"}), ("move_window_to_workspace", {"address": "0xabc", "workspace": 3}),
             ("resize_window", {"address": "0xabc", "width": 800, "height": 600}), ("close_window", {"address": "0xabc"}),
             ("switch_workspace", {"workspace": "special:magic"}), ("launch", {"command": "true"}), ("reload_config", {})):
    print(dispatch_expr(t, **a))')"
n=0; binds=""
while IFS= read -r e; do n=$((n + 1)); binds+="hl.bind(\"SUPER + CTRL + ALT + F$n\", $e)"$'\n'; done <<< "$exprs"
out="$(verify_hypr "$binds")"
expect_out "agent dispatchers ($n) are accepted by Hyprland" absent 'attempt to|stack traceback|Config error|extra_binds.lua'
check rpm -q hyprland-guiutils
# Extra terminals: Ghostty from the scottames/ghostty COPR; tuios is not
# packaged for Fedora, so it is upstream's release binary under /usr/bin.
check rpm -q ghostty
check bash -c 'ghostty +version | grep -qi "^ghostty "'
# hypr-terminal picks Ghostty or Alacritty from the GLSL version eglinfo reports
check test -x /usr/bin/hypr-terminal
check test -x /usr/bin/eglinfo
check test -x /usr/bin/nmtui
# Agentic desktop: Fedora's MCP SDK for the desktop servers
check python3 -c 'from mcp.server.fastmcp import FastMCP'
check test -L /etc/systemd/user/default.target.wants/hypr-mcp-sync.path
check test -L /etc/systemd/user/default.target.wants/hypr-mcp-sync.service
check bash -c 'hypr-mcp list >/dev/null'
check python3 /tests/mcp-smoke.py --text-only approvals prompt
check python3 /tests/mcp-smoke.py hyprland list_windows list_workspaces list_monitors active_window list_binds focus_window move_window_to_workspace resize_window close_window switch_workspace launch reload_config
check python3 /tests/mcp-smoke.py screen capture
check python3 /tests/mcp-smoke.py notify notify
check python3 /tests/mcp-smoke.py system journal unit_status failed_units bootc_status list_units list_unit_files unit_file list_timers inspect package restart_unit start_unit stop_unit bootc_upgrade bootc_rollback write_etc_file
check test -x /usr/libexec/atomic-hyprland/agent-root
check test -x /usr/libexec/atomic-hyprland/md-reader
# login unlocks the keyring: without the PAM module (sddm's "-auth" lines skip it
# silently) apps make a separate keyring that asks for its password every launch
check test -f /usr/lib64/security/pam_gnome_keyring.so
# no polkitd in the test container (pkaction needs it): check the installed action file
check grep -q '<action id="org.atomic-hyprland.agent.root">' /usr/share/polkit-1/actions/org.atomic-hyprland.agent.policy
check grep -qx https://github.com/danmwallace/atomic-hyprland /usr/share/atomic-hyprland/image-source
check bash -c 'hypr-agent sessions >/dev/null'
check test -x /usr/bin/tuios
check bash -c 'tuios --version 2>&1 | grep -Eq "[0-9]+\.[0-9]+\.[0-9]+"'
check test -f /usr/share/licenses/tuios/LICENSE
check bash -c '! grep -q "custom/updates" /usr/share/atomic-hyprland/waybar/config.jsonc'
check grep -qx 'Hidden=true' /etc/xdg/autostart/nvidia-settings-load.desktop
check grep -qx 'ConditionPathIsReadWrite=/boot' /usr/lib/systemd/user/grub-boot-success.service.d/10-atomic-hyprland.conf
# Steam Input udev rules (Fedora's steam-devices): the Steam Flatpak reads DualSense,
# Switch Pro and Steam Controllers through hidraw and cannot ship these rules itself.
check rpm -q steam-devices
check grep -q 'ATTRS{idProduct}=="0ce6", MODE="0660", TAG+="uaccess"' /usr/lib/udev/rules.d/60-steam-input.rules
check udevadm verify /usr/lib/udev/rules.d/60-steam-input.rules
check rpm -q fuse-libs
# Dan's tool list
check rpm -q mosh wireshark nmap arp-scan tcpdump mtr iperf3 nmap-ncat socat bind-utils tio minicom pandoc-cli flameshot azure-cli awscli2 opentofu ansible cava helix git-delta ShellCheck direnv glow age virt-viewer tailscale orca-ide restic btrfs-progs
check bash -c 'nc --version 2>&1 | grep -qi ncat'
check bash -c 'hx --version | grep -q helix'
check test -x /usr/bin/spotify_player
check bash -c 'spotify_player --version | grep -Eq "[0-9]+\.[0-9]+\.[0-9]+"'
# PowerShell from the pinned tarball, through the wrapper that turns telemetry off
check test -x /usr/lib/powershell/pwsh
check grep -q 'POWERSHELL_TELEMETRY_OPTOUT=1' /usr/bin/pwsh
# pwsh aborts at startup if it cannot create ~/.cache. In a plain `podman run`
# HOME is /root -> /var/roothome, which only systemd-tmpfiles creates at boot.
check bash -c 'HOME=$(mktemp -d) pwsh -NoLogo -NoProfile -Command "\$PSVersionTable.PSVersion.ToString()" | grep -Eq "^[0-9]+\.[0-9]+\.[0-9]+"'
# restic >= 0.17: the restic_backup restore uses --exclude-xattr security.selinux
check bash -c 'restic version | grep -Eq "^restic 0\.(1[7-9]|[2-9][0-9])\.|^restic [1-9]"'
check test -L /etc/systemd/system/multi-user.target.wants/tailscaled.service
check bash -c '! dnf5 repolist --enabled 2>/dev/null | grep -qi tailscale'
# Orca lives in /usr (bootc ships nothing under /opt, which is a link into /var)
check test -x /usr/lib/Orca/orca-ide
check test "$(readlink /usr/bin/orca-ide)" = /usr/lib/Orca/resources/bin/orca-ide
check bash -c 'grep -qx "Exec=/usr/lib/Orca/orca-ide %U" /usr/share/applications/orca-ide.desktop'
check bash -c 'test "$(stat -c %a /usr/lib/Orca/chrome-sandbox)" = 4755'
check bash -c 'test -L /opt && ! test -e /var/opt/Orca'
check bash -c 'ldconfig -p | grep -q "libfuse.so.2 "'
check test -f /etc/xdg/uwsm/env-hyprland
check test -f /etc/dconf/db/local
check grep -aq prefer-dark /etc/dconf/db/local   # compiled by dconf update at build
check test -f /etc/skel/.config/gtk-4.0/settings.ini
check jq -e . /usr/share/atomic-hyprland/waybar/config.jsonc
check test -f /usr/share/atomic-hyprland/alacritty/core.toml
check test -L /etc/systemd/system/display-manager.service
check test "$(readlink -f /etc/systemd/system/default.target)" = /usr/lib/systemd/system/graphical.target
check grep -q '^/usr/bin/elvish$' /etc/shells
# Phase 3: trust policy. Our scope demands a cosign signature; the base's
# catch-all "" docker scope must survive, it is what lets the Ollama image pull.
policy=/etc/containers/policy.json
scope='.transports.docker["ghcr.io/danmwallace/atomic-hyprland"]'
check jq -e "${scope} | length == 1" "$policy"
check jq -e "${scope}[0].type == \"sigstoreSigned\"" "$policy"
check jq -e "${scope}[0].keyPaths | type == \"array\" and length >= 1" "$policy"
check jq -e "${scope}[0].signedIdentity.type == \"matchRepository\"" "$policy"
check jq -e '.transports.docker[""][0].type == "insecureAcceptAnything"' "$policy"
for key in $(jq -r "${scope}[0].keyPaths[]? // empty" "$policy"); do
    check test -f "$key"
    check test "$(stat -c %a "$key")" = 644
    check openssl pkey -pubin -in "$key" -noout
done
# The key in the image must be the key in the repo; just test passes the sha.
check test "$(sha256sum /etc/pki/containers/atomic-hyprland.pub 2>/dev/null | cut -d' ' -f1)" = "${PUBKEY_SHA256:?set by just test}"
reg=/etc/containers/registries.d/atomic-hyprland.yaml
check test -f "$reg"
check bash -c "yq -e '.docker[\"ghcr.io/danmwallace/atomic-hyprland\"][\"use-sigstore-attachments\"] == true' $reg"
check bash -c "test \"\$(yq '.docker | keys | length' $reg)\" = 1"
# Only the COPRs this build enables (new-style file names); the ublue base ships
# its own _copr_ublue-os-akmods.repo enabled and that is left as-is.
check bash -c '! grep -ls "^enabled=1" /etc/yum.repos.d/_copr:copr.fedorainfracloud.org:*.repo'
check test -s /usr/share/atomic-hyprland/stamp
check test -f /usr/share/atomic-hyprland/skel/.config/hypr/hyprland.lua
check test -f /usr/share/atomic-hyprland/skel.local
check test -f /usr/share/atomic-hyprland/skel.retired
check bash -c '! grep -qx .config/hypr/local.lua /usr/share/atomic-hyprland/managed-files.txt'
check bash -c '! test -e /var/roothome/.ansible'
check bash -c 'test -z "$(ls -A /var/cache 2>/dev/null)"'

# Phase 2: AI service Quadlets, Claude Code, GUI apps as Flatpaks
check test -f /usr/share/containers/systemd/ai.network
check test -f /usr/share/containers/systemd/ollama.container
# LiteLLM was dropped 2026-11-07 (OpenRouter covers the hosted-model use); nothing may bring it back.
check test ! -e /usr/share/containers/systemd/litellm.container
out="$(/usr/lib/systemd/system-generators/podman-system-generator --dryrun 2>&1)"
expect_out "quadlet generator renders ollama.service" present 'ollama.service'
expect_out "quadlet generator renders no litellm.service" absent 'litellm.service'
expect_out "quadlet generator renders ai-network.service" present 'ai-network.service'
expect_out "quadlet generator reports no errors" absent '[Ee]rror'
# Ollama is off by default (2026-12-22): no [Install] in its Quadlet and the
# pull unit not enabled, so other people's installs don't pull or run it. The
# desktop play turns it on with an ollama.container.d drop-in.
check bash -c '! grep -q "^\[Install\]" /usr/share/containers/systemd/ollama.container'
check test ! -e /etc/systemd/system/multi-user.target.wants/ai-images-pull.service
check test ! -e /etc/systemd/system/multi-user.target.wants/ollama.service
# When it is on, starting Ollama pulls its image first, with a oneshot that
# avoids podman's 5-minute in-systemd pull cap.
check test -f /usr/lib/systemd/system/ai-images-pull.service
check grep -q 'Wants=.*ai-images-pull.service' /usr/share/containers/systemd/ollama.container
check grep -q 'TimeoutStartSec=0' /usr/lib/systemd/system/ai-images-pull.service
# Later boots must not touch the registry (offline boot must not fail the unit).
check bash -c 'grep -c "podman image exists" /usr/lib/systemd/system/ai-images-pull.service | grep -qx 1'
check bash -c '! grep -q litellm /usr/lib/systemd/system/ai-images-pull.service'
# The Ollama tag is pinned once, in the Quadlet; the pull unit reads it from there.
check bash -c '! grep -q "ollama/ollama:" /usr/lib/systemd/system/ai-images-pull.service'
check grep -q 'ollama.container' /usr/lib/systemd/system/ai-images-pull.service
check grep -q 'After=.*ai-images-pull.service' /usr/share/containers/systemd/ollama.container
# podman does not create a missing bind-mount source; tmpfiles makes /var/lib/ollama at boot.
check grep -qE '^d /var/lib/ollama ' /usr/lib/tmpfiles.d/atomic-hyprland.conf
# F44 -> F45: restore tuned_log_t on /var/log/tuned so tuned-ppd can start.
check grep -qx 'Z /var/log/tuned - - - - -' /usr/lib/tmpfiles.d/atomic-hyprland.conf
# The expected version is the Containerfile's ARG, passed in by `just test-image`, so a version
# bump (Renovate's or by hand) needs no test edit.
check test "$(claude --version | cut -d' ' -f1)" = "${CLAUDE_CODE_VERSION:?set by just test}"
check bash -c '! rpm -q firefox'
check bash -c '! rpm -q libreoffice-core'
check bash -c '! rpm -q thunderbird'

# Phase 3: stage-only updates. One updater (bootc), staged, never auto-rebooted.
check test "$(systemctl is-enabled bootc-fetch-apply-updates.timer 2>/dev/null)" = enabled
check test "$(systemctl is-enabled rpm-ostreed-automatic.timer 2>/dev/null)" = disabled
dropin=/usr/lib/systemd/system/bootc-fetch-apply-updates.service.d/stage-only.conf
check test -f "$dropin"
check test "$(stat -c %a "$dropin" 2>/dev/null)" = 644
# The drop-in must reset ExecStart and set the stage-only command.
check grep -qx 'ExecStart=' "$dropin"
check grep -qx 'ExecStart=/usr/bin/bootc upgrade --quiet' "$dropin"
check bash -c '! grep -E "^ExecStart=" '"$dropin"' | grep -q -- --apply'
# systemctl cat lists the drop-in only if the directory name matches the unit.
check bash -c 'systemctl cat bootc-fetch-apply-updates.service | grep -q stage-only.conf'

# Phase 4: NVIDIA layer (present on every machine; inert without the hardware)
check rpm -q kmod-nvidia nvidia-driver nvidia-driver-cuda nvidia-container-toolkit egl-wayland libva-nvidia-driver ublue-os-nvidia-addons
check test "$(rpm -q --qf '%{VERSION}' kmod-nvidia)" = "$(rpm -q --qf '%{VERSION}' nvidia-driver)"
kver="$(rpm -q --qf '%{evr}.%{arch}' kernel-core)"
check test "$(ls /usr/lib/modules | wc -l)" = 1
check bash -c "find /usr/lib/modules/${kver} -name 'nvidia.ko*' | grep -q ."
# The kmod package installs under the image's own kernel directory.
check bash -c "rpm -ql kmod-nvidia | grep -q \"/${kver}/\""
check bash -c '! rpm -qa | grep -E "nvidia.*\.i686"'
check bash -c "lsinitrd /usr/lib/modules/${kver}/initramfs.img | grep -q 'nvidia.ko'"
check bash -c 'nvidia-ctk --version | grep -qi "version"'
check test "$(systemctl is-enabled nvidia-cdi-refresh.path 2>/dev/null)" = enabled
check test "$(systemctl is-enabled nvidia-persistenced.service 2>/dev/null)" = enabled
check bash -c '! dnf5 repolist --enabled 2>/dev/null | grep -qi nvidia'
# ublue's installer disables fedora-cisco-openh264; 25-nvidia.sh puts it back
# as the base shipped it, and base-main ships it enabled.
check bash -c 'dnf5 repolist --enabled 2>/dev/null | grep -q "^fedora-cisco-openh264 "'
check bash -c '! ls /usr/share/vulkan/icd.d/nouveau_icd.*.json 2>/dev/null | grep -q .'

kargs=/usr/lib/bootc/kargs.d/00-nvidia.toml
check test -f "$kargs"
check python3 -c "import tomllib,sys; k=tomllib.load(open('$kargs','rb'))['kargs']; sys.exit(0 if k==['rd.driver.blacklist=nouveau','modprobe.blacklist=nouveau','nvidia-drm.modeset=1'] else 1)"
# Both units the installer enables fail without the hardware; a condition makes
# them skip cleanly, since this one image also boots on GPU-less machines.
for u in nvidia-persistenced nvidia-cdi-refresh; do
    d="/usr/lib/systemd/system/${u}.service.d/10-require-gpu.conf"
    check test -f "$d"
    check grep -qx 'ConditionPathExists=/proc/driver/nvidia/version' "$d"
    check bash -c "systemctl cat ${u}.service | grep -q 10-require-gpu.conf"
done
# GPU for Ollama is switched on per host by the playbook, never in the image.
check bash -c '! grep -rq "AddDevice" /usr/share/containers/systemd/'

# VM root growth: the tool, the helper and the enabled unit.
check command -v growpart
check test -x /usr/libexec/atomic-hyprland/growfs
check bash -c '[ "$(systemctl is-enabled atomic-hyprland-growfs.service)" = enabled ]'

exit "$fail"
