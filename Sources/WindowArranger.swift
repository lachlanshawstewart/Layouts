import AppKit
import ApplicationServices

/// Reads and moves other apps' windows through the Accessibility API.
/// Positions are in the Accessibility space: top-left of the main display is 0,0, y runs down.
enum WindowArranger {
    struct LiveWindow {
        let element: AXUIElement
        let title: String
    }

    static var hasAccess: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own "allow Accessibility" prompt.
    static func askForAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Capture

    /// Every visible, standard window of every app on the current Space.
    static func capture() -> [SavedWindow] {
        let me = Bundle.main.bundleIdentifier
        var out: [SavedWindow] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, !app.isHidden,
                  let bundleID = app.bundleIdentifier, bundleID != me else { continue }
            for window in windows(of: app.processIdentifier, includeMinimized: false) {
                guard let origin = point(window.element), let size = size(window.element) else { continue }
                out.append(SavedWindow(
                    bundleID: bundleID, appName: app.localizedName ?? bundleID, title: window.title,
                    x: origin.x, y: origin.y, width: size.width, height: size.height
                ))
            }
        }
        return out
    }

    // MARK: Restore

    /// Puts each saved window back. Apps that aren't running are opened first.
    static func restore(_ layout: Layout) {
        let byApp = Dictionary(grouping: layout.windows, by: \.bundleID)
        for (bundleID, saved) in byApp {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated }) {
                if app.isHidden { app.unhide() }
                place(saved, pid: app.processIdentifier)
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
                    guard let app else { return }
                    let pid = app.processIdentifier
                    DispatchQueue.main.async { placeWhenReady(saved, pid: pid, triesLeft: 40) }
                }
            }
        }
    }

    /// A freshly opened app takes a moment to show its windows: wait for them, then place.
    private static func placeWhenReady(_ saved: [SavedWindow], pid: pid_t, triesLeft: Int) {
        let found = windows(of: pid, includeMinimized: true).count
        if found >= saved.count || (found > 0 && triesLeft <= 20) || triesLeft == 0 {
            place(saved, pid: pid)
            // Some apps restore more windows a beat later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { place(saved, pid: pid) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            placeWhenReady(saved, pid: pid, triesLeft: triesLeft - 1)
        }
    }

    /// Matches saved windows to live ones by title first, then by order, and moves them.
    private static func place(_ saved: [SavedWindow], pid: pid_t) {
        var available = windows(of: pid, includeMinimized: true)
        var unmatched: [SavedWindow] = []
        for s in saved {
            if !s.title.isEmpty, let i = available.firstIndex(where: { $0.title == s.title }) {
                move(available.remove(at: i).element, to: s)
            } else {
                unmatched.append(s)
            }
        }
        for (s, window) in zip(unmatched, available) {
            move(window.element, to: s)
        }
    }

    private static func move(_ window: AXUIElement, to s: SavedWindow) {
        if (attribute(window, kAXMinimizedAttribute) as Bool?) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        var origin = CGPoint(x: s.x, y: s.y)
        var size = CGSize(width: s.width, height: s.height)
        guard let originValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // Position, size, then position again: a window moving to another display can be
        // held back by its old display's bounds until it has its new size.
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originValue)
    }

    // MARK: Accessibility helpers

    private static func windows(of pid: pid_t, includeMinimized: Bool) -> [LiveWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let list: [AXUIElement] = attribute(app, kAXWindowsAttribute) else { return [] }
        return list.compactMap { window in
            guard (attribute(window, kAXSubroleAttribute) as String?) == (kAXStandardWindowSubrole as String) else {
                return nil
            }
            if (attribute(window, "AXFullScreen") as Bool?) == true { return nil }
            if !includeMinimized, (attribute(window, kAXMinimizedAttribute) as Bool?) == true { return nil }
            return LiveWindow(element: window, title: attribute(window, kAXTitleAttribute) ?? "")
        }
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func axValue(_ element: AXUIElement, _ name: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private static func point(_ element: AXUIElement) -> CGPoint? {
        guard let value = axValue(element, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &p) ? p : nil
    }

    private static func size(_ element: AXUIElement) -> CGSize? {
        guard let value = axValue(element, kAXSizeAttribute) else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(value, .cgSize, &s) ? s : nil
    }
}
