# Kapy Notes as a snap

`snapcraft.yaml` repackages the portable tarball that
`packaging/linux/package.sh` builds, so the snap, `kapy-notes` in the Snap
Store and Ubuntu's App Center, runs the same release build, bundled
libraries and ffmpeg as the tar.gz, .deb, AppImage and Flatpak. It is
strictly confined, on core24 with the gnome extension.

## Build and install it locally

On Ubuntu, with `snapcraft` installed (and LXD, unless
`SNAPCRAFT_BUILD_ENVIRONMENT=host`), on the machine of the snap's arch:

```sh
packaging/release.sh linux
packaging/linux/snap/build.sh build/release/KapyNotes-*-linux-"$(uname -m)".tar.gz build/release
sudo snap install --dangerous build/release/kapy-notes_*_*.snap
sudo snap connect kapy-notes:kapynotes-data   # the store's auto-connection, by hand
kapy-notes
```

A snap installed from a file gets none of the store's auto-connections, and
snapd won't replace a revision while the app runs: quit it first.

## What the confinement allows

- The window (Wayland, X11 as a fallback, the GPU) and the desktop portals:
  choosing, saving and opening files, opening links in the browser.
- The home folder, minus its hidden files, for files dragged in.
- The network, for sync, Kapy AI, and the MCP server on 127.0.0.1.
- Playing sound, and recording once `audio-record` is connected. The app asks
  snapd whether it is (`snapctl is-connected audio-record`) and otherwise
  says where to turn the microphone on.
- The tray icon (`unity7`), and the name com.kapybara.kapynotes on the
  session bus (the `kapynotes-dbus` slot), through which a second launch,
  a kapynotes:// link or `kapy-notes --new-note` reaches the copy running.
- The notes folder the other Linux packages keep (`kapynotes-data`, below).

No Secret Service: `SECRET_BACKEND=file` keeps the session, sync and MCP
keys in a keyring file in the snap's own folder, keyed through the Secret
portal. Codex and Claude Code aren't offered, since the snap can run no
program from outside it. snapd keeps the snap up to date, so the app checks
for no release. Open at login uses snapd's autostart, which reads the entry
the app writes in the snap's own config folder.

## The notes folder

Connected, `kapynotes-data` lets the snap open
`~/.local/share/com.kapybara.kapynotes`, the notes of the .deb, tarball and
AppImage. On the first start that finds it connected while the snap has no
notes of its own, `shared-notes` links the snap's notes folder there, and
from then on both open the same notes, one copy at a time
(`lib/core/one_copy.dart`), as the Microsoft Store's copy and setup.exe's do
on Windows. A snap that already has notes of its own keeps them. Removing
the snap removes the link, not the notes. Speech models stay with the notes
there; in a snap with notes of its own they go to `$SNAP_USER_COMMON`, so a
refresh doesn't copy them.

## What the store has to grant

Asked for on the forum when the snap is first uploaded:

- auto-connection of `kapynotes-data` (personal-files, write, one folder the
  app itself made);
- the `kapynotes-dbus` slot's bus name, com.kapybara.kapynotes;
- auto-connection of `audio-record`, or leave it to the person in Settings,
  under Apps.
