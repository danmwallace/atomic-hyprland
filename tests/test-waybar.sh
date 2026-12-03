#!/usr/bin/bash
# Host-side: bash tests/test-waybar.sh (from the repo root)
# The quiet bar: strict JSON, glyph-only defaults, theme include lines, session units,
# and the indicator scripts with and without the hardware they report on.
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
cfg=files/usr/share/atomic-hyprland/waybar/config.jsonc
thin=$skel/waybar/config.jsonc
units=files/usr/lib/systemd/user
libexec=files/usr/libexec/atomic-hyprland

check jq -e . "$cfg"
check bash -c 'jq -e ".\"modules-left\" == [\"hyprland/workspaces\",\"hyprland/window\"] and .\"modules-center\" == [\"clock\"]" '"$cfg"
check bash -c 'jq -e ".\"modules-right\" == [\"group/tray-drawer\",\"bluetooth\",\"network\",\"pulseaudio\",\"cpu\",\"memory\",\"custom/gpu\",\"custom/claude\",\"custom/agent\",\"power-profiles-daemon\",\"battery\",\"idle_inhibitor\",\"custom/notifications\",\"custom/power\"]" '"$cfg"
check bash -c 'jq -e ".layer == \"top\" and .position == \"top\" and .height == 30 and .\"margin-top\" == 8 and .\"margin-left\" == 8 and .\"margin-right\" == 8 and .reload_style_on_change == true" '"$cfg"
# waybar: the FIRST definition wins across includes, so the skel file is thin and
# names the local file before the shipped config
check jq -e . "$thin"
check bash -c 'jq -e ".include == [\"~/.config/waybar/local.jsonc\", \"/usr/share/atomic-hyprland/waybar/config.jsonc\"] and (keys | length) == 1" '"$thin"
# waybar formats dates with fmt's chrono, which has no glibc %-d flag (it rejects the whole format)
check bash -c '! jq -r ".clock.format" '"$cfg"' | grep -q "%-"'
check bash -c 'jq -r ".clock.format" '"$cfg"' | grep -q "%H:%M"'
check bash -c '! jq -e ".include" '"$cfg"' >/dev/null'
# glyph-only default formats: no numbers in the right-hand modules' default format
check bash -c 'for m in cpu memory battery network pulseaudio bluetooth; do jq -er ".\"$m\".format" '"$cfg"' | grep -qE "\{(capacity|usage|percentage|volume|essid|ipaddr|signalStrength)" && exit 1; done; exit 0'
# ...but the numbers are in the tooltips
check bash -c 'jq -er ".cpu.\"tooltip-format\"" '"$cfg"' | grep -q "{usage}"'
check bash -c 'jq -er ".memory.\"tooltip-format\"" '"$cfg"' | grep -q "{used"'
check bash -c 'jq -er ".battery.\"tooltip-format\"" '"$cfg"' | grep -q "{capacity}"'
check bash -c 'jq -er ".\"custom/gpu\".exec" '"$cfg"' | grep -q "/usr/libexec/atomic-hyprland/waybar/gpu"'
check bash -c 'jq -e ".\"custom/gpu\".\"return-type\" == \"json\"" '"$cfg"
check bash -c 'jq -e ".battery.states.critical == 15 and .battery.states.warning == 30" '"$cfg"
check bash -c 'jq -er ".\"custom/power\".\"on-click\"" '"$cfg"' | grep -qx hypr-power'
# the agent indicator: visible only while an agent works; click stops every session
check bash -c 'jq -er ".\"custom/agent\".\"on-click\"" '"$cfg"' | grep -qx "hypr-agent stop"'
check bash -c 'jq -er ".\"custom/agent\".\"on-click-right\"" '"$cfg"' | grep -qx "hypr-agent review"'
check bash -c 'jq -e ".\"custom/agent\".signal == 10 and .\"custom/agent\".\"return-type\" == \"json\"" '"$cfg"
check test -x files/usr/libexec/atomic-hyprland/waybar/agent
check grep -q '#custom-agent.pending' $skel/waybar/style.css
# Terminal popups go through hypr-terminal (Ghostty, or Alacritty on GPUs Ghostty cannot run).
# The network click opens nmtui, which scans and joins WiFi; nm-connection-editor cannot scan.
check bash -c 'jq -er ".network.\"on-click\"" '"$cfg"' | grep -qx "hypr-terminal -e nmtui"'
check bash -c 'jq -er ".bluetooth.\"on-click\"" '"$cfg"' | grep -qx "hypr-terminal -e bluetoothctl"'
check bash -c 'jq -er ".cpu.\"on-click\", .memory.\"on-click\"" '"$cfg"' | grep -vqx "hypr-terminal -e btop" && exit 1 || exit 0'
check bash -c 'jq -e ".\"hyprland/workspaces\".\"persistent-workspaces\".\"*\" == 5" '"$cfg"
check bash -c 'jq -e ".\"group/tray-drawer\".modules[0] == \"custom/tray-toggle\" and (.\"group/tray-drawer\".modules | index(\"tray\")) != null" '"$cfg"
check bash -c '! jq -e ".\"custom/media\" or .\"custom/updates\" or .backlight or .\"hyprland/submap\"" '"$cfg"' >/dev/null'
check bash -c 'head -1 '"$skel"'/waybar/style.css | grep -qx "@import \"../atomic-hyprland/current/theme/waybar.css\";"'
check bash -c 'tail -1 '"$skel"'/waybar/style.css | grep -qx "@import \"local.css\";"'
check grep -q '#battery.charging' $skel/waybar/style.css
check grep -q '#battery.critical' $skel/waybar/style.css
check grep -q '#custom-gpu.critical' $skel/waybar/style.css
check grep -q '#pulseaudio.muted' $skel/waybar/style.css
check grep -q '#network.disconnected' $skel/waybar/style.css
check grep -q '#idle_inhibitor.activated' $skel/waybar/style.css
check grep -q 'FiraCode Nerd Font' $skel/waybar/style.css
check grep -q 'border-radius: 3px' $skel/waybar/style.css
check jq -e . $skel/waybar/local.jsonc
check test -f $skel/waybar/local.css
# theme template defines the colours the stylesheet uses
for c in background surface foreground foreground_dim accent accent_dim warning critical; do
    check grep -q "^@define-color $c " files/usr/share/atomic-hyprland/themed/waybar.css.tpl
done
check grep -q '@define-color background {{ background_alt }};' files/usr/share/atomic-hyprland/themed/waybar.css.tpl

# indicator scripts emit valid JSON with and without hardware (Review Focus 5)
bin=$(mktemp -d); fakeproc=$(mktemp -d); mkdir -p "$fakeproc/driver/nvidia"; echo x > "$fakeproc/driver/nvidia/version"
printf '#!/bin/sh\necho 71\n' > "$bin/nvidia-smi"; chmod +x "$bin/nvidia-smi"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" HWMON_ROOT="$(mktemp -d)" PCI_ROOT="$(mktemp -d)" '"$libexec"'/waybar/gpu | jq -e ".percentage == 71 and .class == \"warm\" and .text == \"󰢮\" and (.tooltip | test(\"gpu 71\"))"'
printf '#!/bin/sh\necho 84\n' > "$bin/nvidia-smi"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" HWMON_ROOT="$(mktemp -d)" PCI_ROOT="$(mktemp -d)" '"$libexec"'/waybar/gpu | jq -e ".class == \"critical\" and .percentage == 84"'
# no card: the CPU path, still JSON (hwmon root overridable for the test)
fakesys=$(mktemp -d); mkdir -p "$fakesys/hwmon0"; echo coretemp > "$fakesys/hwmon0/name"; echo 45000 > "$fakesys/hwmon0/temp1_input"
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e ".percentage == 45 and .class == \"normal\" and (.tooltip | test(\"cpu 45\"))"'
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="$(mktemp -d)" '"$libexec"'/waybar/gpu | jq -e ".text and .tooltip"'   # nothing readable at all: still JSON
# a runtime-suspended dGPU must not be woken by nvidia-smi every 5 s: fall back to the CPU reading
pci=$(mktemp -d); mkdir -p "$pci/0000:01:00.0/power"; echo 0x030000 > "$pci/0000:01:00.0/class"; echo 0x10de > "$pci/0000:01:00.0/vendor"; echo suspended > "$pci/0000:01:00.0/power/runtime_status"
printf '#!/bin/sh\necho woke > %s/woke; echo 71\n' "$bin" > "$bin/nvidia-smi"; rm -f "$bin/woke"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e ".percentage == 45 and (.tooltip | test(\"cpu\"))" && ! test -e '"$bin"'/woke'
echo active > "$pci/0000:01:00.0/power/runtime_status"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e ".percentage == 71" && test -e '"$bin"'/woke'
# CPU and GPU both in the tooltip; class from the hotter one; alt carries both numbers
printf '#!/bin/sh\necho 71\n' > "$bin/nvidia-smi"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"cpu 45 °C\")) and (.tooltip | test(\"gpu 71 °C\")) and .class == \"warm\" and .percentage == 71 and (.alt | test(\"45°\")) and (.alt | test(\"71°\"))"'
# hot CPU, cool GPU: still critical
hot=$(mktemp -d); mkdir -p "$hot/hwmon0"; echo coretemp > "$hot/hwmon0/name"; echo 86000 > "$hot/hwmon0/temp1_input"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$hot"'" '"$libexec"'/waybar/gpu | jq -e ".class == \"critical\" and .percentage == 86"'
# fans: labelled and unlabelled, 0 rpm is a real reading
fans=$(mktemp -d); cp -r "$fakesys/hwmon0" "$fans/"; mkdir -p "$fans/hwmon1" "$fans/hwmon2"
echo dell_smm > "$fans/hwmon1/name"; echo 2400 > "$fans/hwmon1/fan1_input"; echo "Processor Fan" > "$fans/hwmon1/fan1_label"
echo alienware_wmi > "$fans/hwmon2/name"; echo 0 > "$fans/hwmon2/fan1_input"
# both drivers report the same fans on Alienwares: alienware_wmi wins (its max rpm is right), dell_smm is the fallback
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$fans"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"fan1 0 rpm\")) and (.tooltip | test(\"Processor Fan\") | not)"'
dellonly=$(mktemp -d); cp -r "$fakesys/hwmon0" "$fans/hwmon1" "$dellonly/"
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$dellonly"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"Processor Fan 2400 rpm\"))"'
# driver 620+ reports a decimal temperature (52.75): round it, don't drop it
printf '#!/bin/sh\necho 52.75\n' > "$bin/nvidia-smi"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"gpu 53 °C\")) and (.alt | test(\"53°\"))"'
printf '#!/bin/sh\necho 71\n' > "$bin/nvidia-smi"
# no fan hwmon (Framework): no rpm line at all
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"rpm\")) | not"'
# sleeping card: says so instead of hiding it
echo suspended > "$pci/0000:01:00.0/power/runtime_status"
check bash -c 'PATH="'"$bin"':$PATH" GPU_PROC_ROOT="'"$fakeproc"'" PCI_ROOT="'"$pci"'" HWMON_ROOT="'"$fakesys"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"gpu asleep\")) and (.alt | test(\"71\") | not)"'
echo active > "$pci/0000:01:00.0/power/runtime_status"
# flaky reads (dell_smm SMM calls can fail): skip the bad file, keep every other reading
flaky=$(mktemp -d); mkdir -p "$flaky/hwmon0" "$flaky/hwmon1" "$flaky/hwmon2"
echo coretemp > "$flaky/hwmon0/name"; : > "$flaky/hwmon0/temp1_input"
echo dell_smm > "$flaky/hwmon1/name"; : > "$flaky/hwmon1/fan1_input"; echo 2400 > "$flaky/hwmon1/fan2_input"
echo coretemp > "$flaky/hwmon2/name"; echo 50000 > "$flaky/hwmon2/temp1_input"
check bash -c 'GPU_PROC_ROOT="$(mktemp -d)" HWMON_ROOT="'"$flaky"'" '"$libexec"'/waybar/gpu | jq -e "(.tooltip | test(\"cpu 50 °C\")) and (.tooltip | test(\"fan2 2400 rpm\")) and (.tooltip | test(\"fan1\") | not)"'
# a warm style exists next to critical
check grep -q '#custom-gpu.warm' $skel/waybar/style.css
# power profiles: tuned-ppd speaks the PPD D-Bus API; glyph-only, profile in the tooltip, click cycles (module default)
check bash -c 'jq -e ".\"power-profiles-daemon\" | .format == \"{icon}\" and .tooltip == true and (.\"tooltip-format\" | test(\"{profile}\")) and (.\"format-icons\" | has(\"performance\") and has(\"balanced\") and has(\"power-saver\"))" '"$cfg"
check grep -q '#power-profiles-daemon.performance' $skel/waybar/style.css
# notifications: swaync's own client feeds the bell (unread, do-not-disturb) and opens its panel
check bash -c 'jq -e ".\"custom/notifications\" | .exec == \"swaync-client -swb\" and .\"return-type\" == \"json\" and .\"restart-interval\" > 0" '"$cfg"
check bash -c 'jq -e ".\"custom/notifications\" | .\"on-click\" == \"swaync-client -t -sw\" and .\"on-click-right\" == \"swaync-client -d -sw\" and .\"on-click-middle\" == \"swaync-client -C -sw\"" '"$cfg"
check bash -c 'jq -e ".\"custom/notifications\".\"format-icons\" | has(\"none\") and has(\"notification\") and has(\"dnd-none\") and has(\"dnd-notification\")" '"$cfg"
check bash -c '! test -e '"$libexec"'/waybar/notifications'
check bash -c '! grep -rq makoctl files/ build/'

# swaync: popups time out into the panel; critical ones (approval cards) stay up
conf=files/etc/xdg/swaync/config.json
check jq -e '.timeout == 6 and ."timeout-low" == 4 and ."timeout-critical" == 0' $conf
check jq -e '.positionX == "right" and .positionY == "top"' $conf
check jq -e '.widgets == ["title", "dnd", "notifications"]' $conf
check jq -e '."notification-2fa-action" == false' $conf   # no COPY "1234" buttons on cards that quote PIDs
check test "$(sed -n 2p $skel/swaync/style.css)" = '@import url("../atomic-hyprland/current/theme/swaync.css");'
check test "$(tail -1 $skel/swaync/style.css)" = '@import url("local.css");'
check test -f $skel/swaync/local.css
tpl=files/usr/share/atomic-hyprland/themed/swaync.css.tpl
check grep -q -- '--noti-border-color: {{ accent }};' $tpl
check grep -q 'border-color: {{ critical }};' $tpl
check grep -q 'border-radius: 3px' $tpl
# mako is gone; its theme link retires from existing homes, the user's local file stays
check bash -c '! test -e files/usr/share/atomic-hyprland/themed/mako.ini.tpl && ! test -e files/usr/share/atomic-hyprland/mako && ! test -e '"$skel"'/mako'
check grep -qx .config/mako/config files/usr/share/atomic-hyprland/skel.retired
check bash -c '! grep -qx .config/mako/local files/usr/share/atomic-hyprland/skel.retired'
# a theme switch reloads swaync's CSS instead of restarting it (which would drop the notifications)
check grep -q 'try-reload-or-restart swaync.service' files/usr/bin/hypr-theme
check bash -c '! grep -q mako files/usr/bin/hypr-theme'

# session units: waybar, swaync and hypridle ship their own graphical-session units in
# their RPMs (checked in the image smoke test); the repo adds swaybg and the battery timer.
check bash -c '! test -e '"$units"'/waybar.service && ! test -e '"$units"'/swaync.service && ! test -e '"$units"'/hypridle.service'
check grep -q '^WantedBy=graphical-session.target' $units/swaybg.service
check grep -q '^PartOf=graphical-session.target' $units/swaybg.service
check grep -q '^After=graphical-session.target' $units/swaybg.service
check grep -q '^WantedBy=graphical-session.target' $units/atomic-hyprland-battery.timer
check grep -q 'current/background' $units/swaybg.service
check grep -q '^Restart=on-failure' $units/swaybg.service
check grep -q 'ConditionPathExistsGlob=/sys/class/power_supply/BAT' $units/atomic-hyprland-battery.service
check grep -q '^OnUnitActiveSec=2min' $units/atomic-hyprland-battery.timer
check test -x $libexec/battery-warn
# battery-warn: notifies once below 15 %, resets when charging (fake sysfs)
fakebat=$(mktemp -d); mkdir -p "$fakebat/BAT1"; echo 12 > "$fakebat/BAT1/capacity"; echo Discharging > "$fakebat/BAT1/status"
printf '#!/bin/sh\necho "$@" >> %s/notify.log\n' "$bin" > "$bin/notify-send"; chmod +x "$bin/notify-send"; rm -f "$bin/notify.log"
check bash -c 'PATH="'"$bin"':$PATH" POWER_SUPPLY_ROOT="'"$fakebat"'" BATTERY_WARN_STATE="'"$fakebat"'/state" '"$libexec"'/battery-warn; grep -q -- "-u critical" '"$bin"'/notify.log'
check bash -c 'PATH="'"$bin"':$PATH" POWER_SUPPLY_ROOT="'"$fakebat"'" BATTERY_WARN_STATE="'"$fakebat"'/state" '"$libexec"'/battery-warn; test "$(grep -c critical '"$bin"'/notify.log)" = 1'   # not twice
check bash -c 'echo Charging > '"$fakebat"'/BAT1/status; PATH="'"$bin"':$PATH" POWER_SUPPLY_ROOT="'"$fakebat"'" BATTERY_WARN_STATE="'"$fakebat"'/state" '"$libexec"'/battery-warn; ! test -e '"$fakebat"'/state'
check bash -c '! grep -qE "waybar|swaybg|hypridle|mako|swaync" files/usr/share/atomic-hyprland/hypr/autostart.lua'
# hypridle: lock at 5 min, dpms at 10, battery-only suspend at 20, locks before sleep, local include
check grep -q 'timeout = 300' $skel/hypr/hypridle.conf
check grep -q 'timeout = 600' $skel/hypr/hypridle.conf
check grep -q 'timeout = 1200' $skel/hypr/hypridle.conf
check grep -q 'before_sleep_cmd = loginctl lock-session' $skel/hypr/hypridle.conf
check grep -q 'source = ~/.config/hypr/hypridle.local.conf' $skel/hypr/hypridle.conf
# Hyprland 0.57 runs Lua: `hyprctl dispatch dpms on` is a Lua syntax error now, and
# hl.dsp.dpms("on") toggles; only the table form sets a state. After sleep the panel
# is cycled off and on: the NVIDIA eDP can come back with a CRTC that rejects every
# commit, and a fresh modeset clears it (Alienware, 2026-11-11).
check bash -c '! grep -rnE "hyprctl dispatch [a-z]" files/'
check grep -qF "after_sleep_cmd = hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })' && sleep 1 && hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'" $skel/hypr/hypridle.conf
check grep -qF "on-timeout = hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'" $skel/hypr/hypridle.conf
check grep -qF "on-resume = hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'" $skel/hypr/hypridle.conf
check bash -c 'jq -er ".\"hyprland/workspaces\".\"on-scroll-up\"" '"$cfg"' | grep -qF "hyprctl dispatch '"'"'hl.dsp.focus({ workspace = \"e-1\" })'"'"'"'
check bash -c 'jq -er ".\"hyprland/workspaces\".\"on-scroll-down\"" '"$cfg"' | grep -qF "hyprctl dispatch '"'"'hl.dsp.focus({ workspace = \"e+1\" })'"'"'"'
check test -f $skel/hypr/hypridle.local.conf
# ownership lists
check bash -c 'for f in .config/waybar/local.jsonc .config/waybar/local.css .config/swaync/local.css .config/hypr/hypridle.local.conf; do grep -qx "$f" files/usr/share/atomic-hyprland/skel.local || exit 1; done'
check bash -c 'for f in .config/waybar/config .config/waybar/mediaplayer.py; do grep -qx "$f" files/usr/share/atomic-hyprland/skel.retired || exit 1; done'
check grep -q 'waybar.service swaync.service swaybg.service hypridle.service atomic-hyprland-battery.timer' build/40-finalize.sh
check bash -c 'grep -qx SwayNotificationCenter build/packages.txt && ! grep -qx mako build/packages.txt && grep -qx libnotify build/packages.txt'

exit "$fail"
