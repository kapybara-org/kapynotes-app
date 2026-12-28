// Stands in for an app on the Mac's sound, for meeting_calls_test.dart:
// `StandIn listen` holds the microphone and plays nothing, as dictation or
// Siri's listener does; `StandIn call` holds it and plays a quiet 440 Hz
// tone, as a call does; `StandIn browser` plays it on the microphone's own
// device, as a browser's call on a headset does, and `StandIn browser-host`
// starts that in a helper inside its app, as Chrome does, which is no app of
// its own to the system. Audio queues rather than an engine, so the listener
// never runs an output and the call's two halves are what they say. Keeps
// nothing it hears. Runs until it is stopped.
import AVFoundation
import AppKit
import AudioToolbox
import Foundation

var format = AudioStreamBasicDescription(
  mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM,
  mFormatFlags: kLinearPCMFormatFlagIsFloat | kLinearPCMFormatFlagIsPacked,
  mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1,
  mBitsPerChannel: 32, mReserved: 0)
var phase = 0.0
/// Buffers the microphone has filled: more than none means this app has it.
var heard = 0

func fill(_ queue: AudioQueueRef, _ buffer: AudioQueueBufferRef) {
  let frames = Int(buffer.pointee.mAudioDataBytesCapacity) / 4
  let data = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
  for i in 0..<frames {
    data[i] = Float(sin(phase) * 0.1)
    phase += 2 * Double.pi * 440 / 44100
  }
  buffer.pointee.mAudioDataByteSize = UInt32(frames * 4)
  AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
}

func fail(_ what: String, _ status: OSStatus) -> Never {
  print("stand-in could not \(what): \(status)")
  exit(1)
}

let mode = CommandLine.arguments.dropFirst().first ?? "listen"
print("stand-in \(mode) starting, pid \(getpid()), microphone permission \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
fflush(stdout)

if mode == "browser-host" {
  let helper = Process()
  helper.executableURL = Bundle.main.bundleURL.appendingPathComponent(
    "Contents/Frameworks/Stand-in Browser Helper.app/Contents/MacOS/StandIn")
  helper.arguments = ["browser"]
  helper.terminationHandler = { _ in exit(0) }
  do { try helper.run() } catch { fail("start its helper: \(error)", -1) }
  signal(SIGTERM, SIG_IGN)
  let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
  stop.setEventHandler {
    helper.terminate()
    exit(0)
  }
  stop.resume()
  print("stand-in browser-host, pid \(getpid()), its helper pid \(helper.processIdentifier)")
  fflush(stdout)
  // The check proves the call watcher's fallback only while the helper is
  // no app to the system, as Chrome's isn't.
  DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
    let app = NSRunningApplication(processIdentifier: helper.processIdentifier)
    let what = app == nil ? "no" : "yes, \(app?.bundleURL?.path ?? "-")"
    print("its helper is an app to the system: \(what)")
    fflush(stdout)
  }
  RunLoop.main.run()
}

var input: AudioQueueRef?
var status = AudioQueueNewInput(
  &format,
  { _, queue, buffer, _, _, _ in
    heard += 1
    AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
  },
  nil, nil, nil, 0, &input)
if status != noErr { fail("make the microphone queue", status) }
for _ in 0..<3 {
  var buffer: AudioQueueBufferRef?
  AudioQueueAllocateBuffer(input!, 4096, &buffer)
  AudioQueueEnqueueBuffer(input!, buffer!, 0, nil)
}
status = AudioQueueStart(input!, nil)
if status != noErr { fail("open the microphone", status) }

/// The default microphone's device, by its UID.
func microphoneUID() -> CFString? {
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  var device = AudioObjectID(0)
  var size = UInt32(MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
  else { return nil }
  address.mSelector = kAudioDevicePropertyDeviceUID
  var uid: Unmanaged<CFString>?
  size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
  return uid.takeRetainedValue()
}

var output: AudioQueueRef?
if mode == "call" || mode == "browser" {
  status = AudioQueueNewOutput(&format, { _, queue, buffer in fill(queue, buffer) }, nil, nil, nil, 0, &output)
  if status != noErr { fail("make the sound queue", status) }
  if mode == "browser" {
    guard var uid = microphoneUID() else { fail("find the microphone's device", -1) }
    status = AudioQueueSetProperty(
      output!, kAudioQueueProperty_CurrentDevice, &uid, UInt32(MemoryLayout<CFString>.size))
    if status != noErr { fail("play on the microphone's device", status) }
    print("playing on \(uid)")
  }
  for _ in 0..<3 {
    var buffer: AudioQueueBufferRef?
    AudioQueueAllocateBuffer(output!, 4096, &buffer)
    fill(output!, buffer!)
  }
  status = AudioQueueStart(output!, nil)
  if status != noErr { fail("play", status) }
}
print("stand-in \(mode), pid \(getpid())")
fflush(stdout)
// Whether the microphone is really this app's: the buffers it has filled.
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
  print("microphone buffers so far: \(heard)")
  fflush(stdout)
}
RunLoop.main.run()
