# Ollama Off by Default: Design

Date: 2026-12-22. Vault: Projects/Atomic Hyprland/Tasks/Share the Image With Friends (de-personalising prerequisite).

## Why

Every install of the image enables `ollama.service` and `ai-images-pull.service`, so a friend's first boot pulls the Ollama container image and runs a model server they never asked for. Dan's own machines use it, through the desktop play, which pulls models and hands the NVIDIA GPU to it.

## Decision (Dan, 2026-12-22)

Ollama is off in the image and turned on by Ansible for `hypr_desktops`, the same split as sshd (ansible-homelab-cfg #147). The unit files stay in the image, so turning Ollama on is one drop-in.

## Design

- **Image.** `ollama.container` loses its `[Install]` section, so the Quadlet generator no longer links it into `multi-user.target.wants`. `40-finalize.sh` stops enabling `ai-images-pull.service`. Both stay in the image. `ollama.container` keeps `Wants=`/`After=ai-images-pull.service`, so starting Ollama still starts the pull unit first (the 5-minute in-unit pull cap). Smoke checks flip to "not enabled by default"; the README says how to turn it on.
- **Play.** `playbooks/tasks/hypr-desktop/ollama.yml` always creates `/etc/containers/systemd/ollama.container.d/` and writes `00-enable.conf` (`[Install] WantedBy=multi-user.target`), notifying the existing `Restart ollama` handler, before the existing start. Verified on hypr-test 2026-12-22 (podman 6.2.1): an `[Install]` section from a Quadlet drop-in makes the generator create the wants link.
- **Order.** The play change ships first. While machines still run an image with `[Install]`, the drop-in only repeats it; after the image change, `hypr_desktops` keep Ollama.

## Consequences (my calls)

- frmwrk (`atomic_desktops`, not `hypr_desktops`) loses its Ollama server at the next image. It has no models (Dan chose none, see Decide on Hermes and Ollama for frmwrk). `/var/lib/ollama` and the pulled container image are left; nothing deletes data.
- A friend who wants Ollama writes the same drop-in by hand and runs `systemctl daemon-reload && systemctl start ollama`.

## Not in scope

LiteLLM (already gone), model choice, GPU handling (unchanged).
