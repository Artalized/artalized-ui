import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // Minimum size keeps the desktop workbench from collapsing into overflow.
    // The width matches AppBreakpoints.expandedMin in lib/src/theme.
    self.contentMinSize = NSSize(width: 1024, height: 640)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let windowChannel = FlutterMethodChannel(
      name: "artalized/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setTitle" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let title = call.arguments as? String else {
        result(
          FlutterError(
            code: "invalid_argument",
            message: "setTitle expects a string title",
            details: nil))
        return
      }
      self?.title = title
      result(nil)
    }

    super.awakeFromNib()
  }
}
