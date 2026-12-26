// Stands in for a call app: holds the microphone for a few seconds, keeps
// nothing. `fakecall <seconds>`.
import AVFoundation

let engine = AVAudioEngine()
let input = engine.inputNode
input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { _, _ in }
do {
  try engine.start()
  print("fake call holding the microphone, pid \(getpid())")
} catch {
  print("fake call could not open the microphone: \(error)")
  exit(1)
}
fflush(stdout)
RunLoop.main.run(
  until: Date().addingTimeInterval(Double(CommandLine.arguments.dropFirst().first ?? "6") ?? 6))
engine.stop()
print("fake call ended")
