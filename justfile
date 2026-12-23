set shell := ["bash", "-euo", "pipefail", "-c"]
set dotenv-load := false

image   := "ghcr.io/danmwallace/atomic-hyprland"
tag     := `build/fedora-version.sh`
# What iso pulls from ghcr: the channel new machines follow. qcow2 builds
# hypr-test, which follows testing (promote.yml moves stable weekly).
channel := "stable"
# CI passes IMAGE_VERSION so the label, the tag and the stamp agree; locally it
# is computed, with -dirty when the tree has uncommitted changes.
version := env("IMAGE_VERSION", `date -u +%Y%m%d-%H%M` + "-" + `git rev-parse --short HEAD` + `test -z "$(git status --porcelain)" || echo -dirty`)

# Build the image locally (rootless podman). Every theme ships; hypr-theme picks one at runtime.
build:
    source build/images.env && akmods="$(build/resolve-akmods.sh)" && podman build \
        --build-arg BASE_IMAGE="$BASE_IMAGE" \
        --build-arg AKMODS_IMAGE="$akmods" \
        --build-arg IMAGE_VERSION={{version}} \
        -t {{image}}:{{tag}} -t {{image}}:{{tag}}-{{version}} .

# Host tests, then the image tests
test: test-host test-image

# Host-side tests: scripts, configs, CI helpers. No image needed, so CI runs
# these before the build.
test-host:
    bash tests/test-ci-tags.sh
    bash tests/test-build-pins.sh
    bash tests/test-resolve-akmods.sh
    bash tests/test-ci-push.sh
    bash tests/test-promote.sh
    bash tests/test-openrgb-hook.sh
    bash tests/test-helix-hook.sh
    bash tests/test-vesktop-hook.sh
    bash tests/test-claude-usage.sh
    bash tests/test-monitors.sh
    bash tests/test-workflow.sh
    bash tests/test-browser.sh
    bash tests/test-justfile.sh
    bash tests/test-hypr-theme.sh
    bash tests/test-themes.sh
    bash tests/test-kvantum-templates.sh
    bash tests/test-waybar.sh
    bash tests/test-game-profile.sh
    bash tests/test-first-boot-apps.sh
    bash tests/test-skel-includes.sh
    bash tests/test-binds.sh
    bash tests/test-growfs.sh
    bash tests/test-greeter-theme.sh
    bash tests/test-terminal.sh
    bash tests/test-agent.sh
    bash tests/test-iso.sh

# Tests that need the built image: the NVIDIA build script inside it, then the
# in-image smoke and dotfile sync tests
test-image:
    bash tests/test-nvidia-build.sh
    podman run --rm -e PUBKEY_SHA256="$(sha256sum cosign.pub | cut -d' ' -f1)" \
        -e CLAUDE_CODE_VERSION="$(sed -n 's/^ARG CLAUDE_CODE_VERSION=//p' Containerfile)" \
        -v ./tests:/tests:ro,Z {{image}}:{{tag}} bash /tests/image-smoke.sh
    podman run --rm -v ./tests:/tests:ro,Z {{image}}:{{tag}} bash /tests/test-sync-dotfiles.sh
    # Labels aren't visible inside the container, so this one is checked from here.
    podman image inspect {{image}}:{{tag}} --format '{{{{index .Labels "io.github.danmwallace.atomic-hyprland.akmods"}}' | grep -q '@sha256:'

# bootc's own lint, standalone
lint:
    podman run --rm {{image}}:{{tag}} bootc container lint

# Base and akmods must be built for the same kernel
check-kernel:
    build/check-kernel-match.sh

# Sign the pushed image by digest and verify the signature. Signing by digest
# covers every tag pointing at it. The two =false flags produce the legacy
# simple-signing payload, the only format bootc/podman/skopeo verify today.
# Needs cosign 3.1.3 and COSIGN_PRIVATE_KEY in the environment (CI secret).
sign tag=tag:
    test -n "${COSIGN_PRIVATE_KEY:-}" || { echo "COSIGN_PRIVATE_KEY is not set" >&2; exit 1; }
    digest="$(skopeo inspect docker://{{image}}:{{tag}} --format '{{{{.Digest}}')" && \
        cosign sign -y --new-bundle-format=false --use-signing-config=false \
            --key env://COSIGN_PRIVATE_KEY "{{image}}@${digest}" && \
        cosign verify --new-bundle-format=false --key cosign.pub "{{image}}@${digest}"

# bootc-image-builder needs root podman (loop devices) and reads the image from
# root's container store, hence the sudo podman pull first.

# Build output/qcow2/disk.qcow2 from the pushed testing image (sudo)
qcow2:
    mkdir -p output
    sudo podman pull {{image}}:testing
    sudo podman run --rm -it --privileged --security-opt label=type:unconfined_t \
        -v ./output:/output \
        -v /var/lib/containers/storage:/var/lib/containers/storage \
        quay.io/centos-bootc/bootc-image-builder:latest \
        build --type qcow2 --rootfs btrfs --chown "$(id -u):$(id -g)" {{image}}:testing
    ls -lh output/qcow2/disk.qcow2

# Installer ISO for bare metal (output/bootiso/install.iso; write it to a USB
# stick). Interactive Anaconda: you pick the disk, set the LUKS passphrase and
# create your user. build/iso.toml supplies the kickstart that makes it so;
# without it BIB installs unattended over every disk. tests/test-iso.sh checks
# the kickstarts inside the built ISO and fails the recipe if they could wipe
# a disk without asking. Needs root podman, like qcow2. Host networking because
# BIB downloads the installer's packages from inside the container, and on a
# host that also runs Docker (frmwrk) Docker's FORWARD-DROP firewall policy
# leaves rootful podman's bridge without DNS.
iso:
    mkdir -p output
    sudo podman pull {{image}}:{{channel}}
    sudo podman run --rm -it --privileged --net=host --security-opt label=type:unconfined_t \
        -v ./output:/output \
        -v ./build/iso.toml:/config.toml:ro \
        -v /var/lib/containers/storage:/var/lib/containers/storage \
        quay.io/centos-bootc/bootc-image-builder:latest \
        build --type anaconda-iso --rootfs btrfs --chown "$(id -u):$(id -g)" {{image}}:{{channel}}
    bash tests/test-iso.sh output/bootiso/install.iso
    ls -lh output/bootiso/install.iso

# Lint the workflow (actionlint) via podman; nothing installed locally. Both
# images are pinned (Renovate bumps them); Renovate's comes from ghcr, out of
# reach of Docker Hub's pull limits.
lint-ci:
    podman run --rm -v .:/repo:ro,Z -w /repo docker.io/rhysd/actionlint:1.7.12 -color
    podman run --rm -v ./renovate.json:/usr/src/app/renovate.json:ro,Z \
        ghcr.io/renovatebot/renovate:45.45.3 renovate-config-validator --strict
