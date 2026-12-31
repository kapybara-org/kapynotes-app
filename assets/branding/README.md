# Kapy Notes brand assets

Kapy, the capybara head in the water, is the app's icon and mark. The SVGs
here are the approved masters, copied in as delivered; never redraw, trace or
rescale the head on its own. Every system's icon is drawn from them, each size
from its own SVG and never from a larger bitmap:

```sh
python3 -m pip install pillow resvg_py
python3 tool/generate_brand_icons.py
```

Sizes under 24 px use the `-16` drawing and sizes under 48 px the `-32`
drawing, where a master has them; those crops are tuned for small pixels.

| Master | Where it shows |
| --- | --- |
| `iphone-light`, `iphone-dark`, `iphone-tinted` | iPhone and iPad app icon (Any, Dark, Tinted), opaque 1024 px with no corner mask; `iphone-light` is also Google Play's 512 px icon. |
| `android-background`, `android-foreground`, `android-themed` | Android's adaptive icon layers and one-colour themed layer; the legacy icon is the stack's middle 72 dp in a circle. The talk notification's face draws both layers. |
| `mac`, `mac-32`, `mac-16` | The Mac asset catalog and the disk image's volume icon (`packaging/dmg/VolumeIcon.icns`). |
| `windows-linux`, `-32`, `-16` | `windows/runner/resources/app_icon.ico`, the Store tiles in `packaging/windows/msix/Assets/`, the installer's small mark, Linux's `linux/runner/resources/icons/`, a reminder's toast picture (`kapynotes_notification.png`), and both trays (`kapynotes_tray_windows.ico`, `kapynotes_tray_linux.png`), since an app can't tell whether its panel is light or dark. |
| `menu-bar` | `kapynotes_tray_macos.png`, the menu bar's black template at 18 pt; macOS colours it. |
| `tray-light`, `tray-dark` | Ink and white tray marks for a panel known to be light or dark; unused while the panel's colour is unknown. |
| `app-tile`, `app-tile-32` | `AppLogo` in the app (first screens 60, About 56, the iOS launch image) and `-32` under 48 logical px, such as the notebooks' 30 lockup. |
| `app-rail`, `app-on-black` | `KapyMark`: the Home rail at 24 and, on dark surfaces, the recording control at 36. |

The app reads the four `app-*` SVGs once before its first frame
(`BrandMark.ready` in `lib/ui/app_logo.dart`), so a mark never pops in.

`python3 tool/generate_dmg_background.py` uses the same dependencies to draw
the disk image's background from `packaging/dmg/background.svg`. Keep the
head in that drawing identical to the `head` group in `mac.svg` apart from
its placement and scale.

On a Mac, run `swift tool/generate_windows_installer_art.swift` after the icon
generator: the Windows panel reads its mark from `build/branding/installer-mark.png`.
