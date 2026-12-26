"""dmgbuild settings for the Holeberry release DMG.

Output path and volume name come from the command line; the app path from
-D app=... . Paths are relative to the repository root because dmgbuild does
not set __file__ in settings files.
"""

import os

app = defines.get("app")  # noqa: F821
if not app:
    raise SystemExit(
        "dmgbuild settings: pass the app bundle with -D app=/path/to/Holeberry.app"
    )

app_name = os.path.basename(app.rstrip("/"))

format = "UDZO"
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")

files = [app]
symlinks = {"Applications": "/Applications"}
icon_locations = {
    app_name: (190, 222),
    "Applications": (490, 222),
}

background = "Assets/dmg/background.tiff"

default_view = "icon-view"
icon_size = 112
text_size = 13
label_pos = "bottom"
arrange_by = None
show_item_info = False
show_icon_preview = False

# dmgbuild writes window_rect verbatim into Finder's WindowBounds
# (full window frame, including the title bar); it does not add the title bar.
window_rect = ((100, 100), (680, 448))

show_toolbar = False
show_sidebar = False
show_tab_view = False
show_pathbar = False
show_status_bar = False
