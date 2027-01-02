import ActivityKit
import SwiftUI
import WidgetKit

/// Where a press on the talk's Live Activity goes in the extension: nowhere.
/// The system performs a Live Activity's intent in the app; this only lets
/// the intents in TalkAttributes.swift compile here too.
enum TalkCommands {
  static func send(_ command: String) async {}
}

/// A tap anywhere but a button opens the app, where the talk is.
private let talkURL = URL(string: "kapynotes://talk")!

/// The hang-up red: the app's danger red, light and dark; the island's is
/// always the dark one.
private let talkRed = dynamicColor(light: 0xC0332E, dark: 0xEB534E)
private let islandRed = Color(red: 0xEB / 255, green: 0x53 / 255, blue: 0x4E / 255)
private let talkTonal = dynamicColor(light: 0xEDEDED, dark: 0x2C2C2C)
private let talkIslandTonal = Color(red: 0x2C / 255, green: 0x2A / 255, blue: 0x26 / 255)
private let talkIslandGrey = Color(red: 0x7C / 255, green: 0x7C / 255, blue: 0x7B / 255)
private let talkIslandOrange = Color(red: 0xE8 / 255, green: 0x77 / 255, blue: 0x2E / 255)

/// A talk with Kapy carrying on away from the app (V5): the call icon in an
/// orange disc, "Talking with Kapy", where the talk is and for how long, and
/// Mute and the red hang-up, End to a screen reader. Its buttons need iOS 17;
/// iOS 16 shows the same card without them.
@available(iOS 16.1, *)
struct TalkLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: TalkAttributes.self) { context in
      TalkCard(state: context.state)
        .activityBackgroundTint(widgetBackground)
        .activitySystemActionForegroundColor(widgetText)
        .widgetURL(talkURL)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading, priority: 1) {
          TalkIslandStatus(state: context.state)
        }
        DynamicIslandExpandedRegion(.trailing) {
          if #available(iOS 17.0, *) {
            TalkButtons(state: context.state, tonal: talkIslandTonal, onTonal: .white, red: islandRed)
          }
        }
      } compactLeading: {
        TalkCall(size: 18, color: talkIslandOrange)
      } compactTrailing: {
        TalkTime(state: context.state)
          .font(WidgetFace.semibold(15))
          .foregroundStyle(Color.white)
          .frame(width: 44, alignment: .trailing)
      } minimal: {
        TalkCall(size: 18, color: talkIslandOrange)
      }
      .widgetURL(talkURL)
      .keylineTint(talkIslandOrange)
    }
  }
}

@available(iOS 16.1, *)
extension TalkAttributes.ContentState {
  /// The talk's state in a word, as the app's own state line says it.
  var words: LocalizedStringKey {
    switch state {
    case "starting": return "Ringing Kapy…"
    case "thinking": return "Thinking"
    case "speaking": return "Speaking"
    case "paused": return "Paused. Speak to carry on"
    case "callPaused": return "Paused for your call"
    case "reconnecting": return "Reconnecting"
    case "muted": return "Muted"
    default: return "Listening"
    }
  }
}

/// The Lock Screen's card, following the phone's own appearance.
@available(iOS 16.1, *)
struct TalkCard: View {
  let state: TalkAttributes.ContentState

  var body: some View {
    HStack(spacing: 12) {
      TalkCall(size: 22, color: .white)
        .frame(width: 44, height: 44)
        .background(Circle().fill(recordingOrange))
      VStack(alignment: .leading, spacing: 2) {
        Text("Talking with Kapy")
          .font(WidgetFace.semibold(16))
          .foregroundStyle(widgetText)
          .lineLimit(1)
        HStack(spacing: 4) {
          Text(state.words)
          Text(verbatim: "·")
          TalkTime(state: state)
        }
        .font(WidgetFace.regular(14))
        .foregroundStyle(widgetTextSecondary)
        .lineLimit(1)
      }
      Spacer(minLength: 8)
      if #available(iOS 17.0, *) {
        TalkButtons(state: state, tonal: talkTonal, onTonal: widgetText, red: talkRed)
      }
    }
    .padding(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
  }
}

/// How long the talk has gone on, as m:ss, counting by itself.
@available(iOS 16.1, *)
struct TalkTime: View {
  let state: TalkAttributes.ContentState

  var body: some View {
    // Bounded past the longest talk, because the text takes the width of the
    // longest time it could ever show.
    Text(
      timerInterval: state.began...state.began.addingTimeInterval(3600),
      countsDown: false,
      showsHours: false)
      .monospacedDigit()
  }
}

/// The call icon, which stands for talking with Kapy everywhere.
struct TalkCall: View {
  let size: CGFloat
  let color: Color

  var body: some View {
    Image("Call02")
      .renderingMode(.template)
      .resizable()
      .frame(width: size, height: size)
      .foregroundStyle(color)
  }
}

@available(iOS 16.1, *)
struct TalkIslandStatus: View {
  let state: TalkAttributes.ContentState

  var body: some View {
    HStack(spacing: 8) {
      TalkCall(size: 22, color: talkIslandOrange)
      VStack(alignment: .leading, spacing: 2) {
        Text("Talking with Kapy")
          .font(WidgetFace.semibold(15))
          .foregroundStyle(Color.white)
        HStack(spacing: 4) {
          Text(state.words)
          Text(verbatim: "·")
          TalkTime(state: state)
        }
        .font(WidgetFace.regular(13))
        .foregroundStyle(talkIslandGrey)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.8)
    }
    .padding(.leading, 6)
  }
}

/// Mute, or Unmute looking pressed, and the red hang-up, each performed in
/// the app without unlocking.
@available(iOS 17.0, *)
struct TalkButtons: View {
  let state: TalkAttributes.ContentState
  let tonal: Color
  let onTonal: Color
  let red: Color

  var body: some View {
    HStack(spacing: 12) {
      if state.paused {
        Button(intent: CarryOnTalkIntent()) {
          RecordingDisc(glyph: "Play", label: "Carry on", fill: tonal, ink: onTonal)
        }
      } else if state.muted {
        Button(intent: UnmuteTalkIntent()) {
          RecordingDisc(glyph: "MicOff01", label: "Mute, on", fill: onTonal, ink: tonal)
        }
      } else {
        Button(intent: MuteTalkIntent()) {
          RecordingDisc(glyph: "Mic01", label: "Mute, off", fill: tonal, ink: onTonal)
        }
      }
      Button(intent: EndTalkIntent()) {
        RecordingDisc(glyph: "CallEnd01", label: "End", fill: red, ink: .white)
      }
    }
    .buttonStyle(.plain)
  }
}
