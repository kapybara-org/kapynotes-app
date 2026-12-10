import AVFoundation
import Flutter
import UIKit

/// Backs the "kapynotes/video_shrink" channel: the smaller copy of a long
/// video that a Pro note keeps instead of the original
/// (lib/video/video_shrink.dart).
///
/// The copy is decoded and encoded again by the phone's own hardware, through
/// AVAssetReader and AVAssetWriter: the export presets cannot be told a
/// bitrate, so they cannot be told a size.
enum VideoShrink {
  static let channelName = "kapynotes/video_shrink"
  private static var jobs: [String: ShrinkJob] = [:]

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "thumbnail":
        guard let path = args["path"] as? String else { return result(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
          let data = firstFrame(of: URL(fileURLWithPath: path))
          DispatchQueue.main.async {
            result(data.map { FlutterStandardTypedData(bytes: $0) })
          }
        }
      case "shrink":
        guard let id = args["id"] as? String,
          let source = args["source"] as? String,
          let output = args["output"] as? String,
          let videoBitrate = args["videoBitrate"] as? Int,
          let audioBitrate = args["audioBitrate"] as? Int,
          let shortSide = args["shortSide"] as? Int,
          let frameRate = args["frameRate"] as? Int
        else {
          return result(FlutterError(code: "failed", message: "bad arguments", details: nil))
        }
        let job = ShrinkJob(
          source: URL(fileURLWithPath: source),
          output: URL(fileURLWithPath: output),
          videoBitrate: videoBitrate,
          audioBitrate: audioBitrate,
          shortSide: shortSide,
          frameRate: frameRate
        )
        jobs[id] = job
        job.run(
          progress: { fraction in
            DispatchQueue.main.async {
              channel.invokeMethod("progress", arguments: ["id": id, "fraction": fraction])
            }
          },
          done: { code in
            DispatchQueue.main.async {
              jobs[id] = nil
              if let code {
                try? FileManager.default.removeItem(atPath: output)
                result(FlutterError(code: code, message: nil, details: nil))
              } else {
                result(nil)
              }
            }
          }
        )
      case "canShrink":
        result(true)
      case "cancel":
        if let id = args["id"] as? String { jobs[id]?.cancel() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  private static func firstFrame(of url: URL) -> Data? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 720, height: 720)
    guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
  }
}

/// One copy being made. Its reader and writer run on their own queues and
/// report once, with nil when the copy is finished or an error code that
/// lib/video/video_shrink.dart reads.
private final class ShrinkJob {
  let source: URL
  let output: URL
  let videoBitrate: Int
  let audioBitrate: Int
  let shortSide: Int
  let frameRate: Int

  private let lock = NSLock()
  private var cancelled = false
  private var expired = false
  private var background = UIBackgroundTaskIdentifier.invalid

  init(source: URL, output: URL, videoBitrate: Int, audioBitrate: Int, shortSide: Int, frameRate: Int) {
    self.source = source
    self.output = output
    self.videoBitrate = videoBitrate
    self.audioBitrate = audioBitrate
    self.shortSide = shortSide
    self.frameRate = frameRate
  }

  /// Only marks the job: the reader and writer are stopped on their own
  /// queues, because AVAssetWriter raises when it is cancelled while an input
  /// is still being fed or before it has started.
  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  private var isCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  func run(progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
    // A few more seconds to finish if the phone is locked; past them the copy
    // stops, and the note offers to try again.
    background = UIApplication.shared.beginBackgroundTask { [weak self] in
      guard let self else { return }
      self.lock.lock()
      self.expired = true
      self.lock.unlock()
      self.cancel()
      UIApplication.shared.endBackgroundTask(self.background)
      self.background = .invalid
    }
    let finish: (String?) -> Void = { [weak self] code in
      DispatchQueue.main.async {
        if let self, self.background != .invalid {
          UIApplication.shared.endBackgroundTask(self.background)
          self.background = .invalid
        }
      }
      done(code)
    }
    Task {
      do {
        try await self.encode(progress: progress)
        finish(nil)
      } catch {
        finish(self.code(for: error))
      }
    }
  }

  private func code(for error: Error) -> String {
    lock.lock()
    let (stopped, timedOut) = (cancelled, expired)
    lock.unlock()
    if stopped { return timedOut ? "interrupted" : "cancelled" }
    let ns = error as NSError
    if ns.domain == AVFoundationErrorDomain && ns.code == AVError.Code.diskFull.rawValue { return "no-space" }
    if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return "no-space" }
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
      underlying.domain == NSPOSIXErrorDomain && underlying.code == Int(ENOSPC)
    {
      return "no-space"
    }
    return "failed"
  }

  private func encode(progress: @escaping (Double) -> Void) async throws {
    let asset = AVURLAsset(url: source)
    let duration = try await asset.load(.duration).seconds
    guard let video = try await asset.loadTracks(withMediaType: .video).first else {
      throw NSError(domain: "VideoShrink", code: 1)
    }
    let audio = try await asset.loadTracks(withMediaType: .audio).first
    let (size, transform, sourceRate) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate)

    try? FileManager.default.removeItem(at: output)
    let reader = try AVAssetReader(asset: asset)
    let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true
    if isCancelled { throw CancellationError() }

    let short = min(size.width, size.height)
    let scale = min(1, CGFloat(shortSide) / max(short, 1))
    let even = { (value: CGFloat) in Int((value * scale / 2).rounded()) * 2 }
    // An iPhone records HDR (HLG or Dolby Vision) by default. The copy is
    // 8-bit H.264 in standard range, so the reader converts the picture's
    // colours to it, and the writer tags the copy to match.
    let standardColours = [
      AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
      AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
      AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]
    let videoOut = AVAssetReaderTrackOutput(track: video, outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      AVVideoColorPropertiesKey: standardColours,
    ])
    videoOut.alwaysCopiesSampleData = false
    reader.add(videoOut)
    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: even(size.width),
      AVVideoHeightKey: even(size.height),
      AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
      AVVideoColorPropertiesKey: standardColours,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: videoBitrate,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoExpectedSourceFrameRateKey: frameRate,
        AVVideoMaxKeyFrameIntervalKey: frameRate * 2,
      ],
    ])
    videoIn.transform = transform
    videoIn.expectsMediaDataInRealTime = false
    writer.add(videoIn)

    var audioPair: (AVAssetReaderTrackOutput, AVAssetWriterInput)?
    if let audio {
      let descriptions = try await audio.load(.formatDescriptions)
      let channels = descriptions.first
        .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
        .map { min(Int($0), 2) } ?? 2
      let audioOut = AVAssetReaderTrackOutput(track: audio, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM
      ])
      var layout = AudioChannelLayout()
      layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
      let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: max(channels, 1),
        AVSampleRateKey: 44100,
        AVEncoderBitRateKey: audioBitrate,
        AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
      ])
      audioIn.expectsMediaDataInRealTime = false
      if reader.canAdd(audioOut) && writer.canAdd(audioIn) {
        reader.add(audioOut)
        writer.add(audioIn)
        audioPair = (audioOut, audioIn)
      }
    }

    if isCancelled { throw CancellationError() }
    guard reader.startReading(), writer.startWriting() else {
      throw writer.error ?? reader.error ?? NSError(domain: "VideoShrink", code: 2)
    }
    writer.startSession(atSourceTime: .zero)

    // Frames past the rate are dropped by their time, so a 60 fps clip keeps
    // every other one and the bitrate goes on the frames that stay.
    let dropFrames = sourceRate > Float(frameRate) + 1
    let gap = 1.0 / Double(frameRate) - 0.002
    let group = DispatchGroup()
    group.enter()
    var lastKept = -Double.infinity
    var lastReported = -1.0
    videoIn.requestMediaDataWhenReady(on: DispatchQueue(label: "kapynotes.shrink.video")) {
      while videoIn.isReadyForMoreMediaData {
        guard !self.isCancelled, reader.status == .reading,
          let sample = videoOut.copyNextSampleBuffer()
        else {
          videoIn.markAsFinished()
          group.leave()
          return
        }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        if dropFrames && time - lastKept < gap { continue }
        lastKept = time
        if !videoIn.append(sample) {
          reader.cancelReading()
          videoIn.markAsFinished()
          group.leave()
          return
        }
        if duration > 0 {
          let fraction = min(time / duration, 1)
          if fraction - lastReported >= 0.01 {
            lastReported = fraction
            progress(fraction)
          }
        }
      }
    }
    if let pair = audioPair {
      let (audioOut, audioIn) = pair
      group.enter()
      audioIn.requestMediaDataWhenReady(on: DispatchQueue(label: "kapynotes.shrink.audio")) {
        while audioIn.isReadyForMoreMediaData {
          guard !self.isCancelled, reader.status == .reading,
            let sample = audioOut.copyNextSampleBuffer(),
            audioIn.append(sample)
          else {
            audioIn.markAsFinished()
            group.leave()
            return
          }
        }
      }
    }

    await withCheckedContinuation { continuation in
      group.notify(queue: .global()) { continuation.resume() }
    }
    if isCancelled {
      reader.cancelReading()
      writer.cancelWriting()
      throw CancellationError()
    }
    if reader.status == .failed || writer.status == .failed {
      writer.cancelWriting()
      throw writer.error ?? reader.error ?? NSError(domain: "VideoShrink", code: 3)
    }
    await writer.finishWriting()
    if writer.status != .completed {
      throw writer.error ?? NSError(domain: "VideoShrink", code: 4)
    }
    progress(1)
  }
}
