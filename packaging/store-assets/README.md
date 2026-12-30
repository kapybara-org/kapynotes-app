# Store listing art

The App Store and Google Play pictures for 1.42.0 (KAP-1100), and the Play
store icon. Each picture is an opaque sRGB PNG at its exact upload size, and
the filenames are the upload order.

| Folder or file | Size | Store slot |
|---|---|---|
| `app-store/iphone-6.9/01–10.png` | 1320 × 2868 | iPhone 6.9" (`APP_IPHONE_67`) |
| `app-store/ipad-13/01–05.png` | 2752 × 2064, on its side | iPad 13" (`APP_IPAD_PRO_3GEN_129`) |
| `play-store/phone/01–08.png` | 1080 × 1920 | Phone screenshots |
| `play-store/tablet-10/01–05.png`, `play-store/tablet-7/01–04.png` | 1920 × 1080 (16:9) | 10-inch and 7-inch tablets |
| `play-store/feature-graphic.png` | 1024 × 500, no alpha | Feature graphic |
| `play-store/icon-512.png` | 512 × 512, with alpha | Store icon, `assets/branding/kapynotes_app_icon.png` downscaled |
| `play-store/alt-text.md` | | Alt text for the Play pictures, typed into Play Console by hand |

Google's image API has no alt-text field, so `upload_play.py` doesn't send
`alt-text.md`. After an upload, add each line to its picture in Play Console.

## Uploading

The Store listing workflow uploads these: `packaging/upload_play.py listing`
pushes `play-store/`, and `packaging/asc_listing.py version` pushes
`app-store/` to an App Store version in Prepare for Submission. Each replaces
a set only when it differs from these files, keeps the order of the filenames,
and leaves a slot alone while its folder doesn't exist.

By default both also write the store text, and Play's contact details and
icon. With the workflow's `pictures_only` input (`--pictures-only` on either
script) they send the pictures and nothing else: en-US's screenshots, plus
Play's feature graphic.

`packaging/preflight_android.sh --submission` checks the Play sizes, alpha
channel and counts, and `packaging/asc_listing.py check` the App Store's.

## Where they come from

Each picture is a board drawn in Paper:
[App Store](https://app.paper.design/file/01MB0SZM6SB9JZKNHTEJRJ5WZQ/PaX) and
[Google Play](https://app.paper.design/file/01MB0SZM6SB9JZKNHTEJRJ5WZQ/PaY).
It puts a real screen of the app under a short headline (Geist, with
Newsreader Italic for the second half), on the home page's lake and sky. The
screens are cropped, enlarged and shadowed, never redrawn.

The screens are from app 1.42.0 (`v1.42.0`), on one sample day, Friday
8 January 2027 at 10:15 in Lisbon, in light (Hidden Notes in dark): a trip to
Lisbon, a call with Arjun, lunch with Priya. They come from
`integration_test/store_shots_142_test.dart`, with the notes' pictures in
`store_shots_142_art.dart`:

- **Android phone and tablets:** `tool/store_shots.sh <emulator serial>
  <phone|tab10|tab7>` on a rooted emulator (a google_apis image) sets its
  clock, status bar, look, language and orientation, then takes every screen
  that device needs into `build/screenshots/<form>-<capture>-device.png`. The
  phone's screen is 1080 × 2400, the 10" 2560 × 1600 and the 7" 1920 × 1200.
- **iPhone, iPad and Mac:** the same test with `KAPYNOTES_STORE_SET` set to
  `iphone`, `ipad` or `mac`, on an iPhone 17 Pro Max simulator, an iPad Pro
  13-inch simulator on its side, and a 1280 × 800 Mac window on a 2x display.
  They ran on GitHub's macOS runner from
  `tool/ci/store_shots_142_apple.sh` on the branch `kapy383/apple-shots`,
  which was never merged. Its last version runs the Mac only: commit
  `77b4f08c28` emptied the list of iPhone and iPad simulators, so take that
  line from the commit before.

To change a picture:
1. Retake its screen.
2. Replace it on its Paper board, and export the board at the slot's size.
   Open the exported file: a first export can come out with empty cards where
   the screens belong.
3. Have the board's look and words cleared, then copy it here under the same
   name.

The README's two Mac pictures (`.github/readme/`) and the Microsoft Store's
pictures aren't made this way. They come from
`integration_test/store_shots_137_test.dart` (`KAPYNOTES_STORE_SET` set to
`mac` or `windows`) and `tool/store_board.py`.
