import AppKit
import FireflyCore
import SwiftUI

struct PopoverView: View {
    let store: QuotaStore
    let updater: UpdateManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if !store.availableTabs.isEmpty {
                tabStrip
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            if let statusBanner = updaterInlineBanner {
                statusBanner
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }

            // Fixed-frame scrollable middle region: switching tabs or collapsing cards never resizes the
            // popover NSWindow, completely eliminating window-resize flicker and blank top gaps.
            ScrollView(.vertical, showsIndicators: false) {
                contentBody
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
            .transaction { $0.animation = nil }

            Rectangle()
                .fill(QuotaPalette.hairline(colorScheme))
                .frame(height: 0.5)

            footerBar
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .frame(width: 356, height: 476)
        .background {
            ZStack {
                VisualEffectBackdrop(material: .popover, blendingMode: .behindWindow, state: .active)
                QuotaPalette.canvasTint(colorScheme)
            }
        }
        .onAppear {
            store.startIfNeeded()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))

            Text("Firefly")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            // Lavender update pill appears cleanly in header when a new release is ready
            if case .available(let info) = updater.status {
                Button {
                    Task { await updater.installAvailableUpdate() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("更新 v\(info.version)")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(QuotaPalette.indigo(colorScheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(QuotaPalette.indigo(colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.10))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(QuotaPalette.indigo(colorScheme).opacity(0.28), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("一键下载安装 Firefly v\(info.version)")
            }

            // Remaining / Used quick pill
            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    store.displayMode = store.displayMode == .remaining ? .used : .remaining
                }
            } label: {
                Text(store.displayMode.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(QuotaPalette.subtleSurface(colorScheme))
                    )
            }
            .buttonStyle(.plain)
            .help("点击切换「剩余 / 已用」显示")

            // Refresh icon button
            Button {
                Task { await store.refresh(force: true) }
            } label: {
                ZStack {
                    if store.isRefreshing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
            .help("立即刷新全部已安装 Agent 额度")
            .accessibilityLabel("刷新额度")

            // Compact settings / update menu
            Menu {
                Section("自动刷新间隔") {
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
                }
                Divider()
                Button("检查更新（v\(updater.currentVersion)）") {
                    Task { await updater.checkForUpdates(userInitiated: true) }
                }
                .disabled(updater.status.isBusy)
                Button("打开 GitHub Releases") {
                    if let url = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("刷新频率与检查更新")
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 4) {
            ForEach(store.availableTabs, id: \.self) { tab in
                let selected = store.selectedTab == tab
                Button {
                    store.selectedTab = tab
                } label: {
                    Text(tab.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? QuotaPalette.cardFill(colorScheme) : Color.clear)
                                .shadow(
                                    color: selected ? Color.black.opacity(colorScheme == .dark ? 0.25 : 0.06) : .clear,
                                    radius: 2,
                                    y: 1
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? QuotaPalette.cardBorder(colorScheme) : Color.clear, lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var updaterInlineBanner: AnyView? {
        switch updater.status {
        case .idle, .available:
            return nil
        case .checking:
            return AnyView(inlineStatusRow(spinning: true, text: "正在检查新版本…"))
        case .upToDate:
            return AnyView(inlineStatusRow(spinning: false, text: "已是最新版本 v\(updater.currentVersion)"))
        case .downloading(let ver):
            return AnyView(inlineStatusRow(spinning: true, text: "正在下载 Firefly v\(ver)…"))
        case .installing(let ver):
            return AnyView(inlineStatusRow(spinning: true, text: "正在安装 v\(ver) 并重启…"))
        case .error(let msg):
            return AnyView(
                HStack(spacing: 6) {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("重试") {
                        Task { await updater.checkForUpdates(userInitiated: true) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.09))
                )
            )
        }
    }

    private func inlineStatusRow(spinning: Bool, text: String) -> some View {
        HStack(spacing: 6) {
            if spinning {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(QuotaPalette.subtleSurface(colorScheme))
        )
    }

    @ViewBuilder
    private var contentBody: some View {
        if store.installedProviders.isEmpty && store.snapshot == nil {
            emptyInstalledCard
        } else if store.visibleProviders.isEmpty && store.isRefreshing {
            loadingCard
        } else if store.visibleProviders.isEmpty {
            emptyStateCard
        } else {
            VStack(spacing: 12) {
                ForEach(store.visibleProviders) { providerSnapshot in
                    ProviderSectionView(
                        providerSnapshot: providerSnapshot,
                        store: store
                    )
                }
            }
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在读取已安装 Agent 额度…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(14)
        .background(cardBackground)
    }

    private var emptyInstalledCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("未检测到已安装的 Agent CLI")
                .font(.system(size: 12.5, weight: .semibold))
            Text("支持自动发现本机的 agy、codex、claude 命令。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardBackground)
    }

    private var emptyStateCard: some View {
        HStack {
            Text("暂无额度数据")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Button("立即刷新") {
                Task { await store.refresh(force: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(QuotaPalette.cardFill(colorScheme))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(QuotaPalette.cardBorder(colorScheme), lineWidth: 0.75)
            )
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(
                store.isRefreshing
                    ? "正在更新…"
                    : QuotaTimeFormatter.formatRelativeUpdate(store.snapshot?.fetchedAt, now: store.now)
            )
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)

            Spacer()

            Text(store.cadence.shortLabel)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.tertiary)

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
    }
}

/// One CLI provider section: quiet header row above a clean elevated white card.
private struct ProviderSectionView: View {
    let providerSnapshot: ProviderQuotaSnapshot
    let store: QuotaStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let sectionKey = "provider:\(providerSnapshot.provider.rawValue)"
        let collapsed = store.isCollapsed(sectionKey)

        VStack(alignment: .leading, spacing: 6) {
            // Section header above card
            HStack(spacing: 6) {
                Button {
                    store.toggleCollapse(sectionKey)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: providerSymbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Text(providerSnapshot.provider.sectionHeader)
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)

                        if providerSnapshot.groups.count > 1 {
                            Text("\(providerSnapshot.groups.count)")
                                .font(.system(size: 10, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(QuotaPalette.subtleSurface(colorScheme))
                                )
                                .fixedSize()
                        }

                        Spacer(minLength: 8)

                        if collapsed {
                            Text(collapsedProviderSummary)
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else if let meta = headerMetadataText {
                            Text(meta)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(meta)
                        }

                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(collapsed ? -90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            if !collapsed {
                VStack(spacing: 0) {
                    if let err = store.providerErrors[providerSnapshot.provider], providerSnapshot.groups.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer()
                        }
                        .padding(12)
                    } else {
                        ForEach(Array(providerSnapshot.groups.enumerated()), id: \.element.id) { idx, group in
                            if idx > 0 {
                                Rectangle()
                                    .fill(QuotaPalette.hairline(colorScheme))
                                    .frame(height: 0.5)
                                    .padding(.horizontal, 12)
                            }
                            GroupBlockView(
                                group: group,
                                account: providerSnapshot.account,
                                store: store,
                                showGroupHeader: providerSnapshot.groups.count > 1 || group.subtitle != nil
                            )
                        }

                        if let err = store.providerErrors[providerSnapshot.provider] {
                            Rectangle()
                                .fill(QuotaPalette.hairline(colorScheme))
                                .frame(height: 0.5)
                                .padding(.horizontal, 12)
                            Text("上次刷新失败（已保留缓存）：\(err)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(QuotaPalette.cardFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(QuotaPalette.cardBorder(colorScheme), lineWidth: 0.75)
                )
            }
        }
    }

    private var providerSymbol: String {
        switch providerSnapshot.provider {
        case .antigravity: return "sparkles"
        case .codex: return "terminal"
        case .claudeCode: return "chevron.left.forwardslash.chevron.right"
        }
    }

    private var headerMetadataText: String? {
        let accountShownInSingleGroup = providerSnapshot.groups.count == 1
            && providerSnapshot.groups.first?.subtitle == providerSnapshot.account
        let rawAccount = accountShownInSingleGroup ? nil : providerSnapshot.account?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccount = (rawAccount?.isEmpty == false) ? rawAccount : nil
        let rawPlan = providerSnapshot.plan?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPlan = (rawPlan?.isEmpty == false) ? rawPlan : nil

        switch (cleanAccount, cleanPlan) {
        case (let acct?, let plan?):
            return "\(acct) · \(plan)"
        case (let acct?, nil):
            return acct
        case (nil, let plan?):
            return plan
        case (nil, nil):
            return nil
        }
    }

    private var collapsedProviderSummary: String {
        let ws = providerSnapshot.allWindows
        if ws.isEmpty {
            return providerSnapshot.statusNote != nil ? (providerSnapshot.plan ?? "按量") : "无数据"
        }
        return ws.prefix(2)
            .map { "\($0.kind.shortTag) \($0.formattedPercent(mode: store.displayMode))" }
            .joined(separator: " / ")
    }
}

/// Individual model-pool block inside a provider's white card (supports folding).
private struct GroupBlockView: View {
    let group: QuotaGroup
    let account: String?
    let store: QuotaStore
    let showGroupHeader: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let groupKey = "group:\(group.id)"
        let collapsed = showGroupHeader && store.isCollapsed(groupKey)

        VStack(alignment: .leading, spacing: 8) {
            if showGroupHeader {
                Button {
                    store.toggleCollapse(groupKey)
                } label: {
                    HStack(spacing: 5) {
                        Text(group.subtitle ?? group.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(collapsed ? -90 : 0))

                        Spacer()

                        if collapsed {
                            Text(collapsedSummary)
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !collapsed {
                if let note = group.statusNote, group.windows.isEmpty {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else if group.allNotStarted {
                    Text("本周期尚未使用")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    windowsGrid

                    if let chartWindow = primaryChartWindow {
                        BurnDownChartView(
                            window: chartWindow,
                            points: store.cyclePoints(for: chartWindow, account: account),
                            mode: store.displayMode,
                            now: store.now
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var windowsGrid: some View {
        let ws = group.windows
        if ws.count == 2 {
            // Side-by-side 2-column compact bars (matching clean horizontal density)
            HStack(alignment: .top, spacing: 12) {
                CompactWindowBar(window: ws[0], mode: store.displayMode, now: store.now)
                CompactWindowBar(window: ws[1], mode: store.displayMode, now: store.now)
            }
        } else {
            VStack(spacing: 9) {
                ForEach(ws) { window in
                    CompactWindowBar(window: window, mode: store.displayMode, now: store.now)
                }
            }
        }
    }

    private var collapsedSummary: String {
        if group.allNotStarted { return "未使用" }
        return group.windows.prefix(2)
            .map { $0.formattedPercent(mode: store.displayMode) }
            .joined(separator: " / ")
    }

    private var primaryChartWindow: QuotaWindow? {
        if let monthly = group.windows.first(where: { $0.kind == .monthly && !$0.isNotStarted }) {
            return monthly
        }
        if let weekly = group.windows.first(where: { $0.kind == .weekly && !$0.isNotStarted }) {
            return weekly
        }
        return group.windows.first(where: { !$0.isNotStarted })
    }
}

private struct CompactWindowBar: View {
    let window: QuotaWindow
    let mode: QuotaDisplayMode
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(window.kind.shortTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Text("\(mode.label) \(window.formattedPercent(mode: mode))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            GeometryReader { geo in
                let fraction = max(0, min(1, window.displayedPercent(mode: mode) / 100))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(QuotaPalette.track(colorScheme))

                    Capsule()
                        .fill(
                            window.isNotStarted
                                ? Color.secondary.opacity(0.28)
                                : QuotaPalette.barColor(remaining: window.remainingPercent, scheme: colorScheme)
                        )
                        .frame(width: max(fraction > 0 ? 3 : 0, geo.size.width * fraction))
                }
            }
            .frame(height: 4)

            Text(resetText)
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var resetText: String {
        guard let resetsAt = window.resetsAt else { return "尚未开始" }
        let remaining = resetsAt.timeIntervalSince(now)
        if remaining <= 60 { return "即将重置" }
        return "\(QuotaTimeFormatter.formatResetClock(resetsAt, now: now)) 重置（\(QuotaTimeFormatter.formatCompactDuration(remaining))）"
    }
}
