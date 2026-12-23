#!/usr/bin/bash
set -euo pipefail
version="${1:?image version}"
source_repo="${2:?image source repo}"

systemctl enable sddm.service
# Base Flatpaks from Flathub (flatpak preinstall); the timer alone starts the service.
systemctl enable atomic-hyprland-flatpak-preinstall.timer
# Tailscale: the daemon runs everywhere; joining the tailnet (`tailscale up`) is per machine.
systemctl enable tailscaled.service
# VMs only (ConditionVirtualization=vm): grow the root partition to the disk at boot.
systemctl enable atomic-hyprland-growfs.service
# Colour the greeter from the last user's theme before SDDM starts.
systemctl enable atomic-hyprland-greeter-theme.service
systemctl set-default graphical.target

# bootc stages updates (drop-in makes it stage-only); rpm-ostree's updater
# would race it for the same deployment slot, so only one is enabled.
systemctl enable bootc-fetch-apply-updates.timer
systemctl disable rpm-ostreed-automatic.timer

# Compile the dconf system defaults (/etc/dconf/db/local.d) into /etc/dconf/db/local.
dconf update

# The elvish RPM does not register itself; chsh and cloud-init need it listed.
grep -qx /usr/bin/elvish /etc/shells || echo /usr/bin/elvish >> /etc/shells

# Pristine copy of the rendered skel plus a stamp, for the login-time sync
# (Task 4) and for `bootc` users created before an image update.
install -d /usr/share/atomic-hyprland
cp -a /etc/skel /usr/share/atomic-hyprland/skel
printf '%s\n' "${version}" > /usr/share/atomic-hyprland/stamp
# Where the desktop agent proposes image fixes (hypr-agent pr-target).
printf '%s\n' "${source_repo}" > /usr/share/atomic-hyprland/image-source

# Files the login-time sync may overwrite: everything in skel except the
# user's files listed in skel.local (local.lua and the per-app local includes).
( cd /etc/skel && find .config \( -type f -o -type l \) | sort ) \
    | grep -vxFf <(grep -vE '^\s*(#|$)' /usr/share/atomic-hyprland/skel.local) \
    > /usr/share/atomic-hyprland/managed-files.txt

systemctl --global enable atomic-hyprland-dotfiles.service
# Adds the Claude Code status line that feeds the bar's usage widget, once per user.
systemctl --global enable atomic-hyprland-claude-statusline.service
systemctl --global enable atomic-hyprland-theme@.service
# MCP registry: written into each agent's config at login and when a registry folder changes.
systemctl --global enable hypr-mcp-sync.service hypr-mcp-sync.path
# Session services: uwsm starts graphical-session.target, which pulls these in.
systemctl --global enable waybar.service swaync.service swaybg.service hypridle.service atomic-hyprland-battery.timer atomic-hyprland-game-profile.service
