import AVFoundation
import Foundation
import ImageIO
import PDFKit

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Backs the "kapynotes/ai_media" channel: what Kapy AI reads of a note's
/// video or PDF (lib/ai/media_native.dart).
///
/// Stills come from AVAssetImageGenerator, turned the way the video plays; the
/// sound from an export session that copies the AAC track as it is and
/// encodes it only when it can't; a PDF's text from PDFKit.
///
/// `ios/Runner/AiMedia.swift` and `macos/Runner/AiMedia.swift` are the same
/// file, kept identical.
enum AiMedia {
  private static let channelName = "kapynotes/ai_media"
  private static let badArguments = FlutterError(code: "arguments", message: nil, details: nil)

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let url = (args["path"] as? String).map { URL(fileURLWithPath: $0) }
      switch call.method {
      case "videoFrames":
        guard let url, let fractions = args["fractions"] as? [Double],
          let maxSide = args["maxSide"] as? Int
        else { return result(badArguments) }
        Task {
          let frames = await videoFrames(url, fractions, maxSide)
          DispatchQueue.main.async { result(frames.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      case "videoAudio":
        guard let url, let outPath = args["outPath"] as? String else { return result(badArguments) }
        Task {
          let copied = await videoAudio(url, URL(fileURLWithPath: outPath))
          DispatchQueue.main.async { result(copied) }
        }
      case "pdfText":
        guard let url, let maxChars = args["maxChars"] as? Int else { return result(badArguments) }
        DispatchQueue.global(qos: .userInitiated).async {
          let text = pdfText(url, maxChars)
          DispatchQueue.main.async { result(text) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  private static func videoFrames(_ url: URL, _ fractions: [Double], _ maxSide: Int) async -> [Data] {
    let asset = AVURLAsset(url: url)
    guard let seconds = try? await asset.load(.duration).seconds, seconds > 0 else { return [] }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxSide, height: maxSide)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let last = max(0, seconds - 0.05)
    return fractions.compactMap { fraction in
      let time = CMTime(seconds: min(fraction * seconds, last), preferredTimescale: 600)
      return (try? generator.copyCGImage(at: time, actualTime: nil)).flatMap(jpeg)
    }
  }

  private static func jpeg(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
      return nil
    }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }

  /// The audio track alone, in a composition of its own, so the export never
  /// sees the picture. Passthrough keeps the AAC as it is; a track it can't
  /// put in an `.m4a` is encoded to AAC instead.
  private static func videoAudio(_ url: URL, _ out: URL) async -> Bool {
    let asset = AVURLAsset(url: url)
    let composition = AVMutableComposition()
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
      let range = try? await track.load(.timeRange),
      let audio = composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
      (try? audio.insertTimeRange(range, of: track, at: .zero)) != nil
    else { return false }
    for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
      try? FileManager.default.removeItem(at: out)
      guard let session = AVAssetExportSession(asset: composition, presetName: preset) else { continue }
      session.outputURL = out
      session.outputFileType = .m4a
      await withCheckedContinuation { continuation in
        session.exportAsynchronously { continuation.resume() }
      }
      if session.status == .completed { return true }
    }
    try? FileManager.default.removeItem(at: out)
    return false
  }

  private static func pdfText(_ url: URL, _ maxChars: Int) -> String? {
    guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
    var text = ""
    for index in 0..<document.pageCount where text.count < maxChars {
      guard let page = document.page(at: index)?.string,
        !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { continue }
      if !text.isEmpty { text += "\n\n" }
      text += page
    }
    return text.isEmpty ? nil : String(text.prefix(maxChars))
  }
}
