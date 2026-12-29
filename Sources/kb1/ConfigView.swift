import AppKit
import KB1Core
import SwiftUI
import UniformTypeIdentifiers

private enum SidebarSection: Hashable {
    case lighting
    case defaultProfile
    case appProfile(UUID)
}

struct ConfigView: View {
    @Bindable var controller: AppController
    @State private var selection: SidebarSection? = .defaultProfile
    @State private var showEventLog = false
    @State private var highlightedControl: KB1Control?

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 224, ideal: 244, max: 288)
        } detail: {
            ZStack(alignment: .bottom) {
                LiquidGlassAmbientBackdrop(preset: activeDetailLighting)

                VStack(spacing: 0) {
                    if !controller.hasInputMonitoring || !controller.hasAccessibility {
                        permissionBanner
                            .padding(.horizontal, 22)
                            .padding(.top, 16)
                    }

                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            VStack(spacing: 8) {
                                if showEventLog {
                                    eventLogDrawer
                                        .transition(.move(edge: .bottom).combined(with: .opacity))
                                }
                                floatingStatusDock
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 14)
                            .padding(.top, 6)
                        }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var activeDetailLighting: LightingPreset {
        switch selection {
        case .lighting, .defaultProfile, .none:
            return controller.config.globalLighting
        case .appProfile(let id):
            if let profile = controller.config.appProfiles.first(where: { $0.id == id }),
               let override = profile.lightingOverride {
                return override
            }
            return controller.config.globalLighting
        }
    }

    // MARK: - Permission Banner (Floating Liquid Glass)

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("需要授予系统权限以接管设备与灯光")
                    .font(.subheadline.weight(.semibold))
                Text(permissionSummaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                if !controller.hasInputMonitoring {
                    Button("输入监控") {
                        PermissionService.requestInputMonitoring()
                        PermissionService.openInputMonitoringSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !controller.hasAccessibility {
                    Button("辅助功能") {
                        PermissionService.requestAccessibilityPrompt()
                        PermissionService.openAccessibilitySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button("重启生效") {
                    PermissionService.relaunchCurrentApp()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(cornerRadius: 16, tint: Color.orange.opacity(0.20))
    }

    private var permissionSummaryText: String {
        var missing: [String] = []
        if !controller.hasInputMonitoring {
            missing.append("「输入监控」（读取并独占 FiiO KB1 及灯光接口）")
        }
        if !controller.hasAccessibility {
            missing.append("「辅助功能」（发送快捷键、滚轮与系统媒体键）")
        }
        return "缺少：" + missing.joined(separator: "、")
    }

    // MARK: - Sidebar (Native macOS Liquid Glass Sidebar)

    private var sidebarContent: some View {
        List(selection: $selection) {
            Section("设备控制") {
                HStack(spacing: 10) {
                    LightingIndicatorOrb(preset: controller.config.globalLighting, size: 13)
                        .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("RGB 灯光调节")
                            .fontWeight(.medium)
                        Text(controller.config.globalLighting.summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 2)
                .tag(SidebarSection.lighting)
            }

            Section("全局按键") {
                HStack(spacing: 10) {
                    Image(systemName: "dial.medium.fill")
                        .frame(width: 20)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(controller.config.defaultProfile.name)
                            .fontWeight(.medium)
                        Text("未单独配置的应用回退此方案")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                .tag(SidebarSection.defaultProfile)
            }

            Section("按应用配置 (\(controller.config.appProfiles.count))") {
                ForEach(controller.config.appProfiles) { profile in
                    appProfileRow(profile)
                        .tag(SidebarSection.appProfile(profile.id))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Menu {
                        if let last = controller.lastExternalApp,
                           let bid = last.bundleIdentifier,
                           !controller.config.appProfiles.contains(where: { $0.bundleIdentifier == bid }) {
                            Button("添加刚使用的「\(last.name)」") {
                                let created = controller.addAppProfile(name: last.name, bundleIdentifier: bid)
                                selection = .appProfile(created.id)
                            }
                            Divider()
                        }

                        let runningApps = availableRunningApps()
                        if !runningApps.isEmpty {
                            Menu("从正在运行的应用添加") {
                                ForEach(runningApps, id: \.bundleIdentifier) { app in
                                    Button(app.name) {
                                        let created = controller.addAppProfile(
                                            name: app.name,
                                            bundleIdentifier: app.bundleIdentifier
                                        )
                                        selection = .appProfile(created.id)
                                    }
                                }
                            }
                        }

                        Button("从「应用程序」选择…") {
                            pickApplicationFromFinder()
                        }
                    } label: {
                        Label("添加应用", systemImage: "plus")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    }
                    .menuStyle(.borderlessButton)
                    .liquidGlassCapsule(interactive: true)

                    Spacer()

                    if case .appProfile(let id) = selection {
                        Button {
                            controller.removeAppProfile(id: id)
                            selection = .defaultProfile
                        } label: {
                            Image(systemName: "trash")
                                .font(.callout)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .liquidGlassCircle(interactive: true)
                        .accessibilityLabel("删除所选应用配置")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
    }

    private func appProfileRow(_ profile: AppProfile) -> some View {
        let isMatchingCurrent = profile.isEnabled
            && profile.bundleIdentifier == controller.effectiveTargetApp.bundleIdentifier
        let overrideCount = KB1Control.allCases.filter { profile.action(for: $0) != .inheritDefault }.count

        let subtitle: String = {
            if !profile.isEnabled { return "已停用" }
            var parts: [String] = []
            parts.append(overrideCount > 0 ? "已自定义 \(overrideCount) 项" : "全部继承默认")
            if profile.lightingOverride != nil {
                parts.append("独立灯光")
            }
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 9) {
            appIconView(bundleIdentifier: profile.bundleIdentifier)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let light = profile.lightingOverride {
                LightingIndicatorOrb(preset: light, size: 9)
            }

            if isMatchingCurrent {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button(profile.isEnabled ? "停用此应用配置" : "启用此应用配置") {
                controller.setAppProfileEnabled(id: profile.id, enabled: !profile.isEnabled)
            }
            Divider()
            Button("删除", role: .destructive) {
                controller.removeAppProfile(id: profile.id)
                if selection == .appProfile(profile.id) {
                    selection = .defaultProfile
                }
            }
        }
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .lighting:
            LightingView(controller: controller)
        case .defaultProfile, .none:
            profileEditor(profile: controller.config.defaultProfile, isDefault: true)
        case .appProfile(let id):
            if let profile = controller.config.appProfiles.first(where: { $0.id == id }) {
                profileEditor(profile: profile, isDefault: false)
            } else {
                ContentUnavailableView(
                    "未选择配置",
                    systemImage: "dial.medium",
                    description: Text("请在左侧选择一个应用配置，或点击左下角添加新应用。")
                )
            }
        }
    }

    private func profileEditor(profile: AppProfile, isDefault: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    profileHeader(profile: profile, isDefault: isDefault)

                    KB1HardwareMockupView(
                        activeControls: controller.activeControls,
                        lighting: profile.lightingOverride ?? controller.config.globalLighting,
                        labels: Dictionary(uniqueKeysWithValues: KB1Control.allCases.map { control in
                            (control, effectiveSummary(for: control, in: profile, isDefault: isDefault))
                        }),
                        selectedControl: highlightedControl,
                        caption: "点击示意图上的按键或旋钮可快速定位 · 按下实体键实时高亮",
                        onSelectControl: { control in
                            withAnimation(.snappy(duration: 0.25)) {
                                highlightedControl = (highlightedControl == control) ? nil : control
                                if highlightedControl != nil {
                                    proxy.scrollTo(control, anchor: .center)
                                }
                            }
                        }
                    )

                    // Group 1: 3 Mechanical Keys
                    mappingGroupCard(
                        title: "机械按键",
                        controls: [.leftKey, .middleKey, .rightKey],
                        profile: profile,
                        isDefault: isDefault
                    )

                    // Group 2: Rotary Knob (CCW / CW / Press)
                    mappingGroupCard(
                        title: "多功能旋钮",
                        controls: [.knobCCW, .knobCW, .knobPress],
                        profile: profile,
                        isDefault: isDefault
                    )

                    if !isDefault {
                        appLightingOverrideCard(profile: profile)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
            }
        }
    }

    private func profileHeader(profile: AppProfile, isDefault: Bool) -> some View {
        HStack(alignment: .center, spacing: 14) {
            if isDefault {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "dial.medium.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            } else {
                appIconView(bundleIdentifier: profile.bundleIdentifier)
                    .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .font(.title2.bold())
                if isDefault {
                    Text("未单独配置的应用均回退至此方案")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(profile.bundleIdentifier ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if isDefault {
                Button("恢复出厂默认") {
                    controller.resetDefaultProfile()
                }
                .liquidGlassButtonStyle()
                .controlSize(.regular)
            } else {
                HStack(spacing: 8) {
                    Text(profile.isEnabled ? "已启用" : "已停用")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                    Toggle("", isOn: Binding(
                        get: { profile.isEnabled },
                        set: { controller.setAppProfileEnabled(id: profile.id, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .liquidGlassCapsule()
            }
        }
    }

    private func mappingGroupCard(
        title: String,
        controls: [KB1Control],
        profile: AppProfile,
        isDefault: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                ForEach(Array(controls.enumerated()), id: \.element.id) { index, control in
                    controlMappingRow(control: control, profile: profile, isDefault: isDefault)
                        .id(control)

                    if index < controls.count - 1 {
                        Divider()
                            .opacity(0.45)
                            .padding(.leading, 52)
                    }
                }
            }
            .contentCardSurface(cornerRadius: 16)
        }
    }

    private func effectiveSummary(for control: KB1Control, in profile: AppProfile, isDefault: Bool) -> String {
        let action = profile.action(for: control)
        if !isDefault && action == .inheritDefault {
            return controller.config.defaultProfile.action(for: control).summary
        }
        return action.summary
    }

    // MARK: - Per-App Lighting Override Card

    private func appLightingOverrideCard(profile: AppProfile) -> some View {
        let hasOverride = profile.lightingOverride != nil
        let effective = profile.lightingOverride ?? controller.config.globalLighting

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LightingIndicatorOrb(preset: hasOverride ? effective : .off, size: 13)
                VStack(alignment: .leading, spacing: 1) {
                    Text("切到此应用时自动切换专属灯光")
                        .font(.subheadline.weight(.semibold))
                    Text("仅实时写入键盘内存，切回其他应用时自动恢复全局灯光")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { hasOverride },
                    set: { enabled in
                        controller.updateAppLightingOverride(
                            enabled ? controller.config.globalLighting : nil,
                            profileID: profile.id
                        )
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            }

            if hasOverride {
                Divider().opacity(0.45)

                HStack(spacing: 12) {
                    Picker("", selection: Binding<LightingMode>(
                        get: { effective.mode },
                        set: { newMode in
                            var next = effective
                            next.mode = newMode
                            if newMode != .off {
                                if next.color == .off { next.color = .skyCyan }
                                if next.brightness < 0.15 { next.brightness = 0.75 }
                            }
                            controller.updateAppLightingOverride(next, profileID: profile.id)
                        }
                    )) {
                        ForEach(LightingMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 124)

                    if effective.mode.usesCustomColor {
                        HStack(spacing: 7) {
                            ForEach(KB1Core.RGBColor.curatedSwatches.prefix(6), id: \.name) { item in
                                let picked = effective.color == item.color
                                Button {
                                    var next = effective
                                    next.color = item.color
                                    controller.updateAppLightingOverride(next, profileID: profile.id)
                                } label: {
                                    Circle()
                                        .fill(item.color.swiftUIColor)
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.primary.opacity(0.16), lineWidth: 0.6)
                                        )
                                        .overlay(
                                            Circle()
                                                .stroke(Color.accentColor, lineWidth: picked ? 2 : 0)
                                                .padding(-2.5)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.name)
                            }

                            ColorPicker(
                                "",
                                selection: Binding<Color>(
                                    get: { effective.color.swiftUIColor },
                                    set: { c in
                                        var next = effective
                                        next.color = KB1Core.RGBColor(swiftUIColor: c)
                                        controller.updateAppLightingOverride(next, profileID: profile.id)
                                    }
                                ),
                                supportsOpacity: false
                            )
                            .labelsHidden()
                        }
                    }

                    Spacer()

                    if effective.mode != .off {
                        HStack(spacing: 6) {
                            Image(systemName: "sun.max")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding<Double>(
                                    get: { effective.brightness },
                                    set: { val in
                                        var next = effective
                                        next.brightness = val
                                        controller.updateAppLightingOverride(next, profileID: profile.id)
                                    }
                                ),
                                in: 0.05...1.0
                            )
                            .frame(width: 88)
                        }
                    }
                }
            }
        }
        .padding(16)
        .contentCardSurface(
            cornerRadius: 16,
            tint: hasOverride && effective.mode != .off ? effective.color.swiftUIColor.opacity(0.06) : nil
        )
    }

    // MARK: - Control Mapping Row

    private func controlMappingRow(control: KB1Control, profile: AppProfile, isDefault: Bool) -> some View {
        let action = profile.action(for: control)
        let isPressed = controller.activeControls.contains(control)
        let isFocused = highlightedControl == control
        let isOverridden = !isDefault && action != .inheritDefault
        let allowedKinds: [KB1ActionKind] = isDefault
            ? KB1ActionKind.allCases.filter { $0 != .inheritDefault }
            : KB1ActionKind.allCases

        let setAction: (KB1Action) -> Void = { newAction in
            if isDefault {
                controller.updateDefaultAction(newAction, for: control)
            } else {
                controller.updateAppAction(newAction, for: control, profileID: profile.id)
            }
        }

        return HStack(spacing: 12) {
            HStack(spacing: 9) {
                Text(control.shortLabel)
                    .font(.system(.caption, design: .monospaced).bold())
                    .frame(width: 28, height: 26)
                    .foregroundStyle(isPressed || isOverridden ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                isPressed
                                    ? Color.accentColor
                                    : (isOverridden ? Color.accentColor.opacity(0.82) : Color.primary.opacity(0.07))
                            )
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(control.displayName)
                        .font(.callout.weight(.medium))
                    Text(control.defaultHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 118, alignment: .leading)

            Picker("", selection: Binding<KB1ActionKind>(
                get: { action.kind },
                set: { newKind in
                    if newKind != action.kind {
                        setAction(newKind.defaultAction(for: control))
                    }
                }
            )) {
                ForEach(allowedKinds) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 152)

            actionDetailEditor(action: action, control: control, onChange: setAction)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            isPressed || isFocused
                ? Color.accentColor.opacity(isPressed ? 0.14 : 0.08)
                : Color.clear
        )
        .animation(.easeOut(duration: 0.14), value: isPressed || isFocused)
    }

    @ViewBuilder
    private func actionDetailEditor(
        action: KB1Action,
        control: KB1Control,
        onChange: @escaping (KB1Action) -> Void
    ) -> some View {
        switch action {
        case .inheritDefault:
            let defaultSummary = controller.config.defaultProfile.action(for: control).summary
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text("当前默认：\(defaultSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .systemMedia(let media):
            Picker("", selection: Binding<MediaAction>(
                get: { media },
                set: { onChange(.systemMedia($0)) }
            )) {
                ForEach(MediaAction.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 190)

        case .keyShortcut(let shortcut):
            ShortcutRecorderView(
                shortcut: shortcut,
                onChange: { onChange(.keyShortcut($0)) },
                onRecordingStateChange: { recording in
                    controller.isRecordingShortcut = recording
                }
            )

        case .scroll(let scroll):
            HStack(spacing: 6) {
                Picker("", selection: Binding<ScrollDirection>(
                    get: { scroll.direction },
                    set: {
                        onChange(.scroll(ScrollAction(direction: $0, lines: scroll.lines, modifiers: scroll.modifiers)))
                    }
                )) {
                    ForEach(ScrollDirection.allCases) { dir in
                        Text(dir.displayName).tag(dir)
                    }
                }
                .labelsHidden()
                .frame(width: 90)

                Stepper(value: Binding<Int>(
                    get: { scroll.lines },
                    set: {
                        onChange(.scroll(ScrollAction(direction: scroll.direction, lines: $0, modifiers: scroll.modifiers)))
                    }
                ), in: 1...30) {
                    Text("\(scroll.lines)行")
                        .font(.caption.monospacedDigit())
                        .frame(width: 30, alignment: .trailing)
                }
                .controlSize(.small)

                HStack(spacing: 3) {
                    scrollModifierToggle("⌘", flag: .command, scroll: scroll, onChange: onChange)
                    scrollModifierToggle("⌥", flag: .option, scroll: scroll, onChange: onChange)
                    scrollModifierToggle("⌃", flag: .control, scroll: scroll, onChange: onChange)
                    scrollModifierToggle("⇧", flag: .shift, scroll: scroll, onChange: onChange)
                }
            }

        case .shellCommand(let cmd):
            HStack(spacing: 6) {
                TextField("例如：open -a Safari 或 osascript …", text: Binding(
                    get: { cmd },
                    set: { onChange(.shellCommand($0)) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))

                Button("测试") {
                    ActionExecutor.execute(.shellCommand(cmd))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

        case .openApp(let bundleID, let appName):
            HStack(spacing: 8) {
                if !bundleID.isEmpty {
                    appIconView(bundleIdentifier: bundleID)
                        .frame(width: 18, height: 18)
                    Text(appName.isEmpty ? bundleID : appName)
                        .font(.callout)
                        .lineLimit(1)
                } else {
                    Text("尚未选择应用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("选择应用…") {
                    if let picked = presentAppOpenPanel() {
                        onChange(.openApp(bundleIdentifier: picked.bundleIdentifier, appName: picked.name))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .disabled:
            Text("静默拦截此按键，不触发任何操作")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func scrollModifierToggle(
        _ symbol: String,
        flag: KeyModifiers,
        scroll: ScrollAction,
        onChange: @escaping (KB1Action) -> Void
    ) -> some View {
        let active = scroll.modifiers.contains(flag)
        return Button {
            var next = scroll.modifiers
            if active {
                next.remove(flag)
            } else {
                next.insert(flag)
            }
            onChange(.scroll(ScrollAction(direction: scroll.direction, lines: scroll.lines, modifiers: next)))
        } label: {
            Text(symbol)
                .font(.caption2.bold())
                .frame(width: 22, height: 22)
                .foregroundStyle(active ? .white : .secondary)
                .background(
                    Circle()
                        .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("滚动时按住 \(symbol)")
    }

    // MARK: - Floating Liquid Glass Event Log & Status Dock (Single Glass Layer, Zero Nesting)

    private var eventLogDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("实时事件日志", systemImage: "terminal")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("清空") {
                    controller.recentEvents.removeAll()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
            }

            if controller.recentEvents.isEmpty {
                Text("暂无事件 — 按下 FiiO KB1 任意按键或旋转旋钮即可看到实时记录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(controller.recentEvents) { entry in
                            HStack(spacing: 8) {
                                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(entry.controlLabel)
                                    .font(.caption.weight(.medium))
                                    .frame(width: 60, alignment: .leading)
                                if entry.previewOnly {
                                    Text("预览")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.primary.opacity(0.10)))
                                }
                                Text("→ \(entry.actionSummary)")
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Text(entry.appName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 108)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassSurface(cornerRadius: 18)
    }

    private var floatingStatusDock: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(controller.connectionState.statusText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.82))
                    .lineLimit(1)
            }

            Button {
                controller.reconnectDevice()
            } label: {
                Label("重连", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle("窗口内仅预览", isOn: Binding(
                get: { controller.config.previewOnlyInConfigWindow },
                set: { controller.setPreviewOnlyInConfigWindow($0) }
            ))
            .toggleStyle(.checkbox)
            .controlSize(.small)

            Divider()
                .frame(height: 14)
                .opacity(0.35)

            HStack(spacing: 5) {
                Text("接管")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("", isOn: Binding(
                    get: { controller.config.interceptionEnabled },
                    set: { controller.setInterceptionEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
            }

            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    showEventLog.toggle()
                }
            } label: {
                Label("日志", systemImage: showEventLog ? "chevron.down" : "terminal")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(showEventLog ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.07))
                    )
                    .foregroundStyle(showEventLog ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .liquidGlassCapsule()
    }

    private var statusColor: Color {
        switch controller.connectionState {
        case .connected: .green
        case .paused: .gray
        case .disconnected: .yellow
        case .permissionDenied, .exclusiveConflict, .error: .red
        }
    }

    // MARK: - Helpers

    private struct PickedApp: Hashable {
        let name: String
        let bundleIdentifier: String
    }

    private func availableRunningApps() -> [PickedApp] {
        let existing = Set(controller.config.appProfiles.compactMap(\.bundleIdentifier))
        let selfID = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        var apps: [PickedApp] = []

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier,
                  bid != selfID,
                  !existing.contains(bid),
                  !seen.contains(bid) else { continue }
            seen.insert(bid)
            apps.append(PickedApp(name: app.localizedName ?? bid, bundleIdentifier: bid))
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func pickApplicationFromFinder() {
        guard let picked = presentAppOpenPanel() else { return }
        let created = controller.addAppProfile(name: picked.name, bundleIdentifier: picked.bundleIdentifier)
        selection = .appProfile(created.id)
    }

    private func presentAppOpenPanel() -> PickedApp? {
        let panel = NSOpenPanel()
        panel.title = "选择应用程序"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return PickedApp(name: name, bundleIdentifier: bid)
    }

    @ViewBuilder
    private func appIconView(bundleIdentifier: String?) -> some View {
        if let bid = bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "app.dashed")
                .foregroundStyle(.secondary)
        }
    }
}
