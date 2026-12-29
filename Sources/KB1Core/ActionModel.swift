import Foundation

/// macOS modifier bitmask independent of AppKit/CoreGraphics so KB1Core stays pure Foundation.
public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option  = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift   = KeyModifiers(rawValue: 1 << 3)

    /// Canonical macOS symbol order: ⌃ ⌥ ⇧ ⌘
    public var displaySymbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option)  { result += "⌥" }
        if contains(.shift)   { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

/// A keyboard shortcut represented by a macOS virtual key code + modifiers.
public struct KeyShortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: KeyModifiers

    public init(keyCode: UInt16, modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var displayString: String {
        modifiers.displaySymbols + KeyCodeTable.label(for: keyCode)
    }
}

/// Built-in macOS system media and brightness actions.
public enum MediaAction: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case volumeUp
    case volumeDown
    case mute
    case playPause
    case nextTrack
    case previousTrack
    case brightnessUp
    case brightnessDown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .volumeUp: "音量加"
        case .volumeDown: "音量减"
        case .mute: "静音 / 取消静音"
        case .playPause: "播放 / 暂停"
        case .nextTrack: "下一曲"
        case .previousTrack: "上一曲"
        case .brightnessUp: "屏幕亮度加"
        case .brightnessDown: "屏幕亮度减"
        }
    }

    /// Corresponding `NX_KEYTYPE_*` code for macOS systemDefined subtype 8 events.
    public var nxKeyType: UInt32 {
        switch self {
        case .volumeUp: 0        // NX_KEYTYPE_SOUND_UP
        case .volumeDown: 1      // NX_KEYTYPE_SOUND_DOWN
        case .brightnessUp: 2    // NX_KEYTYPE_BRIGHTNESS_UP
        case .brightnessDown: 3  // NX_KEYTYPE_BRIGHTNESS_DOWN
        case .mute: 7            // NX_KEYTYPE_MUTE
        case .playPause: 16      // NX_KEYTYPE_PLAY
        case .nextTrack: 17      // NX_KEYTYPE_NEXT
        case .previousTrack: 18  // NX_KEYTYPE_PREVIOUS
        }
    }
}

/// Scroll direction for rotary knob or key actions.
public enum ScrollDirection: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case up
    case down
    case left
    case right

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .up: "向上滚动"
        case .down: "向下滚动"
        case .left: "向左滚动"
        case .right: "向右滚动"
        }
    }
}

public struct ScrollAction: Codable, Hashable, Sendable {
    public var direction: ScrollDirection
    public var lines: Int
    public var modifiers: KeyModifiers

    public init(direction: ScrollDirection, lines: Int = 3, modifiers: KeyModifiers = []) {
        self.direction = direction
        self.lines = max(1, min(lines, 30))
        self.modifiers = modifiers
    }

    public var displayString: String {
        let mod = modifiers.isEmpty ? "" : "\(modifiers.displaySymbols)+"
        return "\(mod)\(direction.displayName) (\(lines)行)"
    }
}

/// Action executed when a KB1 control is triggered.
public enum KB1Action: Codable, Hashable, Sendable {
    /// Only meaningful in per-app profiles: fall back to the global Default profile's action.
    case inheritDefault
    case systemMedia(MediaAction)
    case keyShortcut(KeyShortcut)
    case scroll(ScrollAction)
    case shellCommand(String)
    case openApp(bundleIdentifier: String, appName: String)
    case disabled

    public var kind: KB1ActionKind {
        switch self {
        case .inheritDefault: .inheritDefault
        case .systemMedia: .systemMedia
        case .keyShortcut: .keyShortcut
        case .scroll: .scroll
        case .shellCommand: .shellCommand
        case .openApp: .openApp
        case .disabled: .disabled
        }
    }

    public var summary: String {
        switch self {
        case .inheritDefault:
            return "继承默认"
        case .systemMedia(let media):
            return media.displayName
        case .keyShortcut(let shortcut):
            return shortcut.displayString
        case .scroll(let scroll):
            return scroll.displayString
        case .shellCommand(let cmd):
            let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "命令（空）" }
            return trimmed.count > 24 ? "命令：\(trimmed.prefix(24))…" : "命令：\(trimmed)"
        case .openApp(_, let name):
            return name.isEmpty ? "切换应用" : "打开 \(name)"
        case .disabled:
            return "禁用"
        }
    }
}

public enum KB1ActionKind: String, CaseIterable, Identifiable, Sendable {
    case inheritDefault
    case systemMedia
    case keyShortcut
    case scroll
    case shellCommand
    case openApp
    case disabled

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .inheritDefault: "继承默认配置"
        case .systemMedia: "系统媒体 / 音量 / 亮度"
        case .keyShortcut: "键盘快捷键"
        case .scroll: "鼠标滚轮"
        case .shellCommand: "运行 Shell 命令"
        case .openApp: "启动 / 切换应用"
        case .disabled: "禁用此按键"
        }
    }

    public func defaultAction(for control: KB1Control) -> KB1Action {
        switch self {
        case .inheritDefault:
            return .inheritDefault
        case .systemMedia:
            return AppProfile.factoryDefaultAction(for: control)
        case .keyShortcut:
            return .keyShortcut(KeyShortcut(keyCode: 49, modifiers: [])) // Space
        case .scroll:
            let dir: ScrollDirection = control == .knobCCW ? .up : .down
            return .scroll(ScrollAction(direction: dir, lines: 3))
        case .shellCommand:
            return .shellCommand("")
        case .openApp:
            return .openApp(bundleIdentifier: "", appName: "")
        case .disabled:
            return .disabled
        }
    }
}
