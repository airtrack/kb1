import AppKit
import Foundation
import KB1Core
import Observation

struct EventLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let controlLabel: String
    let appName: String
    let actionSummary: String
    let previewOnly: Bool
}

@MainActor
@Observable
final class AppController {
    var config: KB1Config
    var connectionState: HIDConnectionState = .disconnected
    var hasInputMonitoring: Bool = false
    var hasAccessibility: Bool = false

    var frontmostApp: ActiveAppInfo
    var lastExternalApp: ActiveAppInfo?

    var activeControls: Set<KB1Control> = []
    var recentEvents: [EventLogEntry] = []
    var isRecordingShortcut: Bool = false
    var isConfigWindowVisible: Bool = false
    var lastSaveError: String?

    // Lighting hardware state & UI feedback
    var hardwareLightingProtocol: SayoLightingProtocolVersion?
    var hardwareLEDCount: Int = 0
    var hardwareLEDs: [HardwareLEDState] = []
    var isLightingBusy: Bool = false
    var lightingStatusMessage: String?
    var liveLightingSync: Bool = true
    var currentPreviewLighting: LightingPreset
    var lastLitLightingMode: LightingMode = .staticColor

    @ObservationIgnored
    var onStatusChanged: (() -> Void)?

    @ObservationIgnored
    private let hidService = HIDDeviceService()

    @ObservationIgnored
    private let appMonitor = ActiveAppMonitor()

    @ObservationIgnored
    private var knobFlashTasks: [KB1Control: Task<Void, Never>] = [:]

    // Single-flight coalescing lighting pipeline (eliminates concurrent LED write interleaving)
    private struct PendingLightingRequest {
        let preset: LightingPreset
        let debounceMs: Int
        let announceStatus: Bool
        let force: Bool
    }

    @ObservationIgnored
    private var pendingLightingRequest: PendingLightingRequest?

    @ObservationIgnored
    private var lightingWorkerTask: Task<Void, Never>?

    @ObservationIgnored
    private var connectSetupTask: Task<Void, Never>?

    @ObservationIgnored
    private var wakeReconnectTask: Task<Void, Never>?

    @ObservationIgnored
    private var lastPushedLighting: LightingPreset?

    @ObservationIgnored
    private var lastAutoReconnectAt: Date = .distantPast

    @ObservationIgnored
    private var permissionPollTimer: Timer?

    @ObservationIgnored
    private var sleepObserver: NSObjectProtocol?

    @ObservationIgnored
    private var wakeObserver: NSObjectProtocol?

    init() {
        let loaded = KB1ConfigStore.load()
        self.config = loaded
        self.currentPreviewLighting = loaded.globalLighting
        self.frontmostApp = appMonitor.current
        self.lastExternalApp = appMonitor.lastExternal

        if !FileManager.default.fileExists(atPath: KB1ConfigStore.defaultConfigURL().path) {
            try? KB1ConfigStore.save(loaded)
        }

        wireServices()
        observeSystemSleepWake()
        refreshPermissions()

        if config.interceptionEnabled {
            hidService.start()
        } else {
            hidService.pause()
        }
    }

    private func wireServices() {
        hidService.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.connectionState = newState
            self.onStatusChanged?()

            if newState.isConnected {
                self.lastPushedLighting = nil
                self.connectSetupTask?.cancel()
                self.connectSetupTask = Task { @MainActor [weak self] in
                    await self?.onDeviceConnectedLightingSetup()
                }
            } else {
                self.connectSetupTask?.cancel()
                self.connectSetupTask = nil
                self.hardwareLightingProtocol = nil
                self.hardwareLEDCount = 0
                self.hardwareLEDs = []
                self.lastPushedLighting = nil
            }
        }

        hidService.onInputEvent = { [weak self] event in
            self?.handleHIDEvent(event)
        }

        appMonitor.onChange = { [weak self] info in
            guard let self else { return }
            self.frontmostApp = info
            self.lastExternalApp = self.appMonitor.lastExternal
            self.onStatusChanged?()
            self.syncLightingForActiveAppIfNeeded()
        }
    }

    private func observeSystemSleepWake() {
        let nc = NSWorkspace.shared.notificationCenter

        sleepObserver = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeReconnectTask?.cancel()
                self.connectSetupTask?.cancel()
                // Release IOKit HID handle cleanly before sleep so wake never inherits a stale pipe.
                self.hidService.stop(updateState: false)
            }
        }

        wakeObserver = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeReconnectTask?.cancel()
                self.wakeReconnectTask = Task { @MainActor [weak self] in
                    // Give USB hubs and FiiO KB1 time to re-enumerate cleanly after wake.
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled, let self else { return }
                    if self.config.interceptionEnabled {
                        self.hidService.start()
                    }
                }
            }
        }
    }

    private func onDeviceConnectedLightingSetup() async {
        // Give the USB HID output pipe time to settle after initial seize / hot-plug.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, connectionState.isConnected else { return }

        await readLightingFromHardware(adoptIntoConfigIfUnconfigured: !config.autoSyncLighting)
        guard !Task.isCancelled, connectionState.isConnected else { return }

        // If the user hasn't already queued an explicit lighting change, apply the resolved lighting now
        // (including when the kb1 config window happens to be open).
        if pendingLightingRequest == nil,
           let target = config.resolveLighting(frontmostBundleID: effectiveTargetApp.bundleIdentifier),
           target != lastPushedLighting {
            currentPreviewLighting = target
            enqueueLightingPush(target, debounceMs: 0, announceStatus: true, force: false)
        }
    }

    func refreshPermissions() {
        let prevInput = hasInputMonitoring
        let prevAX = hasAccessibility
        hasInputMonitoring = PermissionService.hasInputMonitoring
        hasAccessibility = PermissionService.hasAccessibility

        if (!prevInput && hasInputMonitoring) && config.interceptionEnabled && !connectionState.isConnected {
            hidService.start()
        }
        if prevInput != hasInputMonitoring || prevAX != hasAccessibility {
            onStatusChanged?()
        }
    }

    func startPermissionPollingIfNeeded() {
        stopPermissionPolling()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions()
            }
        }
    }

    func stopPermissionPolling() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
    }

    func reconnectDevice() {
        refreshPermissions()
        lastPushedLighting = nil
        if config.interceptionEnabled {
            hidService.start()
        } else {
            hidService.pause()
        }
        onStatusChanged?()
    }

    func setInterceptionEnabled(_ enabled: Bool) {
        guard config.interceptionEnabled != enabled else { return }
        config.interceptionEnabled = enabled
        persistConfig()
        if enabled {
            hidService.start()
        } else {
            hidService.pause()
        }
        onStatusChanged?()
    }

    func toggleInterception() {
        setInterceptionEnabled(!config.interceptionEnabled)
    }

    func setPreviewOnlyInConfigWindow(_ enabled: Bool) {
        config.previewOnlyInConfigWindow = enabled
        persistConfig()
    }

    var activeProfileDisplayName: String {
        let targetBundle = effectiveTargetApp.bundleIdentifier
        if let matched = config.matchingAppProfile(for: targetBundle) {
            return matched.name
        }
        return config.defaultProfile.name
    }

    var effectiveTargetApp: ActiveAppInfo {
        if frontmostApp.bundleIdentifier == Bundle.main.bundleIdentifier, let last = lastExternalApp {
            return last
        }
        return frontmostApp
    }

    // MARK: - Lighting Control (Single-Flight Coalescing Pipeline)

    func readLightingFromHardware(adoptIntoConfigIfUnconfigured: Bool = false) async {
        guard connectionState.isConnected else {
            lightingStatusMessage = "未连接 FiiO KB1，无法读取灯光"
            return
        }
        isLightingBusy = true
        defer { isLightingBusy = false }

        if let snapshot = await hidService.readHardwareLighting() {
            hardwareLightingProtocol = snapshot.protocolVersion
            hardwareLEDCount = hidService.detectedLEDCount
            hardwareLEDs = snapshot.leds
            if let first = snapshot.leds.first {
                currentPreviewLighting = first.preset
                if adoptIntoConfigIfUnconfigured {
                    config.globalLighting = first.preset
                    persistConfig()
                }
            }
            let suffix = snapshot.reachedDefinitiveEnd ? "" : "（部分超时）"
            lightingStatusMessage = "已读取 \(snapshot.leds.count) 颗灯珠 · \(snapshot.protocolVersion.displayName)\(suffix)"
        } else {
            lightingStatusMessage = "未能读出灯光状态（请确认已授予「输入监控」权限或点「重连」）"
        }
    }

    func updateGlobalLighting(_ preset: LightingPreset, applyImmediately: Bool = true) {
        var normalized = preset
        if normalized.mode != .off {
            lastLitLightingMode = normalized.mode
            if normalized.color == .off {
                normalized.color = .skyCyan
            }
            if normalized.brightness < 0.10 {
                normalized.brightness = 0.75
            }
        }
        config.globalLighting = normalized
        config.autoSyncLighting = true
        currentPreviewLighting = normalized
        persistConfig()
        onStatusChanged?()

        if applyImmediately && liveLightingSync {
            // Immediate push for discrete mode changes like Off; gentle debounce for sliders/colors.
            let debounce = normalized.mode == .off ? 0 : 60
            enqueueLightingPush(normalized, debounceMs: debounce, announceStatus: true, force: true)
        }
    }

    func setLightingPower(_ on: Bool) {
        var next = config.globalLighting
        if on {
            next.mode = lastLitLightingMode == .off ? .staticColor : lastLitLightingMode
            if next.color == .off { next.color = .skyCyan }
            if next.brightness < 0.15 { next.brightness = 0.75 }
        } else {
            if next.mode != .off {
                lastLitLightingMode = next.mode
            }
            next.mode = .off
        }
        updateGlobalLighting(next)
    }

    func setAutoSyncLighting(_ enabled: Bool) {
        config.autoSyncLighting = enabled
        persistConfig()
        if enabled {
            if let target = config.resolveLighting(frontmostBundleID: effectiveTargetApp.bundleIdentifier) {
                currentPreviewLighting = target
                enqueueLightingPush(target, debounceMs: 0, announceStatus: true, force: true)
            }
        }
    }

    func applyCurrentGlobalLightingNow() {
        let preset = config.globalLighting
        currentPreviewLighting = preset
        enqueueLightingPush(preset, debounceMs: 0, announceStatus: true, force: true)
    }

    func applyQuickLighting(_ preset: LightingPreset) {
        var next = preset
        if next.mode == .off {
            // Preserve the user's preferred color & brightness so turning lights back on isn't stuck dark.
            let prev = config.globalLighting
            if prev.color != .off {
                next.color = prev.color
            }
            next.brightness = max(0.35, prev.brightness)
            next.speed = prev.speed
            next.trigger = prev.trigger
            next.interval = prev.interval
        }
        config.globalLighting = next
        config.autoSyncLighting = true
        currentPreviewLighting = next
        persistConfig()
        onStatusChanged?()
        enqueueLightingPush(next, debounceMs: 0, announceStatus: true, force: true)
    }

    func saveLightingToHardwareFlash() {
        let preset = config.globalLighting
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.connectionState.isConnected else {
                self.lightingStatusMessage = "未连接 FiiO KB1"
                return
            }
            self.isLightingBusy = true
            defer { self.isLightingBusy = false }

            let result = await self.hidService.applyLighting(preset)
            if !result.allSucceeded {
                self.lightingStatusMessage = "灯光写入未完整完成（\(result.succeededCount)/\(result.totalCount)），未执行板载保存"
                return
            }
            self.lastPushedLighting = preset
            let saved = await self.hidService.saveToFlash()
            self.lightingStatusMessage = saved
                ? "已写入键盘板载记忆（\(result.totalCount) 颗灯珠，断电重插仍保留）"
                : "实时灯光已生效，但板载保存未收到确认"
        }
    }

    func updateAppLightingOverride(_ preset: LightingPreset?, profileID: UUID) {
        guard let idx = config.appProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        config.appProfiles[idx].lightingOverride = preset
        persistConfig()
        onStatusChanged?()

        if let preset {
            currentPreviewLighting = preset
            if liveLightingSync {
                let debounce = preset.mode == .off ? 0 : 60
                enqueueLightingPush(preset, debounceMs: debounce, announceStatus: true, force: true)
            }
        } else {
            currentPreviewLighting = config.globalLighting
            if liveLightingSync && config.autoSyncLighting {
                enqueueLightingPush(config.globalLighting, debounceMs: 60, announceStatus: true, force: true)
            }
        }
    }

    private func syncLightingForActiveAppIfNeeded() {
        guard connectionState.isConnected else { return }
        if frontmostApp.bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }
        guard let targetLighting = config.resolveLighting(frontmostBundleID: frontmostApp.bundleIdentifier) else {
            return
        }
        guard targetLighting != lastPushedLighting else { return }
        currentPreviewLighting = targetLighting
        enqueueLightingPush(targetLighting, debounceMs: 40, announceStatus: true, force: false)
    }

    private func enqueueLightingPush(
        _ preset: LightingPreset,
        debounceMs: Int,
        announceStatus: Bool,
        force: Bool
    ) {
        pendingLightingRequest = PendingLightingRequest(
            preset: preset,
            debounceMs: debounceMs,
            announceStatus: announceStatus,
            force: force
        )

        if lightingWorkerTask == nil {
            lightingWorkerTask = Task { @MainActor [weak self] in
                await self?.runLightingWorkerLoop()
            }
        }
    }

    private func runLightingWorkerLoop() async {
        defer { lightingWorkerTask = nil }

        while let initial = pendingLightingRequest {
            if initial.debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(initial.debounceMs))
            }
            guard !Task.isCancelled else { return }

            // Re-read the latest coalesced request after debounce sleep.
            guard let request = pendingLightingRequest else { break }
            pendingLightingRequest = nil

            if !request.force && request.preset == lastPushedLighting {
                continue
            }

            await executeLightingWrite(request)
        }
    }

    private func executeLightingWrite(_ request: PendingLightingRequest) async {
        guard connectionState.isConnected else {
            if request.announceStatus {
                lightingStatusMessage = "未连接 FiiO KB1（配置已保存，连接后自动同步）"
            }
            return
        }

        let result = await hidService.applyLighting(request.preset)

        // Sync discovered hardware metadata into UI state.
        if let proto = hidService.detectedLightingProtocol {
            hardwareLightingProtocol = proto
            hardwareLEDCount = hidService.detectedLEDCount
        }

        if result.allSucceeded {
            lastPushedLighting = request.preset
            if request.announceStatus {
                lightingStatusMessage = "已实时应用：\(request.preset.summary)（\(result.succeededCount)/\(result.totalCount) 颗灯珠）"
            }
            return
        }

        // Never mark a partial/failed write as applied.
        lastPushedLighting = nil

        if result.needsReconnect && Date().timeIntervalSince(lastAutoReconnectAt) > 3.0 {
            lastAutoReconnectAt = Date()
            if request.announceStatus {
                lightingStatusMessage = "USB 通道异常，正在自动重连 FiiO KB1…"
            }
            // Re-queue so the reconnect setup or next worker tick applies this exact lighting.
            pendingLightingRequest = PendingLightingRequest(
                preset: request.preset,
                debounceMs: 350,
                announceStatus: request.announceStatus,
                force: true
            )
            hidService.start()
            return
        }

        if request.announceStatus {
            let failedDesc = result.failedIndices.map { "#\($0 + 1)" }.joined(separator: ", ")
            if result.succeededCount > 0 {
                lightingStatusMessage = "部分灯珠未响应（成功 \(result.succeededCount)/\(result.totalCount)，失败：\(failedDesc)），请重试或重连"
            } else if let err = result.lastTransportError {
                lightingStatusMessage = String(format: "灯光下发失败（IOReturn 0x%08x），请点击「重连」", err)
            } else {
                lightingStatusMessage = "灯光下发未收到键盘响应（0/\(result.totalCount)），请点击「重连」"
            }
        }
    }

    // MARK: - Profile Editing

    func updateDefaultAction(_ action: KB1Action, for control: KB1Control) {
        config.defaultProfile.setAction(action, for: control)
        persistConfig()
    }

    func resetDefaultProfile() {
        config.defaultProfile = .makeDefault()
        persistConfig()
    }

    @discardableResult
    func addAppProfile(name: String, bundleIdentifier: String) -> AppProfile {
        if let existing = config.appProfiles.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return existing
        }
        let profile = AppProfile.makeAppProfile(name: name, bundleIdentifier: bundleIdentifier)
        config.appProfiles.append(profile)
        persistConfig()
        onStatusChanged?()
        return profile
    }

    func removeAppProfile(id: UUID) {
        config.appProfiles.removeAll { $0.id == id }
        persistConfig()
        onStatusChanged?()
    }

    func setAppProfileEnabled(id: UUID, enabled: Bool) {
        guard let idx = config.appProfiles.firstIndex(where: { $0.id == id }) else { return }
        config.appProfiles[idx].isEnabled = enabled
        persistConfig()
        onStatusChanged?()
    }

    func updateAppAction(_ action: KB1Action, for control: KB1Control, profileID: UUID) {
        guard let idx = config.appProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        config.appProfiles[idx].setAction(action, for: control)
        persistConfig()
    }

    func persistConfig() {
        do {
            try KB1ConfigStore.save(config)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    // MARK: - HID Event Handling

    private func handleHIDEvent(_ event: KB1InputEvent) {
        switch event {
        case .pressed(let control):
            highlightControl(control, pressed: true)
            dispatchControl(control)
        case .released(let control):
            if !control.isKnobRotation {
                activeControls.remove(control)
            }
        case .unknownConsumerUsage(let usage):
            appendLog(EventLogEntry(
                timestamp: Date(),
                controlLabel: String(format: "未知码 0x%04X", usage),
                appName: frontmostApp.name,
                actionSummary: "已忽略",
                previewOnly: true
            ))
        }
    }

    private func highlightControl(_ control: KB1Control, pressed: Bool) {
        if control.isKnobRotation {
            activeControls.insert(control)
            knobFlashTasks[control]?.cancel()
            knobFlashTasks[control] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                self?.activeControls.remove(control)
            }
        } else if pressed {
            activeControls.insert(control)
        } else {
            activeControls.remove(control)
        }
    }

    private func dispatchControl(_ control: KB1Control) {
        let isSelfFrontmost = frontmostApp.bundleIdentifier == Bundle.main.bundleIdentifier
        let previewOnly = isRecordingShortcut || (isSelfFrontmost && config.previewOnlyInConfigWindow)

        let lookupBundle = isSelfFrontmost ? lastExternalApp?.bundleIdentifier : frontmostApp.bundleIdentifier
        let displayApp = isSelfFrontmost ? (lastExternalApp?.name ?? frontmostApp.name) : frontmostApp.name
        let resolved = config.resolve(control: control, frontmostBundleID: lookupBundle)

        if !previewOnly {
            ActionExecutor.execute(resolved.action)
        }

        appendLog(EventLogEntry(
            timestamp: Date(),
            controlLabel: control.displayName,
            appName: displayApp,
            actionSummary: "\(resolved.action.summary)（\(resolved.sourceProfileName)）",
            previewOnly: previewOnly
        ))
    }

    private func appendLog(_ entry: EventLogEntry) {
        recentEvents.insert(entry, at: 0)
        if recentEvents.count > 40 {
            recentEvents.removeLast(recentEvents.count - 40)
        }
    }

    func shutdown() {
        lightingWorkerTask?.cancel()
        connectSetupTask?.cancel()
        wakeReconnectTask?.cancel()
        stopPermissionPolling()
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
            self.sleepObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        hidService.stop(updateState: false)
        appMonitor.stop()
    }
}
