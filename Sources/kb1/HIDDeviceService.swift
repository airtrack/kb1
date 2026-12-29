import Foundation
import IOKit
import IOKit.hid
import KB1Core

enum HIDConnectionState: Equatable {
    case paused
    case disconnected
    case permissionDenied
    case exclusiveConflict
    case connected(serial: String?, firmwareVersion: Int?)
    case error(String)

    var statusText: String {
        switch self {
        case .paused:
            return "已暂停接管（键盘使用默认行为）"
        case .disconnected:
            return "未检测到 FiiO KB1"
        case .permissionDenied:
            return "缺少「输入监控」权限"
        case .exclusiveConflict:
            return "设备正被其他程序独占"
        case .connected(let serial, let version):
            var parts = ["已连接并接管"]
            if let version {
                parts.append("固件 v\(version)")
            }
            if let serial, !serial.isEmpty {
                parts.append("SN \(serial.suffix(6))")
            }
            return parts.joined(separator: " · ")
        case .error(let msg):
            return "连接异常：\(msg)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

struct HardwareLightingSnapshot: Equatable {
    let protocolVersion: SayoLightingProtocolVersion
    let leds: [HardwareLEDState]
    let deviceInfo: SayoDeviceInfo?
    /// True when the firmware explicitly returned an end-of-list status after the last LED.
    let reachedDefinitiveEnd: Bool
}

struct LightingWriteResult: Equatable {
    let protocolVersion: SayoLightingProtocolVersion
    let totalCount: Int
    let succeededCount: Int
    let failedIndices: [Int]
    let lastTransportError: IOReturn?

    var allSucceeded: Bool {
        totalCount > 0 && failedIndices.isEmpty
    }

    var needsReconnect: Bool {
        guard let err = lastTransportError else { return false }
        return err == kIOReturnNotOpen
            || err == kIOReturnNotAttached
            || err == kIOReturnNoDevice
            || err == kIOReturnAborted
            || err == kIOReturnOffline
    }
}

/// Manages exclusive (`kIOHIDOptionsTypeSeizeDevice`) IOKit HID access to FiiO KB1 Interface 1 (`0x8089:0x0004`, `0xFF00`).
/// Handles both live Consumer Control key/knob reports (`Report ID 0x04`) and serialized bidirectional SayoDevice
/// configuration/lighting transactions (`Report ID 0x02`).
@MainActor
final class HIDDeviceService {
    static let vendorID: Int = 0x8089
    static let productID: Int = 0x0004
    static let vendorUsagePage: Int = 0xFF00
    private static let reportBufferLength = 64
    private static let fallbackLEDCount = 4 // FiiO KB1 has 3 key LEDs + 1 knob LED
    private static let maxProbeLEDs: UInt8 = 32
    private static let interPacketDelayMs = 8

    var onStateChange: ((HIDConnectionState) -> Void)?
    var onInputEvent: ((KB1InputEvent) -> Void)?

    private var manager: IOHIDManager?
    private var attachedDevices: [UnsafeMutableRawPointer: UnsafeMutablePointer<UInt8>] = [:]
    private var primaryDevice: IOHIDDevice?
    private var parser = HIDReportParser()

    // Operation-level exclusive bus lock for multi-packet Report ID 0x02 sequences
    private var busBusy = false
    private var busWaitQueue: [CheckedContinuation<Void, Never>] = []

    // Active single-packet response waiter
    private enum PacketOutcome {
        case success([UInt8])
        case firmwareError(UInt8)
        case timeout
        case transportError(IOReturn)
    }

    private var pendingExpectedLEDIndex: UInt8?
    private var pendingResponse: CheckedContinuation<PacketOutcome, Never>?
    private var pendingTimeoutTask: Task<Void, Never>?

    private(set) var detectedLightingProtocol: SayoLightingProtocolVersion?
    private(set) var detectedLEDCount: Int = 0

    private(set) var state: HIDConnectionState = .disconnected {
        didSet {
            if state != oldValue {
                onStateChange?(state)
            }
        }
    }

    func start() {
        stop(updateState: false)
        // Explicitly transition out of any stale `.connected` state so matching always triggers a fresh setup cycle.
        state = .disconnected

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDVendorIDKey: Self.vendorID,
            kIOHIDProductIDKey: Self.productID,
            kIOHIDPrimaryUsagePageKey: Self.vendorUsagePage,
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, hidDeviceMatchingCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, hidDeviceRemovalCallback, context)
        // Schedule on `.commonModes` (not `.defaultMode`) so input/response reports keep arriving
        // while menus are open or SwiftUI sliders are actively being dragged.
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        self.manager = mgr
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))

        if openResult == kIOReturnNotPermitted {
            state = .permissionDenied
            return
        }
        if openResult == kIOReturnExclusiveAccess {
            state = .exclusiveConflict
            return
        }
        if openResult != kIOReturnSuccess {
            state = .error(String(format: "0x%08x", openResult))
            return
        }

        if attachedDevices.isEmpty {
            state = .disconnected
        }
    }

    func pause() {
        stop(updateState: true)
    }

    func stop(updateState: Bool = true) {
        cancelPendingResponse(outcome: .transportError(kIOReturnAborted))

        for (rawDev, buffer) in attachedDevices {
            let device = Unmanaged<IOHIDDevice>.fromOpaque(rawDev).takeUnretainedValue()
            IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.reportBufferLength, nil, nil)
            buffer.deallocate()
        }
        attachedDevices.removeAll()
        primaryDevice = nil
        detectedLightingProtocol = nil
        detectedLEDCount = 0
        parser.reset()

        if let mgr = manager {
            IOHIDManagerRegisterDeviceMatchingCallback(mgr, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(mgr, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }

        if updateState {
            state = .paused
        }
    }

    // MARK: - Bidirectional SayoDevice Report ID 0x02 Protocol (Atomic Per-Operation)

    /// Probes the connected FiiO KB1 for its SayoDevice lighting protocol (`v2 0x10` or `v1 0x07`) and reads all LEDs.
    func readHardwareLighting() async -> HardwareLightingSnapshot? {
        await withExclusiveBus {
            await self.probeHardwareLightingLocked()
        }
    }

    /// Atomically writes a lighting preset live to all target LEDs in RAM (does not touch Flash).
    func applyLighting(_ preset: LightingPreset, ledIndices: [Int]? = nil) async -> LightingWriteResult {
        await withExclusiveBus {
            guard self.primaryDevice != nil else {
                return LightingWriteResult(
                    protocolVersion: self.detectedLightingProtocol ?? .v2,
                    totalCount: 0,
                    succeededCount: 0,
                    failedIndices: [],
                    lastTransportError: kIOReturnNotAttached
                )
            }

            if self.detectedLightingProtocol == nil || self.detectedLEDCount == 0 {
                _ = await self.probeHardwareLightingLocked()
            }

            let proto = self.detectedLightingProtocol ?? .v2
            let count = max(1, self.detectedLEDCount > 0 ? self.detectedLEDCount : Self.fallbackLEDCount)
            let targets = ledIndices ?? Array(0..<count)

            var succeeded = 0
            var failed: [Int] = []
            var lastError: IOReturn?

            for index in targets {
                guard index >= 0, index <= 255 else { continue }
                let ledIdx = UInt8(index)
                let packet = SayoProtocol.buildWriteLEDRequest(
                    protocolVersion: proto,
                    ledIndex: ledIdx,
                    preset: preset
                )

                let outcome = await self.sendWithRetryLocked(
                    packet,
                    expectedLEDIndex: ledIdx,
                    timeoutMs: 350,
                    maxAttempts: 3
                )

                switch outcome {
                case .success:
                    succeeded += 1
                case .firmwareError:
                    failed.append(index)
                case .timeout:
                    failed.append(index)
                case .transportError(let err):
                    lastError = err
                    failed.append(index)
                    // Abort remaining LEDs immediately on fatal disconnect/unopened transport error.
                    if err == kIOReturnNotOpen || err == kIOReturnNotAttached || err == kIOReturnNoDevice {
                        let remaining = targets.drop(while: { $0 <= index })
                        failed.append(contentsOf: remaining)
                        return LightingWriteResult(
                            protocolVersion: proto,
                            totalCount: targets.count,
                            succeededCount: succeeded,
                            failedIndices: failed,
                            lastTransportError: lastError
                        )
                    }
                }
            }

            return LightingWriteResult(
                protocolVersion: proto,
                totalCount: targets.count,
                succeededCount: succeeded,
                failedIndices: failed,
                lastTransportError: lastError
            )
        }
    }

    /// Commits current volatile RAM lighting/settings to onboard Flash (`cmd = 0x04`).
    func saveToFlash() async -> Bool {
        await withExclusiveBus {
            guard self.primaryDevice != nil else { return false }
            let packet = SayoProtocol.buildSaveToFlashRequest()
            let outcome = await self.sendWithRetryLocked(
                packet,
                expectedLEDIndex: nil,
                timeoutMs: 1500,
                maxAttempts: 2
            )
            if case .success = outcome {
                return true
            }
            return false
        }
    }

    // MARK: - Locked Protocol Primitives

    private func probeHardwareLightingLocked() async -> HardwareLightingSnapshot? {
        guard primaryDevice != nil else { return nil }

        var deviceInfo: SayoDeviceInfo?
        let infoOutcome = await sendWithRetryLocked(
            SayoProtocol.buildInfoRequest(),
            expectedLEDIndex: nil,
            timeoutMs: 400,
            maxAttempts: 2
        )
        if case .success(let infoResp) = infoOutcome {
            deviceInfo = SayoProtocol.parseInfoResponse(infoResp)
        }

        // Prefer v2 (0x10) unless deviceInfo explicitly lists only v1 (0x07).
        var order: [SayoLightingProtocolVersion] = [.v2, .v1]
        if let supported = deviceInfo?.supportedCommands, !supported.isEmpty {
            if supported.contains(SayoProtocol.cmdLightingV1) && !supported.contains(SayoProtocol.cmdLightingV2) {
                order = [.v1, .v2]
            }
        }

        for proto in order {
            var leds: [HardwareLEDState] = []
            var reachedEnd = false

            for idx: UInt8 in 0..<Self.maxProbeLEDs {
                let req = SayoProtocol.buildReadLEDRequest(protocolVersion: proto, ledIndex: idx)
                let outcome = await sendWithRetryLocked(
                    req,
                    expectedLEDIndex: idx,
                    timeoutMs: 350,
                    maxAttempts: 3
                )

                switch outcome {
                case .success(let resp):
                    if let parsed = SayoProtocol.parseReadLEDResponse(resp, protocolVersion: proto) {
                        leds.append(parsed)
                    } else {
                        reachedEnd = true
                    }
                case .firmwareError:
                    reachedEnd = true
                case .timeout, .transportError:
                    // Transient failure: stop scanning without claiming we reached the true end.
                    reachedEnd = false
                }

                if reachedEnd || leds.count <= Int(idx) {
                    break
                }
            }

            if !leds.isEmpty {
                detectedLightingProtocol = proto
                if reachedEnd {
                    detectedLEDCount = leds.count
                } else {
                    // Never shrink a previously discovered full LED count due to a partial timeout.
                    detectedLEDCount = max(detectedLEDCount, leds.count)
                }
                return HardwareLightingSnapshot(
                    protocolVersion: proto,
                    leds: leds,
                    deviceInfo: deviceInfo,
                    reachedDefinitiveEnd: reachedEnd
                )
            }
        }

        return nil
    }

    private func sendWithRetryLocked(
        _ packet: [UInt8],
        expectedLEDIndex: UInt8?,
        timeoutMs: Int,
        maxAttempts: Int
    ) async -> PacketOutcome {
        var lastOutcome: PacketOutcome = .timeout
        for attempt in 1...max(1, maxAttempts) {
            let outcome = await sendSinglePacketLocked(
                packet,
                expectedLEDIndex: expectedLEDIndex,
                timeoutMs: timeoutMs
            )
            lastOutcome = outcome

            // Gentle pacing after every packet so the MCU finishes handling the frame.
            try? await Task.sleep(for: .milliseconds(Self.interPacketDelayMs))

            switch outcome {
            case .success, .firmwareError:
                return outcome
            case .transportError(let err):
                if err == kIOReturnNotOpen || err == kIOReturnNotAttached || err == kIOReturnNoDevice {
                    return outcome
                }
            case .timeout:
                break
            }

            if attempt < maxAttempts {
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        return lastOutcome
    }

    private func withExclusiveBus<T>(_ body: () async -> T) async -> T {
        if busBusy {
            await withCheckedContinuation { cont in
                busWaitQueue.append(cont)
            }
        }
        busBusy = true
        defer {
            if !busWaitQueue.isEmpty {
                let next = busWaitQueue.removeFirst()
                next.resume()
            } else {
                busBusy = false
            }
        }
        return await body()
    }

    private func sendSinglePacketLocked(
        _ packet: [UInt8],
        expectedLEDIndex: UInt8?,
        timeoutMs: Int
    ) async -> PacketOutcome {
        guard let device = primaryDevice, packet.count == SayoProtocol.packetSize else {
            return .transportError(kIOReturnNotAttached)
        }

        return await withCheckedContinuation { continuation in
            pendingExpectedLEDIndex = expectedLEDIndex
            pendingResponse = continuation
            pendingTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(timeoutMs))
                self?.resolvePendingResponse(with: .timeout)
            }

            var status = packet.withUnsafeBufferPointer { ptr -> IOReturn in
                guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
                return IOHIDDeviceSetReport(
                    device,
                    kIOHIDReportTypeOutput,
                    CFIndex(SayoProtocol.reportID),
                    base,
                    packet.count
                )
            }

            // On hot-plug or wake, IOHIDDevice can occasionally still be un-opened; open/seize and retry once.
            if status == kIOReturnNotOpen {
                let reopen = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
                if reopen == kIOReturnSuccess {
                    status = packet.withUnsafeBufferPointer { ptr -> IOReturn in
                        guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
                        return IOHIDDeviceSetReport(
                            device,
                            kIOHIDReportTypeOutput,
                            CFIndex(SayoProtocol.reportID),
                            base,
                            packet.count
                        )
                    }
                }
            }

            if status != kIOReturnSuccess {
                resolvePendingResponse(with: .transportError(status))
            }
        }
    }

    private func resolvePendingResponse(with outcome: PacketOutcome) {
        pendingTimeoutTask?.cancel()
        pendingTimeoutTask = nil
        pendingExpectedLEDIndex = nil
        if let cont = pendingResponse {
            pendingResponse = nil
            cont.resume(returning: outcome)
        }
    }

    private func cancelPendingResponse(outcome: PacketOutcome) {
        resolvePendingResponse(with: outcome)
    }

    // MARK: - IOKit Callback Handlers

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        if attachedDevices[key] != nil {
            return
        }

        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.reportBufferLength)
        buffer.initialize(repeating: 0, count: Self.reportBufferLength)
        attachedDevices[key] = buffer
        primaryDevice = device

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceRegisterInputReportCallback(
            device,
            buffer,
            Self.reportBufferLength,
            hidInputReportCallback,
            context
        )

        let serial = IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String
        let version = (IOHIDDeviceGetProperty(device, kIOHIDVersionNumberKey as CFString) as? NSNumber)?.intValue
        state = .connected(serial: serial, firmwareVersion: version)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        if let buffer = attachedDevices.removeValue(forKey: key) {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.reportBufferLength, nil, nil)
            buffer.deallocate()
        }
        cancelPendingResponse(outcome: .transportError(kIOReturnNotAttached))
        parser.reset()

        if attachedDevices.isEmpty {
            primaryDevice = nil
            detectedLightingProtocol = nil
            detectedLEDCount = 0
            if manager != nil {
                state = .disconnected
            }
        }
    }

    fileprivate func handleInputReport(bytes: [UInt8]) {
        guard let reportID = bytes.first else { return }

        if reportID == SayoProtocol.reportID {
            guard pendingResponse != nil else { return }
            switch SayoProtocol.classifyResponse(bytes, expectedLEDIndex: pendingExpectedLEDIndex) {
            case .success:
                resolvePendingResponse(with: .success(bytes))
            case .firmwareError(let code):
                resolvePendingResponse(with: .firmwareError(code))
            case .staleMismatch:
                // Ignore stale late echo from an earlier timed-out packet; keep waiting for the real reply.
                break
            }
            return
        }

        let events = parser.parse(report: bytes)
        for event in events {
            onInputEvent?(event)
        }
    }
}

private func hidDeviceMatchingCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let service = Unmanaged<HIDDeviceService>.fromOpaque(context).takeUnretainedValue()
    nonisolated(unsafe) let matchedDevice = device
    MainActor.assumeIsolated {
        service.handleDeviceMatched(matchedDevice)
    }
}

private func hidDeviceRemovalCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let service = Unmanaged<HIDDeviceService>.fromOpaque(context).takeUnretainedValue()
    nonisolated(unsafe) let removedDevice = device
    MainActor.assumeIsolated {
        service.handleDeviceRemoved(removedDevice)
    }
}

private func hidInputReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    guard result == kIOReturnSuccess, let context, reportLength > 0 else { return }
    let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
    let service = Unmanaged<HIDDeviceService>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated {
        service.handleInputReport(bytes: bytes)
    }
}
