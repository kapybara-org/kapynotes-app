import Foundation
import Flutter

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// Apple's on-device language model, writing the summary of a voice note.
///
/// The appeal over anything we could ship is that the weights are already on
/// the device: no download, no account, no minutes, and the transcript never
/// leaves it. The cost is that it is conditional — the phone has to be
/// eligible, Apple Intelligence has to be on, and the model has to have
/// finished arriving — so `availability` is a real question with four
/// answers and the Dart side asks it every time rather than remembering.
///
/// Everything here is compiled behind `canImport` and `#available` so that a
/// build on an older SDK, or a run on an older iOS, is a phone that answers
/// "unsupported" rather than one that fails to launch.
///
/// The twin of `macos/Runner/Summaries.swift`. The two runners are separate
/// targets with separate Flutter imports, which is how the rest of this app's
/// native code is arranged too.
enum Summaries {
  private static let channelName = "kapynotes/summaries"

  /// Roughly what the base model will take before it starts refusing, in
  /// characters. The Dart side clamps first; this is the backstop for a
  /// caller that did not.
  private static let maximumTranscript = 12_000

  /// Kapy AI's answers as they are written, held for as long as the app runs.
  private static var answerEvents: FlutterEventChannel?
  private static let answerStream = AnswerStream()

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let events = FlutterEventChannel(name: "\(channelName)/answer", binaryMessenger: messenger)
    events.setStreamHandler(answerStream)
    answerEvents = events
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "availability":
        result(availability())
      case "writes":
        result(writes(call.arguments as? String))
      case "summarize":
        run(call.arguments, result, asSummary: true)
      case "rewrite":
        run(call.arguments, result, asSummary: false)
      case "answer":
        answer(call.arguments, result)
      case "physicalMemory":
        // Whether a downloaded model is worth offering at all. Cheap, exact,
        // and the alternative is letting the OS answer by killing us.
        result(Int(ProcessInfo.processInfo.physicalMemory))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// One of `ready`, `disabled`, `preparing`, `unsupported`.
  ///
  /// Four answers rather than two because they ask for different things.
  /// "Disabled" is somebody to turn Apple Intelligence on, and is by far the
  /// most common reason a capable machine says no. "Preparing" is the only
  /// one that becomes "ready" on its own, so it is the only one where the
  /// right advice is to wait. "Unsupported" is the end of the road.
  private static func availability() -> String {
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        switch SystemLanguageModel.default.availability {
        case .available:
          return "ready"
        case .unavailable(let reason):
          switch reason {
          case .appleIntelligenceNotEnabled:
            return "disabled"
          case .modelNotReady:
            return "preparing"
          default:
            return "unsupported"
          }
        @unknown default:
          return "unsupported"
        }
      }
    #endif
    return "unsupported"
  }

  /// Whether the model writes `language`, an ISO 639-1 code such as `hi`.
  ///
  /// Apple Intelligence covers a fixed set of languages, and Hindi is not one
  /// of them: asked anyway, it answers in English or not at all. The model's
  /// own answer rather than a list kept on the Dart side, so a new OS that
  /// adds a language is used the day it ships. No language is "the transcript
  /// did not say", which the model may try.
  private static func writes(_ language: String?) -> Bool {
    guard let language, !language.isEmpty else { return true }
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        return SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
      }
    #endif
    return false
  }

  /// Both jobs, which differ only in the shape of the answer.
  ///
  /// One entry point because everything around the model call — the argument
  /// checking, the length clamp, the availability dance, the hop back to the
  /// main actor — is identical, and two copies of it would be two things to
  /// keep in step.
  private static func run(
    _ rawArguments: Any?, _ result: @escaping FlutterResult, asSummary: Bool
  ) {
    guard
      let arguments = rawArguments as? [String: Any],
      let rawText = arguments["text"] as? String,
      !rawText.isEmpty
    else {
      result(
        FlutterError(
          code: "arguments", message: "A transcript is required.", details: nil))
      return
    }
    let text = String(rawText.prefix(maximumTranscript))
    let language = arguments["language"] as? String
    let instruction = (arguments["instruction"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    // A rewrite is defined by its instruction; without one there is nothing
    // to ask for, and answering anyway would be inventing the request.
    if !asSummary, instruction?.isEmpty ?? true {
      result(
        FlutterError(
          code: "arguments", message: "An instruction is required.", details: nil))
      return
    }

    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        Task {
          do {
            let answer: Any =
              asSummary
              ? try await write(
                transcript: text, language: language, instruction: instruction)
              : try await rewrite(transcript: text, instruction: instruction ?? "")
            await MainActor.run { result(answer) }
          } catch {
            await MainActor.run {
              result(
                FlutterError(
                  code: "failed",
                  message: error.localizedDescription,
                  details: nil))
            }
          }
        }
        return
      }
    #endif

    result(
      FlutterError(
        code: "unavailable",
        message: "Apple Intelligence is not available on this device.",
        details: nil))
  }

  /// Kapy AI: a question about the person's notes, answered in free text.
  ///
  /// The instructions come from the app whole rather than after
  /// `groundRules`, which are about a transcript and would have the model
  /// talk about one. The app has already fitted the notes to the context.
  private static func answer(_ arguments: Any?, _ result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
      let instructions = arguments["instructions"] as? String,
      let prompt = arguments["prompt"] as? String,
      !prompt.isEmpty
    else {
      result(
        FlutterError(code: "arguments", message: "A prompt is required.", details: nil))
      return
    }

    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        Task {
          do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            await MainActor.run { result(response.content) }
          } catch {
            await MainActor.run {
              result(
                FlutterError(
                  code: "failed",
                  message: error.localizedDescription,
                  details: nil))
            }
          }
        }
        return
      }
    #endif

    result(
      FlutterError(
        code: "unavailable",
        message: "Apple Intelligence is not available on this device.",
        details: nil))
  }

  #if canImport(FoundationModels)
    /// The shape the model is asked to fill in.
    ///
    /// Guided generation rather than "please answer as JSON": the framework
    /// constrains decoding to this type, so there is no preamble to strip, no
    /// fence to unwrap, and no retry when it writes prose instead.
    @available(iOS 26.0, *)
    @Generable
    struct NoteSummary {
      @Guide(description: "A title of at most six words, in the language of the transcript")
      var title: String

      @Guide(description: "Between two and five short points, each one sentence, in the language of the transcript")
      var points: [String]
    }

    /// What the model is told no matter what the user asked for.
    ///
    /// A user's instruction is added after this, never in place of it: they
    /// are choosing what kind of summary they get, not whether the model may
    /// make things up about their own notes.
    private static let groundRules = """
      You work on a transcript of somebody talking into a notes app. \
      Keep the speaker's own words and names. Use only what the transcript \
      says: do not add advice, praise, or any fact that is not in it. Do not \
      explain what you are doing and do not address the reader.
      """

    @available(iOS 26.0, *)
    private static func write(
      transcript: String, language: String?, instruction: String?
    ) async throws -> [String: Any] {
      let asked =
        (instruction?.isEmpty ?? true)
        ? "Summarise it: a short title and a few one-sentence points."
        : instruction!
      let session = LanguageModelSession(
        instructions: """
          \(groundRules)

          \(asked)

          Write in the same language as the transcript.
          """
      )
      let response = try await session.respond(
        to: "Here is the transcript.\n\n\(transcript)",
        generating: NoteSummary.self
      )
      let summary = response.content
      return [
        "title": summary.title,
        "points": summary.points,
      ]
    }

    /// A piece of writing rather than a summary — a post, usually.
    ///
    /// No guided generation on purpose: the answer is the deliverable and is
    /// meant to be copied out whole, so constraining it to a struct would
    /// only give the model a shape to fight.
    @available(iOS 26.0, *)
    private static func rewrite(transcript: String, instruction: String) async throws
      -> String
    {
      let session = LanguageModelSession(
        instructions: """
          \(groundRules)

          \(instruction)

          Reply with the finished text only: no preamble, no explanation, no \
          surrounding quotation marks.
          """
      )
      let response = try await session.respond(
        to: "Here is the transcript.\n\n\(transcript)"
      )
      return response.content
    }
  #endif
}

/// Kapy AI's answer as the model writes it: each event is the whole answer
/// so far, and the app passes on what is new. Cancelling, which the app does
/// when the person stops the answer, stops the model.
final class AnswerStream: NSObject, FlutterStreamHandler {
  private var task: Task<Void, Never>?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    guard let arguments = arguments as? [String: Any],
      let instructions = arguments["instructions"] as? String,
      let prompt = arguments["prompt"] as? String,
      !prompt.isEmpty
    else {
      return FlutterError(code: "arguments", message: "A prompt is required.", details: nil)
    }

    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        task?.cancel()
        task = Task {
          do {
            let session = LanguageModelSession(instructions: instructions)
            for try await snapshot in session.streamResponse(to: prompt) {
              if Task.isCancelled { return }
              let text = snapshot.content
              await MainActor.run { events(text) }
            }
            if Task.isCancelled { return }
            await MainActor.run { events(FlutterEndOfEventStream) }
          } catch {
            if Task.isCancelled { return }
            await MainActor.run {
              events(FlutterError(code: "failed", message: nil, details: nil))
            }
          }
        }
        return nil
      }
    #endif

    return FlutterError(
      code: "unavailable",
      message: "Apple Intelligence is not available on this device.",
      details: nil)
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    task?.cancel()
    task = nil
    return nil
  }
}
