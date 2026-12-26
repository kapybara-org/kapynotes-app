// Plays a sine until killed: `tone <hertz> [device name]`, to the default
// output or to the named device. A stand-in for the other people in a call
// (the default output) or for the person in the room (the loopback device the
// check uses as its microphone).
import AVFoundation
import CoreAudio

let hertz = Double(CommandLine.arguments.dropFirst().first ?? "1000") ?? 1000
let deviceName = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""

func device(named name: String) -> AudioObjectID? {
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  var size: UInt32 = 0
  AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
  var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
  for id in ids {
    var nameAddress = AudioObjectPropertyAddress(
      mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value: Unmanaged<CFString>?
    var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    if AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &value) == noErr,
      let value, value.takeRetainedValue() as String == name
    {
      return id
    }
  }
  return nil
}

let engine = AVAudioEngine()

/// Points the engine at the named device, again after any change of
/// configuration, which puts it back on the default.
func route() {
  guard !deviceName.isEmpty else { return }
  guard var id = device(named: deviceName), let unit = engine.outputNode.audioUnit else {
    print("tone: no device \(deviceName)")
    exit(1)
  }
  AudioUnitSetProperty(
    unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
    UInt32(MemoryLayout<AudioObjectID>.size))
}

route()
var rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
var phase = 0.0
let source = AVAudioSourceNode { _, _, frames, list -> OSStatus in
  let buffers = UnsafeMutableAudioBufferListPointer(list)
  for frame in 0..<Int(frames) {
    let sample = Float(0.3 * sin(phase))
    phase += 2 * .pi * hertz / rate
    for buffer in buffers {
      buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
    }
  }
  return noErr
}
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
engine.attach(source)
engine.connect(source, to: engine.mainMixerNode, format: format)
do { try engine.start() } catch {
  print("tone: \(error)")
  exit(1)
}
// A rate change on the device stops the engine: start it again, as a call
// app would.
NotificationCenter.default.addObserver(
  forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
) { _ in
  route()
  rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
  try? engine.start()
  print("tone \(Int(hertz)) Hz restarted at \(rate) Hz")
  fflush(stdout)
}
print("tone \(Int(hertz)) Hz playing, pid \(getpid())")
fflush(stdout)
RunLoop.main.run()
