// Says one prerecorded line (KAP-1009 film): `voice <file> [device name]`,
// to the default output or to the named device, and prints when it began,
// in milliseconds since 1970.
import AVFoundation
import CoreAudio

let args = Array(CommandLine.arguments.dropFirst())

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

let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[0]))
let engine = AVAudioEngine()
let player = AVAudioPlayerNode()
engine.attach(player)
engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
if args.count > 1 {
  guard let id = device(named: args[1]) else {
    print("no device \(args[1])")
    exit(1)
  }
  try engine.outputNode.auAudioUnit.setDeviceID(id)
}
try engine.start()
let done = DispatchSemaphore(value: 0)
player.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { _ in
  done.signal()
}
player.play()
print(Int(Date().timeIntervalSince1970 * 1000))
fflush(stdout)
done.wait()
usleep(300_000)
