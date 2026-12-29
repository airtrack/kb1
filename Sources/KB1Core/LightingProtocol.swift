import Foundation

/// RGB color stored as 8-bit channels for hardware LED packets and JSON persistence.
public struct RGBColor: Codable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public func scaled(by brightness: Double) -> RGBColor {
        let clamped = max(0.0, min(1.0, brightness))
        return RGBColor(
            r: UInt8((Double(r) * clamped).rounded()),
            g: UInt8((Double(g) * clamped).rounded()),
            b: UInt8((Double(b) * clamped).rounded())
        )
    }

    public static let off = RGBColor(r: 0, g: 0, b: 0)
    public static let glacierWhite = RGBColor(r: 235, g: 244, b: 255)
    public static let skyCyan = RGBColor(r: 56, g: 189, b: 248)
    public static let auroraPurple = RGBColor(r: 168, g: 85, b: 247)
    public static let mintGreen = RGBColor(r: 52, g: 211, b: 153)
    public static let warmAmber = RGBColor(r: 251, g: 191, b: 36)
    public static let coralPink = RGBColor(r: 244, g: 114, b: 182)
    public static let crimsonRed = RGBColor(r: 248, g: 113, b: 113)

    public static let curatedSwatches: [(name: String, color: RGBColor)] = [
        ("冰川白", .glacierWhite),
        ("天青蓝", .skyCyan),
        ("极光紫", .auroraPurple),
        ("薄荷绿", .mintGreen),
        ("暖琥珀", .warmAmber),
        ("珊瑚粉", .coralPink),
        ("绯红", .crimsonRed),
    ]
}

public enum LightingMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    case staticColor
    case breathing
    case rainbowGradient
    case colorCycle
    case flash
    case randomBreathing

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "关闭"
        case .staticColor: "纯色常亮"
        case .breathing: "纯色呼吸"
        case .rainbowGradient: "彩虹流光"
        case .colorCycle: "炫彩切换"
        case .flash: "纯色闪烁"
        case .randomBreathing: "随机呼吸"
        }
    }

    public var symbolName: String {
        switch self {
        case .off: "lightbulb.slash"
        case .staticColor: "sun.max.fill"
        case .breathing: "aqi.medium"
        case .rainbowGradient: "rainbow"
        case .colorCycle: "sparkles"
        case .flash: "bolt.fill"
        case .randomBreathing: "wand.and.stars"
        }
    }

    public var usesCustomColor: Bool {
        switch self {
        case .staticColor, .breathing, .flash:
            true
        case .off, .rainbowGradient, .colorCycle, .randomBreathing:
            false
        }
    }

    public var supportsSpeed: Bool {
        switch self {
        case .off, .staticColor:
            false
        case .breathing, .rainbowGradient, .colorCycle, .flash, .randomBreathing:
            true
        }
    }
}

/// SayoDevice hardware animation speed bits (`col_speed.json` / `led_mode_speed.json`).
public enum LightingSpeed: UInt8, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case slow = 192   // 1x (0xC0)
    case medium = 128 // 2x (0x80)
    case fast = 64    // 4x (0x40)
    case turbo = 0    // 8x (0x00)

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .slow: "1x 柔和"
        case .medium: "2x 适中"
        case .fast: "4x 较快"
        case .turbo: "8x 极速"
        }
    }
}

/// Key-press reactive lighting trigger (`led_submode.json` / `col_event.json`).
public enum LightingTrigger: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case alwaysOn
    case pressOnReleaseOff
    case pressOffReleaseOn
    case pressFadeIn
    case pressFadeOut

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .alwaysOn: "持续常驻"
        case .pressOnReleaseOff: "按下亮 · 抬起灭"
        case .pressOffReleaseOn: "按下灭 · 抬起亮"
        case .pressFadeIn: "按下渐显 · 抬起渐隐"
        case .pressFadeOut: "按下渐隐 · 抬起渐显"
        }
    }

    public var v2Submode: UInt8 {
        switch self {
        case .alwaysOn: 0
        case .pressOnReleaseOff: 1
        case .pressOffReleaseOn: 2
        case .pressFadeOut: 3
        case .pressFadeIn: 4
        }
    }

    public var v1EventBits: UInt8 {
        switch self {
        case .alwaysOn: 0
        case .pressOnReleaseOff: 1
        case .pressOffReleaseOn: 2
        case .pressFadeIn: 1 | 0x80
        case .pressFadeOut: 2 | 0x80
        }
    }
}

/// High-level lighting configuration persisted by kb1 and encoded to SayoDevice HID packets.
public struct LightingPreset: Codable, Hashable, Sendable {
    public var mode: LightingMode
    public var color: RGBColor
    public var brightness: Double
    public var speed: LightingSpeed
    public var trigger: LightingTrigger
    public var interval: UInt8

    public init(
        mode: LightingMode = .staticColor,
        color: RGBColor = .skyCyan,
        brightness: Double = 0.85,
        speed: LightingSpeed = .medium,
        trigger: LightingTrigger = .alwaysOn,
        interval: UInt8 = 24
    ) {
        self.mode = mode
        self.color = color
        self.brightness = max(0.05, min(1.0, brightness))
        self.speed = speed
        self.trigger = trigger
        self.interval = interval
    }

    public var effectiveRGB: RGBColor {
        mode == .off ? .off : color.scaled(by: brightness)
    }

    public var summary: String {
        switch mode {
        case .off:
            return "关闭灯光"
        case .staticColor:
            return "纯色 \(color.hexString) (\(Int((brightness * 100).rounded()))%)"
        default:
            return "\(mode.displayName) · \(speed.displayName)"
        }
    }

    public static let off = LightingPreset(mode: .off, color: .skyCyan, brightness: 0.85)
}

/// Supported SayoDevice O2 protocol lighting command families.
public enum SayoLightingProtocolVersion: String, Equatable, Sendable {
    /// Newer Lighting v2 (`cmd = 0x10`, `O2Protocol::Api`).
    case v2
    /// Classic Lighting v1 (`cmd = 0x07`, `O2Protocol::Lighting`).
    case v1

    public var commandCode: UInt8 {
        switch self {
        case .v2: 0x10
        case .v1: 0x07
        }
    }

    public var displayName: String {
        switch self {
        case .v2: "灯光协议 v2 (0x10)"
        case .v1: "灯光协议 v1 (0x07)"
        }
    }
}

/// Decoded hardware LED state returned by the device.
public struct HardwareLEDState: Equatable, Sendable {
    public let ledIndex: UInt8
    public let protocolVersion: SayoLightingProtocolVersion
    public let preset: LightingPreset
    public let rawModeCode: UInt8
    public let rawBytes: [UInt8]
}

/// Device metadata parsed from SayoDevice `cmd = 0x00` info response.
public struct SayoDeviceInfo: Equatable, Sendable {
    public let firmwareVersion: UInt16
    public let modelCode: UInt16
    public let supportedCommands: [UInt8]
}

/// Pure encoder/decoder for SayoDevice O2 HID Report ID `0x02` (64-byte packets).
public enum SayoProtocol {
    public static let reportID: UInt8 = 0x02
    public static let packetSize = 64

    public static let cmdInfo: UInt8 = 0x00
    public static let cmdSave: UInt8 = 0x04
    public static let cmdLightingV1: UInt8 = 0x07
    public static let cmdLightingV2: UInt8 = 0x10

    /// Builds a 64-byte SayoDevice O2 frame: `[0x02, cmd, len, payload..., checksum, 0...]`.
    public static func buildFrame(cmd: UInt8, payload: [UInt8]) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: packetSize)
        let len = min(payload.count, packetSize - 4)
        buf[0] = reportID
        buf[1] = cmd
        buf[2] = UInt8(len)
        for i in 0..<len {
            buf[3 + i] = payload[i]
        }
        var sum: UInt8 = 0
        for i in 0..<(3 + len) {
            sum = sum &+ buf[i]
        }
        buf[3 + len] = sum
        return buf
    }

    /// Verifies the response packet starts with Report ID `0x02` and has status byte `cmd == 0`.
    public static func isSuccessResponse(_ report: [UInt8]) -> Bool {
        report.count >= 4 && report[0] == reportID && report[1] == 0x00
    }

    /// Classification of a raw `Report ID 0x02` packet when awaiting a response for a specific request.
    public enum ResponseMatch: Equatable, Sendable {
        /// Response belongs to the active request and succeeded (`cmd == 0`).
        case success
        /// Response explicitly reported a firmware error / end-of-list (`cmd != 0`).
        case firmwareError(UInt8)
        /// Packet is a stale/late echo for a different LED index and should be ignored while still waiting.
        case staleMismatch
    }

    /// Checks whether `report` matches a pending Read/Write LED request for `expectedLEDIndex`.
    /// When `expectedLEDIndex` is `nil` (e.g. `cmdInfo` or `cmdSave`), any `Report ID 0x02` response matches.
    public static func classifyResponse(
        _ report: [UInt8],
        expectedLEDIndex: UInt8? = nil
    ) -> ResponseMatch {
        guard report.count >= 5, report[0] == reportID else {
            return .staleMismatch
        }
        let status = report[1]
        if status != 0x00 {
            return .firmwareError(status)
        }
        if let expectedLEDIndex, report[4] != expectedLEDIndex {
            return .staleMismatch
        }
        return .success
    }

    // MARK: - Device Info (`cmd = 0x00`)

    public static func buildInfoRequest() -> [UInt8] {
        buildFrame(cmd: cmdInfo, payload: [])
    }

    public static func parseInfoResponse(_ report: [UInt8]) -> SayoDeviceInfo? {
        guard isSuccessResponse(report) else { return nil }
        let dataLen = Int(report[2])
        guard dataLen >= 2, report.count >= 3 + dataLen else { return nil }
        let version = (UInt16(report[3]) << 8) | UInt16(report[4])
        let model: UInt16 = dataLen >= 4 ? ((UInt16(report[5]) << 8) | UInt16(report[6])) : 0
        var supported: [UInt8] = []
        if dataLen > 8 {
            for i in 8..<dataLen {
                supported.append(report[3 + i])
            }
        }
        return SayoDeviceInfo(firmwareVersion: version, modelCode: model, supportedCommands: supported)
    }

    // MARK: - Save to Flash (`cmd = 0x04`)

    public static func buildSaveToFlashRequest() -> [UInt8] {
        buildFrame(cmd: cmdSave, payload: [0x72, 0x96])
    }

    // MARK: - Read LED (`pattern = 0`)

    public static func buildReadLEDRequest(
        protocolVersion: SayoLightingProtocolVersion,
        ledIndex: UInt8
    ) -> [UInt8] {
        buildFrame(cmd: protocolVersion.commandCode, payload: [0x00, ledIndex])
    }

    public static func parseReadLEDResponse(
        _ report: [UInt8],
        protocolVersion: SayoLightingProtocolVersion
    ) -> HardwareLEDState? {
        guard isSuccessResponse(report), report.count >= 14 else { return nil }
        let ledIndex = report[4]

        switch protocolVersion {
        case .v2:
            // struct api: [3]=pattern, [4]=number, [5]=mode, [6..13]=values[0..7]
            // values: [0]=colorMode, [1]=speed, [2]=submode, [3]=R, [4]=G, [5]=B, [6]=keepOn, [7]=keepOff
            let rawMode = report[5]
            let colorMode = report[6]
            let speedByte = report[7]
            let submodeByte = report[8]
            let rgb = RGBColor(r: report[9], g: report[10], b: report[11])
            let keepOn = report[12]

            let mode = decodeV2Mode(rawMode: rawMode, colorMode: colorMode, rgb: rgb)
            let speed = LightingSpeed(rawValue: speedByte & 0xC0) ?? .medium
            let trigger = decodeV2Trigger(submodeByte)
            let preset = LightingPreset(
                mode: mode,
                color: mode == .off ? .skyCyan : rgb,
                brightness: mode == .off ? 0.85 : 1.0,
                speed: speed,
                trigger: trigger,
                interval: keepOn
            )
            return HardwareLEDState(
                ledIndex: ledIndex,
                protocolVersion: .v2,
                preset: preset,
                rawModeCode: rawMode,
                rawBytes: Array(report.prefix(16))
            )

        case .v1:
            // struct lamp: [3]=pattern, [4]=number, [5]=type, [6]=event, [7]=lamp_cmd_len,
            //              [8]=col_r, [9]=col_g, [10]=col_b, [11]=interval_time
            let typeByte = report[5]
            let rawMode = typeByte & 0x3F
            let speedBits = typeByte & 0xC0
            let eventByte = report[6]
            let rgb = RGBColor(r: report[8], g: report[9], b: report[10])
            let interval = report[11]

            let mode = decodeV1Mode(rawMode: rawMode, rgb: rgb)
            let speed = LightingSpeed(rawValue: speedBits) ?? .medium
            let trigger = decodeV1Trigger(eventByte)
            let preset = LightingPreset(
                mode: mode,
                color: mode == .off ? .skyCyan : rgb,
                brightness: mode == .off ? 0.85 : 1.0,
                speed: speed,
                trigger: trigger,
                interval: interval
            )
            return HardwareLEDState(
                ledIndex: ledIndex,
                protocolVersion: .v1,
                preset: preset,
                rawModeCode: rawMode,
                rawBytes: Array(report.prefix(16))
            )
        }
    }

    // MARK: - Write LED (`pattern = 1`)

    public static func buildWriteLEDRequest(
        protocolVersion: SayoLightingProtocolVersion,
        ledIndex: UInt8,
        preset: LightingPreset
    ) -> [UInt8] {
        let rgb = preset.effectiveRGB

        switch protocolVersion {
        case .v2:
            let (modeCode, colorMode): (UInt8, UInt8) = {
                switch preset.mode {
                case .off:             return (0, 0)
                case .staticColor:     return (0, 0)
                case .breathing:       return (2, 0)
                case .rainbowGradient: return (4, 16) // Gradient + palette cycle
                case .colorCycle:      return (6, 16) // Step cycle + palette cycle
                case .flash:           return (8, 0)
                case .randomBreathing: return (2, 48) // Breathing + random color
                }
            }()

            let submode: UInt8 = preset.mode == .off ? 0 : preset.trigger.v2Submode
            let speedByte: UInt8 = preset.mode.supportsSpeed ? preset.speed.rawValue : 0
            let keepOn: UInt8 = preset.mode.supportsSpeed ? preset.interval : 0
            let keepOff: UInt8 = (preset.mode == .breathing || preset.mode == .flash || preset.mode == .randomBreathing)
                ? preset.interval
                : 0

            // payload (11 bytes): [pattern=1, number, mode, v0..v7]
            let payload: [UInt8] = [
                0x01,
                ledIndex,
                modeCode,
                colorMode,
                speedByte,
                submode,
                rgb.r,
                rgb.g,
                rgb.b,
                keepOn,
                keepOff,
            ]
            return buildFrame(cmd: cmdLightingV2, payload: payload)

        case .v1:
            let (modeCode, cmdLen): (UInt8, UInt8) = {
                switch preset.mode {
                case .off:             return (0, 5)
                case .staticColor:     return (0, 5)
                case .breathing:       return (2, 6)  // Solid color breathing (dual pause)
                case .rainbowGradient: return (26, 6) // 12-color adjacent gradient
                case .colorCycle:      return (34, 6) // 12-color adjacent step cycle
                case .flash:           return (48, 6) // Solid color flash
                case .randomBreathing: return (20, 6) // Random color breathing
                }
            }()

            let speedBits: UInt8 = preset.mode.supportsSpeed ? preset.speed.rawValue : 0
            let typeByte = (modeCode & 0x3F) | (speedBits & 0xC0)
            let eventByte: UInt8 = preset.mode == .off ? 0 : preset.trigger.v1EventBits
            let intervalByte: UInt8 = preset.mode.supportsSpeed ? preset.interval : 0

            // payload (9 bytes): [pattern=1, number, type, event, cmd_len, r, g, b, interval]
            let payload: [UInt8] = [
                0x01,
                ledIndex,
                typeByte,
                eventByte,
                cmdLen,
                rgb.r,
                rgb.g,
                rgb.b,
                intervalByte,
            ]
            return buildFrame(cmd: cmdLightingV1, payload: payload)
        }
    }

    // MARK: - Decode Helpers

    private static func decodeV2Mode(rawMode: UInt8, colorMode: UInt8, rgb: RGBColor) -> LightingMode {
        switch rawMode {
        case 0:
            if colorMode == 0 && rgb == .off { return .off }
            return .staticColor
        case 2, 3:
            return colorMode == 0 ? .breathing : .randomBreathing
        case 4:
            return .rainbowGradient
        case 6, 7:
            return .colorCycle
        case 8, 9:
            return .flash
        default:
            return .rainbowGradient
        }
    }

    private static func decodeV2Trigger(_ submode: UInt8) -> LightingTrigger {
        switch submode {
        case 1: .pressOnReleaseOff
        case 2: .pressOffReleaseOn
        case 3: .pressFadeOut
        case 4: .pressFadeIn
        default: .alwaysOn
        }
    }

    private static func decodeV1Mode(rawMode: UInt8, rgb: RGBColor) -> LightingMode {
        switch rawMode {
        case 0:
            return rgb == .off ? .off : .staticColor
        case 2, 3, 5:
            return .breathing
        case 20, 21, 22, 8, 9, 11, 12, 14, 15:
            return .randomBreathing
        case 26, 27, 29:
            return .rainbowGradient
        case 34, 35, 37:
            return .colorCycle
        case 48, 49, 50, 52:
            return .flash
        default:
            return .rainbowGradient
        }
    }

    private static func decodeV1Trigger(_ event: UInt8) -> LightingTrigger {
        let fade = (event & 0x80) != 0
        switch event & 0x7F {
        case 1: return fade ? .pressFadeIn : .pressOnReleaseOff
        case 2: return fade ? .pressFadeOut : .pressOffReleaseOn
        default: return .alwaysOn
        }
    }
}
