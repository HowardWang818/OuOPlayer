import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    // lib/services/file_trash.dart: files go to the Trash, not away for good.
    FlutterMethodChannel(name: "ouo/trash", binaryMessenger: flutterViewController.engine.binaryMessenger)
      .setMethodCallHandler { call, result in
        guard call.method == "trash", let args = call.arguments as? [String: Any], let paths = args["paths"] as? [String] else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          var failure: Error?
          for path in paths where FileManager.default.fileExists(atPath: path) {
            do {
              try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            } catch {
              failure = error
            }
          }
          DispatchQueue.main.async {
            if let failure = failure {
              result(FlutterError(code: "trash", message: failure.localizedDescription, details: nil))
            } else {
              result(true)
            }
          }
        }
      }

    super.awakeFromNib()
  }
}
