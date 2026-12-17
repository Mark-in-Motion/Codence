import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ResetHistoryView: View {
    @ObservedObject var appState: AppState
    let store: FileBackedResetHistoryStore

    @State private var quota: ResetQuota? = .weekly
    @State private var sortColumn: Column = .actual
    @State private var ascending = false
    @State private var expanded: Set<UUID> = []
    @State private var edit: Edit?
    @State private var actionError: String?

    private struct Edit: Identifiable {
        let id: UUID
        let accountKey: String
        var classification: ResetClassification?
        var note: String
    }

    private enum Column: String, CaseIterable {
        case actual = "Reset"
        case expected = "Expected"
        case gained = "Gained"
        case restored = "Allowance"
        case type = "Type"
    }

    private struct Row: Identifiable {
        let event: ResetEvent
        let previous: ResetEvent?
        let crossedUncertainty: Bool
        var id: UUID { event.id }
        var interval: TimeInterval? {
            guard let previous,
                  previous.possibleThrough <= event.possibleFrom else { return nil }
            return event.midpoint.timeIntervalSince(previous.midpoint)
        }
    }

    private var scopedEvents: [ResetEvent] {
        appState.resetEvents.filter { quota == nil || $0.quota == quota }
            .sorted { ($0.detectedAt, $0.id.uuidString) < ($1.detectedAt, $1.id.uuidString) }
    }

    var body: some View {
        let events = scopedEvents
        let diagnostics = events.filter { !$0.isMeaningful }.reversed()
        VStack(alignment: .leading, spacing: 18) {
            toolbar
            allowanceCard
            settingsCard("Summary") { summary(events) }
            settingsCard("History") {
                historyTable(rows(events))
                Divider()
                filteredReadings(Array(diagnostics))
            }
            if let error = actionError ?? appState.resetHistoryError {
                Text(error).foregroundStyle(.red)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .sheet(item: $edit) { editing in editSheet(editing) }
        .onChange(of: appState.resetAccountKey) { _ in
            edit = nil
            actionError = nil
            expanded = []
        }
    }

    private var toolbar: some View {
        HStack {
            Picker("Quota", selection: $quota) {
                ForEach(ResetQuota.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                Text("All").tag(nil as ResetQuota?)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Spacer()
            Menu("Export") {
                Button("CSV") { export(json: false) }
                Button("JSON") { export(json: true) }
            }
            .fixedSize()
            .disabled(appState.resetEvents.isEmpty)
            .help("Export both quotas, including diagnostic records")
        }
    }

    private var allowanceCard: some View {
        settingsCard(quota.map { $0.title + " Allowance" } ?? "Allowances") {
            settingsStack {
                ForEach(quota.map { [$0] } ?? ResetQuota.allCases, id: \.self) { window in
                    quotaStatus(window)
                }
            }
        }
    }

    @ViewBuilder
    private func quotaStatus(_ window: ResetQuota) -> some View {
        let observation = appState.currentSnapshot?.resetObservation
        if let observation, let reading = observation.quotas[window] {
            let label = quota == nil ? window.title + " remaining" : "Remaining"
            let source = appState.syncStatus == .live ? "" : " · Cached"
            settingsTextRow(title: label, value: percent(reading.remaining) + source)
            switch reading.windowState(for: window, observedAt: observation.receivedAt) {
            case .notStarted:
                settingsTextRow(title: "Status", value: "Window hasn’t started")
                Text("Your " + window.title.lowercased() + " window begins when you next use Codex.")
                    .foregroundStyle(.secondary)
            case .active, .exhausted:
                let expected = appState.resetAccountKey == observation.accountKey
                    ? appState.expectedResets[window] ?? reading.expectedAt : reading.expectedAt
                settingsTextRow(title: "Status", value: reading.remaining == 0 ? "Exhausted" : "Active")
                settingsTextRow(title: "Expected reset", value: shortDate(expected))
            }
        } else {
            Text("Waiting for a " + window.title.lowercased() + " quota reading.")
                .foregroundStyle(.secondary)
        }
    }

    private func summary(_ events: [ResetEvent]) -> some View {
        let summary = ResetSummary(events: events)
        let scheduled = scheduledLabel(summary.scheduled)
        return settingsStack {
            settingsTextRow(title: "Early resets", value: summary.early.formatted())
            settingsTextRow(title: "Scheduled resets", value: scheduled)
            settingsTextRow(title: "Manual resets", value: summary.manual.formatted())
            settingsTextRow(title: "Avg. early interval", value: duration(summary.averageEarlyInterval))
            settingsTextRow(title: "Avg. time gained", value: duration(summary.averageTimeGained))
        }
    }

    private func scheduledLabel(_ count: Int) -> String {
        guard let quota else { return count.formatted() }
        let otherQuota: ResetQuota = quota == .weekly ? .fiveHour : .weekly
        let other = ResetSummary(events: appState.resetEvents.filter { $0.quota == otherQuota }).scheduled
        return other == 0 ? count.formatted() : "\(count) · \(other) in \(otherQuota.title)"
    }

    private func rows(_ events: [ResetEvent]) -> [Row] {
        var previous: [ResetQuota: ResetEvent] = [:]
        var interrupted: Set<ResetQuota> = []
        return events.compactMap { event in
            guard event.discardReason == nil else { return nil }
            guard event.isMeaningful else {
                interrupted.insert(event.quota)
                return nil
            }
            let earlier = previous.updateValue(event, forKey: event.quota)
            let crossedUncertainty = interrupted.remove(event.quota) != nil
            return Row(event: event, previous: earlier, crossedUncertainty: crossedUncertainty)
        }.sorted(by: ordered)
    }

    private func ordered(_ lhs: Row, _ rhs: Row) -> Bool {
        if sortColumn == .type && lhs.event.classification != rhs.event.classification {
            return ascending ? lhs.event.classification.title < rhs.event.classification.title
                : lhs.event.classification.title > rhs.event.classification.title
        }
        let left = sortValue(lhs)
        let right = sortValue(rhs)
        if left == right {
            return (lhs.event.detectedAt, lhs.id.uuidString) > (rhs.event.detectedAt, rhs.id.uuidString)
        }
        guard let left else { return false }
        guard let right else { return true }
        return ascending ? left < right : left > right
    }

    private func sortValue(_ row: Row) -> Double? {
        switch sortColumn {
        case .expected: return row.event.priorExpectedResetAt.timeIntervalSinceReferenceDate
        case .actual, .type: return row.event.midpoint.timeIntervalSinceReferenceDate
        case .gained: return row.event.priorExpectedResetAt.timeIntervalSince(row.event.midpoint)
        case .restored: return row.event.netPointsRestored
        }
    }

    @ViewBuilder
    private func historyTable(_ rows: [Row]) -> some View {
        if rows.isEmpty {
            Text(appState.resetAccountKey == nil ? "Waiting for a live usage reading." : "No verified resets in this view.")
                .foregroundStyle(.secondary)
                .padding(.vertical, 12)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                tableLine { column in
                    Button {
                        if sortColumn == column { ascending.toggle() }
                        else { sortColumn = column; ascending = false }
                    } label: {
                        HStack(spacing: 3) {
                            Text(column.rawValue)
                            if sortColumn == column {
                                Image(systemName: ascending ? "chevron.up" : "chevron.down")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Sort by " + column.rawValue)
                } accessory: {
                    Image(systemName: "chevron.right").hidden()
                }
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)

                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if sortColumn == .actual && (index == 0 ||
                        !Calendar.current.isDate(row.event.midpoint, equalTo: rows[index - 1].event.midpoint,
                                                 toGranularity: .month)) {
                        Divider()
                        Text(row.event.midpoint.formatted(.dateTime.month(.wide).year()))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                    Divider()
                    historyRow(row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tableLine<Cell: View, Accessory: View>(
        @ViewBuilder cell: @escaping (Column) -> Cell,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HistoryColumns {
            ForEach(Column.allCases, id: \.self) { column in
                cell(column)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            accessory()
        }
    }

    private func historyRow(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if expanded.remove(row.id) == nil { expanded.insert(row.id) }
            } label: {
                tableLine { column in
                    Text(cellText(column, row))
                        .accessibilityLabel(column == .restored ? allowance(row.event) : cellText(column, row))
                } accessory: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(expanded.contains(row.id) ? .degrees(90) : .zero)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.event.quota.title + " reset · Estimated " + shortDate(row.event.midpoint))
            .accessibilityHint(expanded.contains(row.id) ? "Hide reset details" : "Show reset details")
            if expanded.contains(row.id) {
                detailsPanel(row.event, row: row)
            }
        }
    }

    private func intervalWarning(_ row: Row) -> String? {
        if row.crossedUncertainty { return "A filtered reading falls between these resets." }
        if let previous = row.previous, previous.coverageID != row.event.coverageID {
            return "There is a gap in coverage between these resets."
        }
        return nil
    }

    private func cellText(_ column: Column, _ row: Row) -> String {
        let event = row.event
        switch column {
        case .actual: return event.midpoint.formatted(.dateTime.month(.abbreviated).day()) + " est."
        case .expected: return event.priorExpectedResetAt.formatted(.dateTime.month(.abbreviated).day())
        case .gained: return gained(event)
        case .restored: return String(percent(event.previous.remaining).dropLast()) + "→" + percent(event.current.remaining)
        case .type: return event.classification.title
        }
    }

    private func filteredReadings(_ events: [ResetEvent]) -> some View {
        DisclosureGroup("Filtered readings (\(events.count.formatted()))") {
            LazyVStack(alignment: .leading, spacing: 8) {
                if events.isEmpty {
                    Text("No reset candidates in this view.").foregroundStyle(.secondary)
                }
                ForEach(events) { event in
                    DisclosureGroup {
                        detailsPanel(event)
                    } label: {
                        Text("\(shortDate(event.detectedAt)) · \(event.quota.title) · \(diagnosticLabel(event))")
                    }
                }
                DisclosureGroup("Raw usage history") {
                    let samples = appState.usageHistory.filter {
                        guard let key = appState.resetAccountKey else { return false }
                        return $0.snapshot.resetObservation?.accountKey == key
                    }
                    if samples.isEmpty {
                        Text("No account-identified usage samples.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(samples.reversed().enumerated()), id: \.offset) { _, sample in
                        if let observation = sample.snapshot.resetObservation {
                            ForEach(quota.map { [$0] } ?? ResetQuota.allCases, id: \.self) { quota in
                                if let reading = observation.quotas[quota] {
                                    Text("\(exactDate(observation.receivedAt)) · \(quota.title) · \(percent(reading.remaining)) remaining · Reported reset \(exactDate(reading.expectedAt))")
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .padding(.leading, 16)
            .padding(.top, 8)
        }
    }

    private func diagnosticLabel(_ event: ResetEvent) -> String {
        if let reason = event.discardReason { return reason.capitalized }
        if event.evidence == .countdownOnly { return "Timestamp change" }
        return "Replenishment · timing unresolved"
    }

    private func detailsPanel(_ event: ResetEvent, row: Row? = nil) -> some View {
        let previous = row?.previous.map { shortDate($0.midpoint) }
        let previousAndInterval = previous.map { date in
            guard let interval = row?.interval else { return date }
            return date + " (" + compactDuration(interval) + " apart)"
        }
        return BoundedDetails {
            VStack(alignment: .leading, spacing: 9) {
                settingsTextRow(title: "Reset around", value: row == nil ? "Unresolved" : shortDate(event.midpoint))
                settingsTextRow(title: "Was expected", value: shortDate(event.priorExpectedResetAt))
                settingsTextRow(title: "Previous reset", value: previousAndInterval ?? "Unavailable")
                settingsTextRow(title: "Allowance", value: allowance(event))
                if let row, let warning = intervalWarning(row) {
                    Label(warning, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .firstTextBaseline) {
                    DisclosureGroup("Technical details") {
                        technicalDetails(event, previous: row?.previous)
                            .padding(.top, 8)
                    }
                    Button("Edit") {
                        guard let key = appState.resetAccountKey else { return }
                        edit = Edit(id: event.id, accountKey: key,
                                    classification: event.classificationOverride, note: event.note ?? "")
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.bottom, 8)
    }

    private func technicalDetails(_ event: ResetEvent, previous: ResetEvent?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            settingsTextRow(title: "Quota", value: event.quota.title)
            if event.isMeaningful {
                settingsTextRow(title: "Reset estimate", value: exactDate(event.midpoint))
            }
            if let previous {
                settingsTextRow(title: "Previous reset estimate", value: exactDate(previous.midpoint))
            }
            settingsTextRow(title: "Expected reset", value: exactDate(event.priorExpectedResetAt))
            settingsTextRow(title: "Possible reset from", value: exactDate(event.possibleFrom))
            settingsTextRow(title: "Possible reset through", value: exactDate(event.possibleThrough))
            settingsTextRow(title: "Previous observation", value: exactDate(event.previousObservationAt))
            settingsTextRow(title: "Detected", value: exactDate(event.detectedAt))
            settingsTextRow(title: "Reported before", value: exactDate(event.previous.expectedAt))
            settingsTextRow(title: "Reported after", value: exactDate(event.current.expectedAt))
            settingsTextRow(title: "Net allowance gained",
                            value: event.netPointsRestored.formatted(.number.precision(.fractionLength(0...1))) + " percentage points")
            settingsTextRow(title: "Confidence", value: confidence(event))
            settingsTextRow(title: "Automatic classification", value: event.automaticClassification.title)
            if let reviewed = event.reviewedClassification {
                settingsTextRow(title: "Historical review", value: reviewed.title)
            }
            if let override = event.classificationOverride {
                settingsTextRow(title: "User classification", value: override.title)
            }
            if let note = event.note {
                settingsTextRow(title: "Note", value: note)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private func confidence(_ event: ResetEvent) -> String {
        if event.discardReason != nil { return "Discarded candidate" }
        if event.evidence == .countdownOnly { return "Timestamp evidence only" }
        if !event.isMeaningful { return "Gain observed, timing unresolved" }
        return "Gain observed, timing estimated"
    }

    private func editSheet(_ editing: Edit) -> some View {
        ResetEventEditor(classification: editing.classification, note: editing.note, cancel: { edit = nil }) {
            classification, note in
            guard appState.resetAccountKey == editing.accountKey else { return }
            do {
                appState.resetEvents = try store.update(accountKey: editing.accountKey, eventID: editing.id,
                                                        classification: classification, note: note)
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
            edit = nil
        }
    }

    private func export(json: Bool) {
        do {
            let data = try ResetHistoryExport.encode(appState.resetEvents, json: json)
            let panel = NSSavePanel()
            panel.allowedContentTypes = json ? [.json] : [.commaSeparatedText]
            panel.nameFieldStringValue = json ? "codence-reset-history.json" : "codence-reset-history.csv"
            let key = appState.resetAccountKey
            guard panel.runModal() == .OK, let url = panel.url, key == appState.resetAccountKey else { return }
            try data.write(to: url, options: .atomic)
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func exactDate(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().second().timeZone())
    }

    private func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "—" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        return formatter.string(from: abs(seconds)) ?? "—"
    }

    private func compactDuration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        let seconds = abs(seconds)
        let unit: TimeInterval = seconds >= 86_400 ? 3_600 : 60
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: (seconds / unit).rounded(.down) * unit) ?? "—"
    }

    private func gained(_ event: ResetEvent) -> String {
        let amount = compactDuration(event.priorExpectedResetAt.timeIntervalSince(event.midpoint))
        if event.minimumSecondsEarly > 60 { return amount + " early" }
        if event.maximumSecondsEarly < -60 { return amount + " late" }
        if event.classification == .scheduled { return "On time" }
        return "Uncertain"
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    private func allowance(_ event: ResetEvent) -> String {
        percent(event.previous.remaining) + " to " + percent(event.current.remaining)
    }
}

// Keep expanded content within the table's proposed width, including when
// SwiftUI measures the pane's minimum size with an unspecified proposal.
private struct BoundedDetails: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let height = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct HistoryColumns: Layout {
    private let shares: [CGFloat] = [1, 0.95, 1.25, 1, 0.9]
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width } + spacing * 5
        let widths = columnWidths(for: width, subviews: subviews)
        let height = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, columnWidths(for: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }

    private func columnWidths(for width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let accessory = subviews.last?.sizeThatFits(.unspecified).width ?? 0
        let available = max(0, width - accessory - spacing * CGFloat(shares.count))
        let total = shares.reduce(0, +)
        return shares.map { available * $0 / total } + [accessory]
    }
}

private struct ResetEventEditor: View {
    @State var classification: ResetClassification?
    @State var note: String
    let cancel: () -> Void
    let save: (ResetClassification?, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Classification", selection: $classification) {
                Text("Automatic").tag(nil as ResetClassification?)
                ForEach(ResetClassification.allCases, id: \.self) { value in
                    Text(value.title).tag(Optional(value))
                }
            }
            TextField("Optional note", text: $note, axis: .vertical)
                .lineLimit(3...6)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(classification, note) }.keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padding()
        .frame(width: 400)
    }
}
