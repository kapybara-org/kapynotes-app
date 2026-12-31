import AVFoundation
import Cocoa
import FlutterMacOS
import XCTest

@testable import Kapy_Notes

class RunnerTests: XCTestCase {

  /// Reading `spellingPanel` makes AppKit create the Spelling and Grammar,
  /// Substitutions and Languages panels together, hidden, and they stay in
  /// `NSApp.windows` from then on. A reopen with no visible window must not
  /// order them front along with the notes window.
  func testReopenWithNoVisibleWindowLeavesSystemPanelsHidden() {
    let spellChecker = NSSpellChecker.shared
    _ = spellChecker.spellingPanel
    XCTAssertFalse(spellChecker.spellingPanel.isVisible)
    XCTAssertFalse(spellChecker.substitutionsPanel.isVisible)

    let delegate = NSApp.delegate as? NSApplicationDelegate
    XCTAssertNotNil(delegate)
    let handled = delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)

    XCTAssertEqual(handled, true)
    XCTAssertFalse(spellChecker.spellingPanel.isVisible)
    XCTAssertFalse(spellChecker.substitutionsPanel.isVisible)
  }

  /// A WebKit process is the app whose name it begins with: Safari's in
  /// English and in German, though German's ends with an app's name as long
  /// as Safari's, and the longest name when two fit.
  func testWebKitProcessWithTheAppsNameInFront() {
    let running = ["Finder", "Graphics", "Medien", "Safari", "Safari Technology Preview"]
    XCTAssertEqual(WebKitProcess.hostName("Safari Graphics and Media", among: running), "Safari")
    XCTAssertEqual(WebKitProcess.hostName("Safari Grafik und Medien", among: running), "Safari")
    XCTAssertEqual(
      WebKitProcess.hostName("Safari Technology Preview Web Content", among: running),
      "Safari Technology Preview")
  }

  /// Or the one it ends with, where a language puts the app's name behind;
  /// and none when no running app's name is at either end.
  func testWebKitProcessWithTheAppsNameBehind() {
    let running = ["Finder", "Notes", "Safari"]
    XCTAssertEqual(WebKitProcess.hostName("Graphiques et médias de Safari", among: running), "Safari")
    XCTAssertNil(WebKitProcess.hostName("Graphics and Media", among: running))
    XCTAssertNil(
      WebKitProcess.hostName("Safari Graphics and Media", among: ["Safari Graphics and Media", "Notes"]))
  }

  /// The menu bar panel stands on a private engine switch. An engine without
  /// it must get no panel, so the icon's click falls back to the menu.
  func testMenuBarPanelNeedsTheEnginesMultiViewSwitch() {
    XCTAssertTrue(MenuBarPanel.isSupported(by: FlutterEngine.self))
    XCTAssertFalse(MenuBarPanel.isSupported(by: NSObject.self))
  }

  /// A switch that is no longer a BOOL would make key-value coding raise, so
  /// an engine like that gets no panel either.
  func testMenuBarPanelRefusesASwitchThatIsNotABool() {
    func engine(_ name: String, switchType: String) -> AnyClass {
      let engine: AnyClass = objc_allocateClassPair(NSObject.self, name, 0)!
      class_addIvar(engine, MenuBarPanel.multiViewIvar, 8, 3, switchType)
      objc_registerClassPair(engine)
      return engine
    }
    XCTAssertTrue(MenuBarPanel.isSupported(by: engine("KapyBoolEngine", switchType: "B")))
    XCTAssertFalse(MenuBarPanel.isSupported(by: engine("KapyObjectEngine", switchType: "@")))
  }

  /// The engine gives the window's controller every view's semantics. The
  /// panel's must reach the panel, by the view id each batch ends with, or
  /// VoiceOver finds its controls inside the window.
  func testMenuBarPanelRoutesEachViewsSemantics() {
    XCTAssertTrue(MenuBarPanel.routesSemantics)
    var batch = [Int](repeating: 0, count: 6)
    batch[0] = 6 * MemoryLayout<Int>.size
    batch[5] = 7
    batch.withUnsafeBytes { XCTAssertEqual(MenuBarPanel.viewId(of: $0.baseAddress!), 7) }
    batch[0] = 5 * MemoryLayout<Int>.size
    batch.withUnsafeBytes { XCTAssertNil(MenuBarPanel.viewId(of: $0.baseAddress!)) }
  }

  /// A meeting whose sound is only on a second channel isn't silent: the
  /// recorder throws away a recording none of whose levels is over -80 dBFS.
  func testMeetingLevelHearsTheSecondChannel() throws {
    let format = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
    buffer.frameLength = 480
    for i in 0..<480 {
      buffer.floatChannelData![0][i] = 0
      buffer.floatChannelData![1][i] = 0.1 * sinf(Float(i) * 0.3)
    }
    XCTAssertTrue(buffer.hasSound)
    XCTAssertGreaterThan(buffer.rms, 1e-4)
  }
}
