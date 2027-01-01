# Capture the website films

This branch records v1.43.1 (`d50d4b57d`) with Flutter 3.50.4 on Linux.
It does not change the app. Run from the app root with the website repo
alongside it at `0c87076cd`. The reference artwork is an input, not a frame
to switch back to after playback.

Use a new, empty scratch directory per take. The test writes only frames
that change or that mark cuts. A stale image would play again at its old
frame number. Use DejaVu Sans in `/usr/share/fonts/truetype/dejavu/`,
Python 3 with Pillow and NumPy, and FFmpeg with libx264 and ffprobe.
The first export used Pillow 12.1.1, NumPy 2.3.5 and FFmpeg 7.0.2.

```sh
export PATH="$HOME/sdk/flutter-3.50.4/bin:$PATH"
export TMPDIR="$HOME/.capy/work/$THREAD_CODE/tmp"
mkdir -p "$TMPDIR"
take=$(mktemp -d "$HOME/.capy/work/$THREAD_CODE/site-films.XXXXXX")
export FILMS="$take/raw"
nice -n 10 flutter pub get --enforce-lockfile
nice -n 10 dart analyze test/site_films.dart
nice -n 10 flutter test --no-pub --concurrency=5 -r expanded \
  --dart-define=KAPYNOTES_KAPY_AI=true test/site_films.dart
nice -n 10 python3 test/site_films.py ../kapynotes/website/src/assets "$take/output"
```

Set `THREAD_CODE` to your own work folder name first. The filename is
deliberately not `*_test.dart`: regular test runs should not produce videos.
The test uses app widgets, local fixture data, a fixed January calendar,
test fonts and a canned draft. It does not play a recording, contact a
service, or publish anything. The widget host lacks the platform directory
plugin; the task-folds store can log a missing-plugin warning and use its
empty default.

The PNG numbers are positions at 20 frames per second. The encoder holds
the preceding capture between positions and through frame 79. Phone
Calendar cuts from the task to the time picker and back to the agenda;
the one clip fits both placements. The week ends *during* the drag.
Voice crops the actual waveform, transcript and action row into the
available card, then cuts to the network picker and returned draft.
On the phone the larger text setting preserves the draft's line breaks.
The Mac hero drops the rail and window lights because the site supplies
them separately. The original images supply the phone status detail,
bezel and rounded corners.

Inspect `output/sheets/` after every app update. In `output/films/films.json`,
`picture` names the original under `website/src/assets`, `still` is its
replacement and `crop` is `[left, top, width, height]` in that picture.
Scale the crop with the picture, not the viewport. Use the same still
for the static and moving versions. The script decodes the MP4, inserts
its last frame at that rectangle and checks the saved PNG. The second
phone placement uses Lanczos scaling. A different video decoder or another
lossy conversion may change RGB values; verify the built page too.
