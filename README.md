# atomic-hyprland

A bootc-built Fedora Hyprland desktop image. See docs/superpowers/specs/ for the design.

## Try it on your own machine

A personal project, shared for fun: Dan's Hyprland desktop, built on
Fedora and [Universal Blue](https://universal-blue.org/)'s `base-main` image.
It is not an official Fedora or Universal Blue product, and nobody supports
it but Dan.

**What you're trusting.** Every image is built in this repo's GitHub
Actions and signed with Dan's cosign key; the public half is
[`cosign.pub`](cosign.pub), and the image refuses updates of itself that
aren't signed with it. `stable` only ever moves to a build that has already
run for a week on Dan's own `testing` machines (see Promotion below). Updates
download in the background and apply at the next reboot.

**What you get.** Hyprland with a theme engine, the NVIDIA driver (inert on
machines without an NVIDIA card), Steam controller rules, and a set of
Flatpak apps installed on first boot. Monitor layouts for Dan's displays are
built in; any other display gets a generic fallback, and
`~/.config/hypr/local.lua` is yours for overrides.

**Switching from Fedora Atomic** (Silverblue, Kinoite, Bluefin, Bazzite, …).
Your home folder and Flatpaks stay; the previous system stays in the boot
menu as a rollback.

1. Check: `rpm-ostree status` shows no `LayeredPackages` (if it does,
   `rpm-ostree reset` and reboot first), and `/boot` has about 700 MB free.
   With Secure Boot on and an NVIDIA card, the driver only loads if
   Universal Blue's key is enrolled (it is on Bluefin and Bazzite); otherwise
   you get a working desktop on software rendering.
2. Trust the key, so the very first download is verified too. From a clone
   of this repo:

   ```bash
   sudo install -m 0644 cosign.pub /etc/pki/containers/atomic-hyprland.pub
   sudo install -m 0644 files/etc/containers/registries.d/atomic-hyprland.yaml /etc/containers/registries.d/
   sudo cp /etc/containers/policy.json /etc/containers/policy.json.orig
   sudo jq '.transports.docker["ghcr.io/danmwallace/atomic-hyprland"] = [{"type":"sigstoreSigned","keyPaths":["/etc/pki/containers/atomic-hyprland.pub"],"signedIdentity":{"type":"matchRepository"}}]' \
       /etc/containers/policy.json.orig | sudo tee /etc/containers/policy.json >/dev/null
   ```

3. Switch and reboot:

   ```bash
   sudo bootc switch --enforce-container-sigpolicy ghcr.io/danmwallace/atomic-hyprland:stable
   sudo systemctl reboot
   ```

4. Log in through SDDM with the Hyprland session. At each login the image
   writes its own config files into `~/.config` (Hyprland, Waybar and the
   rest; the list is in "Who owns which file in your home" below). The first
   login moves any of yours at those paths to
   `~/.config/atomic-hyprland/backup/`; after that the image's files are
   replaced on every update, so keep your own changes in the `local` files.

**Going back.** Pick the old system in the boot menu, or `sudo bootc
rollback` and reboot. To return for good, `bootc switch` to your old image
(for example `ghcr.io/ublue-os/bazzite:stable`).

There is no installer ISO for a blank machine yet: install any Fedora Atomic
edition first, then switch.

## Local loop

```bash
just check-kernel   # base and akmods on the same kernel
just lint-ci        # actionlint + renovate-config-validator via podman
just build          # rootless podman build, tags :<fedora> and :<fedora>-<date>-<sha>
just test           # test-host, then test-image
just test-host      # host tests only (theme engine, palettes, bar, includes, pins, CI helpers); no image needed, CI runs them before the build
just test-image     # NVIDIA build script, in-image smoke + dotfile sync (needs the built image)
just qcow2          # sudo; output/qcow2/disk.qcow2 for the srv01 VM
```

`just check-kernel` and `just build` resolve the NVIDIA akmods image and
verify ublue's signature on it, so they need `skopeo`, `jq` and `cosign` on
the host. The image itself ships all three (cosign comes with ublue's base);
on another Fedora host, `sudo dnf install cosign skopeo jq`.

Publishing happens only from CI: merge to `main` (or wait for the nightly) to
publish `<fedora>-<date>-<time>-<sha>` and `testing`; once a week
`promote.yml` moves `stable` to a build that has been out for at least 7 days.
Run the build workflow by hand from a branch (`gh workflow run build.yml --ref
<branch>`) to publish a signed `dev-<branch>` tag you can `bootc switch` a test
machine to.

### Tags

- `testing`: every main build (merges and the 03:00 UTC nightly). hypr-test
  and the Alienware follow it, so they run each build first. To move a
  machine onto it: `sudo bootc switch --enforce-container-sigpolicy
  ghcr.io/danmwallace/atomic-hyprland:testing` and reboot.
- `stable`: what everyone else follows, frmwrk and friends' machines
  included. Moved once a week (see Promotion below), never straight from a
  build. Like `testing`, it ignores the Fedora version, so a Fedora move
  needs no `bootc switch` on each machine; it reaches `stable` a week after
  `testing`.
- `45-<date>-<time>-<sha>` (UTC, for example `45-20261222-0301-ae0e884`): one
  exact build, for pinning a machine or rolling back. Builds from before the
  channels existed have no time: `45-<date>-<sha>`.
- `45`: the current Fedora line, moved with `stable`.
- `44`: frozen at the last Fedora 44 build (2026-12); kept, never re-pointed.
- `latest`: same digest as `stable`; kept for anything that already uses it.

### Promotion

`.github/workflows/promote.yml` runs on Tuesdays at 10:00 UTC. It takes the
newest dated build at least 7 days old and, if that is newer than what
`stable` names, checks its signature and re-points `45`, `latest` and then
`stable` at the same digest. Nothing is rebuilt, so `stable` is always a
build that ran as `testing` first, and the build's own signature covers it.
`build/promote.sh` has the rules.

- Hold (a problem is open on `testing`): `gh variable set PROMOTE_HOLD --body
  "<reason>"`. Resume: `gh variable delete PROMOTE_HOLD`. Reverting on `main`
  is not enough: the bad build still turns 7 days old.
- Promote now (an urgent fix): `gh workflow run promote.yml -f
  tag=45-YYYYMMDD-HHMM-<sha>`. This skips the age check and ignores the hold.
- Roll `stable` back: set the hold, then promote the older tag the same way.
  Without the hold it is refused, since next Tuesday would move `stable`
  straight forward again.
- Resuming after a rollback: the next Tuesday promotes the newest build at
  least 7 days old, which can still be the bad one or predate the fix. So
  either promote the fixed build by hand first and then delete the hold, or
  keep the hold until the fixed build is 7 days old. Once `stable` names the
  fix, the weekly run never moves below it.

The Fedora version is the tag of the pinned base in `build/images.env`
(`build/fedora-version.sh` reads it). The NVIDIA akmods image is not pinned
there: `build/resolve-akmods.sh` reads the base's kernel (`ostree.linux`
label) and picks `akmods-nvidia-open:main-<fedora>-<kernel>` by digest at
build time, so the kmod always matches the kernel. That digest isn't reviewed
in a pin, so the resolver refuses it unless it carries ublue's cosign signature
(their published key, committed as `build/ublue-os.pub`). If ublue hasn't published
that tag yet the build fails with "no akmods image for kernel …"; re-run
later, or bump `BASE_IMAGE` if the tag was pruned.

## Phase 1 status (2026-10-03)

- `hypr-test` VM on srv01 (192.168.70.14) boots the image: `bootc status` shows
  the image (then published as `:44`), cloud-init created `dwallace` with
  `/usr/bin/elvish`, the dotfile sync unit ran, SDDM greeter is up on Xorg.
  Verified over SSH 2026-10-03. Graphical login: see the VM runbook.
- Ollama arrived in Phase 2, signing in Phase 3, the NVIDIA driver in Phase 4,
  the look and theme engine (below) on 2026-11-08; the Hyprland config moved
  from the `danmwallace.fedora.hyprland` Ansible role into this repo then.

## Look and themes (2026-11-08)

Design: `docs/superpowers/specs/2026-11-07-look-and-theme-engine-design.md`.
Dark monochrome with one neon accent (`monochrome-green` by default), sharp
geometry (rounding 3, gaps 4/8, solid 2 px accent border, no blur or shadows),
a floating bar that is quiet until something needs attention (glyphs only;
numbers in tooltips; accent for charging / idle-inhibit / do-not-disturb,
red for a hot GPU, low battery, muted audio, no network). The greeter is a
small SDDM theme with no virtual keyboard, coloured at boot from the last user's theme.

**Notifications** are SwayNotificationCenter (swaync). Popups hide after 6 s
(4 s for low priority) into a panel; critical ones, like the agent's approval
cards, stay up until answered. The bar's bell shows unread notifications and
do-not-disturb: click opens the panel, right-click toggles do-not-disturb,
middle-click clears them. Settings are in `/etc/xdg/swaync/config.json`; copy
it to `~/.config/swaync/config.json` to change them, and put style changes in
`~/.config/swaync/local.css`.

**One palette, every app.** A theme is a directory with `colors.toml`,
`backgrounds/` and `icons.theme`. `hypr-theme` renders the templates in
`/usr/share/atomic-hyprland/themed/*.tpl` into
`~/.config/atomic-hyprland/current/theme/`; each app's config carries one
include line pointing there (Hyprland, waybar, swaync, wofi, hyprlock, Ghostty,
Alacritty, btop, GTK's `gtk.css`). GTK gets the theme's colours on top of
adw-gtk3-dark and Papirus-Dark through `gsettings` (see "Apps that follow the
theme"), Qt goes through Kvantum (KvGnomeDark recoloured with the theme's
accent and backgrounds, rendered as `kvantum.kvconfig` and `kvantum.svg`; Qt
apps pick it up when they start),
Flatpaks follow through the settings portal plus a per-user `flatpak override`,
and Chromium follows GTK once set to "Use GTK" (see "Apps that follow the theme").

```bash
hypr-theme list                 # 17 shipped (below) + yours; the current one is marked " *"
hypr-theme set tokyo-night      # renders, swaps, reloads Hyprland and swaync, restarts bar/swaybg, pushes gsettings
hypr-theme bg next              # next wallpaper from the theme's backgrounds/ and ~/Pictures/Wallpapers (SUPER+SHIFT+T)
hypr-theme refresh              # re-render after an image update changed a template (login does this for you)
hypr-theme apply                # push gsettings / Flatpak override for the current theme (login does this too)
hypr-theme oled on              # true-black backgrounds for any theme, black wallpaper first (off / no arg: status)
```

Your own theme: copy a shipped one to `~/.config/atomic-hyprland/themes/<name>/`
and edit `colors.toml`; a directory with the same name as a shipped theme
overlays it. Your own template: `~/.config/atomic-hyprland/themed/<app>.tpl`.
Hooks in `~/.config/atomic-hyprland/hooks/theme-set.d/` run after a switch
with the theme name as `$1`, after the image's own hooks in
`/usr/share/atomic-hyprland/hooks/theme-set.d/`. A user hook with the same
name as an image hook replaces it; an empty, non-executable one disables it.

Shipped themes: `monochrome-green` (default), `monochrome-blue`, `-amber`,
`-magenta`, `-cyan`, `-red`, `-violet`, `-orange` (neon accents on the same
black base), `tokyo-night`, `nord`, `dracula`, `catppuccin-mocha`,
`gruvbox-dark`, `rose-pine`, `kanagawa`, `everforest`, and `neon-night` (an
original: synthwave purple with pink and cyan).

**OLED mode.** `hypr-theme oled on` renders whatever theme is set with
`background`, `background_alt` and terminal `color0` at `#000000`, which an
OLED panel switches off, and puts a plain black wallpaper first (`bg next`
still reaches the theme's own). It sticks across `hypr-theme set` until
`hypr-theme oled off`. It is per user, not per display: LCDs show the same
black. Burn-in: the bar is the one thing that never moves; hypridle dims and
locks when idle, and the panel's own pixel shift does the rest.

**Displays.** `hypr/monitors.lua` matches Dan's displays by EDID description
(the LG OLED TV runs 3840x2160@120 at scale 1.5, VRR for fullscreen apps
only, 10-bit); anything else picks its own scale (`auto`). XWayland apps
render at full resolution (`xwayland.force_zero_scaling`) and Electron apps
run as native Wayland clients (`ELECTRON_OZONE_PLATFORM_HINT=auto`), so
fractional scales stay sharp. Per-machine changes go in `~/.config/hypr/local.lua`.

**RGB lighting follows the theme.** Every theme has an `led` colour: the
accent when it is saturated, otherwise a saturated stand-in, because LEDs
wash pale colours out to white. The image's `50-openrgb` hook sets all
OpenRGB devices to it (static) on every switch and at login, using `openrgb`
from `PATH` or an OpenRGB AppImage in `~/AppImages`; on machines with
neither it does nothing. It runs as the transient user unit
`atomic-hyprland-leds` (OpenRGB's device scan takes a few seconds), so check
`journalctl --user -u atomic-hyprland-leds` if the lights don't change. Turn
it off with `: > ~/.config/atomic-hyprland/hooks/theme-set.d/50-openrgb`.
An OpenRGB autostart entry that loads a saved profile at login would
overwrite the colour; remove it.

**Claude usage in the bar.** `󰚩 23% · 41%` is your Claude plan's 5-hour and
weekly usage; the tooltip has reset times. It turns the warning colour at 75%
and critical at 90% (the higher of the two counts), and dims when the numbers
are over 15 minutes old. The source is Claude Code's own status line (the
documented `rate_limits` fields, Pro/Max only), so the numbers move only while
Claude Code runs on this machine and has replied at least once; in between the
bar shows the last known values. At first login the image adds
`"statusLine": {"type": "command", "command": "/usr/libexec/atomic-hyprland/claude-statusline"}`
to `~/.claude/settings.json` if it has no status line, once: remove or replace
it and it stays your way. The same script prints `model · 5h % · wk %` at the
bottom of Claude Code. Cache: `~/.cache/atomic-hyprland/claude-usage.json`.

**Who owns which file in your home.** Three lists under
`/usr/share/atomic-hyprland` decide, and `sync-dotfiles` (login) follows them:

- `managed-files.txt`: overwritten on every image update. Do not edit these;
  the thin `~/.config/hypr/hyprland.lua` is one of them. The first time the
  image takes over a path (your first login, or a new image managing a new
  file), a different file of yours already there is moved to
  `~/.config/atomic-hyprland/backup/<version>/` first, and the login journal
  says so (`journalctl --user -u atomic-hyprland-dotfiles`).
- `skel.local`: created once if absent, never written again. Yours:
  `hypr/local.lua`, `waybar/local.jsonc`, `waybar/local.css`, `swaync/local.css`,
  `wofi/local.css`, `ghostty/local`, `alacritty/local.toml`,
  `hypr/hyprlock.local.conf`, `hypr/hypridle.local.conf`. Each is included
  by its image-managed counterpart in the order that makes yours win: waybar
  and Alacritty read the *first* definition, so their skel files are thin
  include lists with yours before the shipped defaults; the others include
  yours last. hyprlock and hypridle blocks add up rather than replace, so a
  different idle timeout means a user template override, not a local file.
- `skel.retired`: paths an earlier image wrote and this one no longer ships
  (the role's `waybar/config`, `hypr/conf/*.lua`, wofi `style-*.css`, nwg
  directories); removed on the next update so they cannot shadow the new files.

The theme is rendered before the compositor starts (`atomic-hyprland-theme@.service`,
a template enabled against uwsm's `wayland-session-pre@.target`); `hyprland.lua`
also carries a built-in fallback palette. Waybar, swaync and hypridle run from the
user units their packages ship; the image adds `swaybg.service` and a two-minute
battery warning timer, all bound to `graphical-session.target`.

Session environment (Qt/Kvantum, cursor, `$TERMINAL`, `$BROWSER`) lives in
`/etc/xdg/uwsm/env-hyprland`, so it reaches everything uwsm starts, D-Bus
services such as the keyring prompt included; add your own in
`~/.config/uwsm/env-hyprland`. dconf system defaults make a new home dark
before the first `hypr-theme apply`, and `apply` also runs before the
compositor. The launcher and power menu (wofi) are obsidian glass: a
translucent dark fill over Hyprland blur, which is enabled but only visible
there because every window is opaque. wofi reads its stylesheet as a string,
so `~/.config/wofi/style.css` links to a fully rendered file with absolute
imports; your overrides go in `~/.config/wofi/local.css` as before. AppImages
work (`fuse-libs`).

CI renders every shipped theme and runs the result through
`Hyprland --verify-config` (plus `jq` on the bar's strict-JSON config), so a
Hyprland or template change that breaks the look fails the nightly, not your
login. Fonts: FiraCode Nerd Font for terminals, the bar, menus and the lock screen, and JetBrainsMono and Terminess (Terminus) Nerd Fonts installed beside it to try (all pinned upstream releases); Inter for app UI. Flatpak apps get these fonts through `~/.local/share/fonts/host-fonts`, a link to the sandbox's `/run/host/fonts`: on an ostree host the sandbox's own fontconfig cache otherwise hides them.
Browser: Fedora's `chromium` with the Claude extension force-installed by
managed policy (`/etc/chromium/policies/managed/`); Firefox left with it.

### Apps that follow the theme (2026-11-26)

Beyond the bar, terminals, notifications and launcher, `hypr-theme set` also
recolours these apps:

- **Live, as soon as you switch:**
  - **Helix:** the theme's built-in port (Tokyo Night, Nord, Catppuccin, …). The monochrome themes and neon-night use `base16_terminal`, the terminal's own colours.
  - **Vesktop:** the theme's community port, a stylesheet pinned to a commit. Themes without a self-contained port use Midnight in the theme's accent colour.

  Each theme's `apps.toml` names these, and the hooks in `/usr/share/atomic-hyprland/hooks/theme-set.d/` apply them.
- **At once: GTK3 apps, plain GTK4 apps and Chromium in GTK mode.**
  - `gtk.css` sets libadwaita's named colours from the theme. `hypr-theme` keeps two user GTK themes, `AtomicHyprland-a` and `-b` in `~/.local/share/themes`, each `adw-gtk3-dark` plus that `gtk.css`, and every `set` switches `gtk-theme` to the other one. GTK reloads a theme when its name changes, so open windows recolour (measured 2026-12-23).
  - Keep your own GTK3 CSS out of `~/.config/gtk-3.0/gtk.css` if you want it to follow theme switches: GTK reads that file once, at startup, above any theme.
- **When the app next starts: libadwaita apps (Nautilus, most GNOME apps).**
  - libadwaita ignores `gtk-theme` and reads `~/.config/gtk-4.0/gtk.css` (a link to the rendered one) only at startup.
  - Nautilus keeps running in the background after its window closes, so restart it with `nautilus -q`.
- **At the next boot: the login screen.**
  - SDDM runs before anyone logs in, so at boot a root service (`atomic-hyprland-greeter-theme`) copies the colours and plain background of the user the greeter preselects (the last one to log in) to `/var/lib/atomic-hyprland/greeter/`, which the greeter reads on top of its built-in monochrome-green. It reads your files as you, keeps only the colour keys and a PNG under 32 MiB, and on any problem leaves the last good colours.
  - It reads `~/.config/atomic-hyprland/current/theme`, so a non-default `XDG_CONFIG_HOME` keeps the built-in colours.

Helix's themes and syntax highlighting come from `helix-themes` and `helix-parsers`.

**One-time steps** on an existing setup (new homes get the Helix one from skel):

| App | Step |
|---|---|
| Helix | Set `theme = "atomic-hyprland"` in `~/.config/helix/config.toml`. Open editors then switch live with the desktop. |
| Chromium | Settings, then Appearance, then **Use GTK**, once per profile. |
| Vesktop | Settings, then Themes, then enable **atomic-hyprland**, once. |

To turn either hook off, create an empty, non-executable file with its name in `~/.config/atomic-hyprland/hooks/theme-set.d/`: `40-helix` or `41-vesktop`. Obsidian stays manual: its theme lives in the vault and syncs to every machine.

## AI services (Phase 2)

The image ships `ollama.service` (models under `/var/lib/ollama`, loopback
only), **off by default** since 2026-12-22, so an install by anyone else doesn't
pull and run a model server. To turn it on, add a Quadlet drop-in and start it:

```bash
sudo mkdir -p /etc/containers/systemd/ollama.container.d
printf '[Install]\nWantedBy=multi-user.target\n' |
    sudo tee /etc/containers/systemd/ollama.container.d/00-enable.conf
sudo systemctl daemon-reload && sudo systemctl start ollama
```

The desktop play does this for `hypr_desktops` (Dan's laptops and hypr-test). LiteLLM shipped alongside it until
2026-11-07 and was dropped: it was heavy for what it did, and OpenRouter covers
the hosted-model routing it was there for. Claude Code is in the image for
every user. LibreOffice, Thunderbird and the other base apps install from
Flathub on first boot (see "Apps on first boot").

Verified on hypr-test 2026-10-04: Ollama (CPU) with the two small models,
Hermes agent and dashboard active under SELinux enforcing, five Flatpaks,
playbook idempotent. Starting Ollama pulls its image with `ai-images-pull.service`
(podman caps pulls started inside a container unit at five minutes).

## Desktop agent

Super+A asks a Claude agent about what is on screen: it attaches a screenshot
of the focused window, the clipboard (never what a password manager copied)
and the focused terminal's folder, each shown as a `[x]` line you can select
to leave out (and select again to put back) before sending. Ask mode is
read-only. The answer card opens the full answer rendered by `glow`, and offers
**Fix it**, which works
in the background: every change shows an approval card first (its Allow /
Deny buttons, or click it or press Super+Y for Always allow and Details), file
edits are saved so the done
card's **Undo** restores them, and root changes (a listed service, a staged
update or rollback, `/etc/hosts`) ask for your password through polkit.
Super+Shift+A, or clicking the bar's agent icon, stops everything and denies
whatever is waiting. Image-level fixes become pull requests to the repo the
image was built from (`IMAGE_SOURCE` in the Containerfile; a fork changes that
line), and only when your `gh` login can push there.

| Path | What |
|---|---|
| `hypr-agent ask \| fix \| chat \| stop \| undo \| review \| sessions` | the agent (`hypr-agent sessions` lists ids) |
| `/usr/share/atomic-hyprland/mcp.d/` | the image's MCP servers: hyprland, system, screen, notify |
| `/etc/atomic-hyprland/mcp.d/`, `~/.config/atomic-hyprland/mcp.d/` | your MCP servers, one `<name>.json` each; later folders override earlier ones, `{"disabled": true}` turns one off. Extra keys: `readOnlyTools` (no card, usable in ask mode), `toolNotes` (undo text on the card), `rootTools` and `askEveryTime` (a card or prompt on every call, never "always allow"), and `denyTools` (no agent or client may call them). `rootTools`, `askEveryTime` and `denyTools` add up across folders, and a file holding only those lists adds to them without replacing the server's definition. Secrets are references, `{"credential": N}` or `{"keyring": {...}}`, in `env` or, for a url server, `headers` |
| `hypr-mcp sync \| list \| run <name> \| headers <name>` | writes the registry into Claude Code and Gemini CLI (runs at login and on change); `denyTools` become Claude Code deny rules, `rootTools` and `askEveryTime` become Claude Code ask rules (they beat allow rules and auto mode; headless runs refuse them), and all three become Gemini `excludeTools`; a url server with secret headers gets `hypr-mcp headers <name>` as its Claude Code `headersHelper` and no Gemini entry |
| `~/.config/atomic-hyprland/agent/permissions.json` | the "always allow" rules you chose; delete a line to revoke it |
| `/etc/atomic-hyprland/agent-units`, `agent-etc` | root-owned lists of extra units and `/etc` files the agent may change |

Agent sessions load none of your own Claude Code settings (or a project's):
only the image's settings plus your rules, so a permissive personal setting
never skips an approval card. Your `~/.claude/CLAUDE.md` is passed in. Design:
`docs/superpowers/specs/2026-11-11-agentic-desktop-design.md`.

## Publishing and trust (Phase 3)

`.github/workflows/build.yml` runs on push to `main`, nightly at 03:00 UTC,
on pull requests (build and test only) and on manual dispatch. It calls the
same `just` recipes as the local loop, then publishes in a fixed order: push
the unique `<fedora>-<date>-<time>-<sha>` (or `dev-<branch>`) tag via
`build/ci-push.sh`, sign that digest with cosign 3.1.3 in the legacy
simple-signing format (the only one bootc, podman and skopeo verify), and only
then re-point `testing` at the same digest. `promote.yml` (see Promotion)
moves `stable`, `latest` and `<fedora>` weekly. No channel tag ever names an
unsigned image. Runs
on `main` are never cancelled mid-publish. A nightly publishes even when
nothing changed: the date is in the version label and the stamp, and the
runner has no layer cache, so every nightly is a new digest that machines
download and stage. The ghcr package must grant the
repository Write access under "Manage Actions access" for the job token to
push (one-time setting).

The image trusts only signed copies of itself: `/etc/containers/policy.json`
has a `sigstoreSigned` entry for `ghcr.io/danmwallace/atomic-hyprland` keyed
on `/etc/pki/containers/atomic-hyprland.pub` (the repo's `cosign.pub`), and
`registries.d/atomic-hyprland.yaml` makes clients fetch the signature. Other
registries keep the base's catch-all accept-anything rule, which is how the
Ollama image pulls.

Key material: private key in the GitHub secret `COSIGN_PRIVATE_KEY`, backup in
the control repo's `hypr_desktops` vault as `vault_atomic_hyprland_cosign_key`.
Rotation: generate a new pair, commit the new public key next to the old one,
add it to `keyPaths` in `build/30-policy.sh` and a `COPY` in the Containerfile,
let every machine upgrade once, swap the secret, then remove the old key.

Updates: `bootc-fetch-apply-updates.timer` runs `bootc upgrade` (stage only,
via a drop-in) one hour after boot and every eight hours after. The staged
image becomes the default at the next reboot. `bootc status` shows it as
`staged` while it waits. rpm-ostree's automatic timer is disabled.

Renovate (`renovate.json`) opens Monday PRs for the digests in
`build/images.env` (base and akmods grouped, Fedora version bumps disabled),
the pinned action shas, the Claude Code version and the Quadlet image tags.

## NVIDIA (Phase 4)

One image for every machine, always with the NVIDIA driver. It is inert
without the hardware: `hypr-test` has no GPU and runs the same image.

- **Where it comes from.** A first build stage brings in Universal Blue's
  prebuilt `akmods-nvidia-open` image, pinned by digest next to the base in
  `build/images.env`. `build/25-nvidia.sh` bind-mounts its RPMs and runs
  ublue's own `nvidia-install.sh`: kernel module, userspace driver,
  `nvidia-container-toolkit`, `egl-wayland`, `libva-nvidia-driver` and the
  SELinux module for GPU containers (`nvidia_container_t`, which turned out
  not to be needed: with CDI the device nodes inside the container are
  `container_file_t`, which the default `container_t` can open and mmap and
  `nvidia_container_t` can only open, so CUDA fails under it while
  `nvidia-smi` works). No 32-bit libraries. Three third-party
  repos are enabled only for that step (negativo17 `fedora-nvidia`, NVIDIA's
  toolkit repo, the `ublue-os/staging` COPR).
- **Kernel match.** The module is built for one exact kernel. `just
  check-kernel` compares the two images' labels; the build compares the
  module's kernel with the installed `kernel-core` and stops with `kernel
  mismatch: akmods built for X, image has Y`. Either failure means the two
  digests in `build/images.env` must be bumped together.
- **Kernel arguments** (`/usr/lib/bootc/kargs.d/00-nvidia.toml`):
  `rd.driver.blacklist=nouveau modprobe.blacklist=nouveau nvidia-drm.modeset=1`.
  bootc applies them on install, switch and upgrade.
- **No GPU, no failures.** `nvidia-persistenced` and `nvidia-cdi-refresh` carry
  `ConditionPathExists=/proc/driver/nvidia/version`, so they are skipped on
  machines without the card instead of failing.
- **Ollama on the GPU is per host.** The image's `ollama.container` has no GPU
  device, because podman will not start a container whose CDI device is
  missing. Set `hypr_desktop_ollama_gpu: true` for the host in
  ansible-homelab-cfg; the playbook writes
  `/etc/containers/systemd/ollama.container.d/10-nvidia.conf`.
- **Hyprland's NVIDIA environment is per machine** too: it goes in
  `~/.config/hypr/local.lua` (see the Alienware runbook), never in the image.
- `podman build` on its own fails with `Error: determining starting point for
  build: no FROM statement found`: `AKMODS_IMAGE` has no default, so the
  akmods stage has an empty `FROM`. Use `just build`, which passes the pinned
  pair.

## Apps on first boot

The image lists nine base apps in
`/usr/share/flatpak/preinstall.d/atomic-hyprland.preinstall`: LibreOffice,
Okular, Thunderbird, Obsidian, Bitwarden, Spotify, Vesktop (Discord), Boxes and
Steam. `atomic-hyprland-flatpak-preinstall.timer` runs `flatpak preinstall`
two minutes after boot and then hourly, so they install from Flathub in the
background (several GB; nothing in the boot waits for it). A run without
network finds nothing to do, so apps arrive within an hour of connecting.
To start now: `sudo systemctl start atomic-hyprland-flatpak-preinstall.service`;
to watch: `journalctl -fu atomic-hyprland-flatpak-preinstall.service`. They are not
baked into the image: bootc copies `/var` only at install, so baked-in apps
would never update.

- **Opting out:** uninstall the app (`flatpak uninstall <id>`); preinstall
  remembers and does not put it back.
- **Removing an app from the list uninstalls it on every machine** at its next
  boot, so trimming the list is a decision, not a tidy-up.
- Machine-specific apps (Dan's work apps, Nod) stay in ansible-homelab-cfg.

## Steam and controllers

Steam comes from the first-boot list above (Flathub's
`com.valvesoftware.Steam`). It brings its own 32-bit graphics libraries through
Flatpak's GL extensions (`GL32.nvidia-<ver>` on NVIDIA, Mesa otherwise), so the
image stays `MULTILIB=0`.

- **Controller rules are in the image.** A Flatpak cannot install host udev
  rules, and Steam Input reads DualShock/DualSense, Switch Pro and Steam
  Controllers through `hidraw`. The image installs Fedora's `steam-devices`
  (Valve's `60-steam-input.rules` and `60-steam-vr.rules`, no dependencies),
  so they update with the image. Xbox and generic pads work without them,
  through the kernel's `xpad`.
- **What the rules grant.** They tag the listed controllers' device nodes, and
  `/dev/uinput`, `uaccess`: the user at the seat can read them, and any
  program running as that user can create virtual input devices (Steam needs
  that to remap a controller into a keyboard or mouse).
- **Performance profile while a game runs.** `atomic-hyprland-game-profile`, a
  user unit, watches Hyprland for `steam_app_*` windows. The first one switches
  tuned-ppd to `performance` (on the Alienware, the firmware's performance fan
  and power profile); the last one closing puts back the profile you had. Pick
  another profile mid-game (the bar's power-profile button) and it is left
  alone. Each switch is logged: `journalctl --user -t game-profile`. Turn it
  off with `systemctl --user mask atomic-hyprland-game-profile.service`.

## VM runbook

```bash
just qcow2   # pulls the CI-published :testing; merge to main first
cd ~/Code/Infrastructure/tofu-homelab-cfg/libvirt-srv01
tofu plan -out tfplan && tofu apply tfplan
virt-viewer -c qemu+ssh://dwallace@10.10.99.4/system hypr-test
```

To re-upload a new qcow2, replace the base volume **and** the VM's root disk and
domain in one apply. Replacing only the base leaves the copy-on-write overlay
"updated in-place" on top of a different backing file (verified with
`tofu plan -replace`), which corrupts the guest:

```bash
tofu plan -out tfplan \
  -replace='libvirt_volume.atomic_hyprland_base[0]' \
  -replace='module.vm["hypr-test"].libvirt_volume.root' \
  -replace='module.vm["hypr-test"].libvirt_domain.this'
tofu apply tfplan
```

Day-to-day updates do not need this: push a new image and run `sudo bootc upgrade`
in the VM instead.

The VM's `~/.config/hypr/local.lua` carries the virtual-monitor and software
rendering settings; it is never managed by the image:

```lua
hl.monitor({ output = "Virtual-1", mode = "preferred", position = "auto", scale = 1 })
hl.config({ cursor = { no_hardware_cursors = true } })
hl.env("WLR_RENDERER_ALLOW_SOFTWARE", "1")
```

First graphical login needs a password: `ssh dwallace@192.168.70.14 sudo passwd dwallace`.

### Phase 3 verification (hypr-test, as root)

1. First signed upgrade: `bootc upgrade && systemctl reboot`. Then `bootc
   status` shows the new version booted; `jq
   '.transports.docker["ghcr.io/danmwallace/atomic-hyprland"]'
   /etc/containers/policy.json` shows `sigstoreSigned`; `systemctl is-enabled
   bootc-fetch-apply-updates.timer rpm-ostreed-automatic.timer` prints
   `enabled` then `disabled`.
2. Positive: `cosign verify --new-bundle-format=false --key
   /etc/pki/containers/atomic-hyprland.pub ghcr.io/danmwallace/atomic-hyprland:stable`.
3. Negative, read-only: `skopeo copy
   docker://ghcr.io/danmwallace/atomic-hyprland:44-20261004-7018d1e
   dir:/tmp/unsigned` must fail with a signature error (that tag predates
   signing and is kept for this).
4. Negative, real path: `bootc switch
   ghcr.io/danmwallace/atomic-hyprland:44-20261004-7018d1e` must fail at the
   pull; `bootc status` unchanged. If it ever staged: `bootc switch
   ghcr.io/danmwallace/atomic-hyprland:stable`.
5. Rollback: `bootc rollback && systemctl reboot`; the Phase 2 image boots,
   `curl -s 127.0.0.1:11434/api/tags` answers; `bootc rollback && systemctl
   reboot` again returns to the signed image without a download.
6. Timer: `systemctl list-timers bootc-fetch-apply-updates.timer` shows a next
   run. After a newer CI build: `systemctl start
   bootc-fetch-apply-updates.service`, then `bootc status` shows a staged
   deployment and `uptime` shows no reboot.

### Alienware rebase (from Bazzite; done 2026-11-07)

The Alienware is an m15 R3 laptop (172.16.20.14 on Wi-Fi, RTX 2070 Mobile plus
an Intel iGPU with no outputs, LUKS root on btrfs with `home` and `var`
subvolumes). It ran base Bazzite with NVIDIA drivers, itself a bootc image, so
no reinstall was needed. `/var` and `/home` are kept in both directions.
Someone must be at the machine: the LUKS passphrase is typed at every boot.
The steps below are what actually worked; deviations from the plan are noted
inline.

0. Pre-flight on Bazzite, read-only:

   ```bash
   rpm-ostree status          # layered packages or overrides? remove with: rpm-ostree reset
   sudo bootc status          # note the transport: ostree-image-signed or ostree-unverified-registry
   df -h /boot                # our kernel+initramfs set is ~350 MB; two sets must fit
   lspci | grep -Ei "vga|3d"  # is an integrated GPU active as well?
   systemctl is-enabled sshd  # the playbook needs it
   flatpak list
   mokutil --sb-state         # Secure Boot?
   ```

   If `rpm-ostree status` shows `LayeredPackages`, `bootc switch` will refuse
   ("local rpm-ostree modifications"). Either `rpm-ostree reset` and reboot
   first, or do the switch with rpm-ostree in one go (what was done; same
   transport and policy as `bootc switch --enforce-container-sigpolicy`):

   ```bash
   sudo rpm-ostree rebase --uninstall <pkg>... ostree-image-signed:docker://ghcr.io/danmwallace/atomic-hyprland:stable
   ```

   Caveat of that path: only bootc reads `/usr/lib/bootc/kargs.d`, so the
   three NVIDIA kargs are missing until the first `bootc upgrade` deploys
   through bootc. Nothing breaks meanwhile (the driver's modprobe.d defaults
   cover both), but check `/proc/cmdline` after that upgrade. Also keep the
   laptop from suspending during the pull: run it under
   `systemd-inhibit --what=sleep:idle` (a KDE idle timeout killed the first
   attempt).

   If Secure Boot is enabled, the NVIDIA module (signed with ublue's akmods
   key) loads only if that key is enrolled: `mokutil --test-key
   /etc/pki/akmods/certs/akmods-ublue.der` must say it is already enrolled
   (it is, if Bazzite's own NVIDIA driver works). Otherwise enrol it first, or
   expect a desktop on software rendering and no `nvidia-smi`, with **no
   failed unit** to point at it: the two NVIDIA services simply skip.

1. Make the first pull verified. Bazzite most likely accepts any image from
   an unlisted registry, so without this the switch pulls ours unchecked. From
   a checkout of this repo, on the Alienware:

   ```bash
   sudo install -m 0644 cosign.pub /etc/pki/containers/atomic-hyprland.pub
   sudo install -m 0644 files/etc/containers/registries.d/atomic-hyprland.yaml /etc/containers/registries.d/
   sudo cp /etc/containers/policy.json /etc/containers/policy.json.bazzite
   sudo jq '.transports.docker["ghcr.io/danmwallace/atomic-hyprland"] = [{"type":"sigstoreSigned","keyPaths":["/etc/pki/containers/atomic-hyprland.pub"],"signedIdentity":{"type":"matchRepository"}}]' \
       /etc/containers/policy.json.bazzite | sudo tee /etc/containers/policy.json >/dev/null
   ```

   No flag loosens a policy refusal; `--enforce-container-sigpolicy` only
   tightens.

2. Switch and reboot. `bootc switch` inherits the current deployment's
   transport, and policy.json is only consulted on the signed transport, so
   force it:

   ```bash
   sudo bootc switch --enforce-container-sigpolicy ghcr.io/danmwallace/atomic-hyprland:stable
   sudo systemctl reboot
   ```

   A refusal here ("A signature was required, but no signature exists", or a
   key mismatch) is the policy working: check step 1 before anything else.

3. Verify:

   ```bash
   sudo bootc status                 # ours booted, transport ostree-image-signed, Bazzite as rollback
   nvidia-smi                        # lists the RTX 2070
   systemctl --failed                # empty
   cat /proc/cmdline                 # has our three arguments; Bazzite's own kargs carry over too, duplicates are harmless
   ```

   Expect one failed unit on a Bazzite-born host: `systemd-remount-fs`,
   because Bazzite's `/etc/fstab` (kept, it mounts the `home` and `var`
   subvolumes) has a line for `/` that cannot remount a composefs root
   (`overlay: No changes allowed in reconfigure`). Delete that one line.

   Then log in through SDDM to a Hyprland session.

   Then let the image own the trust files again. ostree keeps any `/etc`
   file that differs from the image, so the three files pre-seeded in step 1
   would otherwise shadow every future image change (a key rotation would
   strand this machine):

   ```bash
   sudo cp /usr/etc/containers/policy.json /etc/containers/policy.json
   sudo cp /usr/etc/pki/containers/atomic-hyprland.pub /etc/pki/containers/
   sudo cp /usr/etc/containers/registries.d/atomic-hyprland.yaml /etc/containers/registries.d/
   sudo ostree admin config-diff | grep -E "policy.json|atomic-hyprland"   # prints nothing
   ```

4. Create `~/.config/hypr/local.lua` (never managed by the image) before the
   first graphical login:

   ```lua
   hl.env("LIBVA_DRIVER_NAME", "nvidia")
   hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
   hl.env("NVD_BACKEND", "direct")
   hl.config({ cursor = { no_hardware_cursors = true } })
   ```

   Do not set `AQ_DRM_DEVICES` unless Hyprland picks the wrong card: Aquamarine
   skips a card without KMS outputs on its own, and it splits the variable on
   `:`, so a `/dev/dri/by-path/pci-0000:01:00.0-card` value is read as three
   nonexistent devices and the session dies with "Found no gpus to use"
   (crash reports under `~/.cache/hyprland/`). If it is ever needed, use a
   `/dev/dri/cardN` path and accept that the number can change.

5. In ansible-homelab-cfg: add `alienware` (172.16.20.14) to `hypr_desktops`,
   create `host_vars/alienware/ollama.yml` with `hypr_desktop_ollama_gpu: true`,
   and run `playbooks/fedora-hypr-desktop.yml --limit alienware` (use `--check
   --skip-tags hermes` for the first dry run). Then:

   ```bash
   sudo podman exec ollama nvidia-smi   # the GPU inside the container
   sudo podman logs ollama | grep -i -E "cuda|gpu"
   ```

   If Ollama reports CPU only while `nvidia-smi` works inside the container,
   it is the SELinux domain: the drop-in must not set
   `SecurityLabelType=nvidia_container_t` (see the NVIDIA section). Under
   `container_t` the model loads into VRAM; qwen2.5-coder:7b ran at 60 tok/s
   on the RTX 2070 against 9.7 on the CPU.

6. Way back: `sudo bootc rollback && sudo systemctl reboot` returns to
   Bazzite. Restore `/etc/containers/policy.json.bazzite` if you stay there.
