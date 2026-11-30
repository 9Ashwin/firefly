import AgyQuotaCore
import SwiftUI

/// Compact burn-down curve showing a quota window's current cycle against an even-pace reference line.
struct BurnDownChartView: View {
    let window: QuotaWindow
    let points: [QuotaPoint]
    let mode: QuotaDisplayMode
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let start = window.startsAt, let end = window.resetsAt, end > start {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(window.kind.shortTitle)趋势")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let paceText = paceSummary(start: start, end: end) {
                        Text(paceText.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(paceText.color)
                    }
                }

                Canvas { context, size in
                    let padY: CGFloat = 3
                    let plotH = max(1, size.height - padY * 2)
                    let span = end.timeIntervalSince(start)

                    func xPos(for date: Date) -> CGFloat {
                        let ratio = max(0, min(1, date.timeIntervalSince(start) / span))
                        return CGFloat(ratio) * size.width
                    }

                    func yPos(forRemaining remaining: Double) -> CGFloat {
                        let val = mode == .remaining ? remaining : (100 - remaining)
                        let clamped = max(0, min(100, val))
                        return padY + (1 - CGFloat(clamped / 100)) * plotH
                    }

                    // Dashed even-burn reference diagonal
                    var refPath = Path()
                    let refStartY = yPos(forRemaining: 100)
                    let refEndY = yPos(forRemaining: 0)
                    refPath.move(to: CGPoint(x: 0, y: refStartY))
                    refPath.addLine(to: CGPoint(x: size.width, y: refEndY))
                    context.stroke(
                        refPath,
                        with: .color(referenceColor),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )

                    // Build plotted coordinates: start at 100% remaining if first observation is later in cycle
                    var plotted: [CGPoint] = []
                    let sorted = points.sorted { $0.at < $1.at }

                    if let first = sorted.first {
                        if first.at.timeIntervalSince(start) > 120 {
                            plotted.append(CGPoint(x: 0, y: yPos(forRemaining: 100)))
                        }
                        for pt in sorted {
                            plotted.append(CGPoint(x: xPos(for: pt.at), y: yPos(forRemaining: pt.left)))
                        }
                        let currentX = xPos(for: now)
                        let currentY = yPos(forRemaining: window.remainingPercent)
                        if let lastPt = plotted.last, currentX > lastPt.x + 1 {
                            plotted.append(CGPoint(x: currentX, y: currentY))
                        }
                    } else {
                        plotted.append(CGPoint(x: 0, y: yPos(forRemaining: 100)))
                        plotted.append(CGPoint(x: xPos(for: now), y: yPos(forRemaining: window.remainingPercent)))
                    }

                    guard plotted.count >= 2 else { return }

                    let accent = QuotaColorScale.accent(forRemaining: window.remainingPercent)

                    // Soft area fill between actual curve and even-pace baseline
                    var fillPath = Path()
                    fillPath.move(to: plotted[0])
                    for pt in plotted.dropFirst() {
                        fillPath.addLine(to: pt)
                    }
                    let lastX = plotted.last!.x
                    let baselineEndY = refStartY + (refEndY - refStartY) * (lastX / max(1, size.width))
                    fillPath.addLine(to: CGPoint(x: lastX, y: baselineEndY))
                    fillPath.addLine(to: CGPoint(x: plotted[0].x, y: refStartY))
                    fillPath.closeSubpath()

                    context.fill(
                        fillPath,
                        with: .linearGradient(
                            Gradient(colors: [
                                accent.opacity(colorScheme == .dark ? 0.22 : 0.16),
                                accent.opacity(0.02)
                            ]),
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )

                    // Stroke actual trajectory
                    var linePath = Path()
                    linePath.move(to: plotted[0])
                    for pt in plotted.dropFirst() {
                        linePath.addLine(to: pt)
                    }
                    context.stroke(
                        linePath,
                        with: .color(accent),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )

                    // Live endpoint dot
                    if let tip = plotted.last {
                        let dotRect = CGRect(x: tip.x - 2.5, y: tip.y - 2.5, width: 5, height: 5)
                        context.fill(Path(ellipseIn: dotRect), with: .color(accent))
                    }
                }
                .frame(height: 28)
            }
            .padding(.top, 4)
        }
    }

    private var referenceColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.22)
            : Color.black.opacity(0.18)
    }

    private func paceSummary(start: Date, end: Date) -> (label: String, color: Color)? {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return nil }
        let elapsedRatio = max(0, min(1, now.timeIntervalSince(start) / span))
        let expectedRemaining = (1 - elapsedRatio) * 100
        let delta = window.remainingPercent - expectedRemaining

        if abs(delta) < 4 {
            return ("匀速", .secondary)
        }
        if delta > 0 {
            return ("富余 +\(Int(delta.rounded()))%", Color(red: 0.20, green: 0.72, blue: 0.56))
        }
        return ("偏快 \(Int(delta.rounded()))%", Color(red: 0.92, green: 0.58, blue: 0.16))
    }
}
