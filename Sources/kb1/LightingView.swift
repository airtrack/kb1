import KB1Core
import SwiftUI

struct LightingView: View {
    @Bindable var controller: AppController

    private var preset: LightingPreset {
        controller.config.globalLighting
    }

    private var isLightOn: Bool {
        preset.mode != .off
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow

                KB1HardwareMockupView(
                    activeControls: controller.activeControls,
                    lighting: preset,
                    labels: [
                        .leftKey: "LED 1",
                        .middleKey: "LED 2",
                        .rightKey: "LED 3",
                        .knobCCW: "左转",
                        .knobPress: "LED 4",
                        .knobCW: "右转",
                    ],
                    caption: mockupCaption
                )

                modeSection

                if isLightOn {
                    colorAndBrightnessSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    dynamicsSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                hardwarePersistenceSection
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .animation(.snappy(duration: 0.22), value: isLightOn)
        }
    }

    private var mockupCaption: String {
        if let proto = controller.hardwareLightingProtocol {
            return "\(proto.displayName) · 已识别 \(controller.hardwareLEDCount) 颗灯珠（LED 1–3 按键背光 · LED 4 旋钮背光）"
        }
        return "实时光效预览 · LED 1–3 按键背光 · LED 4 旋钮背光"
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 42, height: 42)
                LightingIndicatorOrb(preset: preset, size: 18)
            }
            .overlay(
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text("RGB 灯光调节")
                        .font(.title2.bold())

                    Toggle("灯光开关", isOn: Binding(
                        get: { isLightOn },
                        set: { controller.setLightingPower($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(isLightOn ? "关闭所有背光灯珠" : "恢复上次灯光效果")
                }

                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            await controller.readLightingFromHardware(adoptIntoConfigIfUnconfigured: true)
                        }
                    } label: {
                        Label("读取硬件", systemImage: "arrow.down.circle")
                    }
                    .liquidGlassButtonStyle()
                    .disabled(!controller.connectionState.isConnected || controller.isLightingBusy)

                    Button {
                        controller.saveLightingToHardwareFlash()
                    } label: {
                        Label("写入板载记忆", systemImage: "internaldrive")
                    }
                    .liquidGlassButtonStyle(prominent: true)
                    .disabled(!controller.connectionState.isConnected || controller.isLightingBusy)
                }
            }
        }
    }

    private var headerSubtitle: String {
        if let message = controller.lightingStatusMessage {
            return message
        }
        if controller.connectionState.isConnected {
            return "已连接 FiiO KB1，实时调节默认写入内存，不损耗硬件闪存"
        }
        return "未连接 FiiO KB1，调整会保存在本地并在下次连接后自动同步"
    }

    // MARK: - Mode Picker

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("灯效模式")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(preset.mode.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(LightingMode.allCases) { mode in
                    modePillButton(mode)
                }
            }
        }
        .padding(16)
        .contentCardSurface(cornerRadius: 16)
    }

    private func modePillButton(_ mode: LightingMode) -> some View {
        let selected = preset.mode == mode
        let fill = selectedModeFill(for: mode)
        let fg: Color = selected ? selectedModeForeground(for: mode) : .primary

        return Button {
            var next = preset
            next.mode = mode
            if mode != .off {
                if next.color == .off { next.color = .skyCyan }
                if next.brightness < 0.15 { next.brightness = 0.75 }
            }
            controller.updateGlobalLighting(next)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbolName)
                    .font(.caption.weight(.semibold))
                Text(mode.displayName)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .foregroundStyle(fg)
            .background(
                Capsule()
                    .fill(selected ? fill : Color.primary.opacity(0.055))
            )
            .overlay(
                Capsule()
                    .stroke(
                        selected ? Color.primary.opacity(0.14) : Color.primary.opacity(0.08),
                        lineWidth: 0.8
                    )
            )
            .animation(.easeOut(duration: 0.14), value: selected)
        }
        .buttonStyle(.plain)
    }

    private func selectedModeFill(for mode: LightingMode) -> Color {
        switch mode {
        case .off:
            return Color.secondary.opacity(0.75)
        case .rainbowGradient, .colorCycle, .randomBreathing:
            return Color.accentColor
        case .staticColor, .breathing, .flash:
            return preset.color.swiftUIColor
        }
    }

    private func selectedModeForeground(for mode: LightingMode) -> Color {
        switch mode {
        case .staticColor, .breathing, .flash:
            return preset.color.isLightColor ? Color(red: 0.10, green: 0.13, blue: 0.20) : .white
        default:
            return .white
        }
    }

    // MARK: - Color & Brightness

    private var colorAndBrightnessSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if preset.mode.usesCustomColor {
                HStack {
                    Text("灯光颜色")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(preset.color.hexString)
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 14) {
                    ForEach(KB1Core.RGBColor.curatedSwatches, id: \.name) { item in
                        let isSelected = preset.color == item.color
                        Button {
                            var next = preset
                            next.color = item.color
                            controller.updateGlobalLighting(next)
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    Circle()
                                        .fill(item.color.swiftUIColor)
                                        .frame(width: 26, height: 26)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.primary.opacity(0.14), lineWidth: 0.7)
                                        )
                                        .shadow(color: item.color.swiftUIColor.opacity(isSelected ? 0.55 : 0.22), radius: isSelected ? 6 : 2)
                                    if isSelected {
                                        Circle()
                                            .stroke(Color.accentColor, lineWidth: 2)
                                            .frame(width: 33, height: 33)
                                    }
                                }
                                Text(item.name)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    VStack(spacing: 5) {
                        ColorPicker(
                            "自定义",
                            selection: Binding<Color>(
                                get: { preset.color.swiftUIColor },
                                set: { newColor in
                                    var next = preset
                                    next.color = KB1Core.RGBColor(swiftUIColor: newColor)
                                    controller.updateGlobalLighting(next)
                                }
                            ),
                            supportsOpacity: false
                        )
                        .labelsHidden()
                        Text("自定义")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider().opacity(0.45)
            }

            HStack(spacing: 12) {
                Image(systemName: "sun.min")
                    .foregroundStyle(.secondary)
                Text("亮度")
                    .font(.subheadline.weight(.medium))
                    .frame(width: 40, alignment: .leading)
                Slider(
                    value: Binding<Double>(
                        get: { preset.brightness },
                        set: { value in
                            var next = preset
                            next.brightness = value
                            controller.updateGlobalLighting(next)
                        }
                    ),
                    in: 0.05...1.0
                )
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(.secondary)
                Text("\(Int((preset.brightness * 100).rounded()))%")
                    .font(.system(.callout, design: .monospaced))
                    .frame(width: 42, alignment: .trailing)
            }

            if !preset.mode.usesCustomColor {
                Text("提示：彩虹/随机色表模式由键盘内置色表驱动，部分固件亮度固定；如需精确控光请切换到「纯色常亮」或「纯色呼吸」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .contentCardSurface(cornerRadius: 16)
    }

    // MARK: - Dynamics & Trigger

    private var dynamicsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if preset.mode.supportsSpeed {
                HStack(spacing: 12) {
                    Text("动画速度")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 68, alignment: .leading)

                    Picker("", selection: Binding<LightingSpeed>(
                        get: { preset.speed },
                        set: { newSpeed in
                            var next = preset
                            next.speed = newSpeed
                            controller.updateGlobalLighting(next)
                        }
                    )) {
                        ForEach(LightingSpeed.allCases) { speed in
                            Text(speed.displayName).tag(speed)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack(spacing: 12) {
                    Text("渐变间隔")
                        .font(.subheadline.weight(.medium))
                        .frame(width: 68, alignment: .leading)

                    Slider(
                        value: Binding<Double>(
                            get: { Double(preset.interval) },
                            set: { val in
                                var next = preset
                                next.interval = UInt8(max(0, min(255, Int(val.rounded()))))
                                controller.updateGlobalLighting(next)
                            }
                        ),
                        in: 0...120,
                        step: 1
                    )

                    Text("\(preset.interval)")
                        .font(.system(.callout, design: .monospaced))
                        .frame(width: 34, alignment: .trailing)
                }

                Divider().opacity(0.45)
            }

            HStack(spacing: 12) {
                Text("按键联动")
                    .font(.subheadline.weight(.medium))
                    .frame(width: 68, alignment: .leading)

                Picker("", selection: Binding<LightingTrigger>(
                    get: { preset.trigger },
                    set: { newTrigger in
                        var next = preset
                        next.trigger = newTrigger
                        controller.updateGlobalLighting(next)
                    }
                )) {
                    ForEach(LightingTrigger.allCases) { trigger in
                        Text(trigger.displayName).tag(trigger)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 230)

                Spacer()
            }
        }
        .padding(16)
        .contentCardSurface(cornerRadius: 16)
    }

    // MARK: - Persistence & Status

    private var hardwarePersistenceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("调节参数时实时同步到键盘（仅写内存）", isOn: $controller.liveLightingSync)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Spacer()

                if !controller.liveLightingSync {
                    Button("立即应用") {
                        controller.applyCurrentGlobalLightingNow()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!controller.connectionState.isConnected)
                }
            }

            Divider().opacity(0.35)

            Toggle(
                "连接设备及切换常规应用时自动同步此全局灯光",
                isOn: Binding(
                    get: { controller.config.autoSyncLighting },
                    set: { controller.setAutoSyncLighting($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)

            if controller.isLightingBusy {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在与 FiiO KB1 同步灯光…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .contentCardSurface(cornerRadius: 16)
    }
}
