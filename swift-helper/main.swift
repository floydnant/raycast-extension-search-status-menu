import Cocoa

// MARK: - Status Menu Helper CLI
// Enumerates macOS menu bar items via Accessibility API
// and activates them through the Accessibility API.
//
// Usage:
//   status-menu-helper scan              → JSON array of menu bar items
//   status-menu-helper activate PID INDEX left TITLE
//   status-menu-helper activate PID INDEX right TITLE

struct MenuBarItem: Codable {
    let title: String
    let processName: String
    let bundleId: String?
    let position: [CGFloat]
    let size: [CGFloat]
    let index: Int
    let pid: pid_t
    let menuBarIndex: Int
}

struct ScanResult: Codable {
    let permitted: Bool
    let items: [MenuBarItem]
}

// MARK: - Accessibility Permission Check

func isAccessibilityPermitted() -> Bool {
    return AXIsProcessTrusted()
}

// MARK: - Scan Menu Bar Items

func scanMenuBarItems() -> ScanResult {
    guard isAccessibilityPermitted() else {
        return ScanResult(permitted: false, items: [])
    }

    var items: [MenuBarItem] = []
    let runningApps = NSWorkspace.shared.runningApplications

    for app in runningApps {
        guard app.activationPolicy == .regular || app.activationPolicy == .accessory else {
            continue
        }

        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)

        // Quick check: does this process have an extras menu bar?
        var extrasBarValue: CFTypeRef?
        let extrasResult = AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasBarValue)
        guard extrasResult == .success, let extrasBar = extrasBarValue else { continue }

        var childrenValue: CFTypeRef?
        let childResult = AXUIElementCopyAttributeValue(extrasBar as! AXUIElement, kAXChildrenAttribute as CFString, &childrenValue)
        guard childResult == .success, let children = childrenValue as? [AXUIElement] else { continue }

        for (childIndex, child) in children.enumerated() {
            var titleValue: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleValue)
            let title = (titleValue as? String) ?? ""

            var positionValue: CFTypeRef?
            var sizeValue: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &positionValue)
            AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeValue)

            var point = CGPoint.zero
            var size = CGSize.zero
            if let posVal = positionValue {
                AXValueGetValue(posVal as! AXValue, .cgPoint, &point)
            }
            if let sizeVal = sizeValue {
                AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
            }

            let displayName = title.isEmpty ? (app.localizedName ?? "Unknown") : title
            items.append(MenuBarItem(
                title: displayName,
                processName: app.localizedName ?? "Unknown",
                bundleId: app.bundleIdentifier,
                position: [point.x, point.y],
                size: [size.width, size.height],
                index: items.count,
                pid: pid,
                menuBarIndex: childIndex
            ))
        }
    }

    // Sort by X position (left to right) to match visual order
    items.sort { $0.position[0] < $1.position[0] }
    // Re-index after sort
    for i in items.indices {
        items[i] = MenuBarItem(
            title: items[i].title,
            processName: items[i].processName,
            bundleId: items[i].bundleId,
            position: items[i].position,
            size: items[i].size,
            index: i,
            pid: items[i].pid,
            menuBarIndex: items[i].menuBarIndex
        )
    }

    return ScanResult(permitted: true, items: items)
}

// MARK: - Activate Menu Bar Item

func displayTitle(for element: AXUIElement, fallback: String) -> String {
    var titleValue: CFTypeRef?
    AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue)
    let title = (titleValue as? String) ?? ""
    return title.isEmpty ? fallback : title
}

func menuBarChildren(pid: pid_t) -> [AXUIElement]? {
    let axApp = AXUIElementCreateApplication(pid)
    var extrasBarValue: CFTypeRef?
    guard AXUIElementCopyAttributeValue(
        axApp,
        "AXExtrasMenuBar" as CFString,
        &extrasBarValue
    ) == .success, let extrasBar = extrasBarValue else {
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

func resolvedItem(pid: pid_t, index: Int, expectedTitle: String) -> AXUIElement? {
    guard let children = menuBarChildren(pid: pid) else { return nil }
    let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "Unknown"

    if children.indices.contains(index) {
        let indexedItem = children[index]
        if displayTitle(for: indexedItem, fallback: appName) == expectedTitle {
            return indexedItem
        }
    }

    // Items can move between the initial scan and activation. Match by title if
    // the saved child index no longer points to the same accessibility element.
    return children.first {
        displayTitle(for: $0, fallback: appName) == expectedTitle
    }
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

func activateMenuBarItem(
    pid: pid_t,
    index: Int,
    expectedTitle: String,
    button: String
) -> Bool {
    guard isAccessibilityPermitted() else {
        fputs("Error: Accessibility permission is not granted\n", stderr)
        return false
    }
    guard let item = resolvedItem(pid: pid, index: index, expectedTitle: expectedTitle) else {
        fputs("Error: Status item is no longer available\n", stderr)
        return false
    }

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
    let result = scanMenuBarItems()
    let encoder = JSONEncoder()
    if let data = try? encoder.encode(result), let json = String(data: data, encoding: .utf8) {
        print(json)
    } else {
        fputs("Error: Failed to encode scan result\n", stderr)
        exit(1)
    }

case "activate":
    guard args.count >= 6,
          let pid = pid_t(args[2]),
          let index = Int(args[3]) else {
        fputs("Usage: status-menu-helper activate PID INDEX [left|right] TITLE\n", stderr)
        exit(1)
    }
    let button = args[4]
    let expectedTitle = args[5]
    guard activateMenuBarItem(
        pid: pid,
        index: index,
        expectedTitle: expectedTitle,
        button: button
    ) else {
        fputs("Error: Could not activate status item\n", stderr)
        exit(2)
    }

default:
    fputs("Unknown command: \(command)\n", stderr)
    fputs("Usage: status-menu-helper scan | activate PID INDEX [left|right] TITLE\n", stderr)
    exit(1)
}
