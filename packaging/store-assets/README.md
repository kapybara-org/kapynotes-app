# Store listing art

The approved App Store and Google Play graphics. Each one is an opaque sRGB PNG
at its exact upload size, and each folder is in upload order.

| Folder or file | Size | Store slot |
|---|---|---|
| `app-store/iphone-6.9/01–10.png` | 1320 × 2868 | iPhone 6.9" (`APP_IPHONE_67`) |
| `app-store/ipad-13/01–05.png` | 2752 × 2064, on its side | iPad 13" (`APP_IPAD_PRO_3GEN_129`) |
| `play-store/phone/01–08.png` | 1080 × 1920 | Phone screenshots |
| `play-store/tablet-10/01–05.png`, `play-store/tablet-7/01–04.png` | 1920 × 1080 (16:9) | 10-inch and 7-inch tablets |
| `play-store/feature-graphic.png` | 1024 × 500, no alpha | Feature graphic |
| `play-store/icon-512.png` | 512 × 512, no alpha | Store icon, `assets/branding/iphone-light.svg` drawn by `tool/generate_brand_icons.py` |

`talk-time-review.png`, beside these folders, is the in-app purchase App Review screenshot. It is not a listing graphic. The listing workflows read only `app-store/` and `play-store/`.

The Store listing workflow uploads these with the copy:
`packaging/upload_play.py listing` pushes `play-store/` with
`packaging/play_listing.json`, and `packaging/asc_listing.py version` pushes
`app-store/` with `metadata/` to an App Store version in Prepare for
Submission. Each replaces a set only when it differs from these files, keeps
the order of the filenames, and leaves a slot alone while its folder doesn't
exist. `packaging/preflight_android.sh --submission` checks the Play sizes,
alpha channel and counts, and `packaging/asc_listing.py check` the App Store's.

## Where they come from

Each board puts a real capture of the app under a short headline: dark ground,
a Geist eyebrow in the accent orange, a Shantell Sans headline and a "With Pro"
line on paid features. The last phone board of each store shows the phone's
Calendar in front of a computer's Calendar page in light: a Windows window on
Google Play, a Mac window on the App Store.

The captures come from `integration_test/store_shots_137_test.dart`, which
seeds one realistic account on Friday 8 January 2027 at 10:15, its notes
filed in notebooks (Work, Trips with Lisbon inside, Home, Reading, Journal),
and takes one shot or one device's set a run. The headlines, order and
layout are in `tool/store_board.py`.

- **Android phone and tablets:** `tool/store_shots.sh <emulator serial> <shot>`
  on a rooted emulator (a google_apis image) sets its clock, status bar, look,
  language and orientation, then takes the shot into `build/screenshots/`.
  With `phone`, `tab10` or `tab7` for `<shot>` it takes that device's whole
  set in one run. The phone is 1080 × 2400 at 420 dpi with the hole cutout
  (a 136-pixel status bar), the 10" 2560 × 1600 at 320 dpi, and the 7"
  1200 × 1920 at 320 dpi with no cutout, which on its side would push the
  app over by 136 pixels.
- **iPhone and iPad:** the same test on an iPhone 17 Pro Max and an iPad Pro
  13-inch simulator, with `KAPYNOTES_STORE_SET` set to `iphone` or `ipad`, the
  iPad turned on its side. The captures go in `build/screenshots/apple/iphone`
  and `build/screenshots/apple/ipad`.
- **The computer windows:** the same test on macOS and Windows, with
  `KAPYNOTES_STORE_SET` set to `mac` or `windows`, which reads the app's own
  window off the screen into `build/screenshots/apple/mac` and
  `build/screenshots/windows`. The Mac set also takes the README's two
  pictures (`mac-readme-light` and `mac-readme-dark`, for
  `.github/readme/`), and the Windows set the Microsoft Store's nine
  (`windows-store-*`, 1920 × 1080 on a 150% screen), which are uploaded in
  Partner Center and aren't kept here.

To change a shot:
1. Retake its capture.
2. Run `python3 tool/store_board.py <board>` (`--list` names them). It writes
   `build/store-assets/<folder>/NN.png` at the slot's size, opaque.
3. Have the board's look and words cleared, then copy it here under the same
   name.
