#!/usr/bin/bash
# Host-side: bash tests/test-game-profile.sh (from the repo root)
# game-profile: Steam game windows switch tuned-ppd to performance; the last one closing
# restores the earlier profile unless Dan changed it mid-game. busctl and logger are stubbed.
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

script=files/usr/libexec/atomic-hyprland/game-profile
bin=$(mktemp -d); tmp=$(mktemp -d)
state="$tmp/state"; log="$tmp/log"; busfail="$tmp/busfail"
cat > "$bin/busctl" <<EOF
#!/bin/sh
[ -e "$busfail" ] && exit 1
case "\$*" in
    *get-property*) printf 's "%s"\n' "\$(cat "$state")" ;;
    *set-property*) for last; do :; done; echo "\$last" > "$state"; echo "set \$last" >> "$log" ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$bin/logger"
chmod +x "$bin/busctl" "$bin/logger"
run() { PATH="$bin:$PATH" "$script" --stdin; }

# 1 basic: balanced -> performance on open, back to balanced on close
echo balanced > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1174180,Red Dead Redemption 2\nclosewindow>>a1\n' | run
check grep -qx 'set performance' "$log"
check bash -c "tail -1 $log | grep -qx 'set balanced'"
check grep -qx balanced "$state"
# 2 launcher + game: restore only after the last window (titles may contain commas)
echo balanced > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1,Launcher\nopenwindow>>a2,1,steam_app_1,Game, with comma\nclosewindow>>a1\n' | run
check grep -qx performance "$state"
check test "$(grep -c '^set' "$log")" -eq 1
# 3 already performance: no calls at all
echo performance > "$state"; : > "$log"
printf 'openwindow>>a1,1,steam_app_1,G\nclosewindow>>a1\n' | run
check test ! -s "$log"
# 4 Dan changed it mid-game: his choice stands
echo balanced > "$state"; : > "$log"
( printf 'openwindow>>a1,1,steam_app_1,G\n'; sleep 0.5; echo power-saver > "$state"; printf 'closewindow>>a1\n' ) | run
check grep -qx power-saver "$state"
check test "$(grep -c '^set' "$log")" -eq 1
# 5 non-game windows and unknown closes: ignored
echo balanced > "$state"; : > "$log"
printf 'openwindow>>b1,1,Alacritty,term\nclosewindow>>b1\nclosewindow>>zz\nworkspace>>2\n' | run
check test ! -s "$log"
# 6 busctl failing (no tuned-ppd): keeps going, exits 0, then works once it is back
echo balanced > "$state"; : > "$log"; touch "$busfail"
check bash -c "printf 'openwindow>>a1,1,steam_app_1,G\nclosewindow>>a1\n' | PATH=$bin:\$PATH $script --stdin"
rm -f "$busfail"
printf 'openwindow>>a1,1,steam_app_1,G\n' | run
check grep -qx performance "$state"
# 9 unit stopped mid-game (logout, shutdown): SIGTERM restores the earlier profile
echo balanced > "$state"; : > "$log"
fifo="$tmp/fifo"; mkfifo "$fifo"
PATH="$bin:$PATH" "$script" --stdin < "$fifo" & pid=$!
exec 3>"$fifo"; printf 'openwindow>>a1,1,steam_app_1,G\n' >&3; sleep 0.5
kill -TERM "$pid"; wait "$pid"; exec 3>&-
check grep -qx balanced "$state"
check bash -c "tail -1 $log | grep -qx 'set balanced'"
# 7 socket mode without a Hyprland instance: clear failure
check bash -c "! env -u HYPRLAND_INSTANCE_SIGNATURE $script"
# 8 unit: bound to the session like waybar, restarts, runs the script
u=files/usr/lib/systemd/user/atomic-hyprland-game-profile.service
check grep -qx 'PartOf=graphical-session.target' $u
check grep -qx 'Requisite=graphical-session.target' $u
check grep -qx 'ExecStart=/usr/libexec/atomic-hyprland/game-profile' $u
check grep -qx 'Restart=always' $u
check grep -qx 'WantedBy=graphical-session.target' $u
check test -x "$script"
check grep -q 'atomic-hyprland-game-profile.service' build/40-finalize.sh
check grep -qx '    bash tests/test-game-profile.sh' justfile

exit "$fail"
