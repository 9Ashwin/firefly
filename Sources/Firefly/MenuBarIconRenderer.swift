import AppKit

@MainActor
enum MenuBarIconRenderer {
    /// Pre-rendered template frames for a smooth, zero-allocation 0.66s wing-flutter animation.
    static let restImage: NSImage = render(wingLift: 0, bobY: 0, corePulse: 0)

    static let flutterFrames: [NSImage] = {
        let count = 22
        return (0..<count).map { idx in
            let t = Double(idx) / Double(count - 1)
            let lift = keyframed(wingKeyframes, at: t)
            let bob = keyframed(bobKeyframes, at: t)
            let pulse = max(0, sin(t * .pi))
            return render(wingLift: CGFloat(lift), bobY: CGFloat(bob), corePulse: CGFloat(pulse))
        }
    }()

    private static let wingKeyframes: [(t: Double, v: Double)] = [
        (0.00, 0.00),
        (0.14, 1.00),
        (0.30, -0.35),
        (0.48, 0.78),
        (0.66, -0.22),
        (0.82, 0.28),
        (1.00, 0.00)
    ]

    private static let bobKeyframes: [(t: Double, v: Double)] = [
        (0.00, 0.00),
        (0.20, 1.15),
        (0.45, -0.45),
        (0.70, 0.55),
        (1.00, 0.00)
    ]

    private static func keyframed(_ keys: [(t: Double, v: Double)], at t: Double) -> Double {
        guard keys.count >= 2 else { return 0 }
        for i in 0..<(keys.count - 1) {
            let a = keys[i]
            let b = keys[i + 1]
            if t >= a.t && t <= b.t {
                let u = (t - a.t) / max(0.0001, b.t - a.t)
                // Smooth cubic ease-in-out
                let eased = u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
                return a.v + (b.v - a.v) * eased
            }
        }
        return 0
    }

    /// Renders a razor-sharp monochrome template silhouette of the geometric Firefly emblem.
    static func render(wingLift: CGFloat = 0, bobY: CGFloat = 0, corePulse: CGFloat = 0) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let cx = rect.midX
            let cy = rect.midY + 0.5 + bobY

            // Upper sweeping wings flutter upward & slightly inward
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 7.4 - wingLift * 1.1, tipY: 5.4 + wingLift * 2.1,
                ctrl1X: 1.4, ctrl1Y: 4.8 + wingLift * 1.3,
                ctrl2X: 5.2 - wingLift * 0.7, ctrl2Y: 6.2 + wingLift * 1.8,
                lowerCtrlX: 6.2 - wingLift * 0.6, lowerCtrlY: 1.6 + wingLift * 1.1,
                alpha: 1.0
            )

            // Middle sweeping wing petals follow with gentle secondary lag
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 7.8 - wingLift * 0.7, tipY: 0.6 + wingLift * 1.4,
                ctrl1X: 2.6, ctrl1Y: 2.6 + wingLift * 0.8,
                ctrl2X: 6.2 - wingLift * 0.5, ctrl2Y: 2.2 + wingLift * 1.1,
                lowerCtrlX: 5.4 - wingLift * 0.4, lowerCtrlY: -2.0 + wingLift * 0.8,
                alpha: 0.72
            )

            // Lower inner petals cradling the lantern core
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 5.6 - wingLift * 0.3, tipY: -3.2 + wingLift * 0.6,
                ctrl1X: 2.2, ctrl1Y: -0.2 + wingLift * 0.3,
                ctrl2X: 4.6 - wingLift * 0.2, ctrl2Y: -1.4 + wingLift * 0.4,
                lowerCtrlX: 3.0, lowerCtrlY: -3.6 + wingLift * 0.25,
                alpha: 0.52
            )

            // Central pointed teardrop lantern core (subtly swells/glows during flutter)
            let scale = 1.0 + corePulse * 0.08
            let outerCore = NSBezierPath()
            outerCore.move(to: NSPoint(x: cx, y: cy - 0.3))
            outerCore.curve(
                to: NSPoint(x: cx, y: cy - 7.3 * scale),
                controlPoint1: NSPoint(x: cx + 2.8 * scale, y: cy - 2.6 * scale),
                controlPoint2: NSPoint(x: cx + 2.4 * scale, y: cy - 5.6 * scale)
            )
            outerCore.curve(
                to: NSPoint(x: cx, y: cy - 0.3),
                controlPoint1: NSPoint(x: cx - 2.4 * scale, y: cy - 5.6 * scale),
                controlPoint2: NSPoint(x: cx - 2.8 * scale, y: cy - 2.6 * scale)
            )
            outerCore.close()

            let innerScale = max(0.55, 1.0 - corePulse * 0.28)
            let innerCutout = NSBezierPath()
            innerCutout.move(to: NSPoint(x: cx, y: cy - 2.2))
            innerCutout.curve(
                to: NSPoint(x: cx, y: cy - 2.2 - 3.3 * innerScale),
                controlPoint1: NSPoint(x: cx + 1.2 * innerScale, y: cy - 2.2 - 1.1 * innerScale),
                controlPoint2: NSPoint(x: cx + 1.0 * innerScale, y: cy - 2.2 - 2.5 * innerScale)
            )
            innerCutout.curve(
                to: NSPoint(x: cx, y: cy - 2.2),
                controlPoint1: NSPoint(x: cx - 1.0 * innerScale, y: cy - 2.2 - 2.5 * innerScale),
                controlPoint2: NSPoint(x: cx - 1.2 * innerScale, y: cy - 2.2 - 1.1 * innerScale)
            )
            innerCutout.close()

            outerCore.append(innerCutout)
            outerCore.windingRule = .evenOdd
            NSColor.black.setFill()
            outerCore.fill()

            return true
        }

        image.isTemplate = true
        return image
    }

    private static func drawWingPair(
        cx: CGFloat, cy: CGFloat,
        tipX: CGFloat, tipY: CGFloat,
        ctrl1X: CGFloat, ctrl1Y: CGFloat,
        ctrl2X: CGFloat, ctrl2Y: CGFloat,
        lowerCtrlX: CGFloat, lowerCtrlY: CGFloat,
        alpha: CGFloat
    ) {
        NSColor.black.withAlphaComponent(alpha).setFill()
        for sign in [-1.0, 1.0] as [CGFloat] {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: cx, y: cy))
            path.curve(
                to: NSPoint(x: cx + sign * tipX, y: cy + tipY),
                controlPoint1: NSPoint(x: cx + sign * ctrl1X, y: cy + ctrl1Y),
                controlPoint2: NSPoint(x: cx + sign * ctrl2X, y: cy + ctrl2Y)
            )
            path.curve(
                to: NSPoint(x: cx, y: cy),
                controlPoint1: NSPoint(x: cx + sign * lowerCtrlX, y: cy + lowerCtrlY),
                controlPoint2: NSPoint(x: cx + sign * (lowerCtrlX * 0.45), y: cy + lowerCtrlY * 0.5)
            )
            path.close()
            path.fill()
        }
    }
}
