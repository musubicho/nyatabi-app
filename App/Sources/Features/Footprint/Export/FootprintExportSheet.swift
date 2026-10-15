import LedgerPersistence
import LedgerDomain
import MapKit
import SwiftUI

struct FootprintExportSheet: View {
    enum Span: Hashable, CaseIterable {
        case all, year, custom

        var title: String {
            switch self {
            case .all: String(localized: "All Time")
            case .year: String(localized: "This Year")
            case .custom: String(localized: "Date Range")
            }
        }
    }

    @State private var archive: FootprintArchive?
    @State private var selection = FootprintSelection()
    @State private var format = TrackExportFormat.gpx
    @State private var span = Span.all
    @State private var from = Calendar.current.startOfDay(for: .now)
    @State private var to = Calendar.current.startOfDay(for: .now)
    @State private var split = FootprintExportGroups.Split.one
    @State private var cities = true
    @State private var reduced = false
    @State private var hideZones = true
    @State private var camera = MapCameraPosition.automatic
    @State private var exporting = false
    @State private var exported: ExportedFile?
    @State private var failed: String?
    @Environment(\.dismiss) private var dismiss

    private var zones: [PrivacyZone] { FootprintRecorder.shared.settings.privacyZones }
    private var first: Date { archive?.points.first.map { Calendar.current.startOfDay(for: $0.at) } ?? .now }

    private var interval: DateInterval {
        let calendar = Calendar.current
        switch span {
        case .all: return DateInterval(start: .distantPast, end: .distantFuture)
        case .year: return DateInterval(start: calendar.dateInterval(of: .year, for: .now)?.start ?? .now, end: .distantFuture)
        case .custom:
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(from, to))) ?? .distantFuture
            return DateInterval(start: calendar.startOfDay(for: min(from, to)), end: end)
        }
    }

    private var name: String {
        switch span {
        case .all: String(localized: "Footprints")
        case .year: String(localized: "Footprints \(String(Calendar.current.component(.year, from: .now)))")
        case .custom: String(localized: "Footprints \(LocalClock.string(from, in: .current))")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    preview
                    ExportSection(title: "Format") { ExportFormatGrid(format: $format) }
                    ExportSection(title: "Range", footer: Text(verbatim: "\(summary)\n\(splitNote)")) { rangeCard }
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
                .disabled(selection.points.isEmpty || exporting)
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .accessibilityIdentifier("footprint-export-confirm")
            }
            .background(Color.pageBackground)
            .navigationTitle("Export Footprints")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                        .buttonBorderShape(.circle)
                }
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
        .task {
            let loaded = await FootprintRecorder.shared.archive()
            archive = loaded
            from = loaded.points.first.map { Calendar.current.startOfDay(for: $0.at) } ?? from
            await reselect()
        }
        .onChange(of: interval) { Task { await reselect() } }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Map(position: $camera, interactionModes: []) {
                ForEach(selection.preview.indices, id: \.self) { index in
                    MapPolyline(coordinates: selection.preview[index].points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                        .stroke(Color.accentColor, lineWidth: 2)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .frame(height: 150)
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: split == .one ? "\(ExportFiles.safeName(name)).\(format.fileExtension)" : "\(ExportFiles.safeName(name)).zip")
                    .font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(selection.points.count.formatted()) points · \(TrailTrip.distance(selection.meters))")
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(Spacing.m)
        }
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .padding(.top, Spacing.s)
    }

    private var rangeCard: some View {
        ExportCard {
            menuRow("Dates", value: span.title, identifier: "footprint-export-dates") {
                Picker("Dates", selection: $span.animation(.snappy)) {
                    ForEach(Span.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            if span == .custom {
                Divider()
                Group {
                    DatePicker("From", selection: $from, in: first...max(first, to), displayedComponents: .date)
                        .padding(.vertical, Spacing.s)
                    Divider()
                    DatePicker("To", selection: $to, in: min(from, .now)...Date.now, displayedComponents: .date)
                        .padding(.vertical, Spacing.s)
                }
                .transaction { $0.animation = nil }
            }
            Divider()
            menuRow("Files", value: split.title, identifier: "footprint-export-files") {
                Picker("Files", selection: $split) {
                    ForEach(FootprintExportGroups.Split.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
    }

    private func menuRow(_ title: LocalizedStringKey, value: String, identifier: String, @ViewBuilder picker: () -> some View) -> some View {
        Menu {
            picker()
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: Spacing.s)
                Group {
                    Text(value)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.accentColor)
            }
            .frame(minHeight: 44)
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityIdentifier(identifier)
    }

    private var includes: some View {
        ExportCard {
            Toggle("Cities as waypoints", isOn: $cities).disabled(!format.carriesWaypoints).padding(.vertical, Spacing.m)
            Divider()
            Toggle("Round to about 100 m", isOn: $reduced).padding(.vertical, Spacing.m)
            if !zones.isEmpty {
                Divider()
                Toggle("Hide privacy zones", isOn: $hideZones).padding(.vertical, Spacing.m)
            }
        }
    }

    private var summary: String {
        guard archive != nil else { return String(localized: "Loading…") }
        return String(AttributedString(localized: "^[\(selection.days) day](inflect: true) with footprints").characters)
    }

    private var splitNote: String {
        switch split {
        case .one: String(localized: "Everything in one file.")
        case .trip: String(localized: "A zip with one file per trip. Days outside trips go in “Everyday”.")
        case .month: String(localized: "A zip with one file per month.")
        }
    }

    private var includeFooter: Text {
        if !format.carriesWaypoints { return Text("CSV holds track points only.") }
        if hideZones && !zones.isEmpty { return Text("The path inside your privacy zones is left out.") }
        return Text("Companions' tracks are never exported.")
    }

    private func reselect() async {
        guard let archive else { return }
        let interval = interval
        selection = await Task.detached(priority: .userInitiated) { FootprintSelection(archive.points, in: interval) }.value
        camera = .automatic
    }

    private func export() {
        guard let archive else { return }
        let options = FootprintExportOptions(name: name, format: format, split: split, cities: cities, reduced: reduced,
                                             zones: hideZones ? zones : [], timeZone: .current)
        let points = selection.points
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let url = try await Task.detached { try FootprintExportWriter.write(points, archive: archive, options: options) }.value
                exported = ExportedFile(url: url)
            } catch {
                failed = NetworkFailure.message(error)
            }
        }
    }
}

struct FootprintSelection: Sendable {
    var points: [TrackPoint] = []
    var preview: [TrackSegment] = []
    var meters: Double = 0
    var days = 0

    init() {}

    init(_ all: [TrackPoint], in interval: DateInterval) {
        let start = all.partitionPoint { $0.at < interval.start }, end = all.partitionPoint { $0.at < interval.end }
        points = Array(all[start..<max(start, end)])
        let segments = LifetimeTrack.segments(points, trips: [])
        meters = LifetimeTrack.distance(segments)
        preview = LifetimeTrack.simplify(segments, budget: 2_000)
        days = Set(points.map { LocalClock.string($0.at, in: .current) }).count
    }
}

private extension Array {
    func partitionPoint(_ belongsBefore: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if belongsBefore(self[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

extension FootprintExportGroups.Split {
    var title: String {
        switch self {
        case .one: String(localized: "One File")
        case .trip: String(localized: "Per Trip")
        case .month: String(localized: "Per Month")
        }
    }
}
