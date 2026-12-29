import Foundation

/// The six physical inputs on the FiiO KB1 (3 keys + rotary knob CCW/CW/press).
public enum KB1Control: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case leftKey
    case middleKey
    case rightKey
    case knobCCW
    case knobCW
    case knobPress

    public var id: String { rawValue }

    /// Standard Consumer Control (HID Usage Page 0x0C) usage ID sent by FiiO KB1 out of the box.
    public var defaultConsumerUsage: UInt16 {
        switch self {
        case .leftKey: 0x00B6   // Scan Previous Track
        case .middleKey: 0x00CD // Play / Pause
        case .rightKey: 0x00B5  // Scan Next Track
        case .knobCCW: 0x00EA   // Volume Decrement
        case .knobCW: 0x00E9    // Volume Increment
        case .knobPress: 0x00E2 // Mute
        }
    }

    public init?(consumerUsage: UInt16) {
        switch consumerUsage {
        case 0x00B6: self = .leftKey
        case 0x00CD: self = .middleKey
        case 0x00B5: self = .rightKey
        case 0x00EA: self = .knobCCW
        case 0x00E9: self = .knobCW
        case 0x00E2: self = .knobPress
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .leftKey: "左键"
        case .middleKey: "中键"
        case .rightKey: "右键"
        case .knobCCW: "旋钮左转"
        case .knobCW: "旋钮右转"
        case .knobPress: "旋钮按下"
        }
    }

    public var shortLabel: String {
        switch self {
        case .leftKey: "K1"
        case .middleKey: "K2"
        case .rightKey: "K3"
        case .knobCCW: "↺"
        case .knobCW: "↻"
        case .knobPress: "●"
        }
    }

    public var defaultHint: String {
        switch self {
        case .leftKey: "默认：上一曲"
        case .middleKey: "默认：播放/暂停"
        case .rightKey: "默认：下一曲"
        case .knobCCW: "默认：音量减"
        case .knobCW: "默认：音量加"
        case .knobPress: "默认：静音"
        }
    }

    public var isKnobRotation: Bool {
        self == .knobCCW || self == .knobCW
    }
}
