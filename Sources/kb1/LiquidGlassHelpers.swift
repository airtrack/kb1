import AppKit
import KB1Core
import SwiftUI

// MARK: - KB1Core.RGBColor <-> SwiftUI Color

extension KB1Core.RGBColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, opacity: 1.0)
    }

    /// Relative perceptual luminance in 0...1 used to pick crisp foreground text on colored badges.
    var relativeLuminance: Double {
        (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / 255.0
    }

    var isLightColor: Bool {
        relativeLuminance > 0.68
    }

    init(swiftUIColor: Color) {
        let ns = NSColor(swiftUIColor).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1)
        self.init(
            r: UInt8((max(0, min(1, ns.redComponent)) * 255.0).rounded()),
            g: UInt8((max(0, min(1, ns.greenComponent)) * 255.0).rounded()),
            b: UInt8((max(0, min(1, ns.blueComponent)) * 255.0).rounded())
        )
    }
}

// MARK: - Native macOS 26+ Liquid Glass Layering Helpers

struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Crisp content-layer card surface designed to sit underneath floating Liquid Glass chrome
/// without causing muddy glass-on-glass double refraction.
private struct ContentCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color(nsColor: .controlBackgroundColor).opacity(0.62)
                                : Color.white.opacity(0.76)
                        )
                    if let tint {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        colorScheme == .dark
                            ? Color.white.opacity(0.11)
                            : Color.black.opacity(0.07),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.045),
                radius: 8,
                y: 2
            )
    }
}

extension View {
    /// Clean content-layer surface for settings cards and grouped rows.
    func contentCardSurface(cornerRadius: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(ContentCardModifier(cornerRadius: cornerRadius, tint: tint))
    }

    /// Floating Liquid Glass rounded surface (use strictly for floating chrome / drawers / banners).
    @ViewBuilder
    func liquidGlassSurface(
        cornerRadius: CGFloat = 16,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint {
                    g = g.tint(tint)
                }
                if interactive {
                    g = g.interactive()
                }
                return g
            }()
            self.glassEffect(base, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                )
        }
    }

    /// Floating Liquid Glass capsule (for floating docks, standalone interactive pills, and mode selectors).
    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint {
                    g = g.tint(tint)
                }
                if interactive {
                    g = g.interactive()
                }
                return g
            }()
            self.glassEffect(base, in: Capsule())
        } else {
            self
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    @ViewBuilder
    func liquidGlassCircle(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g = Glass.regular
                if let tint {
                    g = g.tint(tint)
                }
                if interactive {
                    g = g.interactive()
                }
                return g
            }()
            self.glassEffect(base, in: Circle())
        } else {
            self
                .background(Circle().fill(.ultraThinMaterial))
                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    @ViewBuilder
    func liquidGlassButtonStyle(prominent: Bool = false) -> some View {
        self.buttonStyle(UniformLiquidGlassButtonStyle(prominent: prominent))
    }
}

/// Uniform-height Liquid Glass capsule button style so regular and prominent buttons
/// match pixel-for-pixel in height, padding, and corner radius when placed side by side.
struct UniformLiquidGlassButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .contentShape(Capsule())
            .liquidGlassCapsule(
                tint: prominent ? Color.accentColor : nil,
                interactive: isEnabled
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Compact indicator orb representing a lighting preset (rainbow gradient, solid glow, or off ring).
struct LightingIndicatorOrb: View {
    let preset: LightingPreset
    var size: CGFloat = 12

    var body: some View {
        Group {
            switch preset.mode {
            case .off:
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
                    .background(Circle().fill(Color.secondary.opacity(0.12)))
            case .rainbowGradient, .colorCycle, .randomBreathing:
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [.cyan, .blue, .purple, .pink, .orange, .yellow, .green, .cyan],
                            center: .center
                        )
                    )
                    .shadow(color: Color.purple.opacity(0.45), radius: 3.5)
            case .staticColor, .breathing, .flash:
                Circle()
                    .fill(preset.color.swiftUIColor)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.6)
                    )
                    .shadow(color: preset.color.swiftUIColor.opacity(0.55), radius: 3.5)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Soft ambient gradient backdrop behind detail content so floating Liquid Glass chrome refracts subtle color.
struct LiquidGlassAmbientBackdrop: View {
    let preset: LightingPreset
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.095, green: 0.102, blue: 0.120)
                : Color(red: 0.948, green: 0.958, blue: 0.978))

            GeometryReader { geo in
                let accent = primaryAuraColor
                let secondary = secondaryAuraColor
                let opacityScale = colorScheme == .dark ? 0.22 : 0.20

                Circle()
                    .fill(accent.opacity(opacityScale))
                    .frame(width: geo.size.width * 0.68, height: geo.size.width * 0.68)
                    .blur(radius: 100)
                    .offset(x: -geo.size.width * 0.12, y: -geo.size.height * 0.24)

                Circle()
                    .fill(secondary.opacity(opacityScale * 0.85))
                    .frame(width: geo.size.width * 0.56, height: geo.size.width * 0.56)
                    .blur(radius: 110)
                    .offset(x: geo.size.width * 0.50, y: geo.size.height * 0.24)
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    private var primaryAuraColor: Color {
        switch preset.mode {
        case .off:
            return Color.blue.opacity(0.28)
        case .rainbowGradient, .colorCycle, .randomBreathing:
            return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .staticColor, .breathing, .flash:
            return preset.color.swiftUIColor
        }
    }

    private var secondaryAuraColor: Color {
        switch preset.mode {
        case .off:
            return Color.indigo.opacity(0.18)
        case .rainbowGradient, .colorCycle, .randomBreathing:
            return Color(red: 0.72, green: 0.42, blue: 0.98)
        case .staticColor, .breathing, .flash:
            return preset.color.swiftUIColor.opacity(0.60)
        }
    }
}
