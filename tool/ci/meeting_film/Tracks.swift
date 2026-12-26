// What a kept meeting recording holds (KAP-1009), for the film's report:
//
//   tracks <file.m4a>   its length, then each start of sound after a quiet
//                       stretch, in seconds from the file's start
import AVFoundation

let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let file = try? AVAudioFile(forReading: url) else {
  print("unreadable \(url.lastPathComponent)")
  exit(1)
}
let format = file.processingFormat
let rate = format.sampleRate
print(String(format: "length %.2f", Double(file.length) / rate))
let window = AVAudioFrameCount(rate * 0.02)
guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: window) else { exit(1) }
var time = 0.0
var quiet = 0.0
var loudest = -200.0
var onsets: [Double] = []
while file.framePosition < file.length {
  do { try file.read(into: buffer, frameCount: window) } catch { break }
  let frames = Int(buffer.frameLength)
  if frames == 0 { break }
  var sum = 0.0
  if let data = buffer.floatChannelData?[0] {
    for i in 0..<frames { sum += Double(data[i] * data[i]) }
  }
  let db = 10 * log10(max(sum / Double(frames), 1e-12))
  loudest = max(loudest, db)
  if db > -38 {
    if quiet >= 0.35 { onsets.append(time) }
    quiet = 0
  } else {
    quiet += Double(frames) / rate
  }
  time += Double(frames) / rate
}
print(String(format: "loudest %.1f dBFS", loudest))
print("onsets " + onsets.map { String(format: "%.2f", $0) }.joined(separator: " "))
