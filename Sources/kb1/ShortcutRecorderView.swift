import AppKit
import KB1Core
import SwiftUI

/// Crisp interactive pill button that records a macOS keyboard shortcut via a local keyDown monitor.
struct ShortcutRecorderView: View {
    let shortcut: KeyShortcut
    let onChange: (KeyShortcut) -> Void
    let onRecordingStateChange: (Bool) -> Void

    @State private var isRecording = false
    @State private var isHovering = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isRecording ? "record.circle.fill" : "keyboard")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isRecording ? Color.white : Color.secondary)
                Text(isRecording ? "请按快捷键… (Esc 取消)" : shortcut.displayString)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                    .foregroundStyle(isRecording ? Color.white : Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minWidth: 158)
            .background(
                Capsule()
                    .fill(
                        isRecording
                            ? Color.accentColor
                            : Color.primary.opacity(isHovering ? 0.09 : 0.05)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        isRecording ? Color.accentColor : Color.primary.opacity(isHovering ? 0.20 : 0.12),
                        lineWidth: 1
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isRecording)
            .animation(.easeOut(duration: 0.12), value: isHovering)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        onRecordingStateChange(true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let keyCode = event.keyCode
            if KeyCodeTable.modifierKeyCodes.contains(keyCode) {
                return nil
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var mods: KeyModifiers = []
            if flags.contains(.command) { mods.insert(.command) }
            if flags.contains(.option)  { mods.insert(.option) }
            if flags.contains(.control) { mods.insert(.control) }
            if flags.contains(.shift)   { mods.insert(.shift) }

            if keyCode == 0x35 && mods.isEmpty {
                stopRecording()
                return nil
            }

            onChange(KeyShortcut(keyCode: keyCode, modifiers: mods))
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            onRecordingStateChange(false)
        }
    }
}
