import ActivityKit
import AppIntents
import Foundation

/// A talk with Kapy, as its Live Activity shows it on the Lock Screen and in
/// the Dynamic Island (V5, with V9's call icon and red hang-up). Compiled into
/// both the app, which starts and updates the activity, and this extension,
/// which draws it.
///
/// Never what was said: only that Kapy is talking, where the talk is and for
/// how long.
@available(iOS 16.1, *)
struct TalkAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// When the talk began: the time counts up from here.
    var began: Date
    /// Dart's TalkOutside: listening, thinking, speaking, paused (after a
    /// quiet spell), callPaused (for a phone call), muted or reconnecting.
    var state: String

    var muted: Bool { state == "muted" }
    var paused: Bool { state == "paused" || state == "callPaused" }
  }
}

// The Live Activity's buttons, from iOS 17, performed in the app as the
// recording's are: TalkCommands takes each to the talk, the app's own in
// TalkActivity.swift, and a stand-in in the extension, which never performs
// one.

@available(iOS 17.0, *)
struct MuteTalkIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Mute"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await TalkCommands.send("mute")
    return .result()
  }
}

@available(iOS 17.0, *)
struct UnmuteTalkIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Unmute"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await TalkCommands.send("unmute")
    return .result()
  }
}

/// Paused, Carry on takes Mute's place. After a call iOS may keep the sound
/// from an app that isn't in front; then the talk stays paused, and opening
/// the app carries it on.
@available(iOS 17.0, *)
struct CarryOnTalkIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Carry on"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await TalkCommands.send("carryOn")
    return .result()
  }
}

@available(iOS 17.0, *)
struct EndTalkIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "End"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await TalkCommands.send("end")
    return .result()
  }
}
