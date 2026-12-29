import AppKit
import CoreGraphics
import Foundation
import KB1Core

@MainActor
enum ActionExecutor {
    static func execute(_ action: KB1Action) {
        switch action {
        case .inheritDefault, .disabled:
            return
        case .systemMedia(let media):
            postSystemMediaKey(media)
        case .keyShortcut(let shortcut):
            postKeyShortcut(shortcut)
        case .scroll(let scroll):
            postScroll(scroll)
        case .shellCommand(let command):
            runShellCommand(command)
        case .openApp(let bundleIdentifier, _):
            openApplication(bundleIdentifier: bundleIdentifier)
        }
    }

    private static func cgFlags(from modifiers: KeyModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option)  { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.shift)   { flags.insert(.maskShift) }
        return flags
    }

    private static func postSystemMediaKey(_ media: MediaAction) {
        let keyCode = media.nxKeyType

        func post(down: Bool) {
            let keyFlags: UInt32 = down ? 0xA : 0xB
            let modifierRaw = UInt(keyFlags << 8)
            let data1 = Int((keyCode << 16) | (keyFlags << 8))

            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: modifierRaw),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ),
            let cgEvent = event.cgEvent else {
                return
            }

            cgEvent.post(tap: .cghidEventTap)
        }

        post(down: true)
        post(down: false)
    }

    private static func postKeyShortcut(_ shortcut: KeyShortcut) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let flags = cgFlags(from: shortcut.modifiers)

        guard let keyDown = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(shortcut.keyCode),
            keyDown: true
        ),
        let keyUp = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(shortcut.keyCode),
            keyDown: false
        ) else {
            return
        }

        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private static func postScroll(_ scroll: ScrollAction) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let amount = Int32(scroll.lines)
        let dy: Int32
        let dx: Int32
        switch scroll.direction {
        case .up:
            dy = amount
            dx = 0
        case .down:
            dy = -amount
            dx = 0
        case .left:
            dy = 0
            dx = amount
        case .right:
            dy = 0
            dx = -amount
        }

        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 2,
            wheel1: dy,
            wheel2: dx,
            wheel3: 0
        ) else {
            return
        }

        if !scroll.modifiers.isEmpty {
            event.flags = cgFlags(from: scroll.modifiers)
        }
        event.post(tap: .cghidEventTap)
    }

    private static func runShellCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", trimmed]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    private static func openApplication(bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
