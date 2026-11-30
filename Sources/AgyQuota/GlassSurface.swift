import AppKit
import SwiftUI

/// Native macOS vibrancy backing (`NSVisualEffectView`) for authentic frosted glass.
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Translucent card container with hairline border and subtle top edge highlight.
struct GlassCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .overlay(alignment: .top) {
                if colorScheme == .dark {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.08), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            ),
                            lineWidth: 1
                        )
                }
            }
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: colorScheme == .dark ? 8 : 4,
                x: 0,
                y: 2
            )
    }

    private var cardFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color.white.opacity(0.62)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.08)
    }
}

enum QuotaColorScale {
    /// Returns semantic tint based on remaining percentage (always evaluates health by remaining quota).
    static func accent(forRemaining remaining: Double) -> Color {
        if remaining <= 15 {
            return Color(red: 0.92, green: 0.30, blue: 0.28) // coral red
        }
        if remaining <= 40 {
            return Color(red: 0.92, green: 0.62, blue: 0.16) // warm amber
        }
        return Color(red: 0.20, green: 0.72, blue: 0.56) // crisp emerald-teal
    }
}
