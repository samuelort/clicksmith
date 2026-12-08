# dmgbuild settings for the Clicksmith disk image.
# Used by scripts/make-dmg.sh:  dmgbuild -s scripts/dmg/settings.py -D app=... -D background=... -D icon=... "Clicksmith" out.dmg
import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
compression_level = 9
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines.get("icon")  # noqa: F821  volume icon: the app icon (.icns)
hide_extension = [app_name]

background = defines["background"]  # noqa: F821  (.tiff with 1x + 2x, or .png)
window_rect = ((200, 160), (660, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {
    app_name: (165, 190),
    "Applications": (495, 190),
}
