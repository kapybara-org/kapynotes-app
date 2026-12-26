import ActivityKit
import Flutter
import UIKit

/// A talk with Kapy's Live Activity, on the Lock Screen and in the Dynamic
/// Island (V5), for TalkAudio.swift's `showOutside` and `hideOutside`. The
/// extension draws it, in TalkLiveActivity.swift.
///
/// The `audio` background mode keeps the talk going with the screen locked;
/// this keeps it in view meanwhile, with Mute and End from iOS 17. Below iOS
/// 16.1 there are no Live Activities, and everything here does nothing.
final class TalkActivity {
  static let shared = TalkActivity()

  /// The talk's sound channel, which a press on the activity goes to.
  var channel: FlutterMethodChannel?

  /// What ActivityKit has been asked to do, one after another, in order.
  private var queue: Task<Void, Never>?

  private init() {
    // A new run of the app has no talk yet, so an activity still up was left
    // by one that ended without warning.
    hide()
  }

  /// Starts the activity, or brings it up to date.
  func show(state: String, began: Date) {
    guard #available(iOS 16.1, *) else { return }
    let content = TalkAttributes.ContentState(began: began, state: state)
    enqueue {
      if let activity = Activity<TalkAttributes>.activities.first {
        if #available(iOS 16.2, *) {
          await activity.update(ActivityContent(state: content, staleDate: nil))
        } else {
          await activity.update(using: content)
        }
        return
      }
      // Live Activities switched off for the app, or too many up: the talk
      // carries on all the same.
      if #available(iOS 16.2, *) {
        _ = try? Activity.request(
          attributes: TalkAttributes(), content: ActivityContent(state: content, staleDate: nil))
      } else {
        _ = try? Activity.request(attributes: TalkAttributes(), contentState: content)
      }
    }
  }

  func hide() {
    guard #available(iOS 16.1, *) else { return }
    enqueue { await TalkActivity.endAll() }
  }

  /// The app is going, swiped away mid-talk: the activity goes with it.
  func endBeforeExit() {
    guard #available(iOS 16.1, *), !Activity<TalkAttributes>.activities.isEmpty else { return }
    let ended = DispatchSemaphore(value: 0)
    Task.detached {
      await TalkActivity.endAll()
      ended.signal()
    }
    _ = ended.wait(timeout: .now() + 2)
  }

  private func enqueue(_ work: @escaping () async -> Void) {
    let previous = queue
    queue = Task { @MainActor in
      await previous?.value
      await work()
    }
  }

  @available(iOS 16.1, *)
  private static func endAll() async {
    for activity in Activity<TalkAttributes>.activities {
      if #available(iOS 16.2, *) {
        await activity.end(nil, dismissalPolicy: .immediate)
      } else {
        await activity.end(using: nil, dismissalPolicy: .immediate)
      }
    }
  }
}

/// A press on the talk's Live Activity, from TalkAttributes.swift's intents,
/// which the system performs here in the app: it goes to Dart as the talk's
/// presses. With no talk to take it, the activity goes.
enum TalkCommands {
  @MainActor
  static func send(_ command: String) async {
    guard let channel = TalkActivity.shared.channel else {
      TalkActivity.shared.hide()
      return
    }
    channel.invokeMethod("pressed", arguments: command)
  }
}
