import LedgerPersistence
import LedgerDomain
import Observation
import UIKit

@MainActor @Observable
final class RecapStudio {
    enum Phase: Equatable {
        case editing
        case rendering(Double)
        case finished(URL)
        case failed(String)
    }

    enum PhotoAccess {
        case unknown, granted, denied
    }

    let trip: TrailTrip
    let summary: RecapSummary
    var options: RecapOptions {
        didSet { if options != oldValue { refresh() } }
    }
    private(set) var phase = Phase.editing
    private(set) var board: RecapStoryboard
    private(set) var preview: UIImage?
    private(set) var photoAccess = PhotoAccess.unknown
    private(set) var loadingPhotos = false
    private(set) var excluded: Set<String> = []
    private(set) var thumbnails: [String: UIImage] = [:]
    private var candidates: [RecapPhoto] = []
    private var names: [[String]] = []
    private var images: [String: UIImage] = [:]
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var rendering: Task<Void, Never>?

    init(trip: TrailTrip, summary: RecapSummary, options: RecapOptions) {
        self.trip = RecapVideo.shareable(trip)
        self.summary = summary
        self.options = options
        board = RecapVideo.storyboard(self.trip)
        #if DEBUG
        PromoRecap.opened(self)
        #endif
    }

    var picks: [(stop: RecapStop, name: String)] {
        board.chapters.indices.flatMap { chapter in
            board.chapters[chapter].stops.indices.compactMap { index in
                let stop = board.chapters[chapter].stops[index]
                guard stop.photo != nil else { return nil }
                return (stop, chapter < names.count && index < names[chapter].count ? names[chapter][index] : "")
            }
        }
    }

    func start() async {
        if options.includesPhotos { await loadPhotos() }
        refresh()
    }

    func setIncludesPhotos(_ on: Bool) {
        options.includesPhotos = on
        guard on, photoAccess == .unknown else { return }
        Task { await loadPhotos(); refresh() }
    }

    func skip(_ photo: String) {
        excluded.insert(photo)
        refresh()
    }

    func remove(_ stop: RecapStop) {
        excluded.formUnion(stop.photos)
        refresh()
    }

    func restorePhotos() {
        excluded = []
        refresh()
    }

    func generate() {
        #if DEBUG
        if let rendered = PromoRecap.rendered {
            phase = .finished(rendered)
            return
        }
        #endif
        rendering?.cancel()
        phase = .rendering(0)
        let board = board, options = options
        rendering = Task {
            let target = Self.output(for: trip.title)
            do {
                let materials = await materials(for: board, options: options)
                try Task.checkCancellation()
                try await RecapWriter.write(materials, to: target) { value in
                    Task { @MainActor in
                        if case .rendering = self.phase { self.phase = .rendering(value) }
                    }
                }
                phase = .finished(target)
            } catch is CancellationError {
                phase = .editing
            } catch {
                phase = .failed(NetworkFailure.message(error))
            }
        }
    }

    func cancel() {
        rendering?.cancel()
        phase = .editing
    }

    func edit() {
        phase = .editing
    }

    private func materials(for board: RecapStoryboard, options: RecapOptions) async -> RecapMaterials {
        let names = await RecapVideo.names(board, trip: trip)
        let chosen = board.chapters.flatMap { $0.stops.compactMap(\.photo) }
        let missing = chosen.filter { images[$0] == nil }
        if !missing.isEmpty { images.merge(await RecapPhotoLibrary.images(missing)) { $1 } }
        return RecapMaterials(trip: trip, board: board, summary: summary, options: options, names: names,
                              photos: images.filter { chosen.contains($0.key) })
    }

    private func loadPhotos() async {
        guard await RecapPhotoLibrary.authorize() else {
            photoAccess = .denied
            options.includesPhotos = false
            return
        }
        photoAccess = .granted
        loadingPhotos = true
        candidates = await RecapPhotoLibrary.photos(for: trip)
        loadingPhotos = false
    }

    private func refresh() {
        refreshing?.cancel()
        board = RecapVideo.storyboard(trip, photos: options.includesPhotos ? candidates : [], excluded: excluded)
        let board = board, options = options
        refreshing = Task {
            let materials = await materials(for: board, options: options)
            let chosen = board.chapters.flatMap { $0.stops.compactMap(\.photo) }
            let small = await RecapPhotoLibrary.images(chosen.filter { thumbnails[$0] == nil }, side: 240)
            guard !Task.isCancelled else { return }
            names = materials.names
            thumbnails.merge(small) { $1 }
            let still = await RecapWriter.still(materials, at: Self.previewTime(board))
            guard !Task.isCancelled else { return }
            preview = still
        }
    }

    private static func previewTime(_ board: RecapStoryboard) -> TimeInterval {
        let firstChapter = board.cues.filter { $0.beat.chapter == 0 }
        if let photo = firstChapter.first(where: { if case .photo = $0.beat { true } else { false } }) { return photo.start + photo.duration * 0.6 }
        if let stop = firstChapter.last(where: \.beat.isStop) { return stop.end }
        return board.duration / 3
    }

    private static func output(for title: String) -> URL {
        let folder = URL.temporaryDirectory.appending(path: "recap", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined().trimmingCharacters(in: .whitespaces)
        return folder.appending(path: "\(name.isEmpty ? "Recap" : name).mp4")
    }
}
