import AppKit
import Carbon

// MARK: - Shortcut

/// A global keyboard shortcut, kept in the form Carbon's hot key API takes.
struct Shortcut: Codable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyName: String   // shown to the person: "K", "F5", "←"
    var menuKey: String   // what NSMenuItem.keyEquivalent takes

    var display: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    func sameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && carbonModifiers == other.carbonModifiers
    }

    private static func functionKey(_ value: Int) -> String {
        String(Character(UnicodeScalar(UInt32(value))!))
    }

    private static let specialKeys: [UInt16: (name: String, menuKey: String)] = [
        36: ("↩", "\r"), 48: ("⇥", "\t"), 49: ("Space", " "), 51: ("⌫", "\u{8}"),
        117: ("⌦", functionKey(NSDeleteFunctionKey)),
        123: ("←", functionKey(NSLeftArrowFunctionKey)), 124: ("→", functionKey(NSRightArrowFunctionKey)),
        125: ("↓", functionKey(NSDownArrowFunctionKey)), 126: ("↑", functionKey(NSUpArrowFunctionKey)),
        115: ("↖", functionKey(NSHomeFunctionKey)), 119: ("↘", functionKey(NSEndFunctionKey)),
        116: ("⇞", functionKey(NSPageUpFunctionKey)), 121: ("⇟", functionKey(NSPageDownFunctionKey)),
    ]

    private static let fKeys: [UInt16: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10,
        103: 11, 111: 12, 105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20,
    ]

    /// Reads a shortcut from a key press. Nil when the press can't be a global shortcut:
    /// it needs ⌃, ⌥ or ⌘, unless it is an F key.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }

        let code = event.keyCode
        let isFKey = Shortcut.fKeys[code] != nil
        guard isFKey || mods & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }

        if let n = Shortcut.fKeys[code] {
            keyName = "F\(n)"
            menuKey = Shortcut.functionKey(NSF1FunctionKey + n - 1)
        } else if let special = Shortcut.specialKeys[code] {
            keyName = special.name
            menuKey = special.menuKey
        } else {
            let plain = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
            guard !plain.isEmpty else { return nil }
            keyName = plain.uppercased()
            menuKey = plain.lowercased()
        }
        keyCode = UInt32(code)
        carbonModifiers = mods
    }
}

// MARK: - Layout

struct SavedWindow: Codable {
    var bundleID: String
    var appName: String
    var title: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct Layout: Codable, Identifiable {
    var id = UUID()
    var name: String
    var windows: [SavedWindow]
    var shortcut: Shortcut?

    var appNames: String {
        var seen = Set<String>()
        return windows.map(\.appName).filter { seen.insert($0).inserted }.joined(separator: ", ")
    }
}

// MARK: - Store

/// The saved layouts, kept in ~/Library/Application Support/Layouts/layouts.json.
final class Store: ObservableObject {
    static let shared = Store()

    @Published var layouts: [Layout] = [] {
        didSet { save(); refreshHotKeys() }
    }
    /// Layouts whose shortcut could not be registered (another app holds it).
    @Published private(set) var takenShortcuts: Set<UUID> = []

    private let fileURL: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Layouts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("layouts.json")
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Layout].self, from: data) {
            layouts = saved
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(layouts) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func refreshHotKeys() {
        takenShortcuts = HotKeys.shared.set(layouts.compactMap { l in l.shortcut.map { (l.id, $0) } })
    }

    func pauseHotKeys() { HotKeys.shared.pause() }

    func resumeHotKeys() { takenShortcuts = HotKeys.shared.resume() }

    func nextName() -> String {
        var n = layouts.count + 1
        while layouts.contains(where: { $0.name == "Layout \(n)" }) { n += 1 }
        return "Layout \(n)"
    }

    /// The layout last restored or saved, kept across launches.
    var lastUsed: Layout? {
        guard let text = UserDefaults.standard.string(forKey: "lastUsedLayout"),
              let id = UUID(uuidString: text) else { return nil }
        return layouts.first { $0.id == id }
    }

    private func markUsed(_ id: UUID) {
        UserDefaults.standard.set(id.uuidString, forKey: "lastUsedLayout")
    }

    func add(_ layout: Layout) {
        layouts.append(layout)
        markUsed(layout.id)
    }

    func delete(_ id: UUID) { layouts.removeAll { $0.id == id } }

    func replaceWindows(of id: UUID, with windows: [SavedWindow]) {
        guard let i = layouts.firstIndex(where: { $0.id == id }) else { return }
        layouts[i].windows = windows
        markUsed(id)
    }

    /// Gives a layout a shortcut, taking it off any other layout that had the same keys.
    func setShortcut(_ shortcut: Shortcut?, for id: UUID) {
        var copy = layouts
        for i in copy.indices {
            if copy[i].id == id {
                copy[i].shortcut = shortcut
            } else if let shortcut, let other = copy[i].shortcut, other.sameKeys(as: shortcut) {
                copy[i].shortcut = nil
            }
        }
        layouts = copy
    }

    func restore(_ id: UUID) {
        guard let layout = layouts.first(where: { $0.id == id }) else { return }
        markUsed(id)
        WindowArranger.restore(layout)
    }
}
