#!/usr/bin/bash
# Third-party apps Dan approved (2026-11-08), each pinned in the Containerfile:
#   Orca (stablyai/orca, MIT)              upstream RPM, version + sha256
#   spotify_player (aome510, MIT)          upstream tarball, version + sha256
#   Tailscale                              pkgs.tailscale.com repo (repo_gpgcheck),
#                                          enabled for the build only (90-cleanup)
#   PowerShell (PowerShell/PowerShell, MIT) upstream tarball, version + sha256
#                                          (added 2026-11-18, for Exchange Online
#                                          and Microsoft 365 admin)
# Renovate bumps each version and its hash in one PR; the build checks the
# asset against the hash pinned in the Containerfile, so a release asset
# replaced after the bump fails the build.
set -euo pipefail
# Versions arrive as release tags (v1.2.3); the asset names use the bare version.
orca_version="${1:?orca release tag}"
orca_version="${orca_version#v}"
orca_sha256="${2:?orca sha256}"
spotify_player_version="${3:?spotify_player release tag}"
spotify_player_version="${spotify_player_version#v}"
spotify_player_sha256="${4:?spotify_player sha256}"
powershell_version="${5:?powershell release tag}"
powershell_version="${powershell_version#v}"
powershell_sha256="${6:?powershell sha256}"

work=/tmp/build/apps
mkdir -p "${work}"

# --- Tailscale -------------------------------------------------------------
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 -o /etc/yum.repos.d/tailscale.repo https://pkgs.tailscale.com/stable/fedora/tailscale.repo
dnf -y install --setopt=install_weak_deps=False --setopt=skip_if_unavailable=False tailscale

# --- Orca ------------------------------------------------------------------
# electron-builder RPMs install under /opt/<Product>. On bootc /opt is a link
# into /var, which is never part of the image, so install into a real /opt for
# the duration and move the app into /usr. The app and its CLI shim resolve
# their paths relative to themselves; only the launcher, the /usr/bin link and
# chrome-sandbox's setuid bit (set by the RPM scriptlet) need adjusting.
orca_rpm="orca-ide-${orca_version}.x86_64.rpm"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 -o "${work}/${orca_rpm}" "https://github.com/stablyai/orca/releases/download/v${orca_version}/orca-ide-${orca_version}.x86_64.rpm"
( cd "${work}" && echo "${orca_sha256}  ${orca_rpm}" | sha256sum -c - )
rm /opt && mkdir /opt
dnf -y install --setopt=install_weak_deps=False --setopt=skip_if_unavailable=False "${work}/${orca_rpm}"
mv /opt/Orca /usr/lib/Orca
rmdir /opt && ln -s var/opt /opt
chmod 4755 /usr/lib/Orca/chrome-sandbox
ln -sfn /usr/lib/Orca/resources/bin/orca-ide /usr/bin/orca-ide
sed -i 's|^Exec=/opt/Orca/orca-ide|Exec=/usr/lib/Orca/orca-ide|' /usr/share/applications/orca-ide.desktop

# --- spotify_player --------------------------------------------------------
sp_tar="spotify_player-x86_64-unknown-linux-gnu.tar.gz"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 -o "${work}/${sp_tar}" "https://github.com/aome510/spotify-player/releases/download/v${spotify_player_version}/${sp_tar}"
( cd "${work}" && echo "${spotify_player_sha256}  ${sp_tar}" | sha256sum -c - )
tar -xzf "${work}/${sp_tar}" -C "${work}" spotify_player
install -m 0755 "${work}/spotify_player" /usr/bin/spotify_player

# --- PowerShell --------------------------------------------------------------
# The tarball, not the RPM: the RPM installs under /opt (a link into /var on
# bootc) and its scriptlets edit /etc/shells. libicu is its one runtime
# dependency the base might not carry. /usr/bin/pwsh is a wrapper rather than a
# link so telemetry and the update nag are off for every shell, including
# elvish, which never reads /etc/profile.d. PowerShell finds its home from
# the real binary, not from argv[0], so exec through the wrapper is safe.
ps_tar="powershell-${powershell_version}-linux-x64.tar.gz"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 -o "${work}/${ps_tar}" "https://github.com/PowerShell/PowerShell/releases/download/v${powershell_version}/${ps_tar}"
( cd "${work}" && echo "${powershell_sha256}  ${ps_tar}" | sha256sum -c - )
dnf -y install --setopt=install_weak_deps=False --setopt=skip_if_unavailable=False libicu
install -d -m 0755 /usr/lib/powershell
tar -xzf "${work}/${ps_tar}" -C /usr/lib/powershell
chmod 0755 /usr/lib/powershell/pwsh
cat > /usr/bin/pwsh <<'WRAPPER'
#!/usr/bin/sh
# atomic-hyprland: PowerShell lives in /usr/lib/powershell (build/15-apps.sh).
export POWERSHELL_TELEMETRY_OPTOUT=1
export POWERSHELL_UPDATECHECK=Off
exec /usr/lib/powershell/pwsh "$@"
WRAPPER
chmod 0755 /usr/bin/pwsh
