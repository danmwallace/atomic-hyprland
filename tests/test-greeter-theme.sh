#!/usr/bin/bash
# Host-side: bash tests/test-greeter-theme.sh (run from the repo root)
# greeter-theme copies the greeter colours and plain background of the user
# SDDM will preselect into the directory theme.conf.user points at. getent and
# setpriv are stubs on PATH: getent returns a test account, and setpriv runs
# the command unless it names a path under rootonly/, standing in for a file
# the user can't read, so the checks show every home read goes through it.
# Stub bodies are single-quoted on purpose (they expand when the stub runs).
# shellcheck disable=SC2016
set -uo pipefail

script="$PWD/files/usr/libexec/atomic-hyprland/greeter-theme"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/rootonly"

stub() {
    printf '#!/usr/bin/bash\necho "%s $*" >> "$STUB_CALLS"\n%s\n' "$1" "$2" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
}
stub getent '[ "$2" = "$STUB_USER" ] || exit 2; echo "$STUB_USER:x:$STUB_UID:$STUB_UID::$STUB_HOME:/bin/bash"'
stub setpriv 'while [ "$1" != "--" ]; do shift; done; shift
for a in "$@"; do case "$(readlink -f -- "$a" 2>/dev/null || echo "$a")" in */rootonly/*) echo "setpriv stub: permission denied: $a" >&2; exit 1 ;; esac; done
exec "$@"'

fail=0
ok() {
    if "$@" >/dev/null 2>&1; then echo "ok    $*"; else echo "FAIL  $*"; fail=1; fi
}

home="$tmp/home"
theme="$home/.config/atomic-hyprland/current/theme"
out="$tmp/out"
state="$tmp/state.conf"
good_conf() {
    mkdir -p "$theme/backgrounds"
    printf '%s\n' '# rendered' 'background_color=#1a1b26' 'background_alt=#16161e' 'surface=#24283b' \
        'foreground=#c0caf5' 'foreground_dim=#565f89' 'accent=#7aa2f7' 'critical=#f7768e' > "$theme/greeter.conf"
    printf '\x89PNG\r\n\x1a\nfake image data' > "$theme/backgrounds/00-plain.png"
}
reset() {
    rm -rf "$home" "$out"
    printf '[Last]\nSession=/usr/share/wayland-sessions/hyprland-uwsm.desktop\nUser=alice\n' > "$state"
    STUB_USER=alice STUB_UID=1000
    good_conf
}
run() {
    : > "$tmp/calls"
    rc=0
    output="$(PATH="$tmp/bin:$PATH" STUB_CALLS="$tmp/calls" STUB_USER="$STUB_USER" STUB_UID="$STUB_UID" \
        STUB_HOME="$home" GREETER_STATE_FILE="$state" GREETER_OUT_DIR="$out" bash "$script" 2>&1)" || rc=$?
    calls="$(cat "$tmp/calls")"
}

# 1. the good case: colours, background copied, permissions the sddm user can read
reset; run
ok test "$rc" = 0
ok test -f "$out/theme.conf"
ok grep -qx '\[General\]' "$out/theme.conf"
ok grep -qx 'accent=#7aa2f7' "$out/theme.conf"
ok grep -qx 'background_color=#1a1b26' "$out/theme.conf"
ok grep -qx 'critical=#f7768e' "$out/theme.conf"
ok grep -qx "background=$out/background.png" "$out/theme.conf"
ok cmp "$theme/backgrounds/00-plain.png" "$out/background.png"
ok test "$(stat -c %a "$out")" = 755
ok test "$(stat -c %a "$out/theme.conf")" = 644
ok test "$(stat -c %a "$out/background.png")" = 644
ok test -z "$(find "$out" -name '.new.*')"
ok grep -q alice <<< "$output"
# every read of the home went through setpriv as the user
ok grep -q -- "setpriv --reuid=1000 --regid=1000 --init-groups -- .*greeter.conf" <<< "$calls"
ok grep -q -- "setpriv --reuid=1000 --regid=1000 --init-groups -- .*00-plain.png" <<< "$calls"
# only the known keys plus background, nothing carried over from the user's file
printf 'font=Evil\nbackground=/etc/shadow\nInputMethod=qtvirtualkeyboard\n' >> "$theme/greeter.conf"; run
ok test "$rc" = 0
ok bash -c "diff <(grep -oE '^[A-Za-z_]+' '$out/theme.conf' | sort) <(printf '%s\n' accent background background_alt background_color critical foreground foreground_dim surface | sort)"
ok grep -qx "background=$out/background.png" "$out/theme.conf"

# 2. a user name is read only from [Last]
reset; printf '[Autologin]\nUser=mallory\n[Last]\nUser=alice\n' > "$state"; run
ok grep -qx 'accent=#7aa2f7' "$out/theme.conf"
ok grep -q 'getent passwd alice' <<< "$calls"

# 3. nothing to go on: no state file, no last user, unknown or system account, odd name
for case in nostate emptyuser unknown system oddname; do
    reset
    case "$case" in
        nostate) rm -f "$state" ;;
        emptyuser) printf '[Last]\nUser=\n' > "$state" ;;
        unknown) STUB_USER=bob ;;
        system) STUB_UID=999 ;;
        oddname) printf '[Last]\nUser=../../root\n' > "$state" ;;
    esac
    run
    ok test "$rc" = 0
    ok test ! -e "$out/theme.conf"
done

# 4. a bad file leaves the last good one in place
for case in badcolour missingkey symlink nofile; do
    reset; run
    cp "$out/theme.conf" "$tmp/before"
    case "$case" in
        badcolour) sed -i 's/^accent=.*/accent=red/' "$theme/greeter.conf" ;;
        missingkey) sed -i '/^critical=/d' "$theme/greeter.conf" ;;
        symlink) echo 'accent=#000000' > "$tmp/rootonly/secret"; ln -sfn "$tmp/rootonly/secret" "$theme/greeter.conf" ;;
        nofile) rm -f "$theme/greeter.conf" ;;
    esac
    run
    ok test "$rc" = 0
    ok cmp "$tmp/before" "$out/theme.conf"
done

# 5. a background that isn't a usable PNG: colours still follow, plain colour behind
for case in notpng toobig symlink missing; do
    reset
    case "$case" in
        notpng) echo 'not an image' > "$theme/backgrounds/00-plain.png" ;;
        toobig) printf '\x89PNG\r\n\x1a\n' > "$theme/backgrounds/00-plain.png"; truncate -s 33M "$theme/backgrounds/00-plain.png" ;;
        symlink) printf '\x89PNG\r\n\x1a\nsecret' > "$tmp/rootonly/img.png"; ln -sfn "$tmp/rootonly/img.png" "$theme/backgrounds/00-plain.png" ;;
        missing) rm -f "$theme/backgrounds/00-plain.png" ;;
    esac
    mkdir -p "$out"; echo stale > "$out/background.png"
    run
    ok test "$rc" = 0
    ok grep -qx 'accent=#7aa2f7' "$out/theme.conf"
    ok grep -qx 'background=' "$out/theme.conf"
    ok test ! -e "$out/background.png"
done

# 6. the image wiring: the unit runs before SDDM and is enabled, SDDM's .user file points here
unit=files/usr/lib/systemd/system/atomic-hyprland-greeter-theme.service
ok test -x "$script"
ok grep -qx 'Type=oneshot' "$unit"
ok grep -qx 'ExecStart=/usr/libexec/atomic-hyprland/greeter-theme' "$unit"
ok grep -qE '^Before=.*display-manager\.service' "$unit"
ok grep -qx 'WantedBy=graphical.target' "$unit"
ok grep -qE '^TimeoutStartSec=[0-9]+s?$' "$unit"
ok grep -qx 'systemctl enable atomic-hyprland-greeter-theme.service' build/40-finalize.sh
ok test "$(readlink files/usr/share/sddm/themes/atomic-hyprland/theme.conf.user)" = /var/lib/atomic-hyprland/greeter/theme.conf
# the rendered greeter.conf carries exactly the colour keys theme.conf.tpl has, so both agree
tpl=files/usr/share/atomic-hyprland/themed/greeter.conf.tpl
ok bash -c "diff <(grep -oE '^[a-z_]+=\{\{' $tpl | sort) <(grep -oE '^[a-z_]+=\{\{' files/usr/share/sddm/themes/atomic-hyprland/theme.conf.tpl | sort)"
ok bash -c "PATH=\$PWD/files/usr/bin:\$PATH hypr-theme render $tpl files/usr/share/atomic-hyprland/themes/tokyo-night/colors.toml | grep -qx 'accent=#7aa2f7'"

exit "$fail"
