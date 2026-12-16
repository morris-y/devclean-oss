# DevClean app icon

- `devclean.svg`: source (a memory/swap gauge on a dark tile).
- `AppIcon.icns`: macOS icon set built from the SVG (16–1024 px) with `iconutil`.

`install.sh` copies `AppIcon.icns` into `DevcleanBar.app/Contents/Resources/` and sets `CFBundleIconFile` to `AppIcon`.
