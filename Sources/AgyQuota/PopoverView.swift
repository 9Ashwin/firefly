import AppKit
import AgyQuotaCore
import SwiftUI

struct PopoverView: View {
    let store: QuotaStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            Divider().opacity(colorScheme == .dark ? 0.16 : 0.12)

            VStack(spacing: 10) {
                if let error = store.lastError {
                    errorBanner(message: error)
                }

                if let snapshot = store.snapshot {
                    ForEach(snapshot.groups) { group in
                        GroupQuotaCard(
                            group: group,
                            store: store
                        )
                    }
                } else if store.isRefreshing {
                    loadingPlaceholder
                } else {
                    emptyPlaceholder
                }
            }
            .padding(12)

            Divider().opacity(colorScheme == .dark ? 0.16 : 0.12)

            footerBar
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .frame(width: 344)
        .background {
            ZStack {
                VisualEffectBackdrop(material: .popover, blendingMode: .behindWindow, state: .active)
                adaptiveTintOverlay
            }
        }
        .onAppear {
            store.startIfNeeded()
        }
    }

    private var adaptiveTintOverlay: some View {
        (colorScheme == .dark
            ? Color(white: 0.09).opacity(0.68)
            : Color(white: 0.97).opacity(0.66))
            .overlay(
                RoundedRectangle(cornerRadius: 0)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
                        lineWidth: 0.5
                    )
            )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text("AgyQuota")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            // Remaining / Used toggle pill
            HStack(spacing: 2) {
                ForEach(QuotaDisplayMode.allCases, id: \.self) { mode in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            store.displayMode = mode
                        }
                    } label: {
                        Text(mode.label)
                            .font(.system(size: 11, weight: store.displayMode == mode ? .semibold : .regular))
                            .foregroundStyle(store.displayMode == mode ? .primary : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(
                                        store.displayMode == mode
                                            ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.92))
                                            : Color.clear
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06))
            )

            // Manual refresh button
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                ZStack {
                    Circle()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                    if store.isRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
            .help("立即刷新额度（调用 agy -p \"/usage\"）")
        }
    }

    private func errorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }

    private var loadingPlaceholder: some View {
        GlassCard {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在读取 agy 额度…")
                        .font(.system(size: 12, weight: .medium))
                    Text("通过官方 agy -p \"/usage\" 获取")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private var emptyPlaceholder: some View {
        GlassCard {
            VStack(spacing: 8) {
                Text("暂无额度数据")
                    .font(.system(size: 12, weight: .medium))
                Button("立即获取") {
                    Task { await store.refresh(force: true) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
                Text(
                    store.isRefreshing
                        ? "正在刷新…"
                        : QuotaTimeFormatter.formatRelativeUpdate(store.snapshot?.fetchedAt, now: store.now)
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                ForEach(RefreshCadence.allCases) { option in
                    Button {
                        store.cadence = option
                    } label: {
                        HStack {
                            Text(option.label)
                            if store.cadence == option {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.system(size: 10))
                    Text(store.cadence.shortLabel)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("自动刷新间隔")

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 2)
        }
    }

    private var statusDotColor: Color {
        if store.isRefreshing { return .blue }
        if store.lastError != nil { return .orange }
        return store.snapshot != nil ? Color(red: 0.20, green: 0.72, blue: 0.56) : .gray
    }
}

private struct GroupQuotaCard: View {
    let group: QuotaGroup
    let store: QuotaStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                // Card header
                HStack(spacing: 6) {
                    Text(group.displayName.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(.secondary)

                    Spacer()

                    if group.allNotStarted {
                        Text("本周期未使用")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                            )
                    } else {
                        // Compact mini ring summary for active windows
                        HStack(spacing: 8) {
                            ForEach(group.windows) { window in
                                MiniRingBadge(
                                    label: window.kind.shortTag,
                                    remaining: window.remainingPercent,
                                    displayedPercent: window.displayedPercent(mode: store.displayMode)
                                )
                            }
                        }
                    }
                }

                // Individual window rows
                VStack(spacing: 9) {
                    ForEach(group.windows) { window in
                        WindowProgressRow(
                            window: window,
                            mode: store.displayMode,
                            now: store.now
                        )
                    }
                }

                // Burn-down sparkline for the primary active long window (prefers weekly if started, else 5h)
                if let chartWindow = primaryChartWindow {
                    Divider().opacity(colorScheme == .dark ? 0.14 : 0.10)
                    BurnDownChartView(
                        window: chartWindow,
                        points: store.cyclePoints(for: chartWindow),
                        mode: store.displayMode,
                        now: store.now
                    )
                }
            }
        }
    }

    private var primaryChartWindow: QuotaWindow? {
        if let weekly = group.windows.first(where: { $0.kind == .weekly && !$0.isNotStarted }) {
            return weekly
        }
        return group.windows.first(where: { !$0.isNotStarted })
    }
}

private struct WindowProgressRow: View {
    let window: QuotaWindow
    let mode: QuotaDisplayMode
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.kind.shortTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                Text("\(mode.label) \(window.formattedPercent(mode: mode))")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(window.isNotStarted ? .secondary : .primary)
            }

            // Slim translucent track + semantic bar
            GeometryReader { geo in
                let fraction = max(0, min(1, window.displayedPercent(mode: mode) / 100))
                let barColor = window.isNotStarted
                    ? Color.secondary.opacity(0.35)
                    : QuotaColorScale.accent(forRemaining: window.remainingPercent)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))

                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fraction > 0 ? 4 : 0, geo.size.width * fraction))
                        .animation(.easeOut(duration: 0.25), value: fraction)
                }
            }
            .frame(height: 5)

            HStack {
                Text(window.isNotStarted ? "尚未触发周期" : "重置 \(QuotaTimeFormatter.formatResetSummary(window.resetsAt, now: now))")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}

private struct MiniRingBadge: View {
    let label: String
    let remaining: Double
    let displayedPercent: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(
                        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10),
                        lineWidth: 2
                    )
                Circle()
                    .trim(from: 0, to: max(0, min(1, displayedPercent / 100)))
                    .stroke(
                        QuotaColorScale.accent(forRemaining: remaining),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)

            Text(label)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}
