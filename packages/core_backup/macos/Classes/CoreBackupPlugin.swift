import Cocoa
import FlutterMacOS

public class CoreBackupPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.janzun.core_backup/system_guard",
      binaryMessenger: registrar.messenger()
    )
    let instance = CoreBackupPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setExcludedFromBackup":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            let excluded = args["excluded"] as? Bool else {
        result(FlutterError(code: "INVALID_ARGS", message: "Expected path and excluded", details: nil))
        return
      }
      var url = URL(fileURLWithPath: path)
      do {
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = excluded
        try url.setResourceValues(resourceValues)
        result(nil)
      } catch {
        result(FlutterError(code: "NATIVE_ERROR", message: error.localizedDescription, details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
