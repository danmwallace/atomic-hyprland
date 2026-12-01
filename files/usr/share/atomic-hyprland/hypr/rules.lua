-- Window and layer rules. The accent border is the focus indicator, so it is
-- never suppressed; a fullscreen window simply has no border to draw.
hl.window_rule({ match = { class = "^(pavucontrol|nm-connection-editor|blueman-manager)$" }, float = true, size = "720 520", center = true })
hl.window_rule({ match = { class = "^(xdg-desktop-portal-gtk)$" }, float = true, center = true })
hl.window_rule({ match = { title = "^(Picture-in-Picture)$" }, float = true, pin = true })
-- Steam games (Proton, under XWayland) open fullscreen instead of tiling next to
-- Steam. Tiled, they keep the resolution they chose and get cropped to the tile.
-- A game whose launcher shares the class goes fullscreen too; SUPER + F undoes it.
hl.window_rule({ match = { class = "^steam_app_\\d+$" }, fullscreen = true })

-- Obsidian glass for the launcher and power menu: wofi draws a translucent
-- dark fill (themed/wofi.css.tpl); blur it, ignoring the fully clear margins.
hl.layer_rule({ match = { namespace = "^wofi$" }, blur = true, ignore_alpha = 0.2 })
