import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Kapy Notes in the share sheet, for photos, videos and audio: a small sheet
/// that shows what is being shared, with two ways on. Ask Kapy opens Kapy
/// Notes on Kapy AI, on a new question with the files, for the person to say
/// there what to do with them; Add to Notes opens it on the note picker.
/// With Kapy AI switched off, only Add to Notes is offered. Either leaves
/// the files in the App Group first, where Kapy Notes takes them
/// (ios/Runner/ShareInbox.swift, lib/core/share_inbox.dart), so a Kapy Notes
/// that doesn't open from here still has them the next time it is open.
/// Nothing leaves the device here, and nothing is sent to Kapy AI until the
/// person asks.
///
/// Files are copied as they are, never decoded, into `share_inbox/.tmp-<id>`
/// as soon as the sheet opens, and renamed to `<id>` with their share.json
/// once a button is pressed. Cancel, or the sheet going away, throws the
/// copies out; any left behind by an extension the system stopped are
/// cleared by the app after a day.
final class ShareViewController: UIViewController {
  /// KapyAttachment.perQuestion: the most files one question takes.
  static let perShare = 8
  /// proAttachmentMaxBytes less fileSealingOverhead: a file bigger than this
  /// can't be attached on any plan, so it isn't copied. The app refuses the
  /// ones too big for the person's own plan.
  static let maxBytes: Int64 = 100 * 1024 * 1024 - 41
  static let kinds: [(UTType, String)] = [(.image, "image"), (.movie, "video"), (.audio, "audio")]

  private let id = UUID().uuidString.lowercased()
  /// Whether Kapy AI is switched off in the app, which then offers only Add
  /// to Notes.
  private let kapyAiOff = ShareViewController.kapyAiIsOff()
  private var tmp: URL?
  private var copies: [Copy?] = []
  private var over = 0
  private var unread = 0
  private var tooBig: [String] = []
  private let loading = DispatchGroup()
  private var saved = false

  private let ask = UIButton(type: .system)
  private let addToNotes = UIButton(type: .system)
  private let done = UIButton(type: .system)
  private let hint = UILabel()
  /// Where what is shared is shown, in the room above the buttons: one
  /// file large and whole, several as tiles in a row that scrolls.
  private let stage = UIView()
  private let strip = UIStackView()
  private var tiles: [UIView] = []
  /// Whether one file is shown, alone on the stage.
  private var single = false

  /// Where Kapy Notes puts what is shared, as share.json says it
  /// (lib/core/share_inbox.dart).
  private enum Into: String {
    case kapyAi
    case note
  }

  private struct Copy {
    let file: URL
    let mime: String
    let kind: String
  }

  // MARK: Look

  private var dark: Bool { traitCollection.userInterfaceStyle == .dark }
  private var ink: UIColor { dark ? UIColor(hex: 0xEDEDED) : UIColor(hex: 0x171717) }
  private var secondary: UIColor { dark ? UIColor(hex: 0xA3A3A3) : UIColor(hex: 0x525252) }
  private var page: UIColor { dark ? UIColor(hex: 0x1A1A1A) : UIColor(hex: 0xFFFFFF) }
  private var chip: UIColor { dark ? UIColor(hex: 0x262626) : UIColor(hex: 0xF1F1F1) }
  private var accentFill: UIColor { dark ? UIColor(hex: 0xC05815) : UIColor(hex: 0xBD5A22) }

  /// Geist at [size], scaled with the person's text size up to [most]
  /// points, where given.
  private func geist(
    _ size: CGFloat, _ weight: UIFont.Weight = .regular, most: CGFloat? = nil
  ) -> UIFont {
    let base = UIFont(name: "Geist", size: size) ?? .systemFont(ofSize: size)
    let traits = [UIFontDescriptor.TraitKey.weight: weight]
    let descriptor = base.fontDescriptor.addingAttributes([.traits: traits])
    let font = UIFont(descriptor: descriptor, size: size)
    guard let most else { return UIFontMetrics.default.scaledFont(for: font) }
    return UIFontMetrics.default.scaledFont(for: font, maximumPointSize: most)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    // Half the screen where the host lets the sheet be, which leaves the
    // buttons where they are, at the bottom edge.
    sheetPresentationController?.detents = [.medium(), .large()]
    sheetPresentationController?.prefersGrabberVisible = true
    single = providers().compactMap(Self.kind(of:)).count == 1
    build()
    start()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    paint()
  }

  private func build() {
    let cancel = UIButton(type: .system)
    cancel.setTitle("Cancel", for: .normal)
    // Held at the largest size before the accessibility sizes, as the
    // system's own bars are.
    cancel.titleLabel?.font = geist(17, most: 23)
    cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    cancel.accessibilityIdentifier = "share-cancel"

    let title = UILabel()
    title.text = "Kapy Notes"
    title.font = geist(17, .semibold, most: 23)
    title.setContentCompressionResistancePriority(.defaultHigh - 1, for: .horizontal)
    title.textAlignment = .center
    title.tag = 1

    let bar = UIView()
    // Centred, unless that would run it into Cancel.
    let centered = title.centerXAnchor.constraint(equalTo: bar.centerXAnchor)
    centered.priority = .defaultHigh
    for view in [cancel, title] {
      view.translatesAutoresizingMaskIntoConstraints = false
      bar.addSubview(view)
    }
    NSLayoutConstraint.activate([
      cancel.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
      cancel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      title.leadingAnchor.constraint(greaterThanOrEqualTo: cancel.trailingAnchor, constant: 8),
      title.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor),
      centered,
      title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      bar.heightAnchor.constraint(equalToConstant: 52),
    ])

    let several = providers().count > 1
    let these = several ? "these" : "this"
    hint.text =
      kapyAiOff
      ? "Kapy\u{00A0}Notes opens so you can choose a note for \(these)."
      : "Kapy\u{00A0}Notes opens with \(these). Nothing is sent until you ask."
    hint.font = geist(13)
    hint.adjustsFontForContentSizeCategory = true
    hint.numberOfLines = 0
    // The hint and the buttons keep their own height, and the stage takes
    // the rest; where there's none left, the hint gives way, never a button.
    hint.setContentHuggingPriority(.required, for: .vertical)
    hint.setContentCompressionResistancePriority(.required - 1, for: .vertical)

    // The way most people go first, where Save was; with Kapy AI switched
    // off, Add to Notes takes its place.
    style(ask, "Ask Kapy", id: "share-ask-kapy", action: #selector(askTapped))
    style(addToNotes, "Add to Notes", id: "share-add-to-notes", action: #selector(addToNotesTapped))
    style(done, "Done", id: "share-done", action: #selector(doneTapped))
    done.isHidden = true

    // At the bottom edge, within the thumb's reach, whatever height the
    // sheet is given.
    let buttons = kapyAiOff ? [addToNotes, done] : [ask, addToNotes, done]
    let actions = UIStackView(arrangedSubviews: [hint] + buttons)
    actions.axis = .vertical
    actions.spacing = 12
    actions.setCustomSpacing(16, after: hint)

    for part in [bar, stage, actions] {
      part.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(part)
    }
    let guide = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      bar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
      bar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
      bar.topAnchor.constraint(equalTo: guide.topAnchor, constant: 4),
      stage.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
      stage.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
      stage.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
      stage.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -16),
      actions.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
      actions.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
      actions.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16),
    ])
    stage.heightAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true

    if !single {
      // Tiles as tall as the stage up to 160 points, square, in a row that
      // scrolls; the stage gives way first at the largest text sizes.
      strip.axis = .horizontal
      strip.spacing = 8
      let scroller = UIScrollView()
      scroller.showsHorizontalScrollIndicator = false
      strip.translatesAutoresizingMaskIntoConstraints = false
      scroller.translatesAutoresizingMaskIntoConstraints = false
      scroller.addSubview(strip)
      stage.addSubview(scroller)
      // Above everything inside a tile, below the hint's own height.
      let tall = scroller.heightAnchor.constraint(equalToConstant: 160)
      tall.priority = UILayoutPriority(900)
      // Centred while the row doesn't fill the width; from the left, and
      // scrolling, once it does.
      let content = scroller.contentLayoutGuide
      let snug = content.widthAnchor.constraint(equalTo: strip.widthAnchor)
      snug.priority = .defaultLow
      NSLayoutConstraint.activate([
        content.widthAnchor.constraint(greaterThanOrEqualTo: scroller.frameLayoutGuide.widthAnchor),
        snug,
        strip.centerXAnchor.constraint(equalTo: content.centerXAnchor),
        strip.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor),
        strip.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
        strip.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
        strip.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
        strip.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
        scroller.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
        scroller.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
        scroller.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
        scroller.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
        tall,
      ])
    }
    paint()
  }

  /// A full-width button at least 50 points high, whose title wraps rather
  /// than clips at the largest text sizes.
  private func style(_ button: UIButton, _ title: String, id: String, action: Selector) {
    var look = UIButton.Configuration.filled()
    look.title = title
    look.cornerStyle = .fixed
    look.background.cornerRadius = 12
    look.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
    look.titleLineBreakMode = .byWordWrapping
    let font = geist(17, .semibold)
    look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = font
      return outgoing
    }
    button.configuration = look
    button.addTarget(self, action: action, for: .touchUpInside)
    button.accessibilityIdentifier = id
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
    button.setContentHuggingPriority(.required, for: .vertical)
    button.setContentCompressionResistancePriority(.required, for: .vertical)
  }

  /// The button that leads, filled with the accent: Ask Kapy, or Add to
  /// Notes where it is the only way on.
  private var lead: UIButton { kapyAiOff ? addToNotes : ask }

  private func paint() {
    view.backgroundColor = page
    (view.viewWithTag(1) as? UILabel)?.textColor = ink
    hint.textColor = done.isHidden ? secondary : ink
    for button in [ask, addToNotes, done] {
      let leads = button === lead || button === done
      button.configuration?.baseBackgroundColor = leads ? accentFill : chip
      button.configuration?.baseForegroundColor = leads ? .white : ink
    }
    view.tintColor = ink
    for tile in tiles {
      tile.backgroundColor = chip
      (tile.viewWithTag(3) as? UILabel)?.textColor = secondary
    }
  }

  // MARK: Copying

  private enum Copied {
    case whole(Copy)
    case tooBig(String)
    case failed
  }

  /// Names already given in this share, touched only on the main thread.
  private var names = Set<String>()

  private func start() {
    let all = providers()
    guard let inbox = Self.inbox() else {
      unread = all.count
      return
    }
    let tmp = inbox.appendingPathComponent(".tmp-\(id)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    } catch {
      unread = all.count
      return
    }
    self.tmp = tmp
    for provider in all {
      guard let found = Self.kind(of: provider) else {
        unread += 1
        continue
      }
      if copies.count >= Self.perShare {
        over += 1
        continue
      }
      let (type, kind) = found
      let index = copies.count
      copies.append(nil)
      let tile = addTile()
      loading.enter()
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { [weak self] url, _ in
        // The file at url is the system's and goes once this returns, so
        // it is copied here, off the main thread.
        var copied = Copied.failed
        if let url, let self {
          copied = self.copy(url, to: tmp, type: type, kind: kind, suggested: provider.suggestedName, index: index)
        }
        DispatchQueue.main.async {
          guard let self else { return }
          switch copied {
          case .whole(let copy):
            self.copies[index] = copy
            self.fill(tile, with: copy)
          case .tooBig(let name):
            self.tooBig.append(name)
            tile.alpha = 0.4
          case .failed:
            self.unread += 1
            tile.alpha = 0.4
          }
          self.loading.leave()
        }
      }
    }
  }

  private func providers() -> [NSItemProvider] {
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    return items.flatMap { $0.attachments ?? [] }
  }

  /// The first kind of file Kapy Notes takes that [provider] has, as the
  /// type it has it in.
  private static func kind(of provider: NSItemProvider) -> (UTType, String)? {
    for identifier in provider.registeredTypeIdentifiers {
      guard let type = UTType(identifier) else { continue }
      for (taken, kind) in kinds where type.conforms(to: taken) {
        return (type, kind)
      }
    }
    return nil
  }

  private func copy(
    _ url: URL, to tmp: URL, type: UTType, kind: String, suggested: String?, index: Int
  ) -> Copied {
    let name = Self.name(for: url, suggested: suggested, type: type, kind: kind, index: index)
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if Int64(size) > Self.maxBytes { return .tooBig(name) }
    let ext = (name as NSString).pathExtension
    guard
      let mime = type.preferredMIMEType ?? UTType(filenameExtension: ext)?.preferredMIMEType,
      mime.hasPrefix(kind + "/")
    else { return .failed }
    let claim = { () -> URL in
      let unique = Self.unique(name, in: self.names)
      self.names.insert(unique)
      return tmp.appendingPathComponent(unique)
    }
    let file = Thread.isMainThread ? claim() : DispatchQueue.main.sync(execute: claim)
    do {
      try FileManager.default.copyItem(at: url, to: file)
    } catch {
      return .failed
    }
    return .whole(Copy(file: file, mime: mime, kind: kind))
  }

  /// The name the file had in the other app, or "Photo 1.jpg" and the like
  /// where it had none, with no path separators or leading dots.
  private static func name(
    for url: URL, suggested: String?, type: UTType, kind: String, index: Int
  ) -> String {
    let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "") : url.pathExtension
    var name = url.lastPathComponent
    if let suggested, !suggested.isEmpty {
      name = (suggested as NSString).pathExtension.isEmpty && !ext.isEmpty
        ? "\(suggested).\(ext)" : suggested
    }
    var plain = String(
      name.map { character -> Character in
        let control = character.asciiValue.map { $0 < 0x20 } ?? false
        return control || "/\\:".contains(character) ? "_" : character
      }
    )
    while plain.hasPrefix(".") { plain.removeFirst() }
    plain = String(plain.prefix(100))
    if (plain as NSString).deletingPathExtension.isEmpty {
      let fallback = ["image": "Photo", "video": "Video", "audio": "Recording"][kind] ?? "File"
      plain = ext.isEmpty ? "\(fallback) \(index + 1)" : "\(fallback) \(index + 1).\(ext)"
    }
    return plain
  }

  /// [name], or "name (2)" and on where a file before it had the same name,
  /// and never share.json.
  private static func unique(_ name: String, in taken: Set<String>) -> String {
    let base = (name as NSString).deletingPathExtension
    let ext = (name as NSString).pathExtension
    var candidate = name
    var n = 2
    while taken.contains(candidate) || candidate == "share.json" {
      candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
      n += 1
    }
    return candidate
  }

  static func inbox() -> URL? {
    guard
      let group = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: "group.com.kapybara.kapynotes"
      )
    else { return nil }
    let inbox = group.appendingPathComponent("share_inbox", isDirectory: true)
    try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    return inbox
  }

  /// Whether the app last said Kapy AI is switched off, by leaving
  /// `.kapy-ai-off` in the inbox (lib/core/share_inbox.dart).
  static func kapyAiIsOff() -> Bool {
    guard let inbox = inbox() else { return false }
    return FileManager.default.fileExists(atPath: inbox.appendingPathComponent(".kapy-ai-off").path)
  }

  // MARK: Tiles

  private func addTile() -> UIView {
    let tile = UIView()
    tile.layer.cornerRadius = single ? 16 : 12
    tile.clipsToBounds = true
    tile.backgroundColor = chip
    tile.translatesAutoresizingMaskIntoConstraints = false
    tiles.append(tile)
    guard single else {
      tile.widthAnchor.constraint(equalTo: tile.heightAnchor).isActive = true
      strip.addArrangedSubview(tile)
      return tile
    }
    // As big as the stage lets it be, until its picture gives it its shape;
    // weaker than the hint's and the buttons' heights, so the stage, and the
    // tile in it, gives way first.
    stage.addSubview(tile)
    let wide = tile.widthAnchor.constraint(equalTo: stage.widthAnchor)
    wide.priority = UILayoutPriority(300)
    let tall = tile.heightAnchor.constraint(equalTo: stage.heightAnchor)
    tall.priority = UILayoutPriority(299)
    NSLayoutConstraint.activate([
      tile.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
      tile.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
      tile.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor),
      tile.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
      wide,
      tall,
    ])
    return tile
  }

  private func fill(_ tile: UIView, with copy: Copy) {
    var picture: UIImage?
    let pixels: CGFloat = single ? 1200 : 480
    if copy.kind == "image" { picture = Self.thumbnail(ofPicture: copy.file, pixels: pixels) }
    if copy.kind == "video" { picture = Self.thumbnail(ofVideo: copy.file, pixels: pixels) }
    if single {
      // Whole, in its own shape; a file with no picture is a square chip.
      let shape = picture?.size ?? CGSize(width: 1, height: 1)
      if shape.width > 0 && shape.height > 0 {
        tile.heightAnchor.constraint(
          equalTo: tile.widthAnchor, multiplier: shape.height / shape.width
        ).isActive = true
      }
      if picture == nil { tile.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true }
    }
    let shown: UIView
    if let picture {
      let image = UIImageView(image: picture)
      image.contentMode = .scaleAspectFill
      // Sized by its tile, never by the picture's own pixels.
      for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
        image.setContentHuggingPriority(UILayoutPriority(1), for: axis)
        image.setContentCompressionResistancePriority(UILayoutPriority(1), for: axis)
      }
      shown = image
    } else {
      let label = UILabel()
      label.text = copy.file.lastPathComponent
      label.font = geist(13)
      label.numberOfLines = 3
      label.lineBreakMode = .byTruncatingMiddle
      label.textAlignment = .center
      label.textColor = secondary
      label.tag = 3
      shown = label
    }
    shown.translatesAutoresizingMaskIntoConstraints = false
    tile.addSubview(shown)
    let inset: CGFloat = picture == nil ? 6 : 0
    NSLayoutConstraint.activate([
      shown.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: inset),
      shown.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -inset),
      shown.topAnchor.constraint(equalTo: tile.topAnchor, constant: inset),
      shown.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -inset),
    ])
    tile.accessibilityLabel = copy.file.lastPathComponent
    tile.isAccessibilityElement = true
  }

  /// A picture of [file] at most [pixels] on its longer side, read without
  /// decoding it whole.
  private static func thumbnail(ofPicture file: URL, pixels: CGFloat) -> UIImage? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: pixels,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image)
  }

  private static func thumbnail(ofVideo file: URL, pixels: CGFloat) -> UIImage? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: pixels, height: pixels)
    guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
    return UIImage(cgImage: image)
  }

  // MARK: Ask Kapy, Add to Notes and Cancel

  @objc private func askTapped() { send(into: .kapyAi, pressed: ask) }

  @objc private func addToNotesTapped() { send(into: .note, pressed: addToNotes) }

  @objc private func doneTapped() { extensionContext?.completeRequest(returningItems: nil) }

  /// Once every file is copied, which for a long video takes a while,
  /// stores the share and opens Kapy Notes on it. Where Kapy Notes doesn't
  /// open, the share stays stored, and the sheet says so and how to get to
  /// it, as the notification does where Kapy Notes may post one.
  private func send(into: Into, pressed: UIButton) {
    for button in [ask, addToNotes] { button.isEnabled = false }
    pressed.configuration?.showsActivityIndicator = true
    loading.notify(queue: .main) { [weak self] in
      guard let self else { return }
      let stored = self.store(into: into)
      self.saved = stored
      guard stored else {
        self.extensionContext?.completeRequest(returningItems: nil)
        return
      }
      Self.tellApp()
      let files = self.copies.compactMap { $0 }.count
      self.openKapyNotes { opened in
        guard opened else {
          self.sayWhereItIs(files: files, into: into)
          return
        }
        self.extensionContext?.completeRequest(returningItems: nil)
      }
    }
  }

  /// The address Kapy Notes opens on for a share (ios/Runner/QuickCapture.swift).
  private static let shareAddress = URL(string: "kapynotes://share")!

  /// The one place the extension opens Kapy Notes. iOS gives a share
  /// extension no supported way to, so this is the known one: the
  /// UIApplication up the responder chain, asked to open Kapy Notes'
  /// address. [then] hears whether it did: false where there is no
  /// UIApplication, or no answer within a second, and then true should
  /// Kapy Notes open after all. Taken out, every share goes the way a false
  /// one does.
  private func openKapyNotes(then: @escaping (Bool) -> Void) {
    var answered: Bool?
    let answer = { (opened: Bool) in
      guard answered == nil || (answered == false && opened) else { return }
      answered = opened
      then(opened)
    }
    var responder: UIResponder? = self
    while let current = responder {
      if let application = current as? UIApplication {
        application.open(Self.shareAddress, options: [:]) { opened in
          DispatchQueue.main.async { answer(opened) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { answer(false) }
        return
      }
      responder = current.next
    }
    answer(false)
  }

  /// Where Kapy Notes didn't open: the share is kept, and the sheet says
  /// so, with Done in place of the buttons.
  private func sayWhereItIs(files: Int, into: Into) {
    let them = files == 1 ? "it" : "them"
    hint.text =
      into == .kapyAi
      ? "Saved. Open Kapy\u{00A0}Notes to ask Kapy about \(them)."
      : "Saved. Open Kapy\u{00A0}Notes to choose a note for \(them)."
    hint.font = geist(17)
    ask.isHidden = true
    addToNotes.isHidden = true
    done.isHidden = false
    paint()
    Self.notify(files: files, into: into) {}
  }

  @objc private func cancelTapped() {
    throwOut()
    extensionContext?.cancelRequest(
      withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    )
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if !saved { throwOut() }
  }

  private func throwOut() {
    loading.notify(queue: .global(qos: .utility)) { [tmp] in
      if let tmp { try? FileManager.default.removeItem(at: tmp) }
    }
  }

  /// Writes share.json beside the copies and renames the folder, so the app
  /// only ever sees a share that is whole. False when there is nothing for
  /// it to take or say.
  private func store(into: Into) -> Bool {
    guard let tmp else { return false }
    let inbox = tmp.deletingLastPathComponent()
    let files = copies.compactMap { $0 }
    if files.isEmpty && over == 0 && unread == 0 && tooBig.isEmpty { return false }
    var manifest: [String: Any] = [
      "version": 1,
      "files": files.map { copy in
        [
          "file": copy.file.lastPathComponent,
          "mime": copy.mime,
          "bytes": (try? copy.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0,
        ] as [String: Any]
      },
      "over": over,
      "unread": unread,
      "tooBig": tooBig,
    ]
    manifest["into"] = into.rawValue
    do {
      let data = try JSONSerialization.data(withJSONObject: manifest)
      try data.write(to: tmp.appendingPathComponent("share.json"), options: .atomic)
      try FileManager.default.moveItem(at: tmp, to: inbox.appendingPathComponent(id, isDirectory: true))
      return true
    } catch {
      return false
    }
  }

  /// Where Kapy Notes may already show notifications, one saying the files
  /// are ready, which opens Kapy Notes on a tap. The extension never asks
  /// for that permission, and posts nothing where it isn't given. [done]
  /// runs once the notification is handed over.
  private static func notify(files: Int, into: Into, done: @escaping () -> Void) {
    guard files > 0 else {
      done()
      return
    }
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      let allowed: [UNAuthorizationStatus] = [.authorized, .provisional, .ephemeral]
      guard allowed.contains(settings.authorizationStatus), settings.alertSetting == .enabled
      else {
        DispatchQueue.main.async(execute: done)
        return
      }
      let content = UNMutableNotificationContent()
      content.body =
        switch (into, files == 1) {
        case (.kapyAi, true): "Saved for Kapy AI. Tap to ask about it."
        case (.kapyAi, false): "Saved for Kapy AI. Tap to ask about them."
        case (.note, true): "Saved. Tap to choose a note for it."
        case (.note, false): "Saved. Tap to choose a note for them."
        }
      content.threadIdentifier = "share"
      let request = UNNotificationRequest(identifier: "share", content: content, trigger: nil)
      center.add(request) { _ in DispatchQueue.main.async(execute: done) }
    }
  }

  /// Lets a running Kapy Notes know at once.
  private static func tellApp() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName("com.kapybara.kapynotes.shared" as CFString),
      nil, nil, true
    )
  }
}

private extension UIColor {
  convenience init(hex: UInt32) {
    self.init(
      red: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: 1
    )
  }
}
