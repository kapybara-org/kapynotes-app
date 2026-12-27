// Stands in for an app on the Mac's sound, for meeting_calls_test.dart:
// `StandIn listen` holds the microphone and plays nothing, as dictation or
// Siri's listener does; `StandIn call` holds it and plays a quiet 440 Hz
// tone, as a call does. Audio queues rather than an engine, so the listener
// never runs an output and the call's two halves are what they say. Keeps
// nothing it hears. Runs until it is stopped.
import AVFoundation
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

// `StandIn engine` listens as many dictation apps do, through an audio
// engine's input with nothing connected to its output.
if mode == "engine" {
  let engine = AVAudioEngine()
  let mic = engine.inputNode
  mic.installTap(onBus: 0, bufferSize: 4096, format: mic.outputFormat(forBus: 0)) { _, _ in heard += 1 }
  do { try engine.start() } catch { print("stand-in could not start the engine: \(error)"); exit(1) }
  print("stand-in engine, pid \(getpid())")
  fflush(stdout)
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    print("microphone buffers so far: \(heard)")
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

var output: AudioQueueRef?
if mode == "call" {
  status = AudioQueueNewOutput(&format, { _, queue, buffer in fill(queue, buffer) }, nil, nil, nil, 0, &output)
  if status != noErr { fail("make the sound queue", status) }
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
