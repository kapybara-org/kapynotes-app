import AppIntents

/// Shortcuts and Siri, for the five things a long-press of the Android icon
/// also offers.
///
/// These live in the app, not the widget extension: `openAppWhenRun` runs
/// here, and a control in the extension can only open a URL. The app supports
/// iOS 15, and App Intents need 16, so each type is guarded and AppIntents is
/// linked weakly.
///
/// A phrase has to name the app. "Call Kapy" on its own is a phone call, and
/// Siri looks for a contact. "Talk to \(.applicationName)" and "Start a call
/// with \(.applicationName)" are the short ones. The long ones stay, because
/// Siri also matches those. Info.plist lists "Kapy" as another app name, but
/// Apple's SiriKit page says that synonym is used only by an app with an
/// Intents app extension, which this app does not have.
@available(iOS 16.0, *)
struct PhoneShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CallKapyIntent(),
      phrases: [
        "Talk to \(.applicationName)",
        "Start a call with \(.applicationName)",
        "Call Kapy in \(.applicationName)",
        "Talk to Kapy in \(.applicationName)",
      ],
      shortTitle: "Call Kapy",
      systemImageName: "phone"
    )
    AppShortcut(
      intent: NewNoteIntent(),
      phrases: [
        "New note in \(.applicationName)",
        "Make a note in \(.applicationName)",
      ],
      shortTitle: "New note",
      systemImageName: "square.and.pencil"
    )
    AppShortcut(
      intent: NewVoiceNoteIntent(),
      phrases: [
        "New voice note in \(.applicationName)",
        "Record a note in \(.applicationName)",
      ],
      shortTitle: "New voice note",
      systemImageName: "mic"
    )
    AppShortcut(
      intent: NewTaskIntent(),
      phrases: [
        "New task in \(.applicationName)",
        "Add a task in \(.applicationName)",
      ],
      shortTitle: "New task",
      systemImageName: "checkmark.square"
    )
    AppShortcut(
      intent: TakePhotoIntent(),
      phrases: [
        "Take a photo in \(.applicationName)",
        "Take a picture in \(.applicationName)",
      ],
      shortTitle: "Take a photo",
      systemImageName: "camera"
    )
  }
}

/// Parks [name] on the main thread and pushes it when the app is already up.
/// A cold start has no channel yet, so the name stays parked for the ask that
/// names no token.
@available(iOS 16.0, *)
private func parkShortcut(_ name: String) async {
  await MainActor.run {
    QuickCapture.shared.park(name, push: true)
  }
}

@available(iOS 16.0, *)
struct CallKapyIntent: AppIntent {
  static let title: LocalizedStringResource = "Call Kapy"
  static let description = IntentDescription("Start a talk with Kapy.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await parkShortcut("call")
    return .result()
  }
}

@available(iOS 16.0, *)
struct NewNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "New note"
  static let description = IntentDescription("Start a new note.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await parkShortcut("newNote")
    return .result()
  }
}

@available(iOS 16.0, *)
struct NewVoiceNoteIntent: AppIntent {
  static let title: LocalizedStringResource = "New voice note"
  static let description = IntentDescription("Start a new note, and record into it.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await parkShortcut("newVoiceNote")
    return .result()
  }
}

@available(iOS 16.0, *)
struct NewTaskIntent: AppIntent {
  static let title: LocalizedStringResource = "New task"
  static let description = IntentDescription("Add a task.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await parkShortcut("newTask")
    return .result()
  }
}

@available(iOS 16.0, *)
struct TakePhotoIntent: AppIntent {
  static let title: LocalizedStringResource = "Take a photo"
  static let description = IntentDescription("Start a new note, and take a photo for it.")
  static let openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await parkShortcut("takePhoto")
    return .result()
  }
}
