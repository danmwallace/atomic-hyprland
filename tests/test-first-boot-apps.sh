#!/usr/bin/bash
# Host-side: bash tests/test-first-boot-apps.sh (from the repo root)
# First-boot apps: the image lists its base Flatpaks for `flatpak preinstall`, and a boot
# unit runs it. The exact set is pinned: Nod and Dan's own apps stay in Ansible.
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

list=files/usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall
want="com.bitwarden.desktop
com.spotify.Client
com.valvesoftware.Steam
dev.vencord.Vesktop
md.obsidian.Obsidian
org.gnome.Boxes
org.kde.okular
org.libreoffice.LibreOffice
org.mozilla.thunderbird_esr"
groups() { sed -n 's/^\[Flatpak Preinstall \(.*\)\]$/\1/p' "$list" 2>/dev/null; }
export list; export -f groups

check test -f "$list"
# Exact set: nothing missing, nothing extra, no duplicates
check test "$(groups | sort)" = "$want"
check test "$(grep -cx 'Branch=stable' "$list")" -eq "$(groups | wc -l)"
check test "$(groups | wc -l)" -eq 9
check bash -c "! grep -qx 'IsRuntime=true' $list"
for id in io.n8n.Nod com.slack.Slack org.remmina.Remmina com.rustdesk.RustDesk dev.zed.Zed com.jgraph.drawio.desktop; do
    check bash -c "! groups | grep -qx '$id'"
done
check bash -c "! groups | grep -vEx '[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+){2,}'"
check grep -qx '    bash tests/test-first-boot-apps.sh' justfile

exit "$fail"
