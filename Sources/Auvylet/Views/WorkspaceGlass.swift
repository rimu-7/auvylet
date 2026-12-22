import AppKit
import SwiftUI

/// Blend live system material with a clear, tinted window. The system owns the
/// blur kernel. Keeping the text outside the effect preserves sharp glyphs.
struct GlassStrength: Equatable {
    static let preference = "appearance.backgroundBlur"
    static let standard = 75.0
    let amount: Double
    let opaque: Bool

    init(percent: Double, reduceTransparency: Bool, highContrast: Bool) {
        opaque = reduceTransparency || highContrast
        amount = opaque ? 0 : min(100, max(0, percent.isFinite ? percent : Self.standard)) / 100
    }
}

struct WorkspaceBackdrop: View {
    var notch = false
    @AppStorage(GlassStrength.preference) private var percent = GlassStrength.standard
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let glass = GlassStrength(percent: percent, reduceTransparency: reduced, highContrast: contrast == .increased)
        let dark = notch || scheme == .dark
        ZStack {
            if glass.opaque {
                if notch { Color(white: 0.045) }
                else { Color(nsColor: .windowBackgroundColor) }
            } else {
                if glass.amount > 0 {
                    VisualEffectView(material: .hudWindow, intensity: glass.amount)
                }
                // Maintain sufficient separation from a white desktop at low blur.
                if dark {
                    Color(red: 0.016, green: 0.042, blue: 0.085)
                        .opacity(0.83 - glass.amount * 0.36)
                } else {
                    Color.white.opacity(0.88 - glass.amount * 0.64)
                }
                if notch {
                    // A static highlight traces the upper rim without animating with telemetry.
                    LinearGradient(colors: [.cyan.opacity(0.12), .clear, .indigo.opacity(0.12)],
                                   startPoint: .topTrailing, endPoint: .bottomLeading)
                    LinearGradient(colors: [.white.opacity(0.075), .clear],
                                   startPoint: .top, endPoint: .init(x: 0.5, y: 0.32))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct GlassPreference: View {
    @AppStorage(GlassStrength.preference) private var percent = GlassStrength.standard
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    private var overridden: Bool { reduced || contrast == .increased }
    private var value: Double { percent.isFinite ? min(100, max(0, percent)) : GlassStrength.standard }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Background blur", systemImage: "drop.halffull").font(.body.weight(.medium))
                Spacer()
                Text(overridden ? "Opaque" : value.formatted(.number.precision(.fractionLength(0))) + "%")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button("Reset") { percent = GlassStrength.standard }
                    .buttonStyle(.borderless).disabled(percent == GlassStrength.standard || overridden)
                    .accessibilityLabel("Reset background blur")
            }
            HStack(spacing: 12) {
                Text("Clear")
                Slider(value: Binding(get: { value }, set: { percent = $0 }), in: 0...100, step: 5) {
                    Text("Background blur")
                }
                .labelsHidden()
                .accessibilityValue(Text("\(Int(value)) percent"))
                Text("Frosted")
            }
            .font(.callout).foregroundStyle(.secondary)
            .disabled(overridden)
            if overridden {
                Text("Your macOS accessibility settings keep this background opaque.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A non-sampling surface above the shared window backdrop.
struct NotchSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.white.opacity(0.065), in: outline)
            .overlay(outline.strokeBorder(
                LinearGradient(colors: [.white.opacity(contrast == .increased ? 0.6 : 0.21),
                                        .white.opacity(contrast == .increased ? 0.35 : 0.075)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: contrast == .increased ? 1.25 : 0.75))
    }
}

extension View {
    func notchSurface(radius: CGFloat = 16) -> some View {
        modifier(NotchSurface(radius: radius))
    }
}
