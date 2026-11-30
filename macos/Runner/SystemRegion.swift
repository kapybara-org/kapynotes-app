import FlutterMacOS
import Foundation

/// Backs the `kapynotes/region` channel: the country this device is set to,
/// and its week start and clock.
///
/// `Locale.current` carries the Region setting even when the app is being read
/// in another language — on a Mac set to English (US) with Region India its
/// identifier is `en_US@rg=inzzzz`, and `region` is `IN`. The preferred
/// languages list that Flutter builds its locale from says `en-US` and knows
/// nothing about the `IN`, which is why the Dart side has to come here.
enum SystemRegion {
  static let channelName = "kapynotes/region"

  static func register(with messenger: FlutterBinaryMessenger) -> FlutterMethodChannel {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "region": result(current())
      case "time": result(time())
      default: result(FlutterMethodNotImplemented)
      }
    }
    return channel
  }

  /// The week start and clock for lib/core/region_time.dart. Both carry the
  /// person's own overrides from Language & Region (First day of week,
  /// 24-Hour Time), which the language Flutter reads does not.
  private static func time() -> [String: Any] {
    // Apple counts Sunday as 1; Dart's DateTime.weekday counts Monday as 1.
    let apple = Calendar.current.firstWeekday
    // "j" is the locale's preferred hour, with the 24-hour override applied:
    // "HH" or "H" on a 24-hour clock, "h a" and the like on a 12-hour one.
    let hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
    return [
      "firstWeekday": (apple + 5) % 7 + 1,
      "use24Hour": !hour.contains("h") && !hour.contains("K"),
    ]
  }

  /// Nil rather than a guess where the system has no region to give. The Dart
  /// side reads that as "fall back to the language", which is what it did
  /// before it could ask at all.
  private static func current() -> String? {
    if #available(macOS 13.0, iOS 16.0, *) {
      return Locale.current.region?.identifier
    }
    return (Locale.current as NSLocale).object(forKey: .countryCode) as? String
  }
}
