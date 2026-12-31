# record_macos

The macOS half of `record` 2.1.1, wired in through `dependency_overrides` in
the app's `pubspec.yaml` in place of the published package.

`AVCaptureFileOutput.stopRecording` does not finish the file. The rest of it,
including the `moov` box a player needs, is written in the background, and
Apple's contract is that the file must not be used until
`didFinishRecordingTo` runs. The published plugin calls `stopRecording`,
releases the output, calls `stopRunning`, and returns the path without
waiting. A voice note stopped at that moment can be missing, empty, or
unreadable, and the app then deletes it.

Stop now waits, with a limit, for that callback before it stops the capture
session or releases the output, and only then returns the path. The callback
signals on the thread it arrives on, before it hops onto the recorder queue.
The wait sits on that queue, so it must not wait for work that also needs the
queue, or Stop would deadlock.

The published package's `resolution: workspace` line is not copied: this
package is not part of the `record` workspace.
