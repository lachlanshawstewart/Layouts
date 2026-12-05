import AppKit
import SwiftUI

/// The Manage Layouts window: rename, record a shortcut, restore, update or delete each layout.
struct ManageView: View {
    @ObservedObject var store: Store
    var onSaveNew: () -> Void
    var onUpdate: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if store.layouts.isEmpty {
                Spacer()
                Text("No layouts yet.\nArrange your windows, then save them here or from the menu bar.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List {
                    ForEach($store.layouts) { $layout in
                        LayoutRow(layout: $layout, store: store, onUpdate: onUpdate)
                    }
                }
            }
            Divider()
            HStack {
                Button("Save Current Windows as New Layout…", action: onSaveNew)
                Spacer()
                Text("Click a shortcut box, then press the keys. Esc cancels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .frame(minWidth: 720, minHeight: 320)
    }
}

private struct LayoutRow: View {
    @Binding var layout: Layout
    @ObservedObject var store: Store
    var onUpdate: (UUID) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $layout.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
                Text("\(layout.windows.count) window\(layout.windows.count == 1 ? "" : "s") · \(layout.appNames)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 260, alignment: .leading)
                    .help(layout.appNames)
            }
            ShortcutRecorder(shortcut: layout.shortcut, store: store) { store.setShortcut($0, for: layout.id) }
            if store.takenShortcuts.contains(layout.id) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Another app already uses this shortcut. Pick another.")
            }
            Spacer()
            Button("Restore") { store.restore(layout.id) }
            Button("Update") { onUpdate(layout.id) }
                .help("Replace this layout with where your windows are now")
            Button {
                store.delete(layout.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this layout")
        }
        .padding(.vertical, 4)
    }
}

/// A box that records the next key press as a shortcut.
private struct ShortcutRecorder: View {
    var shortcut: Shortcut?
    var store: Store
    var onChange: (Shortcut?) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Press keys…" : (shortcut?.display ?? "Set shortcut"))
                    .frame(minWidth: 90)
                    .foregroundStyle(recording || shortcut == nil ? .secondary : .primary)
            }
            if shortcut != nil, !recording {
                Button {
                    onChange(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        recording = true
        store.pauseHotKeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
                return nil
            }
            guard let recorded = Shortcut(event: event) else {
                NSSound.beep() // needs ⌃, ⌥ or ⌘ (or an F key)
                return nil
            }
            onChange(recorded)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        store.resumeHotKeys()
    }
}
