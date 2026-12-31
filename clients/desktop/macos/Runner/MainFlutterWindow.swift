import Carbon
import Cocoa
import FlutterMacOS
import Security
import UserNotifications

class MainFlutterWindow: NSWindow, NSDraggingDestination, UNUserNotificationCenterDelegate {
  private var nativeChannel: FlutterMethodChannel?
  private var hotKeyRef: EventHotKeyRef?
  private var hotKeyHandler: EventHandlerRef?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1360, height: 860))
    self.minSize = NSSize(width: 980, height: 640)
    self.center()
    self.setFrameAutosaveName("RuyiMainWindow")
    self.title = "ruyi"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    let titleToolbar = NSToolbar(identifier: "RuyiUnifiedToolbar")
    titleToolbar.showsBaselineSeparator = false
    self.toolbar = titleToolbar
    self.toolbarStyle = .unified
    self.backgroundColor = NSColor.windowBackgroundColor

    RegisterGeneratedPlugins(registry: flutterViewController)
    self.registerForDraggedTypes([.fileURL])

    let channel = FlutterMethodChannel(
      name: "run.oldbird.ruyi/native",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.nativeChannel = channel
    UNUserNotificationCenter.current().delegate = self

    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setAppearance":
        let args = call.arguments as? [String: Any]
        let mode = args?["mode"] as? String ?? "system"
        DispatchQueue.main.async {
          switch mode {
          case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
            self?.backgroundColor = NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
          case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
            self?.backgroundColor = NSColor(calibratedRed: 0.078, green: 0.086, blue: 0.098, alpha: 1.0)
          default:
            NSApp.appearance = nil
            self?.backgroundColor = NSColor.windowBackgroundColor
          }
          result(true)
        }

      case "pickDirectory":
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Workspace"
        if let args = call.arguments as? [String: Any],
           let initialPath = args["initialPath"] as? String,
           !initialPath.isEmpty,
           FileManager.default.fileExists(atPath: initialPath) {
          panel.directoryURL = URL(fileURLWithPath: initialPath)
        }
        guard let window = self else {
          result(nil)
          return
        }
        DispatchQueue.main.async {
          NSApp.activate(ignoringOtherApps: true)
          panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url {
              result(url.path)
            } else {
              result(nil)
            }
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
        DispatchQueue.main.async {
          NSApplication.shared.dockTile.badgeLabel = (label?.isEmpty == false) ? label : nil
          result(true)
        }

      case "postNotification":
        guard let args = call.arguments as? [String: Any],
              let title = args["title"] as? String,
              let body = args["body"] as? String else {
          result(false)
          return
        }
        let sessionId = (args["sessionId"] as? String) ?? ""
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
          if !sessionId.isEmpty {
            content.userInfo = ["sessionId": sessionId]
          }
          let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
          )
          center.add(req) { err in
            DispatchQueue.main.async { result(err == nil) }
          }
        }

      case "getAppVersion":
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        let bundlePath = Bundle.main.bundleURL.path
        result([
          "version": version,
          "build": build,
          "bundlePath": bundlePath,
        ])

      case "flashDock":
        DispatchQueue.main.async {
          NSApp.requestUserAttention(.informationalRequest)
          result(true)
        }

      case "openUrl":
        guard let args = call.arguments as? [String: Any],
              let urlStr = args["url"] as? String,
              let url = URL(string: urlStr) else {
          result(false)
          return
        }
        result(NSWorkspace.shared.open(url))

      case "installUpdate":
        guard let args = call.arguments as? [String: Any],
              let dmgPath = args["dmgPath"] as? String,
              !dmgPath.isEmpty else {
          result("invalid_dmg")
          return
        }
        let requestedTarget = (args["targetAppPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetAppPath = requestedTarget.isEmpty ? Bundle.main.bundleURL.path : requestedTarget
        let fm = FileManager.default
        guard targetAppPath.hasSuffix(".app"), fm.fileExists(atPath: targetAppPath) else {
          NSWorkspace.shared.open(URL(fileURLWithPath: dmgPath))
          result("invalid_bundle")
          return
        }
        guard fm.fileExists(atPath: dmgPath) else {
          result("invalid_dmg")
          return
        }
        let parentDir = URL(fileURLWithPath: targetAppPath).deletingLastPathComponent().path
        if !fm.isWritableFile(atPath: parentDir) {
          NSWorkspace.shared.open(URL(fileURLWithPath: dmgPath))
          result("not_writable")
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let outcome = Self.launchDmgUpdater(dmgPath: dmgPath, targetAppPath: targetAppPath)
          DispatchQueue.main.async {
            result(outcome)
            if outcome == "started" {
              NSApp.terminate(nil)
            }
          }
        }

      case "readClipboardImage":
        // Return an image currently on the pasteboard (screenshot / copied
        // image) so the composer can attach it without a file path.
        let pb = NSPasteboard.general
        if let png = pb.data(forType: .png) {
          result([
            "mimeType": "image/png",
            "dataBase64": png.base64EncodedString(),
            "name": "clipboard.png",
          ])
        } else if let tiff = pb.data(forType: .tiff),
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) {
          result([
            "mimeType": "image/png",
            "dataBase64": png.base64EncodedString(),
            "name": "clipboard.png",
          ])
        } else {
          result(nil)
        }

      case "keychainGet":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String,
              !account.isEmpty else {
          result(nil)
          return
        }
        let service = (args["service"] as? String)?.isEmpty == false
          ? (args["service"] as! String)
          : "run.oldbird.ruyi.auth"
        result(Self.keychainGet(service: service, account: account))

      case "keychainSet":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String,
              !account.isEmpty,
              let value = args["value"] as? String else {
          result(false)
          return
        }
        let service = (args["service"] as? String)?.isEmpty == false
          ? (args["service"] as! String)
          : "run.oldbird.ruyi.auth"
        result(Self.keychainSet(service: service, account: account, value: value))

      case "keychainDelete":
        guard let args = call.arguments as? [String: Any],
              let account = args["account"] as? String,
              !account.isEmpty else {
          result(false)
          return
        }
        let service = (args["service"] as? String)?.isEmpty == false
          ? (args["service"] as! String)
          : "run.oldbird.ruyi.auth"
        result(Self.keychainDelete(service: service, account: account))

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    registerGlobalHotkey()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleQuickAction(_:)),
      name: .ruyiQuickAction,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleUrlOpened(_:)),
      name: .ruyiUrlOpened,
      object: nil
    )
    let pendingUrls = AppDelegate.pendingUrls
    AppDelegate.pendingUrls.removeAll()
    for url in pendingUrls {
      channel.invokeMethod("urlOpened", arguments: ["url": url])
    }

    super.awakeFromNib()
  }

  private func registerGlobalHotkey() {
    let hotKeyID = EventHotKeyID(signature: OSType(0x52555949), id: 1)
    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    let selfPtr = Unmanaged.passUnretained(self).toOpaque()
    InstallEventHandler(
      GetApplicationEventTarget(),
      { (_, _, userData) -> OSStatus in
        guard let userData = userData else { return noErr }
        let window = Unmanaged<MainFlutterWindow>.fromOpaque(userData).takeUnretainedValue()
        DispatchQueue.main.async {
          NSApp.activate(ignoringOtherApps: true)
          window.makeKeyAndOrderFront(nil)
          window.nativeChannel?.invokeMethod(
            "globalHotkey",
            arguments: ["action": "quickComposer"]
          )
        }
        return noErr
      },
      1,
      &eventType,
      selfPtr,
      &hotKeyHandler
    )
    RegisterEventHotKey(
      UInt32(kVK_Space),
      UInt32(optionKey),
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &hotKeyRef
    )
  }

  @objc private func handleQuickAction(_ note: Notification) {
    let action = (note.object as? String) ?? "quickComposer"
    DispatchQueue.main.async { [weak self] in
      NSApp.activate(ignoringOtherApps: true)
      self?.makeKeyAndOrderFront(nil)
      self?.nativeChannel?.invokeMethod("quickAction", arguments: ["action": action])
    }
  }

  @objc private func handleUrlOpened(_ note: Notification) {
    guard let url = note.object as? String else { return }
    DispatchQueue.main.async { [weak self] in
      self?.nativeChannel?.invokeMethod("urlOpened", arguments: ["url": url])
    }
  }

  deinit {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
    }
    if let handler = hotKeyHandler {
      RemoveEventHandler(handler)
    }
    NotificationCenter.default.removeObserver(self)
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // Suppress redundant banners when the user is already looking at the app.
    if NSApp.isActive {
      completionHandler([])
    } else {
      completionHandler([.banner, .sound])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let userInfo = response.notification.request.content.userInfo
    let sessionId = (userInfo["sessionId"] as? String) ?? ""
    DispatchQueue.main.async { [weak self] in
      NSApp.activate(ignoringOtherApps: true)
      self?.makeKeyAndOrderFront(nil)
      if !sessionId.isEmpty {
        self?.nativeChannel?.invokeMethod("notificationClicked", arguments: ["sessionId": sessionId])
      }
      completionHandler()
    }
  }

  private static func cleanupUpdateMount(_ mountPoint: String) {
    let detach = Process()
    detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    detach.arguments = ["detach", mountPoint, "-quiet"]
    do {
      try detach.run()
      detach.waitUntilExit()
    } catch {}
    try? FileManager.default.removeItem(atPath: mountPoint)
  }

  private static func verifyCodeSignature(at appPath: String) -> Bool {
    let verify = Process()
    verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    verify.arguments = ["--verify", "--deep", "--strict", "--verbose=2", appPath]
    verify.standardOutput = FileHandle.nullDevice
    verify.standardError = FileHandle.nullDevice
    do {
      try verify.run()
    } catch {
      return false
    }
    verify.waitUntilExit()
    return verify.terminationStatus == 0
  }

  private static func codeSignTeamIdentifier(at appPath: String) -> String? {
    let inspect = Process()
    inspect.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    inspect.arguments = ["-dv", "--verbose=4", appPath]
    let pipe = Pipe()
    inspect.standardOutput = pipe
    inspect.standardError = pipe
    do {
      try inspect.run()
    } catch {
      return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    inspect.waitUntilExit()
    guard inspect.terminationStatus == 0 else { return nil }
    let output = String(data: data, encoding: .utf8) ?? ""
    for line in output.components(separatedBy: .newlines) {
      let prefix = "TeamIdentifier="
      guard line.hasPrefix(prefix) else { continue }
      let team = String(line.dropFirst(prefix.count))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return team.isEmpty || team == "not set" ? nil : team
    }
    return nil
  }

  private static func launchDmgUpdater(dmgPath: String, targetAppPath: String) -> String {
    let mountPoint = NSTemporaryDirectory() + "ruyi_update_mount_\(UUID().uuidString)"
    let fm = FileManager.default
    do {
      try fm.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
    } catch {
      return "mount_failed"
    }

    let attach = Process()
    attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    attach.arguments = [
      "attach", dmgPath,
      "-nobrowse",
      "-readonly",
      "-mountpoint", mountPoint,
      "-quiet",
    ]
    do {
      try attach.run()
      attach.waitUntilExit()
    } catch {
      try? fm.removeItem(atPath: mountPoint)
      return "mount_failed"
    }
    guard attach.terminationStatus == 0 else {
      try? fm.removeItem(atPath: mountPoint)
      return "mount_failed"
    }

    var sourceAppPath = mountPoint + "/Ruyi.app"
    if !fm.fileExists(atPath: sourceAppPath) {
      let items = (try? fm.contentsOfDirectory(atPath: mountPoint)) ?? []
      if let found = items.first(where: { $0.hasSuffix(".app") }) {
        sourceAppPath = mountPoint + "/" + found
      } else {
        Self.cleanupUpdateMount(mountPoint)
        return "app_not_found"
      }
    }

    guard Self.verifyCodeSignature(at: targetAppPath),
          let expectedTeam = Self.codeSignTeamIdentifier(at: targetAppPath) else {
      Self.cleanupUpdateMount(mountPoint)
      return "current_app_unsigned"
    }
    guard Self.verifyCodeSignature(at: sourceAppPath) else {
      Self.cleanupUpdateMount(mountPoint)
      return "signature_invalid"
    }
    guard let candidateTeam = Self.codeSignTeamIdentifier(at: sourceAppPath),
          candidateTeam == expectedTeam else {
      Self.cleanupUpdateMount(mountPoint)
      return "team_mismatch"
    }

    let pid = ProcessInfo.processInfo.processIdentifier
    let scriptPath = NSTemporaryDirectory() + "ruyi_updater_\(pid).sh"
    let script = """
    #!/bin/bash
    set -euo pipefail
    PID="$1"
    SOURCE_APP="$2"
    TARGET_APP="$3"
    MOUNT_POINT="$4"
    DMG_PATH="$5"
    SCRIPT_PATH="$6"

    while kill -0 "$PID" 2>/dev/null; do
      sleep 0.25
    done

    cleanup() {
      /usr/bin/hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || true
      rmdir "$MOUNT_POINT" 2>/dev/null || true
      rm -f "$DMG_PATH" "$SCRIPT_PATH"
    }
    trap cleanup EXIT

    TMP_APP="${TARGET_APP}.new"
    BACKUP_APP="${TARGET_APP}.bak"
    rm -rf "$TMP_APP" "$BACKUP_APP"
    /usr/bin/ditto "$SOURCE_APP" "$TMP_APP"

    /usr/bin/codesign --verify --deep --strict --verbose=2 "$TMP_APP" >/dev/null 2>&1 || {
      rm -rf "$TMP_APP"
      exit 1
    }
    CURRENT_TEAM="$(/usr/bin/codesign -dv --verbose=4 "$TARGET_APP" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p' | /usr/bin/head -n 1)"
    NEW_TEAM="$(/usr/bin/codesign -dv --verbose=4 "$TMP_APP" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p' | /usr/bin/head -n 1)"
    if [ -z "$CURRENT_TEAM" ] || [ "$CURRENT_TEAM" = "not set" ] || [ "$NEW_TEAM" != "$CURRENT_TEAM" ]; then
      rm -rf "$TMP_APP"
      exit 1
    fi
    /usr/bin/xattr -cr "$TMP_APP" 2>/dev/null || true

    mv "$TARGET_APP" "$BACKUP_APP"
    if mv "$TMP_APP" "$TARGET_APP"; then
      rm -rf "$BACKUP_APP"
    else
      mv "$BACKUP_APP" "$TARGET_APP" || true
    fi

    /usr/bin/open "$TARGET_APP"
    """

    do {
      try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath)
    } catch {
      Self.cleanupUpdateMount(mountPoint)
      return "script_failed"
    }

    let runner = Process()
    runner.executableURL = URL(fileURLWithPath: "/bin/bash")
    runner.arguments = [
      scriptPath,
      "\(pid)",
      sourceAppPath,
      targetAppPath,
      mountPoint,
      dmgPath,
      scriptPath,
    ]
    runner.standardOutput = FileHandle.nullDevice
    runner.standardError = FileHandle.nullDevice
    do {
      try runner.run()
    } catch {
      Self.cleanupUpdateMount(mountPoint)
      return "launch_failed"
    }
    return "started"
  }

  // MARK: - macOS Keychain helpers (zero external deps)

  private static func keychainGet(service: String, account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let data = item as? Data else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  private static func keychainSet(service: String, account: String, value: String) -> Bool {
    guard let data = value.data(using: .utf8) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    let attrs: [String: Any] = [kSecValueData as String: data]
    let updateStatus = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
    if updateStatus == errSecSuccess {
      return true
    }
    if updateStatus == errSecItemNotFound {
      var addQuery = query
      addQuery[kSecValueData as String] = data
      addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }
    return false
  }

  private static func keychainDelete(service: String, account: String) -> Bool {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }

  // MARK: - File drag & drop (Finder -> composer)

  /// Override NSWindow/NSDraggingDestination entry so files dropped on the
  /// window are forwarded to Flutter as a fileDropped event.
  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    if fileDropPaths(sender).isEmpty { return [] }
    return .copy
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    if fileDropPaths(sender).isEmpty { return [] }
    return .copy
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let paths = fileDropPaths(sender)
    guard !paths.isEmpty else { return false }
    DispatchQueue.main.async {
      self.nativeChannel?.invokeMethod("fileDropped", arguments: ["paths": paths])
    }
    return true
  }

  private func fileDropPaths(_ info: NSDraggingInfo) -> [String] {
    let pb = info.draggingPasteboard
    let urls = pb.readObjects(forClasses: [NSURL.self], options: [
      .urlReadingFileURLsOnly: true,
    ]) as? [URL] ?? []
    return urls.filter { $0.isFileURL }.map { $0.path }
  }
}
