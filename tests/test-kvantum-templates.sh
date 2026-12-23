#!/usr/bin/bash
# build/kvantum-templates.py: KvGnomeDark -> themed/kvantum.{kvconfig,svg}.tpl, the
# palette-coloured Qt theme. Runs against a hand-written fixture (the CI runner has
# no Kvantum); the image smoke test checks the real one.
set -euo pipefail
cd "$(dirname "$0")/.."
gen=build/kvantum-templates.py
fix=tests/fixtures/kvantum
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }

python3 "$gen" "$fix" "$out"
svg="$out/kvantum.svg.tpl"; cfg="$out/kvantum.kvconfig.tpl"
expect "both templates written" 'test -s "$svg" && test -s "$cfg"'
expect "svg: no KvGnomeDark blue left" '! grep -qi 15539e "$svg"'
expect "svg: every blue became the accent" 'test "$(grep -o "{{ accent }}" "$svg" | wc -l)" = "$(grep -oi "#15539e" "$fix/KvGnomeDark.svg" | wc -l)"'
expect "svg: the greys are kept" 'grep -q "#353535" "$svg" && grep -q "#1b1b1b" "$svg"'
general() { sed -n '/^\[GeneralColors\]/,/^\[/p' "$cfg"; }
expect "kvconfig: selection is the accent, text on it the background (as GTK)" 'general | grep -qx "highlight.color={{ accent }}" && general | grep -qx "highlight.text.color={{ background }}"'
expect "kvconfig: window and view backgrounds from the palette" 'general | grep -qx "window.color={{ background }}" && general | grep -qx "base.color={{ background_alt }}"'
expect "kvconfig: text from the palette" 'general | grep -qx "text.color={{ foreground }}" && general | grep -qx "disabled.text.color={{ foreground_dim }}"'
expect "kvconfig: no KvGnomeDark blue left anywhere" '! grep -qi 15539e "$cfg"'
expect "kvconfig: other sections unchanged" 'diff <(sed "/^\[GeneralColors\]/,/^\[/d" "$fix/KvGnomeDark.kvconfig" | grep -vi 15539e) <(sed "/^\[GeneralColors\]/,/^\[/d" "$cfg" | grep -v "{{ accent }}")'
for colors in files/usr/share/atomic-hyprland/themes/*/colors.toml; do
    t="$(basename "$(dirname "$colors")")"
    expect "renders for theme $t" 'files/usr/bin/hypr-theme render "$svg" "$colors" >/dev/null && files/usr/bin/hypr-theme render "$cfg" "$colors" | grep -q "^highlight.color=#"'
done
# A Kvantum update that drops the blue or the colour group must fail the build, not ship an unthemed Qt.
bad="$(mktemp -d)"; cp "$fix"/* "$bad/"; sed -i 's/15539e/123456/gI' "$bad/KvGnomeDark.svg"
expect "refuses a source without the KvGnomeDark blue" '! python3 "$gen" "$bad" "$(mktemp -d)" 2>/dev/null'
cp "$fix"/* "$bad/"; sed -i '/^\[GeneralColors\]/d' "$bad/KvGnomeDark.kvconfig"
expect "refuses a source without [GeneralColors]" '! python3 "$gen" "$bad" "$(mktemp -d)" 2>/dev/null'
rm -rf "$bad"
exit "$fail"
