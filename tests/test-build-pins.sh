#!/usr/bin/bash
# Host-side: bash tests/test-build-pins.sh (repo root). Binaries fetched
# outside dnf must be verified against a hash pinned in this repo, not against
# a checksum file downloaded from the same place as the binary.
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

check grep -Eq '^ARG TUIOS_VERSION=v[0-9]+\.[0-9]+\.[0-9]+$' Containerfile
check grep -Eq '^ARG TUIOS_SHA256=[0-9a-f]{64}$' Containerfile
check grep -q 'tuios_version="${tuios_version#v}"' build/10-packages.sh
check grep -q '"${TUIOS_SHA256}"' Containerfile
check grep -Fq 'echo "${tuios_sha256}  ${tuios_tar}" | sha256sum -c -' build/10-packages.sh
check bash -c '! grep -q "checksums.txt\"" build/10-packages.sh'

# JetBrainsMono and FiraCode Nerd Fonts: upstream release tarballs, one version, a hash each.
check grep -Eq '^ARG NERD_FONT_VERSION=[0-9]+\.[0-9]+\.[0-9]+$' Containerfile
check grep -Eq '^ARG NERD_FONT_SHA256=[0-9a-f]{64}$' Containerfile
check grep -Eq '^ARG NERD_FONT_FIRACODE_SHA256=[0-9a-f]{64}$' Containerfile
check grep -Eq '^ARG NERD_FONT_TERMINUS_SHA256=[0-9a-f]{64}$' Containerfile
check grep -q '"${NERD_FONT_VERSION}" "${NERD_FONT_SHA256}" "${NERD_FONT_FIRACODE_SHA256}" "${NERD_FONT_TERMINUS_SHA256}"' Containerfile
check grep -q 'releases/download/v${nerd_font_version}/' build/20-desktop.sh
check grep -q 'nerd_tar=JetBrainsMono.tar.xz' build/20-desktop.sh
check grep -Fq 'sha256sum -c -' build/20-desktop.sh
check bash -c '! grep -qE "SHA-256.txt|checksums.txt" build/20-desktop.sh'
check grep -q '/usr/share/fonts/jetbrains-mono-nerd' build/20-desktop.sh
check grep -q 'FiraCode.tar.xz' build/20-desktop.sh
check grep -q '/usr/share/fonts/firacode-nerd' build/20-desktop.sh
check grep -q 'Terminus.tar.xz' build/20-desktop.sh
check grep -q '/usr/share/fonts/terminess-nerd' build/20-desktop.sh
# GitHub's release CDN returns transient 504s; a download retries before failing the build
check grep -q 'curl -fsSL --retry 5 --retry-all-errors' build/20-desktop.sh
# ...and so does every other download in the build (tuios, Orca, spotify_player, the Tailscale repo)
check bash -c '! grep -hE "^[[:space:]]*curl " build/*.sh | grep -v -- "--retry 5 --retry-all-errors"'
check grep -q 'fc-cache' build/20-desktop.sh


# Orca (stablyai/orca, MIT): upstream RPM, pinned by version and hash, relocated out of /opt
check grep -Eq '^ARG ORCA_VERSION=v[0-9]+\.[0-9]+\.[0-9]+$' Containerfile
check grep -Eq '^ARG ORCA_SHA256=[0-9a-f]{64}$' Containerfile
check grep -q 'releases/download/v${orca_version}/orca-ide-${orca_version}.x86_64.rpm' build/15-apps.sh
check grep -Fq 'echo "${orca_sha256}  ${orca_rpm}" | sha256sum -c -' build/15-apps.sh
check grep -q 'mv /opt/Orca /usr/lib/Orca' build/15-apps.sh
# spotify_player (aome510/spotify-player, MIT): upstream tarball, pinned by version and hash
check grep -Eq '^ARG SPOTIFY_PLAYER_VERSION=v[0-9]+\.[0-9]+\.[0-9]+$' Containerfile
check grep -Eq '^ARG SPOTIFY_PLAYER_SHA256=[0-9a-f]{64}$' Containerfile
check grep -Fq 'echo "${spotify_player_sha256}  ${sp_tar}" | sha256sum -c -' build/15-apps.sh
# PowerShell (PowerShell/PowerShell, MIT): upstream tarball, pinned by version and hash, in /usr/lib
check grep -Eq '^ARG POWERSHELL_VERSION=v[0-9]+\.[0-9]+\.[0-9]+$' Containerfile
check grep -Eq '^ARG POWERSHELL_SHA256=[0-9a-f]{64}$' Containerfile
check grep -Fq 'echo "${powershell_sha256}  ${ps_tar}" | sha256sum -c -' build/15-apps.sh
check grep -q 'tar -xzf "${work}/${ps_tar}" -C /usr/lib/powershell' build/15-apps.sh
# Tailscale: upstream repo with repo_gpgcheck, enabled only for the build
check grep -q 'pkgs.tailscale.com/stable/fedora/tailscale.repo' build/15-apps.sh
check grep -q 'tailscale-stable.enabled=0' build/90-cleanup.sh
# no self-referential checksums (a hash fetched from the same release)
check bash -c '! grep -qE "\.sha256\"|latest-linux.yml|checksums.txt" build/15-apps.sh'
# The build gets release tags (v1.2.3) and strips the v for the asset names
for v in orca_version spotify_player_version powershell_version; do
    check grep -q "${v}=\"\${${v}#v}\"" build/15-apps.sh
done

# Renovate bumps each version and its sha256 together: one regex captures the
# tag and the hash on the next line, and github-release-attachments computes
# the new release's hash, so a bump never ships a stale hash (PR #62 shipped
# Orca 1.4.295 with 1.4.265's hash and failed sha256sum -c).
for p in TUIOS ORCA SPOTIFY_PLAYER POWERSHELL; do
    check jq -e --arg p "$p" '[.customManagers[] | select(.matchStrings[0] | startswith("ARG \($p)_VERSION=")) | select(.datasourceTemplate == "github-release-attachments" and (.matchStrings[0] | contains("(?<currentDigest>")) and (.matchStrings[0] | contains("\\nARG \($p)_SHA256=")) and (has("extractVersionTemplate") | not))] | length == 1' renovate.json
    check grep -Pzq "\nARG ${p}_VERSION=v\\S+\nARG ${p}_SHA256=[0-9a-f]{64}\n" Containerfile
done
# Nerd Fonts has three hashes for one version, more than one regex digest can
# carry: Renovate waits for Dashboard approval instead of opening a broken PR.
check jq -e '[.packageRules[] | select((.matchDepNames // []) | index("ryanoasis/nerd-fonts")) | select(.dependencyDashboardApproval == true)] | length == 1' renovate.json

# Every dnf install in the build fails when a repo can't be reached. dnf's
# default skips an unreachable repo and carries on, so a COPR outage showed up
# only as "No match for argument: hyprland ..." (nightly build, 2026-11-26).
while IFS= read -r line; do
    check bash -c "grep -q -- '--setopt=skip_if_unavailable=False' <<< \"\$1\"" _ "$line"
done < <(grep -hE '^\s*dnf5? -y install' build/*.sh)
check test "$(grep -chE '^\s*dnf5? -y install' build/*.sh | paste -sd+ | bc)" -ge 5

# Fedora version bumps (base-main 44 -> 45) are Dan's decision, wherever the
# tag appears: build/images.env and the Containerfile's ARG BASE_IMAGE default.
for img in ghcr.io/ublue-os/base-main; do
    check jq -e --arg img "$img" '[.packageRules[] | select(((.matchPackageNames // []) | index($img)) and ((.matchUpdateTypes // []) | index("major")) and .enabled == false and (has("matchFileNames") | not))] | length > 0' renovate.json
done

# Fedora 45 move (2026-12-20): one Fedora version, read from images.env's base tag.
f="$(build/fedora-version.sh)"
# A build without `just` (plain podman build) gets the same Fedora as images.env.
check grep -qx "ARG BASE_IMAGE=ghcr.io/ublue-os/base-main:${f}" Containerfile
check bash -c '! grep -nE "Fedora [0-9]+ bootc image" Containerfile'
# The resolved akmods reference travels into the image as a label, declared in
# the final stage (an ARG before FROM is not visible after it).
check bash -c 'awk "/^FROM \\\$\\{BASE_IMAGE\\}/{f=1} f && /^ARG AKMODS_IMAGE\$/{print; exit}" Containerfile | grep -q .'
check grep -q 'io.github.danmwallace.atomic-hyprland.akmods="${AKMODS_IMAGE}"' Containerfile
# just: the local tag is the Fedora version; build resolves akmods; test-image
# checks the label from outside the image; qcow2/iso pull the published stable.
check grep -qx 'tag     := `build/fedora-version.sh`' justfile
check grep -qx 'channel := "stable"' justfile
check grep -q 'akmods="$(build/resolve-akmods.sh)"' justfile
check grep -q -- '--build-arg AKMODS_IMAGE="$akmods"' justfile
check bash -c 'sed -n "/^test-image:/,/^\$/p" justfile | grep -q "io.github.danmwallace.atomic-hyprland.akmods"'
# iso pulls the channel new machines follow; qcow2 (hypr-test) pulls testing.
check bash -c '[ "$(grep -c "podman pull {{image}}:{{channel}}" justfile)" -eq 1 ]'
check bash -c '[ "$(grep -c "podman pull {{image}}:testing" justfile)" -eq 1 ]'
check bash -c '! grep -q "podman pull {{image}}:{{tag}}" justfile'
check grep -q 'fedora-version.sh"' build/ci-tags.sh
check grep -q 'fedora-version.sh"' build/ci-push.sh

# Akmods is resolved per build (build/resolve-akmods.sh), so Renovate has no
# akmods dependency left to manage and no rule should name it.
check bash -c '! jq -e "[.packageRules[] | tostring | select(contains(\"akmods-nvidia-open\"))] | length > 0" renovate.json'
# Installs and rebases follow :stable; :44 is the frozen Fedora 44 line.
check bash -c '! grep -rEn "atomic-hyprland:44([^-0-9]|$)" README.md build/iso.toml tests/fixtures/'
check grep -q 'atomic-hyprland:stable' README.md
check grep -q 'atomic-hyprland:stable' build/iso.toml

# Machines upgraded from Fedora 44 kept /var/log/tuned/tuned-ppd.log labelled
# var_log_t; F45's confined tuned-ppd can only write tuned_log_t and fails at
# boot. tmpfiles restores the context on every boot (found on hypr-test).
check grep -qx 'Z /var/log/tuned - - - - -' files/usr/lib/tmpfiles.d/atomic-hyprland.conf

# Ollama ships off (2026-12-22): the desktop play enables it per host with a
# Quadlet drop-in. The pull unit stays reachable through ollama's Wants=.
q=files/usr/share/containers/systemd/ollama.container
check bash -c "! grep -q '^\[Install\]' $q"
check grep -q 'Wants=.*ai-images-pull.service' "$q"
check bash -c '! grep -q "enable ai-images-pull" build/40-finalize.sh'

# bootc installs from the qcow2/ISO mount /boot read-only, so grub2's
# per-login grub-boot-success (it writes boot_success to grubenv) fails at
# every login there. Skip it on a read-only /boot; Anaconda installs (rw
# /boot) keep it.
d=files/usr/lib/systemd/user/grub-boot-success.service.d/10-atomic-hyprland.conf
check grep -qx '\[Unit\]' "$d"
check grep -qx 'ConditionPathIsReadWrite=/boot' "$d"

# VMs grow their root partition to the disk at boot (the qcow2 root is fixed
# size, and a full /var stops updates quietly). Never on bare metal.
u=files/usr/lib/systemd/system/atomic-hyprland-growfs.service
check grep -qx 'cloud-utils-growpart' build/packages.txt
check grep -qx 'systemctl enable atomic-hyprland-growfs.service' build/40-finalize.sh
check grep -qx 'ConditionVirtualization=vm' "$u"
check grep -qx 'Type=oneshot' "$u"
check grep -qx 'ExecStart=/usr/libexec/atomic-hyprland/growfs' "$u"
check grep -qx 'WantedBy=multi-user.target' "$u"

exit "$fail"
