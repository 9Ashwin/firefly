import AppKit
import FireflyCore
import SwiftUI

/// Native macOS vibrancy backing (`NSVisualEffectView`).
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Clean neutral canvas + crisp cobalt-indigo accent palette with mint burn-down fill.
enum QuotaPalette {
    static func canvasTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.76)
            : Color(red: 0.95, green: 0.95, blue: 0.97).opacity(0.74)
    }

    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.14, green: 0.14, blue: 0.16).opacity(0.92)
            : Color.white.opacity(0.94)
    }

    static func cardBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }

    static func subtleSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.045)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }

    static func indigo(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.48, green: 0.51, blue: 0.98)
            : Color(red: 0.31, green: 0.28, blue: 0.90)
    }

    static func track(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.11)
            : Color(red: 0.91, green: 0.92, blue: 0.94)
    }

    static func barColor(remaining: Double, scheme: ColorScheme) -> Color {
        if remaining <= 12 {
            return scheme == .dark
                ? Color(red: 0.96, green: 0.40, blue: 0.38)
                : Color(red: 0.86, green: 0.22, blue: 0.22)
        }
        if remaining <= 30 {
            return scheme == .dark
                ? Color(red: 0.95, green: 0.66, blue: 0.24)
                : Color(red: 0.82, green: 0.50, blue: 0.08)
        }
        return indigo(scheme)
    }

    static func mintFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.18, green: 0.78, blue: 0.56).opacity(0.18)
            : Color(red: 0.16, green: 0.76, blue: 0.54).opacity(0.16)
    }

    static func lavenderDash(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.58, green: 0.60, blue: 0.96).opacity(0.45)
            : Color(red: 0.55, green: 0.57, blue: 0.94).opacity(0.55)
    }
}

enum PaceStatus {
    case ahead(Int)
    case balanced
    case fast(Int)
    case critical(Int)

    var label: String {
        switch self {
        case .ahead(let pct): return "比匀速省 \(pct)%"
        case .balanced: return "消耗均衡"
        case .fast(let pct): return "比匀速快 \(pct)%"
        case .critical(let pct): return "消耗偏急 +\(pct)%"
        }
    }

    func textColor(_ scheme: ColorScheme) -> Color {
        switch self {
        case .ahead:
            return scheme == .dark
                ? Color(red: 0.32, green: 0.78, blue: 0.56)
                : Color(red: 0.09, green: 0.56, blue: 0.36)
        case .balanced:
            return .secondary
        case .fast:
            return scheme == .dark
                ? Color(red: 0.95, green: 0.66, blue: 0.24)
                : Color(red: 0.80, green: 0.48, blue: 0.06)
        case .critical:
            return scheme == .dark
                ? Color(red: 0.96, green: 0.40, blue: 0.38)
                : Color(red: 0.86, green: 0.22, blue: 0.22)
        }
    }

    static func evaluate(remaining: Double, start: Date, end: Date, now: Date) -> PaceStatus {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return .balanced }
        let elapsedRatio = max(0, min(1, now.timeIntervalSince(start) / span))
        let expectedRemaining = (1 - elapsedRatio) * 100
        let delta = remaining - expectedRemaining
        let absDelta = Int(abs(delta).rounded())

        if absDelta < 4 { return .balanced }
        if delta > 0 { return .ahead(absDelta) }
        if remaining <= 18 || absDelta >= 25 { return .critical(absDelta) }
        return .fast(absDelta)
    }
}
