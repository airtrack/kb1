import Foundation

/// High-level physical event decoded from a FiiO KB1 HID report.
public enum KB1InputEvent: Equatable, Sendable {
    case pressed(KB1Control)
    case released(KB1Control)
    case unknownConsumerUsage(UInt16)
}

/// Stateful parser for FiiO KB1 Interface 1 (`UsagePage 0xFF00`) raw input reports.
///
/// Verified hardware Report Descriptor layout for FiiO KB1 (`VID 0x8089, PID 0x0004`):
/// - Report ID `0x04`: Consumer Control (Usage Page `0x0C`), 1 x 16-bit little-endian usage ID.
///   Byte 0 = `0x04`, Byte 1 = usage low byte, Byte 2 = usage high byte.
public struct HIDReportParser: Sendable {
    public static let consumerReportID: UInt8 = 0x04

    public private(set) var activeConsumerUsage: UInt16 = 0

    public init() {}

    /// Feeds one raw HID input report and returns any press/release transitions.
    public mutating func parse(report: [UInt8]) -> [KB1InputEvent] {
        guard report.count >= 3, report[0] == Self.consumerReportID else {
            return []
        }

        let usage = UInt16(report[1]) | (UInt16(report[2]) << 8)
        let previous = activeConsumerUsage

        if usage == previous {
            return []
        }

        var events: [KB1InputEvent] = []

        if previous != 0, let prevControl = KB1Control(consumerUsage: previous) {
            events.append(.released(prevControl))
        }

        activeConsumerUsage = usage

        if usage != 0 {
            if let control = KB1Control(consumerUsage: usage) {
                events.append(.pressed(control))
            } else {
                events.append(.unknownConsumerUsage(usage))
            }
        }

        return events
    }

    /// Resets held state (e.g. on device disconnect).
    public mutating func reset() {
        activeConsumerUsage = 0
    }
}
