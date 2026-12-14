# BudsBar customizations in this build

- Replaced the menu-bar SF Symbols AirPods glyph with a custom two-earbud silhouette
  inspired by the OnePlus Buds 4 product image supplied by the user.
- Kept the battery ring and template rendering so the icon adapts to macOS menu-bar
  appearance.
- Changed the app bundle identifier to `app.budsbar.oneplus` so this build has its
  own identity alongside the original BudsControl app.
- Changed the packet log filename to `BudsBar.log`.

The Bluetooth protocol, device catalog, settings, and control logic are preserved.
The app icon in Finder is separate from the menu-bar glyph and has not been redesigned.
Upstream MIT license and third-party notices are retained.
