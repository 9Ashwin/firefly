import AppKit
import AgyQuotaCore

@MainActor
enum MenuBarIconRenderer {
    /// Draws a crisp template NSImage for the macOS menu bar with a compact spark glyph
    /// and two stacked tabular-digit rows (short window on top, long window below).
    static func render(
        windows: [QuotaWindow],
        mode: QuotaDisplayMode,
        isRefreshing: Bool
    ) -> NSImage {
        let rows: [String]
        if windows.isEmpty {
            rows = isRefreshing ? ["···", "···"] : ["AGY", "--"]
        } else if windows.count == 1 {
            rows = [windows[0].formattedPercent(mode: mode)]
        } else {
            rows = [
                windows[0].formattedPercent(mode: mode),
                windows[1].formattedPercent(mode: mode)
            ]
        }

        let barHeight: CGFloat = 22
        let font = NSFont.monospacedDigitSystemFont(ofSize: rows.count > 1 ? 9.5 : 11.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]

        let maxTextWidth = rows
            .map { ceil(($0 as NSString).size(withAttributes: attrs).width) }
            .max() ?? 20

        let iconSize: CGFloat = 13
        let iconGap: CGFloat = 3.5
        let horizontalPad: CGFloat = 2
        let totalWidth = ceil(horizontalPad + iconSize + iconGap + maxTextWidth + horizontalPad)

        let image = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: false) { rect in
            // Draw minimal four-point spark emblem on the left
            let iconRect = NSRect(
                x: horizontalPad,
                y: (rect.height - iconSize) / 2,
                width: iconSize,
                height: iconSize
            )
            drawSparkGlyph(in: iconRect)

            // Draw stacked percentage rows on the right
            let textX = horizontalPad + iconSize + iconGap
            if rows.count == 1 {
                let text = rows[0] as NSString
                let size = text.size(withAttributes: attrs)
                let y = (rect.height - size.height) / 2
                text.draw(at: NSPoint(x: textX, y: y), withAttributes: attrs)
            } else {
                let topText = rows[0] as NSString
                let bottomText = rows[1] as NSString
                let topSize = topText.size(withAttributes: attrs)
                let bottomSize = bottomText.size(withAttributes: attrs)
                let lineGap: CGFloat = -1.5
                let blockHeight = topSize.height + bottomSize.height + lineGap
                let bottomY = (rect.height - blockHeight) / 2
                let topY = bottomY + bottomSize.height + lineGap

                // Right-align stacked digits so "%" lines up vertically
                topText.draw(at: NSPoint(x: textX + (maxTextWidth - topSize.width), y: topY), withAttributes: attrs)
                bottomText.draw(at: NSPoint(x: textX + (maxTextWidth - bottomSize.width), y: bottomY), withAttributes: attrs)
            }

            return true
        }

        image.isTemplate = true
        return image
    }

    private static func drawSparkGlyph(in rect: NSRect) {
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) * 0.46
        let inner = r * 0.28

        let path = NSBezierPath()
        path.move(to: NSPoint(x: cx, y: cy + r))
        path.curve(
            to: NSPoint(x: cx + r, y: cy),
            controlPoint1: NSPoint(x: cx + inner * 0.35, y: cy + inner),
            controlPoint2: NSPoint(x: cx + inner, y: cy + inner * 0.35)
        )
        path.curve(
            to: NSPoint(x: cx, y: cy - r),
            controlPoint1: NSPoint(x: cx + inner, y: cy - inner * 0.35),
            controlPoint2: NSPoint(x: cx + inner * 0.35, y: cy - inner)
        )
        path.curve(
            to: NSPoint(x: cx - r, y: cy),
            controlPoint1: NSPoint(x: cx - inner * 0.35, y: cy - inner),
            controlPoint2: NSPoint(x: cx - inner, y: cy - inner * 0.35)
        )
        path.curve(
            to: NSPoint(x: cx, y: cy + r),
            controlPoint1: NSPoint(x: cx - inner, y: cy + inner * 0.35),
            controlPoint2: NSPoint(x: cx - inner * 0.35, y: cy + inner)
        )
        path.close()
        NSColor.black.setFill()
        path.fill()
    }
}
