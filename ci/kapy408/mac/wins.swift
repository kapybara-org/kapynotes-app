import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
  let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
  let pid = w[kCGWindowOwnerPID as String] as? Int ?? 0
  let layer = w[kCGWindowLayer as String] as? Int ?? 0
  let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
  let size = "\(b["Width"] ?? 0)x\(b["Height"] ?? 0)"
  if layer == 0 || owner.contains("Kapy") || owner.contains("CoreServicesUIAgent") { print("\(owner)\tpid=\(pid)\tlayer=\(layer)\t\(size)") }
}
