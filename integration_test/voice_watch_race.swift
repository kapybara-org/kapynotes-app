import AVFoundation
import Foundation

// VoiceWatch with the sound's format changing under it again and again, as
// AirPods coming in or going out of a call change it, and then stopped while
// sound still comes. mac_voice_watch.sh builds this with the Thread
// Sanitizer, which stops it at the first data race.

let formats = [
  AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!,
  AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!,
  AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!,
]

/// [seconds] of a quiet hum in [format].
func hum(_ format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer {
  let frames = AVAudioFrameCount(format.sampleRate * seconds)
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
  buffer.frameLength = frames
  let step = Float(2 * Double.pi * 220 / format.sampleRate)
  for channel in 0..<Int(format.channelCount) {
    let samples = buffer.floatChannelData![channel]
    for i in 0..<Int(frames) { samples[i] = 0.1 * sin(step * Float(i)) }
  }
  return buffer
}

guard VoiceWatch.possible else {
  print("VOICE_WATCH SKIP this Mac has no sound classifier")
  exit(0)
}

let sounds = formats.map { hum($0, seconds: 1.6) }
let watch = VoiceWatch {}
for round in 0..<60 {
  let sound = sounds[round % sounds.count]
  watch.feed(sound)
  watch.feed(sound)
  usleep(50_000)
}
watch.stop()
for _ in 0..<5 { watch.feed(sounds[0]) }
sleep(5)
print("VOICE_WATCH PASS 60 format changes and a stop with sound still coming, no data race")
