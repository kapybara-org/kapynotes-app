// A call for the login launch probe (KAP-1009): an app Kapy Notes doesn't
// know, which listens on the microphone and plays a tone, as a call in such
// an app does. tool/ci/mac_login_launch.sh builds it into a small .app, so
// that the Mac names it by its bundle id: an app it can't name counts as a
// call only during a calendar meeting. Runs for the seconds it's given, and
// writes what it did to the file it's given, since an app opened through
// Launch Services has no output of its own.
//
//   CallHelper.app/Contents/MacOS/CallHelper <seconds> <log file>
import AVFoundation
import AppKit

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 60
let logPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "/tmp/kapy-call-helper.log"

func log(_ line: String) {
  let stamped = "\(Date().timeIntervalSince1970) \(line)\n"
  if let handle = FileHandle(forWritingAtPath: logPath) {
    handle.seekToEndOfFile()
    handle.write(stamped.data(using: .utf8)!)
    handle.closeFile()
  } else {
    FileManager.default.createFile(atPath: logPath, contents: stamped.data(using: .utf8))
  }
}

log("started, microphone \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
let engine = AVAudioEngine()
let input = engine.inputNode
let heard = input.outputFormat(forBus: 0)
guard heard.sampleRate > 0, heard.channelCount > 0 else {
  log("no input")
  exit(2)
}
input.installTap(onBus: 0, bufferSize: 1024, format: heard) { _, _ in }

let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate > 0
  ? engine.outputNode.outputFormat(forBus: 0).sampleRate : 48000
var phase = 0.0
let tone = AVAudioSourceNode { _, _, frames, buffers in
  for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
    let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
    var at = phase
    for frame in 0..<Int(frames) {
      samples[frame] = Float(sin(at) * 0.1)
      at += 2 * Double.pi * 440 / rate
    }
  }
  phase += 2 * Double.pi * 440 / rate * Double(frames)
  return noErr
}
engine.attach(tone)
engine.connect(
  tone, to: engine.mainMixerNode,
  format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
do {
  try engine.start()
} catch {
  log("couldn't start: \(error.localizedDescription)")
  exit(3)
}
log("listening and playing")
// An app of its own, with no Dock icon, so that Launch Services sees it
// check in and Quit reaches it.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
  engine.stop()
  log("done")
  exit(0)
}
app.run()
