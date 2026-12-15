import AppKit
import HotbarCore
import QuartzCore

enum MotionCheck {
  static var fixed = false
  static let control = CommandLine.arguments.contains("--motion-control")
  static var reduceGrip: Bool {
    !control && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
  static var document: CGRect?
  static var title: CGPoint?
  static var start: TimeInterval?

  static func write(_ line: String) {
    FileHandle.standardOutput.write(Data("motion \(line)\n".utf8))
  }

  static func begin() {
    let now = ProcessInfo.processInfo.systemUptime
    start = now
    write("start \(now)")
  }

  static func record(_ phase: String, grip: NSView, event: NSEvent) {
    guard let start else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let elapsed = Int(((now - start) * 1000).rounded(.down))
    let delay = Int(((now - event.timestamp) * 1000).rounded())
    let state: String
    let shift = abs(grip.layer?.presentation()?.transform.m41 ?? 0)
    if fixed {
      state =
        !grip.isHidden && grip.layer != nil && grip.layer?.animationKeys()?.isEmpty != false
          && shift == 0 ? "fixed" : "installed"
    } else if reduceGrip && grip.layer?.animation(forKey: "dragGrip") == nil {
      state = "reduced"
    } else if grip.layer?.animation(forKey: "dragGrip") == nil {
      state = "absent"
    } else if shift > 0.00001 {
      state = "moving"
    } else {
      state = "installed"
    }
    write("\(phase) \(elapsed) \(state) \(delay)")
    write("remaining \(Int((shift * 1_000_000).rounded()))")
  }

  static func layout(
    compact: Bool, icon: NSImageView, label: NSTextField, hint: NSTextField, hide: NSButton,
    clear: NSButton, status: String?
  ) {
    guard !icon.isHidden, let window = label.window else { return }
    let file = window.convertToScreen(icon.convert(icon.bounds, to: nil))
    let text = window.convertToScreen(label.convert(label.bounds, to: nil))
    if !compact {
      document = file
      title = text.origin
      start = nil
    }
    let aligned = document == file && title == text.origin
    let control = compact ? hide : clear
    let separation =
      !control.isHidden && !control.frame.intersects(label.frame)
      && !control.frame.intersects(icon.frame)
      && (hint.isHidden
        || (!hint.frame.intersects(control.frame) && !hint.frame.intersects(label.frame)
          && !hint.frame.intersects(icon.frame)))
    let titleWidth = ceil(
      (label.stringValue as NSString).size(withAttributes: [
        .font: label.font ?? NSFont.systemFont(ofSize: 14)
      ]).width)
    let buttonWidth = ceil(
      (control.title as NSString).size(withAttributes: [
        .font: control.font ?? NSFont.systemFont(ofSize: 13)
      ]).width)
    let fit = separation && titleWidth <= label.bounds.width && buttonWidth <= control.bounds.width
    let content =
      status == nil ? "name" : status == hotbarText("Couldn't copy") ? "failure" : "status"
    write(
      "\(compact ? "card" : "row") \(content) \(fit ? "fits" : "clipped") \(aligned ? "aligned" : "shifted")"
    )
  }
}
