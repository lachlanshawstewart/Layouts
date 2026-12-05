import AppKit
import Carbon

/// Global shortcuts through Carbon's hot key API, which needs no extra permission.
final class HotKeys {
    static let shared = HotKeys()

    var onPress: ((UUID) -> Void)?

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: UUID] = [:]
    private var wanted: [(UUID, Shortcut)] = []
    private var paused = false

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKey = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey
            )
            if status == noErr { HotKeys.shared.fire(hotKey.id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Registers these shortcuts in place of the current ones.
    /// Returns the layouts whose shortcut could not be registered.
    func set(_ items: [(UUID, Shortcut)]) -> Set<UUID> {
        wanted = items
        return apply()
    }

    /// Lets every key through while a new shortcut is being recorded.
    func pause() {
        paused = true
        clear()
    }

    func resume() -> Set<UUID> {
        paused = false
        return apply()
    }

    private func clear() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    private func apply() -> Set<UUID> {
        clear()
        guard !paused else { return [] }
        var failed = Set<UUID>()
        for (i, (id, shortcut)) in wanted.enumerated() {
            let number = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4C59_5453), id: number) // "LYTS"
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref {
                refs.append(ref)
                actions[number] = id
            } else {
                failed.insert(id)
            }
        }
        return failed
    }

    private func fire(_ number: UInt32) {
        guard let id = actions[number] else { return }
        DispatchQueue.main.async { self.onPress?(id) }
    }
}
