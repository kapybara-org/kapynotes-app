import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Kapy Notes in the share sheet, for photos, videos and audio: a small sheet
/// that shows what is being shared and asks, if the person likes, what Kapy
/// AI should do with it. Save leaves the files in the App Group, where Kapy
/// Notes takes them the next time it is open (ios/Runner/ShareInbox.swift,
/// lib/core/share_inbox.dart) and opens Kapy AI on a new question with them.
/// Nothing leaves the device here, and nothing is sent to Kapy AI until the
/// person asks.
///
/// Files are copied as they are, never decoded, into `share_inbox/.tmp-<id>`
/// as soon as the sheet opens, and renamed to `<id>` with their share.json
/// on Save. Cancel, or the sheet going away, throws the copies out; any left
/// behind by an extension the system stopped are cleared by the app after a
/// day.
final class ShareViewController: UIViewController, UITextViewDelegate {
  /// KapyAttachment.perQuestion: the most files one question takes.
  static let perShare = 8
  /// proAttachmentMaxBytes less fileSealingOverhead: a file bigger than this
  /// can't be attached on any plan, so it isn't copied. The app refuses the
  /// ones too big for the person's own plan.
  static let maxBytes: Int64 = 100 * 1024 * 1024 - 41
  static let kinds: [(UTType, String)] = [(.image, "image"), (.movie, "video"), (.audio, "audio")]

  private let id = UUID().uuidString.lowercased()
  /// Whether Kapy AI is switched off in the app, which then asks for a note
  /// to add what is shared to, and has no use for words.
  private let kapyAiOff = ShareViewController.kapyAiIsOff()
  private var tmp: URL?
  private var copies: [Copy?] = []
  private var over = 0
  private var unread = 0
  private var tooBig: [String] = []
  private let loading = DispatchGroup()
  private var saved = false

  private let field = UITextView()
  private let placeholder = UILabel()
  private let save = UIButton(type: .system)
  private let strip = UIStackView()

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
  private var divider: UIColor { dark ? UIColor(hex: 0x2E2E2E) : UIColor(hex: 0xE5E5E5) }
  private var accentFill: UIColor { dark ? UIColor(hex: 0xC05815) : UIColor(hex: 0xBD5A22) }

  private func geist(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
    let base = UIFont(name: "Geist", size: size) ?? .systemFont(ofSize: size)
    let traits = [UIFontDescriptor.TraitKey.weight: weight]
    let descriptor = base.fontDescriptor.addingAttributes([.traits: traits])
    return UIFontMetrics.default.scaledFont(for: UIFont(descriptor: descriptor, size: size))
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    build()
    start()
  }

  /// With the caret in the field and the keyboard up, for words to go with
  /// what is shared at once.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if !saved && !kapyAiOff { field.becomeFirstResponder() }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    paint()
  }

  private func build() {
    let cancel = UIButton(type: .system)
    cancel.setTitle("Cancel", for: .normal)
    cancel.titleLabel?.font = geist(17)
    cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
    cancel.accessibilityIdentifier = "share-cancel"

    let title = UILabel()
    title.text = "Kapy Notes"
    title.font = geist(17, .semibold)
    title.textAlignment = .center
    title.tag = 1

    let bar = UIView()
    for view in [cancel, title] {
      view.translatesAutoresizingMaskIntoConstraints = false
      bar.addSubview(view)
    }
    NSLayoutConstraint.activate([
      cancel.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
      cancel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      title.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
      title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      bar.heightAnchor.constraint(equalToConstant: 52),
    ])

    strip.axis = .horizontal
    strip.spacing = 8
    let scroller = UIScrollView()
    scroller.showsHorizontalScrollIndicator = false
    strip.translatesAutoresizingMaskIntoConstraints = false
    scroller.addSubview(strip)
    NSLayoutConstraint.activate([
      strip.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
      strip.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
      strip.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
      strip.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
      strip.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
      scroller.heightAnchor.constraint(equalToConstant: 72),
    ])

    field.font = geist(17)
    field.backgroundColor = .clear
    field.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
    field.layer.cornerRadius = 12
    field.layer.borderWidth = 1
    field.delegate = self
    field.accessibilityLabel = "What should Kapy AI do?"
    field.accessibilityIdentifier = "share-words"
    placeholder.text = "What should Kapy AI do?"
    placeholder.font = geist(17)
    placeholder.translatesAutoresizingMaskIntoConstraints = false
    field.addSubview(placeholder)
    NSLayoutConstraint.activate([
      placeholder.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 15),
      placeholder.topAnchor.constraint(equalTo: field.topAnchor, constant: 12),
      field.heightAnchor.constraint(equalToConstant: 96),
    ])

    let hint = UILabel()
    hint.text =
      kapyAiOff
      ? "The next time you open Kapy\u{00A0}Notes, you choose a note to add these to."
      : "Kapy AI opens with these the next time you open Kapy\u{00A0}Notes. Nothing is sent until you ask."
    hint.font = geist(13)
    hint.numberOfLines = 0
    hint.tag = 2

    save.setTitle("Save", for: .normal)
    save.titleLabel?.font = geist(17, .semibold)
    save.layer.cornerRadius = 12
    save.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
    save.accessibilityIdentifier = "share-save"
    save.heightAnchor.constraint(equalToConstant: 50).isActive = true

    let column = UIStackView(
      arrangedSubviews: kapyAiOff ? [bar, scroller, hint, save] : [bar, scroller, field, hint, save]
    )
    column.axis = .vertical
    column.spacing = 16
    column.setCustomSpacing(4, after: bar)
    column.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(column)
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
      column.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
      column.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
      column.bottomAnchor.constraint(
        lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -16
      ),
    ])
    paint()
  }

  private func paint() {
    view.backgroundColor = page
    (view.viewWithTag(1) as? UILabel)?.textColor = ink
    (view.viewWithTag(2) as? UILabel)?.textColor = secondary
    field.textColor = ink
    field.tintColor = accentFill
    field.layer.borderColor = divider.cgColor
    placeholder.textColor = secondary
    save.backgroundColor = accentFill
    save.setTitleColor(.white, for: .normal)
    view.tintColor = ink
    for tile in strip.arrangedSubviews {
      tile.backgroundColor = chip
      (tile.viewWithTag(3) as? UILabel)?.textColor = secondary
    }
  }

  func textViewDidChange(_ textView: UITextView) {
    placeholder.isHidden = !textView.text.isEmpty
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
    tile.layer.cornerRadius = 10
    tile.clipsToBounds = true
    tile.backgroundColor = chip
    tile.translatesAutoresizingMaskIntoConstraints = false
    tile.widthAnchor.constraint(equalToConstant: 72).isActive = true
    strip.addArrangedSubview(tile)
    return tile
  }

  private func fill(_ tile: UIView, with copy: Copy) {
    var picture: UIImage?
    if copy.kind == "image" { picture = Self.thumbnail(ofPicture: copy.file) }
    if copy.kind == "video" { picture = Self.thumbnail(ofVideo: copy.file) }
    let shown: UIView
    if let picture {
      let image = UIImageView(image: picture)
      image.contentMode = .scaleAspectFill
      shown = image
    } else {
      let label = UILabel()
      label.text = copy.file.lastPathComponent
      label.font = geist(11)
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

  /// A small picture of [file], read without decoding it whole.
  private static func thumbnail(ofPicture file: URL) -> UIImage? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 216,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image)
  }

  private static func thumbnail(ofVideo file: URL) -> UIImage? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 216, height: 216)
    guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
    return UIImage(cgImage: image)
  }

  // MARK: Save and cancel

  @objc private func saveTapped() {
    save.isEnabled = false
    save.setTitle("Saving…", for: .normal)
    let words = kapyAiOff ? "" : field.text.trimmingCharacters(in: .whitespacesAndNewlines)
    loading.notify(queue: .main) { [weak self] in
      guard let self else { return }
      let stored = self.store(words: words)
      self.saved = stored
      guard stored else {
        self.extensionContext?.completeRequest(returningItems: nil)
        return
      }
      Self.tellApp()
      Self.notify(files: self.copies.compactMap { $0 }.count, kapyAiOff: self.kapyAiOff) {
        self.extensionContext?.completeRequest(returningItems: nil)
      }
    }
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
  private func store(words: String) -> Bool {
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
    if !words.isEmpty { manifest["words"] = words }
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
  /// runs once the notification is handed over, since the extension may be
  /// stopped as soon as it completes.
  private static func notify(files: Int, kapyAiOff: Bool, done: @escaping () -> Void) {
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
        switch (kapyAiOff, files == 1) {
        case (false, true): "Saved for Kapy AI. Tap to ask about it."
        case (false, false): "Saved for Kapy AI. Tap to ask about them."
        case (true, true): "Saved. Tap to choose a note for it."
        case (true, false): "Saved. Tap to choose a note for them."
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
