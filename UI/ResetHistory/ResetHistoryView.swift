import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ResetHistoryView: View {
    @ObservedObject var appState: AppState
    let store: FileBackedResetHistoryStore

    @State private var quota: ResetQuota? = .weekly
    @State private var edit: Edit?
    @State private var actionError: String?

    private struct Edit: Identifiable {
        let id: UUID
        let accountKey: String
        var classification: ResetClassification?
        var note: String
    }

    private var visibleEvents: [ResetEvent] {
        appState.resetEvents.reversed().filter { quota == nil || $0.quota == quota }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quota")
                    .foregroundStyle(.secondary)

                Picker("Quota", selection: $quota) {
                    ForEach(ResetQuota.allCases, id: \.self) { quota in
                        Text(quota.title).tag(Optional(quota))
                    }
                    Text("All").tag(nil as ResetQuota?)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                Spacer()
                Menu("Export") {
                    Button("CSV") { export(json: false) }
                    Button("JSON") { export(json: true) }
                }
                .frame(width: 90)
                .disabled(appState.resetEvents.isEmpty)
                .help("Export all quota events for this account")
            }
            .controlSize(.large)

            let summary = ResetSummary(events: appState.resetEvents)
            GroupBox {
                Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 12) {
                    GridRow {
                        metric("Early weekly resets", String(summary.earlyWeekly.count))
                        metric("Scheduled", String(summary.scheduled))
                        metric("Manual", String(summary.manual))
                        metric("Uncertain", String(summary.uncertain))
                    }
                    GridRow {
                        metric("Average early interval", duration(summary.averageEarlyInterval))
                        metric("Average time gained", duration(summary.averageTimeGained))
                        metric("Net allowance restored", points(summary.totalRestored))
                        metric("Latest early weekly detection", date(summary.earlyWeekly.last?.detectedAt))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            } label: {
                Text("Account summary")
                    .font(.system(size: 17, weight: .semibold))
            }

            Text("Weekly timing averages use estimated reset times. Coverage depends on successful live checks. Linked observations count once, with early weekly resets shown first.")
                .foregroundStyle(.secondary)
            if let error = actionError ?? appState.resetHistoryError {
                Text(error).foregroundStyle(.red)
            }
            if visibleEvents.isEmpty {
                Text(appState.resetAccountKey == nil
                     ? "Waiting for a live usage reading with an account ID."
                     : "No resets recorded for this selection.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(visibleEvents) { event in
                        Divider()
                        eventRow(event)
                    }
                }
            }
        }
        .font(.system(size: 15, weight: .medium))
        .sheet(item: $edit) { editing in
            editSheet(editing)
        }
        .onChange(of: appState.resetAccountKey) { _ in
            edit = nil
            actionError = nil
        }
    }

    private func eventRow(_ event: ResetEvent) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(event.quota.title).font(.system(size: 17, weight: .semibold))
                Text(event.classification.title + (event.classificationOverride == nil ? "" : " · user classified"))
                Text(event.evidence.title).foregroundStyle(.secondary)
                if event.relatedObservationID != nil {
                    Text("Linked observation").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit") {
                    guard let key = appState.resetAccountKey else { return }
                    edit = Edit(id: event.id, accountKey: key, classification: event.classificationOverride,
                                note: event.note ?? "")
                }
            }
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    metric("Previous reset detected", date(event.previousResetDetectedAt))
                    metric("Expected before reset", date(event.previous.expectedAt))
                    metric("Reset detected", date(event.detectedAt))
                }
                GridRow {
                    metric("Next expected reset", date(event.current.expectedAt))
                    metric("Between detections", duration(event.secondsSincePreviousDetection))
                    metric("Relative to schedule", timing(event))
                }
                GridRow {
                    metric("Last prior observation", date(event.previousObservationAt))
                    metric("Possible reset from", date(event.possibleFrom))
                    metric("Possible reset through", date(event.possibleThrough))
                }
            }
            Text("\(percent(event.previous.remaining)) → \(percent(event.current.remaining)) remaining · \(points(event.netPointsRestored)) net")
                .monospacedDigit()
            if let note = event.note { Text(note).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 6)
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

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).foregroundStyle(.secondary)
            Text(value).foregroundStyle(.primary)
        }
        .font(.system(size: 15, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func date(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? "—"
    }

    private func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "—" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: abs(seconds)) ?? "—"
    }

    private func timing(_ event: ResetEvent) -> String {
        func label(_ seconds: Double) -> String {
            if seconds == 0 { return "On schedule" }
            return duration(seconds) + (seconds > 0 ? " early" : " late")
        }
        return "\(label(event.minimumSecondsEarly)) to \(label(event.maximumSecondsEarly))"
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    private func points(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " pp"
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
