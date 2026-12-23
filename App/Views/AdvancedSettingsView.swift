import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NetworkAndResolverView: View {
    var model: VPNModel

    @State private var validationError: String?
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    private func t(_ text: LocalizedText) -> String { text.localized(in: model.settings.language) }

    private var resolverSubtitle: String {
        if model.settings.doNotSetDNS { return t("保留系统 DNS") }
        let selectedID = model.settings.selectedDNSID
        if selectedID == "adguard" { return t("AdGuard 去广告加密") }
        if selectedID == "google" { return t("Google 加密解析") }
        if let entry = model.settings.customDNSEntries.first(where: { $0.id.uuidString == selectedID }) {
            return entry.name
        }
        let trimmed = model.settings.customDNS.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return t("自动无日志加密 (Quad9)") }
        if trimmed.contains("adguard") { return t("AdGuard 去广告加密") }
        if trimmed.contains("dns.google") { return t("Google 加密解析") }
        if let first = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "," }).first {
            let text = String(first)
            if let host = URLComponents(string: text)?.host, !host.isEmpty { return host }
            return text
        }
        return trimmed
    }

    private var isDefaultResolver: Bool {
        !model.settings.doNotSetDNS && model.settings.selectedDNSID == "quad9" && model.settings.customDNS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            SettingsBentoBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: SettingsBentoMetrics.sectionSpacing) {
                    SettingsBentoSection(title: t("DNS 与网络")) {
                        NavigationLink {
                            ResolverSettingsView(model: model)
                        } label: {
                            HStack(spacing: 12) {
                                SettingsGlassBadge(systemName: "server.rack", tint: .teal)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t("解析服务器"))
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(Color(.label))
                                    Text(resolverSubtitle)
                                        .font(.caption)
                                        .foregroundStyle(Color(.secondaryLabel))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(t(model.settings.doNotSetDNS ? "系统" : (isDefaultResolver ? "默认" : "自定义")))
                                    .font(.subheadline)
                                    .foregroundStyle(Color(.secondaryLabel))
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(.tertiaryLabel))
                            }
                            .padding(.horizontal, SettingsBentoMetrics.rowHorizontalPadding)
                            .padding(.vertical, SettingsBentoMetrics.rowVerticalPadding)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(DSTactileButtonStyle())
                        .accessibilityIdentifier("resolverRow")

                        SettingsHairlineDivider()

                        HStack(spacing: 12) {
                            SettingsGlassBadge(systemName: "globe", tint: .pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("网络类型"))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color(.label))
                                if model.active && model.settings.addressFamily != model.effectiveSettings.addressFamily {
                                    Text(t("将于断开重连后生效"))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 2) {
                                ForEach(IPAddressFamily.allCases) { family in
                                    let selected = model.settings.addressFamily == family
                                    Button {
                                        guard model.canChangeProtocol, model.settings.addressFamily != family else { return }
                                        DSHaptics.selection()
                                        var value = model.settings
                                        value.addressFamily = family
                                        apply(value)
                                    } label: {
                                        Text(family.label)
                                            .font(.caption.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? .white : Color(.secondaryLabel))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(selected ? DSTheme.sapphire : Color.clear)
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(DSTactileButtonStyle())
                                    .disabled(!model.canChangeProtocol)
                                }
                            }
                            .padding(3)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isDark ? Color.white.opacity(0.08) : Color(.tertiarySystemFill))
                            )
                            .opacity(model.canChangeProtocol ? 1 : 0.45)
                            .accessibilityIdentifier("addressFamilyPicker")
                        }
                        .padding(.horizontal, SettingsBentoMetrics.rowHorizontalPadding)
                        .padding(.vertical, SettingsBentoMetrics.rowVerticalPadding)

                        SettingsHairlineDivider()

                        HStack(spacing: 12) {
                            SettingsGlassBadge(systemName: "bolt.shield.fill", tint: DSTheme.emerald)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("断网自动重连"))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color(.label))
                                Text(t("切网或系统回收后自动重连，无需打开应用"))
                                    .font(.caption)
                                    .foregroundStyle(Color(.secondaryLabel))
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Toggle(t("断网自动重连"), isOn: Binding(
                                get: { model.settings.onDemandEnabled },
                                set: { enabled in
                                    var value = model.settings
                                    value.onDemandEnabled = enabled
                                    apply(value)
                                }
                            ))
                            .labelsHidden()
                            .tint(DSTheme.sapphire)
                            .accessibilityIdentifier("onDemandToggle")
                        }
                        .padding(.horizontal, SettingsBentoMetrics.rowHorizontalPadding)
                        .padding(.vertical, SettingsBentoMetrics.rowVerticalPadding)
                    }

                }
                .padding(.horizontal, SettingsBentoMetrics.horizontalPadding)
                .padding(.top, SettingsBentoMetrics.topPadding)
                .padding(.bottom, SettingsBentoMetrics.bottomPadding)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(t("网络与解析"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            t("设置提示"),
            isPresented: Binding(
                get: { validationError != nil },
                set: { if !$0 { validationError = nil } }
            )
        ) {
            Button(t("好")) { validationError = nil }
        } message: {
            Text(validationError.map { t(LocalizedText($0)) } ?? "")
        }
    }

    private func apply(_ value: UserSettings) {
        guard value != model.settings else { return }
        do { try model.applySettings(value) } catch { validationError = error.localizedDescription }
    }
}

struct PoPPickerSheet: View {
    enum Mode: String, Identifiable, CaseIterable {
        case preferred
        case excluded
        var id: String { rawValue }
    }

    let language: AppLanguage
    let strength: UserSettings.Strength
    let onRefresh: (@MainActor (@escaping @MainActor (Int, Int, [String: UserSettings.PoPLatencySummary], [String]) -> Void) async -> String?)?
    let onCommit: ([String], [String]) -> Void

    @State private var mode: Mode
    @State private var preferredSet: Set<String>
    @State private var excludedSet: Set<String>
    @State private var summaries: [String: UserSettings.PoPLatencySummary]
    @State private var liveDiscoveredCodes: [String]
    @State private var sortedMeasuredPoPs: [UserSettings.PoPLatencySummary]
    @State private var probing = false
    @State private var probeCompleted = 0
    @State private var probeTotal = 18
    @State private var lastRefreshedAt: Date? = nil
    @State private var probeError: String? = nil
    @State private var probeTask: Task<Void, Never>? = nil
    @State private var activeProbeID: UUID? = nil
    @State private var frozenOrderByGroup: [String: [String]] = [:]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    private static func sortSummaries(_ map: [String: UserSettings.PoPLatencySummary]) -> [UserSettings.PoPLatencySummary] {
        map.values.sorted { lhs, rhs in
            if lhs.minLatencyMS != rhs.minLatencyMS { return lhs.minLatencyMS < rhs.minLatencyMS }
            return lhs.code < rhs.code
        }
    }

    init(
        initialMode: Mode = .preferred,
        language: AppLanguage,
        strength: UserSettings.Strength,
        preferredCodes: [String],
        excludedCodes: [String],
        discoveredCodes: [String],
        latencySummaries: [String: UserSettings.PoPLatencySummary],
        onRefresh: (@MainActor (@escaping @MainActor (Int, Int, [String: UserSettings.PoPLatencySummary], [String]) -> Void) async -> String?)? = nil,
        onCommit: @escaping ([String], [String]) -> Void
    ) {
        self.language = language
        self.strength = strength
        self.onRefresh = onRefresh
        self.onCommit = onCommit
        let sanitizedPreferred = Set(UserSettings.PoPCatalog.sanitizeExcludedPoPs(preferredCodes))
        let sanitizedExcluded = Set(UserSettings.PoPCatalog.sanitizeExcludedPoPs(excludedCodes)).subtracting(sanitizedPreferred)
        _mode = State(initialValue: initialMode)
        _preferredSet = State(initialValue: sanitizedPreferred)
        _excludedSet = State(initialValue: sanitizedExcluded)
        _summaries = State(initialValue: latencySummaries)
        _liveDiscoveredCodes = State(initialValue: discoveredCodes)
        _sortedMeasuredPoPs = State(initialValue: Self.sortSummaries(latencySummaries))
    }

    private func t(_ text: LocalizedText) -> String { text.localized(in: language) }

    private var accentColor: Color {
        mode == .preferred ? DSTheme.sapphire : Color.orange
    }

    private var activeSelectionEmpty: Bool {
        mode == .preferred ? preferredSet.isEmpty : excludedSet.isEmpty
    }

    private var quickQuota: (preferTop: Int, excludeBottom: Int) {
        UserSettings.PoPCatalog.quickSelectCounts(measuredCount: sortedMeasuredPoPs.count, strength: strength)
    }

    private var quickSelectCodes: [String] {
        switch mode {
        case .preferred:
            let k = quickQuota.preferTop
            guard k > 0 else { return [] }
            return sortedMeasuredPoPs.prefix(k).map(\.code)
        case .excluded:
            let m = quickQuota.excludeBottom
            guard m > 0 else { return [] }
            let protected = Set(sortedMeasuredPoPs.prefix(quickQuota.preferTop).map(\.code))
            return sortedMeasuredPoPs
                .filter { !protected.contains($0.code) }
                .sorted { lhs, rhs in
                    if lhs.maxLatencyMS != rhs.maxLatencyMS { return lhs.maxLatencyMS > rhs.maxLatencyMS }
                    return lhs.code < rhs.code
                }
                .prefix(m)
                .map(\.code)
        }
    }

    private var quickButtonTitle: String {
        let count = quickSelectCodes.count
        switch mode {
        case .preferred:
            return count > 0 ? "\(t("一键选最快")) \(count) \(t("个"))" : t("暂无实测数据")
        case .excluded:
            return count > 0 ? "\(t("一键排最慢")) \(count) \(t("个"))" : t("暂无可排数据")
        }
    }

    private var quickFooterText: String {
        let strengthName = t(LocalizedText(strength.label))
        switch mode {
        case .preferred:
            return "\(t("按实测相对排序选取")) · \(t("当前"))\(strengthName)\(t("强度"))（\(t("低"))1 / \(t("中"))2 / \(t("高"))3）"
        case .excluded:
            let keep = max(1, quickQuota.preferTop)
            return "\(t("按实测相对排序避开")) · \(t("至少保留最快")) \(keep) \(t("个地区"))"
        }
    }

    private func latencyTint(_ ms: Int) -> Color {
        if ms < 150 { return DSTheme.emerald }
        if ms <= 400 { return Color.orange }
        return Color.red
    }

    private func displayLatencyMS(for summary: UserSettings.PoPLatencySummary) -> Int {
        mode == .preferred ? summary.minLatencyMS : summary.maxLatencyMS
    }

    private func computeSortedItems(for group: UserSettings.PoPGroup) -> [UserSettings.PoPItem] {
        group.items.enumerated().sorted { lhs, rhs in
            let lMs = summaries[lhs.element.code].map { displayLatencyMS(for: $0) }
            let rMs = summaries[rhs.element.code].map { displayLatencyMS(for: $0) }
            switch (lMs, rMs) {
            case let (l?, r?):
                if l != r { return mode == .preferred ? l < r : l > r }
                return lhs.offset < rhs.offset
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    private func sortedItems(for group: UserSettings.PoPGroup) -> [UserSettings.PoPItem] {
        if probing, let frozen = frozenOrderByGroup[group.id] {
            let rank = Dictionary(uniqueKeysWithValues: frozen.enumerated().map { ($0.element, $0.offset) })
            return group.items.sorted { (rank[$0.code] ?? Int.max) < (rank[$1.code] ?? Int.max) }
        }
        return computeSortedItems(for: group)
    }

    private func toggle(code: String) {
        if mode == .preferred {
            if preferredSet.contains(code) {
                preferredSet.remove(code)
            } else if preferredSet.count < 24 {
                preferredSet.insert(code)
                excludedSet.remove(code)
            }
        } else {
            if excludedSet.contains(code) {
                excludedSet.remove(code)
            } else if excludedSet.count < 24 {
                excludedSet.insert(code)
                preferredSet.remove(code)
            }
        }
    }

    private func applyQuickSelect(_ targets: [String]) {
        let picked = Set(targets)
        if mode == .preferred {
            preferredSet = picked
            excludedSet.subtract(picked)
        } else {
            excludedSet = picked
            preferredSet.subtract(picked)
        }
    }

    private func clearCurrentMode() {
        if mode == .preferred {
            preferredSet.removeAll()
        } else {
            excludedSet.removeAll()
        }
    }

    private func startRefresh() {
        guard !probing, let onRefresh else { return }
        var snapshot: [String: [String]] = [:]
        for group in UserSettings.PoPCatalog.groups {
            snapshot[group.id] = computeSortedItems(for: group).map(\.code)
        }
        frozenOrderByGroup = snapshot
        probeError = nil
        probing = true
        probeCompleted = 0
        probeTotal = 18
        probeTask?.cancel()
        let runID = UUID()
        activeProbeID = runID
        probeTask = Task {
            let err = await onRefresh { done, total, updatedSummaries, updatedDiscovered in
                guard !Task.isCancelled, self.activeProbeID == runID else { return }
                self.probeCompleted = done
                self.probeTotal = max(1, total)
                self.summaries = updatedSummaries
                self.liveDiscoveredCodes = updatedDiscovered
                self.sortedMeasuredPoPs = Self.sortSummaries(updatedSummaries)
            }
            await MainActor.run {
                guard !Task.isCancelled, self.activeProbeID == runID else { return }
                self.probing = false
                self.frozenOrderByGroup.removeAll()
                self.probeTask = nil
                self.activeProbeID = nil
                if let err, !err.isEmpty {
                    self.probeError = err
                } else {
                    self.lastRefreshedAt = Date()
                }
            }
        }
    }

    private func stopRefresh() {
        activeProbeID = nil
        probeTask?.cancel()
        probeTask = nil
        probing = false
        frozenOrderByGroup.removeAll()
    }

    var body: some View {
        NavigationStack {
            List {
                heroControlSection

                if !liveDiscoveredCodes.isEmpty {
                    Section {
                        ForEach(liveDiscoveredCodes, id: \.self) { code in
                            popRow(code: code, city: code)
                        }
                    } header: {
                        Text(t("近期检测到"))
                    }
                }

                ForEach(UserSettings.PoPCatalog.groups) { group in
                    Section {
                        ForEach(sortedItems(for: group)) { item in
                            popRow(code: item.code, city: t(LocalizedText(item.cityName)))
                        }
                    } header: {
                        regionHeader(group)
                    }
                }
            }
            .refreshable {
                guard !probing, onRefresh != nil else { return }
                startRefresh()
                while probing && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
            .navigationTitle(t("出口地区策略"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消")) {
                        stopRefresh()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("完成")) {
                        stopRefresh()
                        let cleanPreferred = UserSettings.PoPCatalog.sanitizeExcludedPoPs(preferredSet.sorted())
                        let cleanPreferredSet = Set(cleanPreferred)
                        let cleanExcluded = UserSettings.PoPCatalog.sanitizeExcludedPoPs(excludedSet.sorted())
                            .filter { !cleanPreferredSet.contains($0) }
                        onCommit(cleanPreferred, cleanExcluded)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onDisappear {
                activeProbeID = nil
                probeTask?.cancel()
                probeTask = nil
                probing = false
            }
        }
    }

    @ViewBuilder
    private var heroControlSection: some View {
        let quickTargets = quickSelectCodes
        let canQuickSelect = !quickTargets.isEmpty
        let progressRatio = probeTotal > 0 ? min(1.0, max(0.06, Double(probeCompleted) / Double(probeTotal))) : 0.06
        Section {
            VStack(spacing: 12) {
                heroStatusHeader

                if probing {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accentColor.opacity(isDark ? 0.18 : 0.12))
                            Capsule()
                                .fill(accentColor)
                                .frame(width: max(12, geo.size.width * progressRatio))
                                .animation(.easeOut(duration: 0.25), value: probeCompleted)
                        }
                    }
                    .frame(height: 3.5)
                }

                SettingsHairlineDivider(leading: 0)

                modeSegmentBar

                HStack(spacing: 10) {
                    Button {
                        applyQuickSelect(quickTargets)
                    } label: {
                        Label(
                            quickButtonTitle,
                            systemImage: mode == .preferred ? "bolt.fill" : "line.3.horizontal.decrease.circle"
                        )
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(canQuickSelect ? accentColor.opacity(isDark ? 0.22 : 0.13) : Color(.secondarySystemFill))
                        )
                        .foregroundStyle(canQuickSelect ? accentColor : Color(.tertiaryLabel))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canQuickSelect)

                    Button {
                        clearCurrentMode()
                    } label: {
                        Text(t(mode == .preferred ? "清空偏好" : "清空排除"))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Color(.secondarySystemFill)))
                            .foregroundStyle(activeSelectionEmpty ? Color(.tertiaryLabel) : Color(.label))
                    }
                    .buttonStyle(.plain)
                    .disabled(activeSelectionEmpty)
                }
            }
            .padding(.vertical, 4)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        } footer: {
            Text(quickFooterText)
        }
    }

    @ViewBuilder
    private var modeSegmentBar: some View {
        HStack(spacing: 4) {
            modeSegmentButton(.preferred, title: t("偏好地区"), count: preferredSet.count, tint: DSTheme.sapphire)
            modeSegmentButton(.excluded, title: t("排除节点"), count: excludedSet.count, tint: Color.orange)
        }
        .padding(3)
        .background(Capsule().fill(Color(.secondarySystemFill)))
    }

    @ViewBuilder
    private func modeSegmentButton(_ target: Mode, title: String, count: Int, tint: Color) -> some View {
        let isActive = mode == target
        Button {
            guard mode != target else { return }
            frozenOrderByGroup.removeAll()
            withAnimation(.snappy(duration: 0.22)) {
                mode = target
            }
        } label: {
            Text(count > 0 ? "\(title) · \(count)" : title)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(isActive ? tint : Color.clear)
                )
                .foregroundStyle(isActive ? Color.white : Color(.secondaryLabel))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(target == .preferred ? "popModePreferred" : "popModeExcluded")
    }

    @ViewBuilder
    private var heroStatusHeader: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill((probing ? accentColor : (summaries.isEmpty ? Color(.tertiaryLabel) : DSTheme.emerald)).opacity(isDark ? 0.22 : 0.14))
                    .frame(width: 30, height: 30)
                if probing {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                } else {
                    Circle()
                        .fill(summaries.isEmpty ? Color(.tertiaryLabel) : DSTheme.emerald)
                        .frame(width: 10, height: 10)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    probing
                        ? t("正在探测全网段机房")
                        : (summaries.isEmpty ? t("尚未探测机房") : "\(t("已覆盖")) \(summaries.count) \(t("个机房"))")
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(.label))

                if let probeError, !probing {
                    Text(t(LocalizedText(probeError)))
                        .font(.caption2)
                        .foregroundStyle(Color.orange)
                        .lineLimit(2)
                } else if probing {
                    Text("\(t("已发现")) \(summaries.count) \(t("个地区")) · \(t("不断开当前连接")) (\(probeCompleted)/\(probeTotal))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                } else {
                    Text(lastRefreshedAt != nil ? t("刚刚更新 · 不断开当前连接") : t("探测 18 个网段 · 不断开当前连接"))
                        .font(.caption2)
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if onRefresh != nil {
                Button {
                    if probing { stopRefresh() } else { startRefresh() }
                } label: {
                    HStack(spacing: 4) {
                        if !probing {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text(t(probing ? "停止" : "刷新"))
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(probing ? Color(.secondarySystemFill) : accentColor.opacity(isDark ? 0.22 : 0.13))
                    )
                    .foregroundStyle(probing ? Color(.label) : accentColor)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func regionHeader(_ group: UserSettings.PoPGroup) -> some View {
        let groupStats = group.items.compactMap { summaries[$0.code] }
        let headerMs = mode == .preferred
            ? groupStats.map(\.minLatencyMS).min()
            : groupStats.map(\.maxLatencyMS).max()
        let totalNodes = groupStats.reduce(0) { $0 + $1.nodeCount }
        HStack(spacing: 6) {
            Text(t(LocalizedText(group.title)))
            Spacer(minLength: 8)
            if let headerMs, totalNodes > 0 {
                Text("\(t(mode == .preferred ? "最低" : "最高")) \(headerMs) ms · \(totalNodes) \(t("节点"))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(latencyTint(headerMs))
                    .textCase(nil)
            } else {
                Text(t("暂无实测"))
                    .font(.caption2)
                    .foregroundStyle(Color(.tertiaryLabel))
                    .textCase(nil)
            }
        }
    }

    @ViewBuilder
    private func popRow(code: String, city: String) -> some View {
        let isSelected = mode == .preferred ? preferredSet.contains(code) : excludedSet.contains(code)
        let isOpposite = mode == .preferred ? excludedSet.contains(code) : preferredSet.contains(code)
        let summary = summaries[code]
        let isMuted = summary == nil && !isSelected && !isOpposite
        Button {
            toggle(code: code)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(city)
                            .font(.body.weight(summary != nil || isSelected ? .medium : .regular))
                            .foregroundStyle(isMuted ? Color(.secondaryLabel) : Color(.label))
                        if city != code {
                            Text(code)
                                .font(.caption2.weight(.semibold).monospaced())
                                .foregroundStyle(Color(.secondaryLabel))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color(.tertiarySystemFill))
                                )
                        }
                    }
                    if let summary {
                        Text("\(summary.nodeCount) \(t("个节点"))")
                            .font(.caption2)
                            .foregroundStyle(Color(.secondaryLabel))
                    } else {
                        Text(t("暂无实测"))
                            .font(.caption2)
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
                }
                Spacer(minLength: 8)
                if let summary {
                    let ms = displayLatencyMS(for: summary)
                    let tint = latencyTint(ms)
                    Text("\(ms) ms")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(tint.opacity(isDark ? 0.22 : 0.12)))
                }
                if isOpposite {
                    let oppTint = mode == .preferred ? Color.orange : DSTheme.sapphire
                    Text(t(mode == .preferred ? "已排除" : "已偏好"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(oppTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(oppTint.opacity(isDark ? 0.22 : 0.12)))
                }
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? accentColor : Color(.tertiaryLabel))
            }
            .padding(.vertical, 2)
            .opacity(isMuted ? 0.72 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DiagnosticsView: View {
    var model: VPNModel
    @State private var report: String?
    @State private var attributedReport: NSAttributedString?
    @State private var document: DiagnosticsDocument?
    @State private var exporting = false
    @State private var exportError: String?
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var hasLogs = false
    @State private var clearing = false
    @State private var cleared = false
    @State private var confirmClearLogs = false
    @State private var clearTask: Task<Void, Never>?
    @State private var clearResetTask: Task<Void, Never>?
    @State private var clearEpoch = 0
    @State private var clearCompletedNonce = 0
    @State private var scrollToBottomNonce = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var isDark: Bool { colorScheme == .dark }

    private func t(_ text: LocalizedText) -> String { text.localized(in: model.settings.language) }

    private var connectionStatusLabel: String {
        if model.connected { return t("已连接") }
        if model.active { return t("连接中") }
        return t("未连接")
    }

    private var connectionStatusTint: Color {
        if model.connected { return DSTheme.emerald }
        if model.active { return .orange }
        return Color(.secondaryLabel)
    }

    private var scrollButtonBackground: Color {
        DSTheme.sapphire.opacity(isDark ? 0.14 : 0.10)
    }

    private var clearButtonForeground: Color {
        if cleared { return DSTheme.emerald }
        return hasLogs ? .red : Color(.tertiaryLabel)
    }

    private var clearButtonBackground: Color {
        let base: Color = cleared ? DSTheme.emerald : (hasLogs ? .red : Color(.secondaryLabel))
        let alpha: Double
        if isDark {
            alpha = (hasLogs || cleared) ? 0.14 : 0.08
        } else {
            alpha = (hasLogs || cleared) ? 0.10 : 0.06
        }
        return base.opacity(alpha)
    }

    private var copyButtonForeground: Color {
        copied ? DSTheme.emerald : DSTheme.sapphire
    }

    private var copyButtonBackground: Color {
        copyButtonForeground.opacity(isDark ? 0.14 : 0.10)
    }

    private var logHeaderBackground: Color {
        isDark ? Color.white.opacity(0.035) : Color.black.opacity(0.025)
    }

    private var logDividerColor: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: SettingsBentoMetrics.headerToCardSpacing) {
            Text(t("运行概览"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                overviewTile(
                    title: t("内核引擎"),
                    value: "Rust V4",
                    icon: "cpu",
                    tint: DSTheme.sapphire
                )
                overviewTile(
                    title: t("当前状态"),
                    value: connectionStatusLabel,
                    icon: "antenna.radiowaves.left.and.right",
                    tint: connectionStatusTint
                )
                overviewTile(
                    title: t("协议与网络"),
                    value: "\(model.runningProtocolBadgeLabel) · \(t(LocalizedText(model.effectiveSettings.addressFamily.label)))",
                    icon: "network",
                    tint: .teal
                )
                overviewTile(
                    title: model.settings.protocolPreference == .glados ? t("AnyTLS 节点") : t("缓存状态"),
                    value: model.settings.protocolPreference == .glados
                        ? "\(model.allGLaDOSNodes.count) \(t("条线路"))"
                        : "\(model.cache?.results.count ?? 0) \(t("条线路"))",
                    icon: model.settings.protocolPreference == .glados ? "server.rack" : "clock.fill",
                    tint: .orange
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var scrollLogButton: some View {
        Button {
            DSHaptics.tap()
            scrollToBottomNonce += 1
        } label: {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(DSTheme.sapphire)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scrollButtonBackground)
                )
        }
        .buttonStyle(DSTactileButtonStyle(scale: 0.92))
        .accessibilityLabel(t("滚动到底部"))
        .accessibilityIdentifier("diagnosticScrollToBottomButton")
    }

    private var copyLogButton: some View {
        Button {
            DSHaptics.success()
            let text = report ?? model.diagnosticsOverview
            UIPasteboard.general.setItems(
                [[UTType.utf8PlainText.identifier: text]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
            )
            copied = true
            copyResetTask?.cancel()
            copyResetTask = Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(copyButtonForeground)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(copyButtonBackground)
                )
        }
        .buttonStyle(DSTactileButtonStyle(scale: 0.92))
        .accessibilityLabel(t(copied ? "已复制" : "复制全部"))
        .accessibilityIdentifier("diagnosticCopyButton")
    }

    private var exportLogButton: some View {
        Button {
            DSHaptics.tap()
            document = DiagnosticsDocument(text: report ?? model.diagnosticsOverview)
            exporting = true
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(DSTheme.sapphire)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scrollButtonBackground)
                )
        }
        .buttonStyle(DSTactileButtonStyle(scale: 0.92))
        .accessibilityLabel(t("导出为文件"))
        .accessibilityIdentifier("diagnosticExportButton")
    }

    private var clearLogButton: some View {
        Button {
            guard !cleared, hasLogs else { return }
            confirmClearLogs = true
        } label: {
            Image(systemName: cleared ? "checkmark" : "trash")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(clearButtonForeground)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(clearButtonBackground)
                )
        }
        .buttonStyle(DSTactileButtonStyle(scale: 0.92))
        .disabled(clearing || !hasLogs || cleared)
        .accessibilityLabel(t(cleared ? "已清除" : "清除"))
        .accessibilityIdentifier("diagnosticClearButton")
    }

    private var logToolbarHeader: some View {
        HStack(spacing: 7) {
            HStack(spacing: 7) {
                Circle()
                    .fill(connectionStatusTint)
                    .frame(width: 7, height: 7)
                Text(t("实时日志"))
                    .font(.footnote.weight(.semibold))
                    .tracking(0.2)
                    .foregroundStyle(Color(.label))
            }
            Spacer()
            scrollLogButton
            copyLogButton
            exportLogButton
            clearLogButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(logHeaderBackground)
    }

    private var liveLogCard: some View {
        VStack(spacing: 0) {
            logToolbarHeader

            Rectangle()
                .fill(logDividerColor)
                .frame(height: 0.5)

            DiagnosticsTextView(
                rawText: report ?? model.diagnosticsOverview,
                attributedText: attributedReport,
                scrollToBottomNonce: scrollToBottomNonce,
                clearCompletedNonce: clearCompletedNonce
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(RoundedRectangle(cornerRadius: SettingsBentoMetrics.cardCornerRadius, style: .continuous))
        .background(SettingsBentoCardSurface())
        .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
    }

    var body: some View {
        ZStack {
            SettingsBentoBackground()

            VStack(alignment: .leading, spacing: SettingsBentoMetrics.sectionSpacing) {
                overviewSection
                liveLogCard
            }
            .padding(.horizontal, SettingsBentoMetrics.horizontalPadding)
            .padding(.top, SettingsBentoMetrics.topPadding)
            .padding(.bottom, SettingsBentoMetrics.bottomPadding)
        }
        .navigationTitle(t("连接诊断"))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $exporting,
            document: document,
            contentType: .plainText,
            defaultFilename: "DSVPN-Diagnostics"
        ) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert(
            t("导出诊断失败"),
            isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
        ) {
            Button(t("好")) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .alert(
            t("清除全部诊断日志？"),
            isPresented: $confirmClearLogs
        ) {
            Button(t("取消"), role: .cancel) {}
            Button(t("清除日志"), role: .destructive) {
                clearTask?.cancel()
                clearTask = Task { await performClearLogs() }
            }
        } message: {
            Text(t("将清空主程序、优选与隧道的历史日志，不影响当前连接与节点缓存。"))
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                let epoch = clearEpoch
                let snapshot = await model.diagnosticsReport()
                let logsPresent = await model.hasDiagnosticsLogs()
                guard !Task.isCancelled else { return }
                if epoch == clearEpoch {
                    if snapshot != report || attributedReport == nil {
                        let palette = DiagnosticsLogPalette.current()
                        let styled = await DiagnosticsLogFormatter.formatAsync(snapshot, palette: palette)
                        guard !Task.isCancelled else { return }
                        if epoch == clearEpoch {
                            report = snapshot
                            attributedReport = styled
                        }
                    }
                    hasLogs = logsPresent
                }
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
            }
        }
        .task(id: dynamicTypeSize) {
            let currentText = report ?? model.diagnosticsOverview
            let epoch = clearEpoch
            let palette = DiagnosticsLogPalette.current()
            let styled = await DiagnosticsLogFormatter.formatAsync(currentText, palette: palette)
            guard !Task.isCancelled else { return }
            if epoch == clearEpoch, currentText == (report ?? model.diagnosticsOverview) {
                attributedReport = styled
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            clearTask?.cancel()
            clearResetTask?.cancel()
        }
    }

    private func performClearLogs() async {
        guard !clearing else { return }
        clearing = true
        clearEpoch += 1
        defer { clearing = false }
        let snapshot = await model.clearDiagnosticsLogs()
        let remaining = await model.hasDiagnosticsLogs()
        guard !Task.isCancelled else { return }
        let palette = DiagnosticsLogPalette.current()
        let styled = await DiagnosticsLogFormatter.formatAsync(snapshot, palette: palette)
        guard !Task.isCancelled else { return }
        report = snapshot
        attributedReport = styled
        clearCompletedNonce += 1
        hasLogs = remaining
        cleared = true
        DSHaptics.success()
        clearResetTask?.cancel()
        clearResetTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            cleared = false
        }
    }

    private func overviewTile(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SettingsGlassBadge(systemName: icon, tint: tint, size: 24, cornerRadius: 7, iconSize: 11)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Color(.secondaryLabel))
                Spacer()
            }
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(.label))
                .lineLimit(1)
                .monospacedDigit()
        }
        .padding(14)
        .background(SettingsBentoCardSurface())
    }
}

private struct DiagnosticsLogPalette: @unchecked Sendable {
    let regularFont: UIFont
    let semiboldFont: UIFont
    let baseColor: UIColor
    let keyColor: UIColor
    let timestampColor: UIColor
    let dividerColor: UIColor
    let successColor: UIColor
    let warningColor: UIColor
    let errorColor: UIColor

    @MainActor
    static func current() -> DiagnosticsLogPalette {
        let metrics = UIFontMetrics(forTextStyle: .caption2)
        return DiagnosticsLogPalette(
            regularFont: metrics.scaledFont(for: .monospacedSystemFont(ofSize: 11.5, weight: .regular)),
            semiboldFont: metrics.scaledFont(for: .monospacedSystemFont(ofSize: 11.5, weight: .semibold)),
            baseColor: .secondaryLabel,
            keyColor: .label,
            timestampColor: .tertiaryLabel,
            dividerColor: UIColor(DSTheme.sapphire),
            successColor: UIColor(DSTheme.emerald),
            warningColor: .systemOrange,
            errorColor: .systemRed
        )
    }
}

private struct SendableAttributedText: @unchecked Sendable {
    let value: NSAttributedString
}

private enum DiagnosticsLogFormatter {
    static func formatAsync(_ text: String, palette: DiagnosticsLogPalette) async -> NSAttributedString {
        let box = await Task.detached(priority: .userInitiated) {
            SendableAttributedText(value: format(text, palette: palette))
        }.value
        return box.value
    }

    static func format(_ text: String, palette: DiagnosticsLogPalette) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5
        paragraph.paragraphSpacing = 2.0
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.alignment = .left
        paragraph.baseWritingDirection = .leftToRight

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: palette.regularFont,
            .foregroundColor: palette.baseColor,
            .paragraphStyle: paragraph
        ]
        let result = NSMutableAttributedString(string: text, attributes: baseAttributes)
        let nsText = text as NSString
        guard nsText.length > 0 else { return NSAttributedString(attributedString: result) }

        nsText.enumerateSubstrings(in: NSRange(location: 0, length: nsText.length), options: .byLines) { line, lineRange, _, _ in
            guard let line, !line.isEmpty else { return }

            // 1. Session divider lines: "--- ... ---"
            if line.hasPrefix("--- ") && line.hasSuffix(" ---") {
                result.addAttributes([
                    .foregroundColor: palette.dividerColor,
                    .font: palette.semiboldFont
                ], range: lineRange)
                return
            }

            var bodyStart = lineRange.location

            // 2. Leading timestamp: "YYYY-MM-DD HH:MM:SS"
            if lineRange.length >= 19 && isTimestampPrefix(nsText, at: lineRange.location) {
                result.addAttribute(.foregroundColor, value: palette.timestampColor, range: NSRange(location: lineRange.location, length: 19))
                bodyStart = lineRange.location + 19
            } else {
                let colonRange = nsText.range(of: ": ", options: [], range: NSRange(location: lineRange.location, length: min(lineRange.length, 30)))
                if colonRange.location != NSNotFound && colonRange.location > lineRange.location {
                    // 3. Top overview key-value header ("App:", "Core:", "Protocol:", etc.)
                    let keyLen = colonRange.location - lineRange.location + 1
                    result.addAttributes([
                        .foregroundColor: palette.keyColor,
                        .font: palette.semiboldFont
                    ], range: NSRange(location: lineRange.location, length: keyLen))
                    bodyStart = colonRange.location + 2
                }
            }

            let lineEnd = NSMaxRange(lineRange)
            guard bodyStart < lineEnd else { return }

            // 4. Single-pass semantic token scan (no regex backtracking)
            highlightTokens(in: nsText, from: bodyStart, to: lineEnd, target: result, palette: palette)
        }

        return NSAttributedString(attributedString: result)
    }

    private static func isTimestampPrefix(_ nsText: NSString, at start: Int) -> Bool {
        nsText.character(at: start + 4) == 0x2D &&   // '-'
        nsText.character(at: start + 7) == 0x2D &&   // '-'
        nsText.character(at: start + 10) == 0x20 &&  // ' '
        nsText.character(at: start + 13) == 0x3A &&  // ':'
        nsText.character(at: start + 16) == 0x3A     // ':'
    }

    private static func isTokenDelimiter(_ codeUnit: unichar) -> Bool {
        switch codeUnit {
        case 0x20, 0x09, 0x2C, 0x3B, 0x28, 0x29, 0x5B, 0x5D, 0x7B, 0x7D: // space tab , ; ( ) [ ] { }
            return true
        default:
            return false
        }
    }

    private static func highlightTokens(
        in nsText: NSString,
        from start: Int,
        to end: Int,
        target: NSMutableAttributedString,
        palette: DiagnosticsLogPalette
    ) {
        var idx = start
        while idx < end {
            while idx < end && isTokenDelimiter(nsText.character(at: idx)) { idx += 1 }
            let tokenStart = idx
            while idx < end && !isTokenDelimiter(nsText.character(at: idx)) { idx += 1 }
            let tokenLen = idx - tokenStart
            guard tokenLen > 0 else { continue }

            let tokenRange = NSRange(location: tokenStart, length: tokenLen)
            let token = nsText.substring(with: tokenRange)
            if let color = semanticColor(for: token, palette: palette) {
                target.addAttribute(.foregroundColor, value: color, range: tokenRange)
            }
        }
    }

    private static func semanticColor(for token: String, palette: DiagnosticsLogPalette) -> UIColor? {
        // Success tokens (check before error/warning so "errors=none" stays green)
        if token == "已连接" || token == "errors=none" || token == "status=200" || token == "status=204"
            || token == "response=204" || token == "verified=2/2" || token == "ready"
            || token.hasPrefix("winner=") || token.hasPrefix("passed=")
        {
            return palette.successColor
        }

        let lower = token.lowercased()

        // Error tokens (non-zero drops/errors, failures, disconnects)
        if lower.hasPrefix("udp_drop=") || lower.hasPrefix("drop=") {
            return lower.hasSuffix("=0") ? nil : palette.errorColor
        }
        if lower.contains("_err=") || lower.hasPrefix("err=") || lower.hasPrefix("error=")
            || (lower.contains("failed") && lower != "failed=") || lower == "error" || lower == "error:"
            || lower.hasPrefix("reason=") && !lower.hasSuffix("=0")
            || token.contains("失败") || token.contains("异常") || token.contains("断开与互联网")
        {
            return palette.errorColor
        }

        // Warning / transitional tokens (non-zero timeouts/fallbacks, rebind/failover/connecting)
        if lower.hasPrefix("to=") || lower.hasPrefix("fb=") {
            return lower.hasSuffix("=0") ? nil : palette.warningColor
        }
        if token == "正在连接" || token == "正在断开" || token == "未连接"
            || lower.contains("rebind") || (lower.contains("failover") && !lower.hasPrefix("autofailover="))
            || lower.contains("timeout") || lower.contains("retry")
            || lower.hasPrefix("status=正在")
        {
            return palette.warningColor
        }

        return nil
    }
}

private struct DiagnosticsTextView: UIViewRepresentable {
    let rawText: String
    let attributedText: NSAttributedString?
    let scrollToBottomNonce: Int
    let clearCompletedNonce: Int

    final class Coordinator {
        var lastText = ""
        weak var lastAttributedRef: NSAttributedString?
        var lastScrollNonce = 0
        var lastClearNonce = 0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(frame: .zero, textContainer: nil)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = true
        view.alwaysBounceVertical = true
        view.showsVerticalScrollIndicator = true
        view.showsHorizontalScrollIndicator = false
        view.backgroundColor = .clear
        view.semanticContentAttribute = .forceLeftToRight
        view.textAlignment = .left
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byCharWrapping
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.accessibilityIdentifier = "diagnosticText"
        context.coordinator.lastScrollNonce = scrollToBottomNonce
        context.coordinator.lastClearNonce = clearCompletedNonce
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let didClear = context.coordinator.lastClearNonce != clearCompletedNonce
        if didClear {
            context.coordinator.lastClearNonce = clearCompletedNonce
            view.selectedRange = NSRange(location: 0, length: 0)
            if let styled = attributedText {
                view.attributedText = styled
                context.coordinator.lastAttributedRef = styled
            } else {
                view.attributedText = DiagnosticsLogFormatter.format(rawText, palette: DiagnosticsLogPalette.current())
                context.coordinator.lastAttributedRef = nil
            }
            context.coordinator.lastText = rawText
            view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
        } else {
            let isInteracting = view.isDragging || view.isDecelerating || view.selectedRange.length > 0
            let hasNewStyled = attributedText != nil && context.coordinator.lastAttributedRef !== attributedText
            let needsUpdate = context.coordinator.lastText != rawText || hasNewStyled
            if !isInteracting, needsUpdate {
                let previousOffset = view.contentOffset
                let visibleBottom = previousOffset.y + view.bounds.height - view.adjustedContentInset.bottom
                let contentHeight = view.contentSize.height
                let wasNearBottom = contentHeight > view.bounds.height && (contentHeight - visibleBottom) <= 48

                if let styled = attributedText {
                    view.attributedText = styled
                    context.coordinator.lastAttributedRef = styled
                } else {
                    view.attributedText = DiagnosticsLogFormatter.format(rawText, palette: DiagnosticsLogPalette.current())
                    context.coordinator.lastAttributedRef = nil
                }
                context.coordinator.lastText = rawText

                if wasNearBottom {
                    scrollToBottom(view, animated: false)
                } else if previousOffset.y > -view.adjustedContentInset.top {
                    view.layoutIfNeeded()
                    let minY = -view.adjustedContentInset.top
                    let maxY = max(minY, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                    view.setContentOffset(CGPoint(x: previousOffset.x, y: min(max(previousOffset.y, minY), maxY)), animated: false)
                }
            }
        }

        if context.coordinator.lastScrollNonce != scrollToBottomNonce {
            context.coordinator.lastScrollNonce = scrollToBottomNonce
            scrollToBottom(view, animated: true)
        }
    }

    private func scrollToBottom(_ view: UITextView, animated: Bool) {
        if let layoutManager = view.textLayoutManager {
            layoutManager.ensureLayout(for: layoutManager.documentRange)
        }
        view.layoutIfNeeded()
        let minY = -view.adjustedContentInset.top
        let maxY = max(minY, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
        view.setContentOffset(CGPoint(x: 0, y: maxY), animated: animated)
    }
}

private struct DiagnosticsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
