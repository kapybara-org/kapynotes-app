// The film's stand-ins (KAP-1009), on a GitHub macOS runner only.
//
//   video-call call          a made-up video call: a window, and the
//                            microphone held until it quits. SIGUSR1 toggles
//                            full screen, SIGTERM ends the call.
//   video-call card <s> <t>  a full-screen card saying <t>, for <s> seconds.
import AVFoundation
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
let app = NSApplication.shared
app.setActivationPolicy(.regular)

final class Tile: NSView {
  init(initials: String, name: String, color: NSColor) {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor(white: 0.17, alpha: 1).cgColor
    layer?.cornerRadius = 14
    let circle = NSView()
    circle.wantsLayer = true
    circle.layer?.backgroundColor = color.cgColor
    circle.layer?.cornerRadius = 46
    circle.translatesAutoresizingMaskIntoConstraints = false
    let letters = NSTextField(labelWithString: initials)
    letters.font = .systemFont(ofSize: 34, weight: .medium)
    letters.textColor = .white
    letters.translatesAutoresizingMaskIntoConstraints = false
    let label = NSTextField(labelWithString: name)
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.textColor = NSColor(white: 0.9, alpha: 1)
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(circle)
    circle.addSubview(letters)
    addSubview(label)
    NSLayoutConstraint.activate([
      circle.widthAnchor.constraint(equalToConstant: 92),
      circle.heightAnchor.constraint(equalToConstant: 92),
      circle.centerXAnchor.constraint(equalTo: centerXAnchor),
      circle.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -10),
      letters.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
      letters.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
    ])
  }
  required init?(coder: NSCoder) { nil }
}

func card(seconds: Double, text: String) {
  let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
  let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
  window.level = .screenSaver
  window.backgroundColor = NSColor(white: 0.07, alpha: 1)
  let label = NSTextField(wrappingLabelWithString: text)
  label.font = .systemFont(ofSize: 34, weight: .regular)
  label.textColor = .white
  label.alignment = .center
  label.translatesAutoresizingMaskIntoConstraints = false
  window.contentView?.addSubview(label)
  NSLayoutConstraint.activate([
    label.centerXAnchor.constraint(equalTo: window.contentView!.centerXAnchor),
    label.centerYAnchor.constraint(equalTo: window.contentView!.centerYAnchor),
    label.widthAnchor.constraint(lessThanOrEqualToConstant: min(1100, frame.width - 160)),
  ])
  window.orderFrontRegardless()
  app.activate(ignoringOtherApps: true)
  DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { app.terminate(nil) }
}

var engine: AVAudioEngine?
var signals: [DispatchSourceSignal] = []

func call() {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1040, height: 640),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  window.title = "Weekly design sync (a made-up call)"
  window.backgroundColor = NSColor(white: 0.1, alpha: 1)
  window.collectionBehavior = [.fullScreenPrimary]
  let stack = NSStackView(views: [
    Tile(initials: "AM", name: "Arjun (made up)", color: NSColor(red: 0.35, green: 0.43, blue: 0.6, alpha: 1)),
    Tile(initials: "S", name: "You", color: NSColor(red: 0.36, green: 0.52, blue: 0.43, alpha: 1)),
  ])
  stack.distribution = .fillEqually
  stack.spacing = 14
  stack.translatesAutoresizingMaskIntoConstraints = false
  let note = NSTextField(labelWithString: "A made-up call, played by this computer. Nobody real is on it.")
  note.font = .systemFont(ofSize: 13)
  note.textColor = NSColor(white: 0.75, alpha: 1)
  note.translatesAutoresizingMaskIntoConstraints = false
  let content = window.contentView!
  content.addSubview(stack)
  content.addSubview(note)
  NSLayoutConstraint.activate([
    stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
    stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
    stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
    stack.bottomAnchor.constraint(equalTo: note.topAnchor, constant: -14),
    note.centerXAnchor.constraint(equalTo: content.centerXAnchor),
    note.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
  ])
  window.center()
  window.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)

  let audio = AVAudioEngine()
  audio.inputNode.installTap(onBus: 0, bufferSize: 1024, format: audio.inputNode.outputFormat(forBus: 0)) { _, _ in }
  // A call plays the others' sound the whole time, silence while nobody
  // speaks: Kapy Notes asks about an app that listens and plays.
  let others = AVAudioSourceNode { _, _, _, buffers in
    for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
      if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
    }
    return noErr
  }
  audio.attach(others)
  audio.connect(others, to: audio.mainMixerNode, format: nil)
  do {
    try audio.start()
    print("call started, pid \(getpid())")
  } catch {
    print("the call could not open the microphone: \(error)")
    exit(1)
  }
  engine = audio
  fflush(stdout)

  for (number, action) in [(SIGUSR1, { window.toggleFullScreen(nil) }), (SIGTERM, { app.terminate(nil) })] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler(handler: action)
    source.resume()
    signals.append(source)
  }
}

switch args.first {
case "card":
  card(seconds: Double(args.count > 1 ? args[1] : "5") ?? 5, text: args.count > 2 ? args[2] : "")
default:
  call()
}
app.run()
