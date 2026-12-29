import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1280, height: 840))
    self.minSize = NSSize(width: 960, height: 620)
    self.center()
    self.title = "ruyi"

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "run.oldbird.ruyi/native",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )

    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "pickDirectory":
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Workspace"
        if let args = call.arguments as? [String: Any],
           let initialPath = args["initialPath"] as? String,
           !initialPath.isEmpty {
          panel.directoryURL = URL(fileURLWithPath: initialPath)
        }
        guard let window = self else {
          result(nil)
          return
        }
        panel.beginSheetModal(for: window) { response in
          if response == .OK, let url = panel.url {
            result(url.path)
          } else {
            result(nil)
          }
        }

      case "revealInFinder":
        guard let args = call.arguments as? [String: Any],
              let path = args["path"] as? String,
              !path.isEmpty else {
          result(false)
          return
        }
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        result(true)

      case "saveFile":
        let panel = NSSavePanel()
        if let args = call.arguments as? [String: Any],
           let suggestedName = args["suggestedName"] as? String,
           !suggestedName.isEmpty {
          panel.nameFieldStringValue = suggestedName
        }
        panel.canCreateDirectories = true
        guard let window = self else {
          result(nil)
          return
        }
        panel.beginSheetModal(for: window) { response in
          if response == .OK, let url = panel.url {
            result(url.path)
          } else {
            result(nil)
          }
        }

      case "setDockBadge":
        let args = call.arguments as? [String: Any]
        let label = args?["label"] as? String
        NSApplication.shared.dockTile.badgeLabel = (label?.isEmpty == false) ? label : nil
        result(true)

      case "postNotification":
        guard let args = call.arguments as? [String: Any],
              let title = args["title"] as? String,
              let body = args["body"] as? String else {
          result(false)
          return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
          guard granted else {
            DispatchQueue.main.async { result(false) }
            return
          }
          let content = UNMutableNotificationContent()
          content.title = title
          content.body = body
          content.sound = .default
          let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
          )
          center.add(req) { err in
            DispatchQueue.main.async { result(err == nil) }
          }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
