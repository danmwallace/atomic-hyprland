# atomic-hyprland: Fedora bootc image with Hyprland, built on Universal Blue base-main.
# The Fedora version is the base's tag; build/images.env pins it by digest and
# this default must name the same version (tests/test-build-pins.sh).
ARG BASE_IMAGE=ghcr.io/ublue-os/base-main:45
# No default: it must be the akmods build for the base's kernel. `just build`
# passes build/resolve-akmods.sh's pick for the pinned base.
ARG AKMODS_IMAGE

# NVIDIA kmod, userspace driver and ublue's installer, for the bind mount below.
FROM ${AKMODS_IMAGE} AS akmods

# The image itself. This must stay the last FROM.
FROM ${BASE_IMAGE}

# Re-declared so the label below can record which akmods image was used.
ARG AKMODS_IMAGE

ARG IMAGE_VERSION=dev
# The repo this image is built from: the OCI label and the agent's PR target.
# A fork changes this one line.
ARG IMAGE_SOURCE=https://github.com/danmwallace/atomic-hyprland
ARG CLAUDE_CODE_VERSION=2.1.353
# Release-asset pins: each *_VERSION is the upstream release tag (with its v)
# and the *_SHA256 line right below it is the sha256 of the exact asset the
# build downloads. Renovate (github-release-attachments) bumps both in one PR:
# it hashes the new release's asset, or reads it from the release's checksum
# file, so the PR carries the new hash for review. Keep each pair on adjacent
# lines; the Renovate regex and tests/test-build-pins.sh depend on it.
# tuios: tuios_<version>_Linux_x86_64.tar.gz
ARG TUIOS_VERSION=v0.13.3
ARG TUIOS_SHA256=7bf679bf35c5585f4f4a21aa3f9e9a270c5143f19c6c0c15c851e4cb149e724c
# JetBrainsMono, FiraCode and Terminus Nerd Font release tarballs (one version,
# a sha256 each) from the release's SHA-256.txt. Bump the version and all three
# hashes together, by hand: Renovate can carry only one hash per version, so it
# waits for approval on the Dependency Dashboard instead of opening a PR.
ARG NERD_FONT_VERSION=3.5.1
# Orca (stablyai/orca): orca-ide-<version>.x86_64.rpm
ARG ORCA_VERSION=v1.4.316
ARG ORCA_SHA256=b65642c3d003789cc1239b2c0385b1c4de31083e0efca925d17473d436b6abc9
# spotify_player (aome510/spotify-player): spotify_player-x86_64-unknown-linux-gnu.tar.gz
ARG SPOTIFY_PLAYER_VERSION=v0.25.2
ARG SPOTIFY_PLAYER_SHA256=08b572e0ec4b93418ade1d99703dbd0d2bdd14061babd36ea001153d749a1f4c
# PowerShell (PowerShell/PowerShell): powershell-<version>-linux-x64.tar.gz
ARG POWERSHELL_VERSION=v7.7.1
ARG POWERSHELL_SHA256=a65a8c81e51dbc4d4f492c737b0a0c635444107748bfb470b04819932dde79eb
ARG NERD_FONT_SHA256=04d5e8f903693f9dd13e16f867e994834e681eb3c72c0d337a770dcda09010cf
ARG NERD_FONT_FIRACODE_SHA256=68e3bd6164864b8b514605bc34e3a87ac401c8c48682fcce6478c70263340207
ARG NERD_FONT_TERMINUS_SHA256=80c6431f5789a72dc7464ecce3ee820cdc0f0123585befada87b13876d2fda90

COPY build/ /tmp/build/

RUN /tmp/build/10-packages.sh "${CLAUDE_CODE_VERSION}" "${TUIOS_VERSION}" "${TUIOS_SHA256}"
RUN /tmp/build/15-apps.sh "${ORCA_VERSION}" "${ORCA_SHA256}" "${SPOTIFY_PLAYER_VERSION}" "${SPOTIFY_PLAYER_SHA256}" "${POWERSHELL_VERSION}" "${POWERSHELL_SHA256}"
# The bind mount keeps a gigabyte of driver RPMs out of the image layers.
RUN --mount=type=bind,from=akmods,src=/rpms,dst=/tmp/akmods-rpms /tmp/build/25-nvidia.sh

# Static files: the Hyprland config, themes, templates, units and hypr-theme.
# They land after the package layers so editing them does not invalidate the
# package cache, and before 20-desktop.sh, which renders the wallpapers with them.
COPY files/ /
COPY --chmod=0644 cosign.pub /etc/pki/containers/atomic-hyprland.pub
RUN /tmp/build/20-desktop.sh "${NERD_FONT_VERSION}" "${NERD_FONT_SHA256}" "${NERD_FONT_FIRACODE_SHA256}" "${NERD_FONT_TERMINUS_SHA256}"
RUN /tmp/build/30-policy.sh && /tmp/build/40-finalize.sh "${IMAGE_VERSION}" "${IMAGE_SOURCE}"
RUN /tmp/build/90-cleanup.sh

LABEL org.opencontainers.image.title="atomic-hyprland" \
      org.opencontainers.image.source="${IMAGE_SOURCE}" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      io.github.danmwallace.atomic-hyprland.akmods="${AKMODS_IMAGE}"
