import AppKit
import ServiceManagement
import SwiftUI

// Layouts: save where your windows are, put them back with one shortcut.
// A menu bar app. Layouts are kept in ~/Library/Application Support/Layouts/layouts.json.

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = Store.shared
    private var statusItem: NSStatusItem!
    private var manageWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "Layouts")
            image?.isTemplate = true
            button.image = image
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        HotKeys.shared.onPress = { [weak self] id in self?.store.restore(id) }
        store.refreshHotKeys()

        if !WindowArranger.hasAccess { WindowArranger.askForAccess() }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !WindowArranger.hasAccess {
            menu.addItem(item("Allow Accessibility Access…", #selector(openAccessibilitySettings)))
            menu.addItem(.separator())
        }

        if store.layouts.isEmpty {
            let empty = NSMenuItem(title: "No layouts saved", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let header = NSMenuItem(title: "Restore", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            let lastUsedID = store.lastUsed?.id
            for layout in store.layouts {
                let entry = item(layout.name, #selector(restoreLayout(_:)))
                entry.representedObject = layout.id
                entry.state = layout.id == lastUsedID ? .on : .off
                if let shortcut = layout.shortcut {
                    entry.keyEquivalent = shortcut.menuKey
                    entry.keyEquivalentModifierMask = shortcut.menuModifiers
                }
                entry.toolTip = "\(layout.windows.count) windows: \(layout.appNames)"
                menu.addItem(entry)
            }
        }

        menu.addItem(.separator())
        if let last = store.lastUsed {
            let update = item("Update “\(last.name)” to Current Windows", #selector(updateLastUsed))
            update.toolTip = "Replace the last layout you used with where your windows are now"
            menu.addItem(update)
        }
        menu.addItem(item("Save Current Windows as Layout…", #selector(saveNewLayout)))
        menu.addItem(item("Manage Layouts & Shortcuts…", #selector(showManageWindow)))
        menu.addItem(.separator())
        let login = item("Open at Login", #selector(toggleOpenAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Quit Layouts", #selector(NSApplication.terminate(_:))))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return item
    }

    // MARK: Actions

    @objc private func restoreLayout(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.restore(id)
    }

    @objc func saveNewLayout() {
        guard let windows = captureOrExplain() else { return }
        guard let name = askName(suggested: store.nextName(), windowCount: windows.count) else { return }
        store.add(Layout(name: name, windows: windows))
    }

    @objc private func updateLastUsed() {
        guard let last = store.lastUsed else { return }
        updateLayout(last.id)
    }

    private func updateLayout(_ id: UUID) {
        guard let windows = captureOrExplain() else { return }
        store.replaceWindows(of: id, with: windows)
    }

    @objc private func showManageWindow() {
        if manageWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 380),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered, defer: false
            )
            window.title = "Layouts"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ManageView(
                store: store,
                onSaveNew: { [weak self] in self?.saveNewLayout() },
                onUpdate: { [weak self] id in self?.updateLayout(id) }
            ))
            window.center()
            manageWindow = window
        }
        NSApp.activate()
        manageWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            showMessage("Couldn't change Open at Login", error.localizedDescription)
        }
    }

    @objc private func openAccessibilitySettings() {
        WindowArranger.askForAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Helpers

    /// The windows on screen now, or nil (after telling the person why) when there are none to read.
    private func captureOrExplain() -> [SavedWindow]? {
        guard WindowArranger.hasAccess else {
            showMessage(
                "Layouts needs Accessibility access",
                "Turn on Layouts in System Settings → Privacy & Security → Accessibility, then try again."
            )
            openAccessibilitySettings()
            return nil
        }
        let windows = WindowArranger.capture()
        guard !windows.isEmpty else {
            showMessage("No windows to save", "Open and arrange some windows on this desktop first.")
            return nil
        }
        return windows
    }

    private func askName(suggested: String, windowCount: Int) -> String? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Save Layout"
        alert.informativeText = "Saves where your \(windowCount) open windows are now. Name it:"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = suggested
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? suggested : name
    }

    private func showMessage(_ title: String, _ text: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
