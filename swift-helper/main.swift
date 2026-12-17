import Cocoa

// Usage:
//   status-menu-helper scan                       One sorted JSON result
//   status-menu-helper scan --stream [BUNDLE ...] One JSON line per app
//   status-menu-helper activate PID INDEX left|right TITLE [BUNDLE ONLY_ITEM IDENTIFIER]

struct MenuBarItem: Encodable {
    let title: String
    let processName: String
    let bundleId: String?
    let position: [CGFloat]
    let size: [CGFloat]
    var index: Int
    let pid: pid_t
    let menuBarIndex: Int
    let isOnlyItem: Bool
    let identifier: String?
}

struct ScanResult: Encodable {
    let permitted: Bool
    let items: [MenuBarItem]
}

func menuBarChildren(pid: pid_t) -> [AXUIElement]? {
    let axApp = AXUIElementCreateApplication(pid)
    var extrasBarValue: CFTypeRef?
    guard AXUIElementCopyAttributeValue(
        axApp,
        "AXExtrasMenuBar" as CFString,
        &extrasBarValue
    ) == .success, let extrasBar = extrasBarValue, CFGetTypeID(extrasBar) == AXUIElementGetTypeID() else {
        return nil
    }

    var childrenValue: CFTypeRef?
    guard AXUIElementCopyAttributeValue(
        extrasBar as! AXUIElement,
        kAXChildrenAttribute as CFString,
        &childrenValue
    ) == .success else {
        return nil
    }
    return childrenValue as? [AXUIElement]
}

// MARK: - Scan

func attributes(for element: AXUIElement) -> [AnyObject]? {
    let names = [kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXIdentifierAttribute]
    var result: CFArray?
    let status = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result)
    if status == .success, let values = result as? [AnyObject], values.count == names.count {
        return values
    }
    // Older accessibility implementations may only support individual reads.
    guard status != .cannotComplete, status != .invalidUIElement else { return nil }
    return names.map { name in
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value ?? NSNull()
    }
}

func scanApp(pid: pid_t, name: String, bundleId: String?) -> [MenuBarItem] {
    guard let children = menuBarChildren(pid: pid) else { return [] }
    return children.enumerated().compactMap { index, child in
        guard let values = attributes(for: child) else { return nil }
        let title = values[0] as? String ?? ""
        var point = CGPoint.zero
        var size = CGSize.zero
        // Missing attributes can be CFNull or an AXValue containing an error.
        if CFGetTypeID(values[1]) == AXValueGetTypeID() {
            AXValueGetValue(values[1] as! AXValue, .cgPoint, &point)
        }
        if CFGetTypeID(values[2]) == AXValueGetTypeID() {
            AXValueGetValue(values[2] as! AXValue, .cgSize, &size)
        }
        return MenuBarItem(
            title: title.isEmpty ? name : title,
            processName: name,
            bundleId: bundleId,
            position: [point.x, point.y],
            size: [size.width, size.height],
            index: index,
            pid: pid,
            menuBarIndex: index,
            isOnlyItem: children.count == 1,
            identifier: values[3] as? String
        )
    }
}

func scanMenuBarItems(preferredBundles: Set<String>, onItems: @escaping ([MenuBarItem]) -> Void) {
    // Limit slow requests in this scan process only. Activation has its own process.
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
    let workers = OperationQueue()
    workers.qualityOfService = .userInitiated
    workers.maxConcurrentOperationCount = 8
    let outputLock = NSLock()

    let apps = NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular || $0.activationPolicy == .accessory
    }.sorted {
        preferredBundles.contains($0.bundleIdentifier ?? "") &&
            !preferredBundles.contains($1.bundleIdentifier ?? "")
    }

    for app in apps {
        let pid = app.processIdentifier
        let name = app.localizedName ?? "Unknown"
        let bundleId = app.bundleIdentifier
        workers.addOperation {
            let items = scanApp(pid: pid, name: name, bundleId: bundleId)
            guard !items.isEmpty else { return }
            outputLock.lock()
            defer { outputLock.unlock() }
            onItems(items)
        }
    }
    workers.waitUntilAllOperationsAreFinished()
}

func writeResult(_ result: ScanResult) {
    do {
        var data = try JSONEncoder().encode(result)
        data.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: data)
    } catch {
        fputs("Failed to write menu bar items: \(error)\n", stderr)
        exit(1)
    }
}

func scan(stream: Bool, preferredBundles: Set<String>) {
    guard AXIsProcessTrusted() else {
        writeResult(ScanResult(permitted: false, items: []))
        return
    }

    var items: [MenuBarItem] = []
    scanMenuBarItems(preferredBundles: preferredBundles) { batch in
        if stream {
            writeResult(ScanResult(permitted: true, items: batch))
        } else {
            items.append(contentsOf: batch)
        }
    }

    if !stream {
        items.sort { $0.position[0] < $1.position[0] }
        for i in items.indices { items[i].index = i }
        writeResult(ScanResult(permitted: true, items: items))
    }
}

// MARK: - Activation

func stringAttribute(_ attribute: String, of element: AXUIElement) -> String {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return value as? String ?? ""
}

func resolvedItem(
    pid: pid_t, index: Int, expectedTitle: String,
    bundleId: String, wasOnlyItem: Bool, identifier: String
) -> AXUIElement? {
    var app = NSRunningApplication(processIdentifier: pid)
    if !bundleId.isEmpty, app?.bundleIdentifier != bundleId {
        // The app may have restarted while the list was open.
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        guard matches.count == 1 else { return nil }
        app = matches[0]
    }
    guard let app, let children = menuBarChildren(pid: app.processIdentifier) else { return nil }

    func matchesTitle(_ child: AXUIElement) -> Bool {
        let title = stringAttribute(kAXTitleAttribute, of: child)
        return (title.isEmpty ? app.localizedName ?? "Unknown" : title) == expectedTitle
    }

    // A timer or a battery reading can change even between a live scan and Return.
    if !identifier.isEmpty {
        let matches = children.filter { stringAttribute(kAXIdentifierAttribute, of: $0) == identifier }
        if matches.count == 1 { return matches[0] }
        // A missing identifier must not fall through to a different item with the same title.
        return matches.first(where: matchesTitle)
    }
    if wasOnlyItem && children.count == 1 { return children[0] }
    if children.indices.contains(index), matchesTitle(children[index]) { return children[index] }
    return children.first(where: matchesTitle)
}

func supportedActions(for element: AXUIElement) -> [String] {
    var actionsValue: CFArray?
    guard AXUIElementCopyActionNames(element, &actionsValue) == .success,
          let actions = actionsValue as? [String] else {
        return []
    }
    return actions
}

func rightClick(element: AXUIElement) -> Bool {
    var positionValue: CFTypeRef?
    var sizeValue: CFTypeRef?
    guard AXUIElementCopyAttributeValue(
        element,
        kAXPositionAttribute as CFString,
        &positionValue
    ) == .success,
    AXUIElementCopyAttributeValue(
        element,
        kAXSizeAttribute as CFString,
        &sizeValue
    ) == .success,
    let positionValue,
    let sizeValue else {
        return false
    }

    var origin = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
          AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else {
        return false
    }

    let point = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    let mouseDown = CGEvent(
        mouseEventSource: nil,
        mouseType: .rightMouseDown,
        mouseCursorPosition: point,
        mouseButton: .right
    )
    let mouseUp = CGEvent(
        mouseEventSource: nil,
        mouseType: .rightMouseUp,
        mouseCursorPosition: point,
        mouseButton: .right
    )
    guard let mouseDown, let mouseUp else { return false }
    mouseDown.post(tap: .cghidEventTap)
    usleep(50_000)
    mouseUp.post(tap: .cghidEventTap)
    return true
}

func activateMenuBarItem(_ item: AXUIElement, button: String) -> Bool {
    if button == "right" {
        if supportedActions(for: item).contains(kAXShowMenuAction as String),
           AXUIElementPerformAction(item, kAXShowMenuAction as CFString) == .success {
            return true
        }
        // Some menu bar apps expose no context-menu accessibility action.
        // Resolve the current geometry and use a right-click only for those.
        return rightClick(element: item)
    }

    let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
    if result != .success {
        let actions = supportedActions(for: item).joined(separator: ", ")
        fputs("Error: AXPress failed (\(result.rawValue)); actions: \(actions)\n", stderr)
    }
    return result == .success
}

// MARK: - Main
let args = CommandLine.arguments

guard args.count >= 2 else {
    fputs("Usage: status-menu-helper scan | activate PID INDEX [left|right] TITLE\n", stderr)
    exit(1)
}

let command = args[1]

switch command {
case "scan":
    let stream = args.dropFirst(2).first == "--stream"
    scan(stream: stream, preferredBundles: Set(args.dropFirst(3)))

case "activate":
    guard args.count >= 6,
          let pid = pid_t(args[2]),
          let index = Int(args[3]) else {
        fputs("Usage: status-menu-helper activate PID INDEX [left|right] TITLE\n", stderr)
        exit(1)
    }
    guard AXIsProcessTrusted() else {
        fputs("Error: Accessibility permission is not granted\n", stderr)
        exit(2)
    }
    guard let item = resolvedItem(
        pid: pid,
        index: index,
        expectedTitle: args[5],
        bundleId: args.count > 6 ? args[6] : "",
        wasOnlyItem: args.count > 7 && args[7] == "true",
        identifier: args.count > 8 ? args[8] : ""
    ) else {
        fputs("Error: Status item is no longer available\n", stderr)
        exit(2)
    }
    guard activateMenuBarItem(item, button: args[4]) else {
        fputs("Error: Could not activate status item\n", stderr)
        exit(2)
    }

default:
    fputs("Unknown command: \(command)\n", stderr)
    fputs("Usage: status-menu-helper scan | activate PID INDEX [left|right] TITLE\n", stderr)
    exit(1)
}
