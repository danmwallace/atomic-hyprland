#!/usr/bin/python3
"""Build time: turn Kvantum's KvGnomeDark into themed/kvantum.{kvconfig,svg}.tpl.

usage: kvantum-templates.py SRC_DIR OUT_DIR

hypr-theme renders the two templates for the current theme, and skel links
~/.config/Kvantum/AtomicHyprland/ to the results, so Qt apps get the palette:
KvGnomeDark's blue (#15539e, drawn into its SVG for selections, focus, progress
and checks) becomes {{ accent }}, and [GeneralColors] takes the palette the way
gtk.css.tpl does for GTK. The SVG's greys stay: mapping them onto a palette
flattened buttons into the window background.

Generated from the installed package rather than vendored, so a Kvantum update
flows through; one that drops the blue or [GeneralColors] fails the build.
"""
import re
import sys
from pathlib import Path

BLUE = re.compile("#15539e", re.IGNORECASE)

# [GeneralColors] keys -> palette placeholders, as gtk.css.tpl maps libadwaita's colours.
GENERAL = {
    "window.color": "background",
    "inactive.window.color": "background",
    "base.color": "background_alt",
    "inactive.base.color": "background_alt",
    "alt.base.color": "surface",
    "inactive.alt.base.color": "surface",
    "highlight.color": "accent",
    "inactive.highlight.color": "accent_dim",
    "text.color": "foreground",
    "window.text.color": "foreground",
    "button.text.color": "foreground",
    "tooltip.text.color": "foreground",
    "progress.indicator.text.color": "foreground",
    "inactive.text.color": "foreground_dim",
    "inactive.window.text.color": "foreground_dim",
    "disabled.text.color": "foreground_dim",
    "highlight.text.color": "background",
    "link.color": "accent",
}


def main(src: Path, out: Path) -> int:
    svg = (src / "KvGnomeDark.svg").read_text()
    cfg = (src / "KvGnomeDark.kvconfig").read_text()
    if not BLUE.search(svg):
        sys.exit("kvantum-templates: KvGnomeDark.svg has no #15539e; Kvantum changed the theme")
    group = re.search(r"(?ms)^\[GeneralColors\]\n.*?(?=^\[|\Z)", cfg)
    if not group:
        sys.exit("kvantum-templates: KvGnomeDark.kvconfig has no [GeneralColors]; Kvantum changed the theme")

    body = group.group(0)
    for key, colour in GENERAL.items():
        body = re.sub(rf"(?m)^{re.escape(key)}=.*$", f"{key}={{{{ {colour} }}}}", body)
    cfg = cfg[: group.start()] + body + cfg[group.end():]

    out.mkdir(parents=True, exist_ok=True)
    (out / "kvantum.svg.tpl").write_text(BLUE.sub("{{ accent }}", svg))
    (out / "kvantum.kvconfig.tpl").write_text(BLUE.sub("{{ accent }}", cfg))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__.split("\n\n")[1])
    sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2])))
