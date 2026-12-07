# Store listing art

The approved App Store and Google Play graphics. Each one is an opaque sRGB PNG
at its exact upload size, and each folder is in upload order.

| Folder or file | Size | Store slot |
|---|---|---|
| `app-store/iphone-6.9/01–08.png` | 1320 × 2868 | iPhone 6.9" (`APP_IPHONE_67`) |
| `app-store/ipad-13/` | 2064 × 2752 | iPad 13" (`APP_IPAD_PRO_3GEN_129`), added once the tablet sidebar ships |
| `play-store/phone/01–08.png` | 1080 × 1920 | Phone screenshots |
| `play-store/tablet-7/`, `play-store/tablet-10/` | 9:16 or 16:9 | 7-inch and 10-inch tablets, added with the iPad set |
| `play-store/feature-graphic.png` | 1024 × 500, no alpha | Feature graphic |
| `play-store/icon-512.png` | 512 × 512, with alpha | Store icon, `assets/branding/kapynotes_app_icon.png` downscaled |

The Store listing workflow uploads these with the copy:
`packaging/upload_play.py listing` pushes `play-store/` with
`packaging/play_listing.json`, and `packaging/asc_listing.py version` pushes
`app-store/` with `metadata/` to an App Store version in Prepare for
Submission. Each replaces a set only when it differs from these files, keeps
the order of the filenames, and leaves a slot alone while its folder doesn't
exist. `packaging/preflight_android.sh --submission` checks the Play sizes,
alpha channel and counts, and `packaging/asc_listing.py check` the App Store's.

## Where they come from

The screenshots are designed in Paper, in "Kapy Notes — Final designs", page
"Store screenshots · 6 Dec". Each board puts a real capture of the app under a
short headline: dark ground, a Geist eyebrow in the accent orange, a Shantell
Sans headline and a "With Pro" line on paid features.

The captures come from an integration test that seeds one realistic account
and takes each scene through the Phones workflow's device screenshots, on an
iPhone 17 Pro Max simulator, an iPad Pro 13-inch simulator and Android
emulators. It lives on the `kapy183/store-shots` branch, because it runs only
when the listing changes.

To change a shot:
1. Recapture the scene.
2. Swap the capture into its Paper board.
3. Export the board at 1×.
4. Convert it to sRGB with no alpha.
5. Replace the file here under the same name.
