import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

final class HomePeriodViewController: UIHostingController<HomePeriodView> {
    private let model: HomePeriodModel

    init(home: FrequentPlace, isNew: Bool = false) {
        let model = HomePeriodModel(home: home, isNew: isNew)
        self.model = model
        super.init(rootView: HomePeriodView(model: model))
        title = model.title
        navigationItem.largeTitleDisplayMode = .never
        let save = UIBarButtonItem(image: UIImage(systemName: "checkmark"), style: .done, target: nil, action: nil)
        save.accessibilityLabel = String(localized: "Save")
        save.accessibilityIdentifier = "home-save"
        save.primaryAction = UIAction(image: UIImage(systemName: "checkmark")) { [weak self] _ in self?.save() }
        navigationItem.rightBarButtonItem = save
        rootView.onRemove = { [weak self] in self?.confirmRemove() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        model.load()
    }

    override func updateProperties() {
        super.updateProperties()
        navigationItem.rightBarButtonItem?.isEnabled = model.isValid
    }

    private func save() {
        model.save()
        popToStart()
    }

    private func confirmRemove() {
        let alert = UIAlertController(title: String(localized: "Remove this home?"),
                                      message: String(localized: "Days you spent here are sorted again without it."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove Home"), style: .destructive) { [weak self] _ in
            self?.model.remove()
            self?.popToStart()
        })
        present(alert, animated: true)
    }

    private func popToStart() {
        guard let navigation = navigationController else { return }
        let target = navigation.viewControllers.last { !($0 is HomePeriodViewController || $0 is AddHomeViewController) }
        if let target { navigation.popToViewController(target, animated: true) } else { navigation.popViewController(animated: true) }
    }
}

@MainActor
@Observable
final class HomePeriodModel {
    var home: FrequentPlace
    var from: Date
    var until: Date?
    let isNew: Bool
    private(set) var settledAt: Date?
    private(set) var everydayDays: Int?
    private let recorder = FootprintRecorder.shared

    init(home: FrequentPlace, isNew: Bool) {
        self.home = home
        self.isNew = isNew
        let last = home.periods.last
        from = last?.start ?? home.createdAt
        until = last.flatMap { $0.end >= .distantFuture ? nil : $0.end }
    }

    var title: String { isNew ? String(localized: "Add a Home") : (home.name ?? FrequentPlace.Kind.home.title) }
    var earlier: [DateInterval] { Array(home.periods.dropLast()) }
    var isValid: Bool { until.map { $0 > from } ?? (from < .now) }

    var period: DateInterval { DateInterval(start: Calendar.current.startOfDay(for: from), end: until.map { Calendar.current.startOfDay(for: $0) } ?? .distantFuture) }

    func load() {
        let store = recorder.store, center = home.center, radius = home.radius, isNew = isNew
        Task {
            let settled = await Task.detached(priority: .userInitiated) { () -> Date? in
                let places = FootprintNights.places((try? store.sparsePoints()) ?? [], timeZone: .current)
                return FootprintNights.settledAt(near: center, radius: radius + 50, in: places) ?? FootprintNights.firstNight(near: center, radius: radius + 50, in: places)
            }.value
            settledAt = settled
            if isNew, let settled { from = settled }
            preview()
        }
    }

    func preview() {
        guard isValid else { everydayDays = nil; return }
        let store = recorder.store, trips = recorder.tripSpans().map(\.interval), period = period, home = FootprintHome(center: home.center, radius: home.radius, period: period)
        Task {
            everydayDays = await Task.detached(priority: .utility) { () -> Int? in
                let end = min(period.end, .now)
                guard period.start < end else { return 0 }
                let target = DateInterval(start: period.start, end: end), margin = FootprintClassifier.contextMargin
                guard var snapshot = try? store.analysisSnapshot(trips: trips, range: DateInterval(start: target.start - margin, end: target.end + margin)) else { return nil }
                let corrections = snapshot.input.corrections
                let before = FootprintDays.make((try? store.assessments(in: target)) ?? [], timeZone: .current)
                snapshot.input.homes.append(home)
                guard let results = try? FootprintClassifier.analyze(snapshot.input, within: target) else { return nil }
                let after = FootprintDays.make(results.flatMap { FootprintCorrection.fragments(corrections, of: $0) }, timeZone: .current)
                return FootprintDays.changes(from: before, to: after).filter { $0.to == .everyday }.reduce(0) { $0 + $1.dates.count }
            }.value
        }
    }

    func save() {
        guard isValid else { return }
        home.periods = earlier + [period]
        home.kind = .home
        home.state = .confirmed
        if until == nil { recorder.saveHome(home) } else { recorder.savePlace(home) }
    }

    func remove() {
        recorder.deletePlace(id: home.id)
    }
}

struct HomePeriodView: View {
    @Bindable var model: HomePeriodModel
    var onRemove: () -> Void = {}

    var body: some View {
        List {
            Section {
                Map(initialPosition: .region(MKCoordinateRegion(center: model.home.center.coordinate, latitudinalMeters: 1_200, longitudinalMeters: 1_200))) {
                    MapCircle(center: model.home.center.coordinate, radius: model.home.radius)
                        .foregroundStyle(Color.accentColor.opacity(0.12))
                        .stroke(Color.accentColor, lineWidth: 1.5)
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .allowsHitTesting(false)
                .frame(height: 140)
                .listRowInsets(EdgeInsets())
            }
            Section {
                DatePicker("From", selection: $model.from, in: ...Date.now, displayedComponents: .date)
                    .accessibilityIdentifier("home-from")
                    .listRowBackground(Color.cardBackground)
                LabeledContent("Until") {
                    Menu {
                        Button("Now") { model.until = nil }
                        Button("Pick a Date") { model.until = max(model.from, .now) }
                    } label: {
                        Text(model.until == nil ? String(localized: "Now") : String(localized: "A Date")).font(.body)
                    }
                    .buttonStyle(.capsule(.neutral))
                    .controlSize(.small)
                    .accessibilityIdentifier("home-until")
                }
                .listRowBackground(Color.cardBackground)
                if let until = model.until {
                    DatePicker("Moved Out", selection: Binding(get: { until }, set: { model.until = $0 }), in: model.from..., displayedComponents: .date)
                        .listRowBackground(Color.cardBackground)
                }
            } header: {
                Text("Lived here")
            } footer: {
                if let settled = model.settledAt {
                    Text("Your first nights here were recorded on \(settled.formatted(date: .abbreviated, time: .omitted)).")
                }
            }
            if let days = model.everydayDays, days > 0 {
                Section {
                    TileRow(String(localized: "^[\(days) day](inflect: true) become everyday"), subtitle: String(localized: "Footprints near a home count as everyday life."),
                            symbol: "checkmark.circle", color: .matcha)
                        .listRowBackground(Color.cardBackground)
                }
            }
            if !model.earlier.isEmpty {
                Section("Earlier") {
                    ForEach(model.earlier, id: \.self) { Text(FootprintFormat.period($0)).listRowBackground(Color.cardBackground) }
                }
            }
            if !model.isNew {
                Section {
                    Button("Remove Home", role: .destructive, action: onRemove)
                        .accessibilityIdentifier("home-remove")
                        .listRowBackground(Color.cardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .onChange(of: model.from) { model.preview() }
        .onChange(of: model.until) { model.preview() }
    }
}

private extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
