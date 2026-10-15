import LedgerPersistence
import LedgerDomain
import SwiftUI
import UIKit

struct TrailExportSheet: View {
    let trip: TrailTrip
    @State private var wholeTrip: Bool
    @State private var from: Date
    @State private var to: Date
    @State private var skipped: Set<String> = []
    @State private var skipping = false
    @State private var format = TrackExportFormat.gpx
    @State private var checkIns = true
    @State private var expenses = false
    @State private var reduced = false
    @State private var hideZones = true
    @State private var exported: ExportedFile?
    @State private var failed: String?
    @Environment(\.dismiss) private var dismiss

    init(trip: TrailTrip, days: Set<String>? = nil) {
        self.trip = trip
        let picked = trip.days.map(\.date).filter { days?.contains($0) ?? true }
        _wholeTrip = State(initialValue: days == nil)
        _from = State(initialValue: Self.noon(picked.first ?? trip.days.first?.date, trip))
        _to = State(initialValue: Self.noon(picked.last ?? trip.days.last?.date, trip))
    }

    private static func noon(_ date: String?, _ trip: TrailTrip) -> Date {
        LocalClock.instant(date, "12:00", trip.timeZone.identifier) ?? .now
    }

    private var bounds: ClosedRange<Date> { Self.noon(trip.days.first?.date, trip)...Self.noon(trip.days.last?.date, trip) }

    private var chosen: [TrailDay] {
        guard !wholeTrip else { return trip.days }
        let start = LocalClock.string(from, in: trip.timeZone), end = LocalClock.string(to, in: trip.timeZone)
        return trip.days.filter { $0.date >= start && $0.date <= end && !skipped.contains($0.date) }
    }

    private var days: Set<String> { Set(chosen.map(\.date)) }

    private var span: Range<Int>? {
        guard let first = chosen.first, let last = chosen.last else { return nil }
        return first.points.lowerBound..<last.points.upperBound
    }

    private var fileName: String {
        ExportFiles.safeName([trip.title, chosen.first?.date].compactMap { $0 }.joined(separator: " "))
    }

    private var zones: [PrivacyZone] { FootprintRecorder.shared.settings.privacyZones }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    preview
                    ExportSection(title: "Format") { ExportFormatGrid(format: $format) }
                    ExportSection(title: "Dates", footer: Text(rangeSummary)) { range }
                    ExportSection(title: "Include", footer: includeFooter) { includes }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.xl)
            }
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .bottom) {
                Button { export() } label: {
                    Text("Export \(format.title)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(chosen.isEmpty)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .accessibilityIdentifier("trail-export-confirm")
            }
            .background(Color.pageBackground)
            .navigationTitle("Export Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                        .buttonBorderShape(.circle)
                }
            }
            .sheet(isPresented: $skipping) {
                TrailSkipDaysSheet(trip: trip, from: from, to: to, skipped: $skipped)
            }
            .sheet(item: $exported, onDismiss: { ExportFiles.cleanUp(exported) }) { file in
                ActivitySheet(url: file.url).ignoresSafeArea()
            }
            .alert("Couldn't export", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
                Button("OK") {}
            } message: {
                Text(failed ?? "")
            }
        }
        .presentationBackground(Color.pageBackground)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            TrailMap(trip: trip, frame: TrailFrame(focus: span), interactive: false, fitRange: span,
                     fitKey: chosen.map(\.date).joined(), insets: UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20))
                .frame(height: 150)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(fileName).\(format.fileExtension)")
                    .font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(chosen.reduce(0) { $0 + $1.points.count }.formatted()) points · \(TrailTrip.distance(chosen.reduce(0) { $0 + $1.meters }))")
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(Spacing.m)
        }
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .padding(.top, Spacing.s)
    }

    private var range: some View {
        VStack(spacing: 0) {
            Picker(selection: $wholeTrip.animation(.snappy)) {
                Text("Whole Trip").tag(true)
                Text("Date Range").tag(false)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .padding(.vertical, Spacing.m)
            if !wholeTrip {
                Divider()
                DatePicker("From", selection: $from, in: bounds.lowerBound...max(bounds.lowerBound, to), displayedComponents: .date)
                    .padding(.vertical, Spacing.s)
                Divider()
                DatePicker("To", selection: $to, in: min(from, bounds.upperBound)...bounds.upperBound, displayedComponents: .date)
                    .padding(.vertical, Spacing.s)
                Divider()
                Button { skipping = true } label: {
                    HStack {
                        Text("Skip Days").foregroundStyle(.primary)
                        Spacer()
                        Text(skippedInRange == 0 ? String(localized: "None") : String(localized: "\(skippedInRange) days"))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, Spacing.xs)
            }
        }
        .environment(\.timeZone, trip.timeZone)
        .padding(.horizontal, Spacing.l)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var skippedInRange: Int {
        let start = LocalClock.string(from, in: trip.timeZone), end = LocalClock.string(to, in: trip.timeZone)
        return skipped.filter { $0 >= start && $0 <= end }.count
    }

    private var rangeSummary: String {
        guard let first = chosen.first, let last = chosen.last else { return "" }
        let span = first.date == last.date ? trip.dayTitle(first) : "\(trip.dayTitle(first)) – \(trip.dayTitle(last))"
        return String(localized: "\(span) · \(chosen.count) days")
    }

    private var includes: some View {
        ExportCard {
            Toggle("Cities as waypoints", isOn: $checkIns).disabled(!format.carriesWaypoints).padding(.vertical, Spacing.m)
            Divider()
            Toggle("Expense places as waypoints", isOn: $expenses).disabled(!format.carriesWaypoints).padding(.vertical, Spacing.m)
            Divider()
            Toggle("Round to about 100 m", isOn: $reduced).padding(.vertical, Spacing.m)
            if !zones.isEmpty {
                Divider()
                Toggle("Hide privacy zones", isOn: $hideZones).padding(.vertical, Spacing.m)
            }
        }
    }

    private var includeFooter: Text {
        if !format.carriesWaypoints { return Text("CSV holds track points only.") }
        if expenses { return Text("Waypoints carry the expense title and time, never amounts or who paid.") }
        return Text("Only the track this iPhone recorded. Companions' tracks are never exported.")
    }

    private func export() {
        let waypoints = (checkIns ? trip.checkIns : [])
            + (expenses ? trip.expenses.map { TrackWaypoint(kind: .expense, name: $0.title, at: $0.at, latitude: $0.latitude, longitude: $0.longitude) } : [])
        let masked = PrivacyZone.mask(chosen.flatMap { trip.points[$0.points] },
                                      waypoints: waypoints.filter { days.contains(LocalClock.string($0.at, in: trip.timeZone)) },
                                      zones: hideZones ? zones : [])
        let input = TrackExportInput(name: trip.title, points: masked.points, waypoints: masked.waypoints,
                                     timeZone: trip.timeZone, reducedPrecision: reduced, breaks: masked.breaks)
        let format = format, name = fileName
        Task {
            do {
                let url = try await Task.detached {
                    let url = try ExportFiles.folder("trail-export").appendingPathComponent(name).appendingPathExtension(format.fileExtension)
                    try TrackExport.write(format, input, to: url)
                    return url
                }.value
                exported = ExportedFile(url: url)
            } catch {
                failed = NetworkFailure.message(error)
            }
        }
    }
}
