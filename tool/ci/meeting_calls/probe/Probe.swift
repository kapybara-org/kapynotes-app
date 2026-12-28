// One-off (KAPY-292): what the audio server says about each process using
// sound, every half second for as long as asked: whether it runs input and
// output, and on which devices in each direction.
//
//   Probe <seconds> <label>
import AppKit
import CoreAudio
import Foundation

let system = AudioObjectID(kAudioObjectSystemObject)

func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
  AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID]? {
  var where_ = address(selector, scope)
  var size: UInt32 = 0
  let sized = AudioObjectGetPropertyDataSize(object, &where_, 0, nil, &size)
  guard sized == noErr else { return nil }
  if size == 0 { return [] }
  var out = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
  guard AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &out) == noErr else { return nil }
  return out
}

func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
  var where_ = address(selector)
  var value: UInt32 = 0
  var size = UInt32(MemoryLayout<UInt32>.size)
  return AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &value) == noErr ? value : nil
}

func int32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Int32? {
  var where_ = address(selector)
  var value: Int32 = 0
  var size = UInt32(MemoryLayout<Int32>.size)
  return AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &value) == noErr ? value : nil
}

func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
  var where_ = address(selector)
  var value: Unmanaged<CFString>?
  var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
  guard AudioObjectGetPropertyData(object, &where_, 0, nil, &size, &value) == noErr, let value else { return "" }
  return value.takeRetainedValue() as String
}

func names(_ devices: [AudioObjectID]?) -> String {
  guard let devices else { return "?" }
  return "[" + devices.map { string($0, kAudioObjectPropertyName) }.joined(separator: ", ") + "]"
}

func outermostApp(_ url: URL?) -> String {
  guard let url else { return "-" }
  var path = URL(fileURLWithPath: "/")
  for component in url.standardizedFileURL.pathComponents.dropFirst() {
    path.appendPathComponent(component)
    if component.hasSuffix(".app") { return path.path }
  }
  return "-"
}

/// The parent pid, and the pid the system holds responsible (a private
/// call, here only to see whether the app could do without it).
func family(_ pid: Int32) -> String {
  var info = kinfo_proc()
  var size = MemoryLayout<kinfo_proc>.size
  var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
  let parent = sysctl(&mib, 4, &info, &size, nil, 0) == 0 ? info.kp_eproc.e_ppid : -1
  typealias Responsible = @convention(c) (pid_t) -> pid_t
  var responsible: pid_t = -1
  if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
    responsible = unsafeBitCast(symbol, to: Responsible.self)(pid)
  }
  let owner = NSRunningApplication(processIdentifier: responsible)
  return "parent \(parent), responsible \(responsible) (\(owner?.bundleIdentifier ?? "-"))"
}

func who(_ pid: Int32) -> String {
  let app = NSRunningApplication(processIdentifier: pid)
  let location = app?.bundleURL ?? app?.executableURL
  return "running app \(app?.bundleIdentifier ?? "-") named \(app?.localizedName ?? "-") at \(location?.path ?? "-"), outermost app \(outermostApp(location)); \(family(pid))"
}

func streams(_ device: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
  ids(device, kAudioDevicePropertyStreams, scope)?.count ?? -1
}

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "4") ?? 4
let label = CommandLine.arguments.dropFirst(2).first ?? ""
print("== \(label)")
for device in ids(system, kAudioHardwarePropertyDevices) ?? [] {
  let running = uint32(device, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 9
  print("device \(string(device, kAudioObjectPropertyName)): \(streams(device, kAudioObjectPropertyScopeInput)) in, \(streams(device, kAudioObjectPropertyScopeOutput)) out streams, running somewhere \(running)")
}
var last = "\u{0}"
let end = Date().addingTimeInterval(seconds)
while Date() < end {
  var lines: [String] = []
  for process in ids(system, kAudioHardwarePropertyProcessObjectList) ?? [] {
    let input = uint32(process, kAudioProcessPropertyIsRunningInput) ?? 9
    let output = uint32(process, kAudioProcessPropertyIsRunningOutput) ?? 9
    if input == 0 && output == 0 { continue }
    let pid = int32(process, kAudioProcessPropertyPID) ?? -1
    let bundle = string(process, kAudioProcessPropertyBundleID)
    let inDevices = names(ids(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput))
    let outDevices = names(ids(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput))
    let anyDevices = names(ids(process, kAudioProcessPropertyDevices))
    lines.append("  pid \(pid) \(bundle.isEmpty ? "-" : bundle): input \(input) output \(output); devices in \(inDevices) out \(outDevices) global \(anyDevices)\n    \(who(pid))")
  }
  let now = lines.sorted().joined(separator: "\n")
  if now != last {
    print(String(format: "%.1f s", seconds - end.timeIntervalSinceNow))
    print(now.isEmpty ? "  (nobody)" : now)
    last = now
  }
  usleep(500_000)
}
