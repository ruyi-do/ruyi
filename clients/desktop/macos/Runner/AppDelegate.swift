import Cocoa
import FlutterMacOS

extension Notification.Name {
  static let ruyiQuickAction = Notification.Name("ruyiQuickAction")
  static let ruyiUrlOpened = Notification.Name("ruyiUrlOpened")
}

@main
class AppDelegate: FlutterAppDelegate {
  static var pendingUrls: [String] = []

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      let value = url.absoluteString
      AppDelegate.pendingUrls.append(value)
      NotificationCenter.default.post(name: .ruyiUrlOpened, object: value)
    }
  }

  override func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    let newItem = NSMenuItem(
      title: "New Session",
      action: #selector(dockNewSession),
      keyEquivalent: ""
    )
    newItem.target = self
    menu.addItem(newItem)
    let quickItem = NSMenuItem(
      title: "Quick Composer",
      action: #selector(dockQuickComposer),
      keyEquivalent: ""
    )
    quickItem.target = self
    menu.addItem(quickItem)
    return menu
  }

  @objc private func dockNewSession() {
    NotificationCenter.default.post(name: .ruyiQuickAction, object: "newSession")
  }

  @objc private func dockQuickComposer() {
    NotificationCenter.default.post(name: .ruyiQuickAction, object: "quickComposer")
  }
}
