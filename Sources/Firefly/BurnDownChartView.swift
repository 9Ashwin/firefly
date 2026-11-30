import FireflyCore
import SwiftUI

/// Clean burn-down sparkline: cobalt-indigo trajectory, soft mint fill, lavender dashed even-pace reference.
struct BurnDownChartView: View {
    let window: QuotaWindow
    let points: [QuotaPoint]
    let mode: QuotaDisplayMode
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let start = window.startsAt, let end = window.resetsAt, end > start {
            let pace = PaceStatus.evaluate(remaining: window.remainingPercent, start: start, end: end, now: now)
            let lineColor = QuotaPalette.barColor(remaining: window.remainingPercent, scheme: colorScheme)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(window.kind.shortTitle)趋势")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text(pace.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(pace.textColor(colorScheme))
                }

                Canvas { context, size in
                    let padX: CGFloat = 2.5
                    let padY: CGFloat = 3.5
                    let plotW = max(1, size.width - padX * 2)
                    let plotH = max(1, size.height - padY * 2)
                    let span = end.timeIntervalSince(start)

                    func xPos(for date: Date) -> CGFloat {
                        let ratio = max(0, min(1, date.timeIntervalSince(start) / span))
                        return padX + CGFloat(ratio) * plotW
                    }

                    func yPos(forRemaining remaining: Double) -> CGFloat {
                        let val = mode == .remaining ? remaining : (100 - remaining)
                        let clamped = max(0, min(100, val))
                        return padY + (1 - CGFloat(clamped / 100)) * plotH
                    }

                    let refStartY = yPos(forRemaining: 100)
                    let refEndY = yPos(forRemaining: 0)

                    // Lavender-indigo dashed even-burn diagonal
                    var refPath = Path()
                    refPath.move(to: CGPoint(x: padX, y: refStartY))
                    refPath.addLine(to: CGPoint(x: padX + plotW, y: refEndY))
                    context.stroke(
                        refPath,
                        with: .color(QuotaPalette.lavenderDash(colorScheme)),
                        style: StrokeStyle(lineWidth: 1, dash: [3.5, 3])
                    )

                    let startPoint = CGPoint(x: padX, y: refStartY)
                    let livePoint = CGPoint(x: max(padX, xPos(for: now)), y: yPos(forRemaining: window.remainingPercent))

                    var plotted: [CGPoint] = [startPoint]
                    for pt in points.sorted(by: { $0.at < $1.at }) {
                        let px = xPos(for: pt.at)
                        let py = yPos(forRemaining: pt.left)
                        if px > plotted.last!.x + 1.5 {
                            plotted.append(CGPoint(x: px, y: py))
                        }
                    }
                    if livePoint.x > plotted.last!.x + 0.5 || abs(livePoint.y - plotted.last!.y) > 0.5 {
                        plotted.append(livePoint)
                    }

                    if plotted.count >= 2, livePoint.x > padX + 2 {
                        let progressRatio = (livePoint.x - padX) / plotW
                        let expectedYAtNow = refStartY + (refEndY - refStartY) * progressRatio

                        var fillPath = Path()
                        fillPath.move(to: plotted[0])
                        for pt in plotted.dropFirst() {
                            fillPath.addLine(to: pt)
                        }
                        fillPath.addLine(to: CGPoint(x: livePoint.x, y: expectedYAtNow))
                        fillPath.addLine(to: startPoint)
                        fillPath.closeSubpath()

                        let fillColor: Color
                        switch pace {
                        case .fast, .critical:
                            fillColor = pace.textColor(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.12)
                        default:
                            fillColor = QuotaPalette.mintFill(colorScheme)
                        }
                        context.fill(fillPath, with: .color(fillColor))

                        var linePath = Path()
                        linePath.move(to: plotted[0])
                        for pt in plotted.dropFirst() {
                            linePath.addLine(to: pt)
                        }
                        context.stroke(
                            linePath,
                            with: .color(lineColor),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                        )
                    }

                    let dotRect = CGRect(x: livePoint.x - 2.25, y: livePoint.y - 2.25, width: 4.5, height: 4.5)
                    context.fill(Path(ellipseIn: dotRect), with: .color(lineColor))
                }
                .frame(height: 24)
            }
            .padding(.top, 4)
        }
    }
}
