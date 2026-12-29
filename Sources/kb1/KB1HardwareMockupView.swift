import KB1Core
import SwiftUI

/// Interactive white FiiO KB1 hardware stage with live press feedback, under-key glow (LED 1-3),
/// rotary knob base ring glow (LED 4), and animated RGB strip preview.
struct KB1HardwareMockupView: View {
    let activeControls: Set<KB1Control>
    let lighting: LightingPreset
    let labels: [KB1Control: String]
    let selectedControl: KB1Control?
    let caption: String?
    let onSelectControl: ((KB1Control) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    init(
        activeControls: Set<KB1Control>,
        lighting: LightingPreset,
        labels: [KB1Control: String] = [:],
        selectedControl: KB1Control? = nil,
        caption: String? = nil,
        onSelectControl: ((KB1Control) -> Void)? = nil
    ) {
        self.activeControls = activeControls
        self.lighting = lighting
        self.labels = labels
        self.selectedControl = selectedControl
        self.caption = caption
        self.onSelectControl = onSelectControl
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !lighting.mode.supportsSpeed)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let glow = computeGlowStyle(time: t)

            VStack(spacing: 10) {
                // White FiiO KB1 aluminum/matte-white chassis floating directly on the ambient stage
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        ForEach([KB1Control.leftKey, .middleKey, .rightKey], id: \.self) { control in
                            whiteKeycap(control: control, glow: glow)
                        }
                        rotaryKnobCluster(glow: glow)
                    }

                    glowStrip(glow: glow)
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 13)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.96 : 0.99),
                                    Color(red: 0.925, green: 0.942, blue: 0.970).opacity(colorScheme == .dark ? 0.92 : 0.98),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: glow.primary.opacity(glow.intensity * 0.42), radius: 24, y: 8)
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.10), radius: 16, y: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.95),
                                    Color(red: 0.78, green: 0.82, blue: 0.89).opacity(0.65),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                )

                if let caption {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct GlowState {
        let colors: [Color]
        let primary: Color
        let intensity: Double
    }

    private func computeGlowStyle(time: TimeInterval) -> GlowState {
        let speedMultiplier: Double = {
            switch lighting.speed {
            case .slow: 0.55
            case .medium: 1.0
            case .fast: 1.8
            case .turbo: 3.0
            }
        }()

        switch lighting.mode {
        case .off:
            return GlowState(colors: [Color.gray.opacity(0.18)], primary: .clear, intensity: 0)

        case .staticColor:
            let c = lighting.color.swiftUIColor
            return GlowState(colors: [c, c], primary: c, intensity: lighting.brightness)

        case .breathing:
            let wave = 0.18 + 0.82 * (0.5 + 0.5 * sin(time * 2.1 * speedMultiplier))
            let c = lighting.color.swiftUIColor
            return GlowState(colors: [c, c], primary: c, intensity: lighting.brightness * wave)

        case .flash:
            let phase = (time * 1.8 * speedMultiplier).truncatingRemainder(dividingBy: 1.0)
            let on = phase < 0.5 ? 1.0 : 0.08
            let c = lighting.color.swiftUIColor
            return GlowState(colors: [c, c], primary: c, intensity: lighting.brightness * on)

        case .rainbowGradient:
            let shift = (time * 0.22 * speedMultiplier).truncatingRemainder(dividingBy: 1.0)
            let hues = [0.0, 0.25, 0.5, 0.75, 1.0].map { h in
                Color(hue: (h + shift).truncatingRemainder(dividingBy: 1.0), saturation: 0.78, brightness: 0.98)
            }
            return GlowState(colors: hues, primary: hues[1], intensity: max(0.35, lighting.brightness))

        case .colorCycle:
            let palette: [Color] = [.cyan, .blue, .purple, .pink, .orange, .green]
            let idx = Int(time * 1.1 * speedMultiplier) % palette.count
            let c = palette[idx]
            return GlowState(colors: [c, c], primary: c, intensity: max(0.35, lighting.brightness))

        case .randomBreathing:
            let period = max(0.4, 2.4 / speedMultiplier)
            let step = Int(time / period)
            let phase = (time / period).truncatingRemainder(dividingBy: 1.0)
            let wave = 0.15 + 0.85 * sin(phase * .pi)
            let palette: [Color] = [.cyan, .purple, .mint, .pink, .orange, .indigo]
            let c = palette[step % palette.count]
            return GlowState(colors: [c, c], primary: c, intensity: max(0.35, lighting.brightness) * wave)
        }
    }

    private func whiteKeycap(control: KB1Control, glow: GlowState) -> some View {
        let isPressed = activeControls.contains(control)
        let isSelected = selectedControl == control
        let subtitle = labels[control] ?? control.defaultHint.replacingOccurrences(of: "默认：", with: "")

        return Button {
            onSelectControl?(control)
        } label: {
            VStack(spacing: 4) {
                Text(control.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isPressed ? Color.white.opacity(0.92) : Color(red: 0.40, green: 0.46, blue: 0.56))
                Text(subtitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isPressed ? Color.white : Color(red: 0.11, green: 0.15, blue: 0.23))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 70)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        isPressed
                            ? LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [Color.white, Color(red: 0.945, green: 0.958, blue: 0.980)], startPoint: .top, endPoint: .bottom)
                    )
                    .shadow(color: glow.primary.opacity(glow.intensity * 0.34), radius: 10, y: 2)
                    .shadow(color: Color.black.opacity(0.08), radius: 3, y: isPressed ? 0 : 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(
                        isPressed || isSelected
                            ? Color.accentColor
                            : (glow.intensity > 0.05 ? glow.primary.opacity(0.42) : Color(red: 0.80, green: 0.84, blue: 0.90)),
                        lineWidth: isPressed || isSelected ? 2 : 1.1
                    )
            )
            .scaleEffect(isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: isPressed)
        }
        .buttonStyle(.plain)
    }

    private func rotaryKnobCluster(glow: GlowState) -> some View {
        let ccwPressed = activeControls.contains(.knobCCW)
        let cwPressed = activeControls.contains(.knobCW)
        let pressPressed = activeControls.contains(.knobPress)

        return HStack(spacing: 6) {
            knobSidePill(control: .knobCCW, symbol: "rotate.left", isPressed: ccwPressed)

            Button {
                onSelectControl?(.knobPress)
            } label: {
                ZStack {
                    // LED 4 under-knob glowing halo ring
                    if glow.intensity > 0.03 {
                        Circle()
                            .stroke(
                                AngularGradient(colors: glow.colors + [glow.colors.first ?? glow.primary], center: .center),
                                lineWidth: 3.5
                            )
                            .frame(width: 64, height: 64)
                            .blur(radius: 3.5)
                            .opacity(glow.intensity * 0.85)
                    }

                    Circle()
                        .fill(
                            pressPressed
                                ? RadialGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.82)], center: .center, startRadius: 2, endRadius: 34)
                                : RadialGradient(
                                    colors: [Color.white, Color(red: 0.895, green: 0.922, blue: 0.960)],
                                    center: .topLeading,
                                    startRadius: 4,
                                    endRadius: 36
                                )
                        )
                        .shadow(color: glow.primary.opacity(glow.intensity * 0.35), radius: 10, y: 2)
                        .shadow(color: Color.black.opacity(0.12), radius: 4, y: pressPressed ? 0 : 2)

                    Circle()
                        .stroke(
                            pressPressed || selectedControl == .knobPress
                                ? Color.accentColor
                                : (glow.intensity > 0.05 ? glow.primary.opacity(0.45) : Color(red: 0.74, green: 0.79, blue: 0.86)),
                            lineWidth: pressPressed || selectedControl == .knobPress ? 2 : 1.4
                        )

                    VStack(spacing: 2) {
                        Capsule()
                            .fill(pressPressed ? Color.white : (glow.intensity > 0.05 ? glow.primary : Color.accentColor))
                            .frame(width: 4, height: 10)
                        Text(labels[.knobPress] ?? "静音")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(pressPressed ? Color.white : Color(red: 0.14, green: 0.19, blue: 0.27))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(width: 60, height: 60)
                .scaleEffect(pressPressed ? 0.94 : 1.0)
                .animation(.easeOut(duration: 0.12), value: pressPressed)
            }
            .buttonStyle(.plain)

            knobSidePill(control: .knobCW, symbol: "rotate.right", isPressed: cwPressed)
        }
        .padding(.horizontal, 8)
        .frame(height: 70)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.88, green: 0.91, blue: 0.95).opacity(0.55))
        )
    }

    private func knobSidePill(control: KB1Control, symbol: String, isPressed: Bool) -> some View {
        let isSelected = selectedControl == control
        let label = labels[control] ?? control.defaultHint.replacingOccurrences(of: "默认：", with: "")

        return Button {
            onSelectControl?(control)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.caption.bold())
                    .foregroundStyle(isPressed ? Color.white : Color(red: 0.36, green: 0.42, blue: 0.52))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isPressed ? Color.white : Color(red: 0.15, green: 0.20, blue: 0.28))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 58, height: 54)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isPressed ? Color.accentColor : Color.white.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func glowStrip(glow: GlowState) -> some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: glow.colors,
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 6)
            .opacity(lighting.mode == .off ? 0.22 : max(0.20, glow.intensity))
            .shadow(color: glow.primary.opacity(glow.intensity * 0.78), radius: 9)
            .padding(.horizontal, 10)
    }
}
