import AppKit

@MainActor
enum MenuBarIconRenderer {
    /// Renders a razor-sharp monochrome template silhouette of the geometric Firefly emblem
    /// for the macOS menu bar (automatically tinted white on dark bars and black on light bars).
    static func render() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let cx = rect.midX
            let cy = rect.midY + 0.5

            // Upper pair of sweeping geometric wings (crisp translucent-feel full ink)
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 7.4, tipY: 5.4,
                ctrl1X: 1.4, ctrl1Y: 4.8,
                ctrl2X: 5.2, ctrl2Y: 6.2,
                lowerCtrlX: 6.2, lowerCtrlY: 1.6,
                alpha: 1.0
            )

            // Middle sweeping wing petals (slight alpha contrast gives layered depth in template mode)
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 7.8, tipY: 0.6,
                ctrl1X: 2.6, ctrl1Y: 2.6,
                ctrl2X: 6.2, ctrl2Y: 2.2,
                lowerCtrlX: 5.4, lowerCtrlY: -2.0,
                alpha: 0.72
            )

            // Lower inner petals cradling the lantern core
            drawWingPair(
                cx: cx, cy: cy,
                tipX: 5.6, tipY: -3.2,
                ctrl1X: 2.2, ctrl1Y: -0.2,
                ctrl2X: 4.6, ctrl2Y: -1.4,
                lowerCtrlX: 3.0, lowerCtrlY: -3.6,
                alpha: 0.52
            )

            // Central luminous teardrop lantern core (hollow ring cutout for crisp negative space)
            let outerCore = NSBezierPath()
            outerCore.move(to: NSPoint(x: cx, y: cy - 0.3))
            outerCore.curve(
                to: NSPoint(x: cx, y: cy - 7.3),
                controlPoint1: NSPoint(x: cx + 2.8, y: cy - 2.6),
                controlPoint2: NSPoint(x: cx + 2.4, y: cy - 5.6)
            )
            outerCore.curve(
                to: NSPoint(x: cx, y: cy - 0.3),
                controlPoint1: NSPoint(x: cx - 2.4, y: cy - 5.6),
                controlPoint2: NSPoint(x: cx - 2.8, y: cy - 2.6)
            )
            outerCore.close()

            let innerCutout = NSBezierPath()
            innerCutout.move(to: NSPoint(x: cx, y: cy - 2.2))
            innerCutout.curve(
                to: NSPoint(x: cx, y: cy - 5.5),
                controlPoint1: NSPoint(x: cx + 1.2, y: cy - 3.3),
                controlPoint2: NSPoint(x: cx + 1.0, y: cy - 4.7)
            )
            innerCutout.curve(
                to: NSPoint(x: cx, y: cy - 2.2),
                controlPoint1: NSPoint(x: cx - 1.0, y: cy - 4.7),
                controlPoint2: NSPoint(x: cx - 1.2, y: cy - 3.3)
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
