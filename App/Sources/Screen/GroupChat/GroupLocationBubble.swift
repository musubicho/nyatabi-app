import CoreLocation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI

struct GroupPlaceCard: View {
    let point: GroupPoint

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupMapImage(center: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lng), size: CGSize(width: 236, height: 112), persist: true)
                .overlay { GroupMapPin().offset(y: -15) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 236)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("group-location")
    }

    private var title: String {
        if let name = point.name, !name.isEmpty { return name }
        return String(localized: "Location")
    }

    private var detail: String? {
        if let address = point.address, !address.isEmpty { return address }
        guard point.name?.isEmpty ?? true, let accuracy = point.accuracy else { return nil }
        return GroupLocationText.accuracy(accuracy)
    }
}

struct GroupLiveCard: View {
    let row: GroupRow
    let live: GroupLive
    @State private var remembered: (id: EntityID, fix: CompanionFix)?

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        .onChange(of: currentFix, initial: true) { _, fix in
            guard let fix, !GroupLiveStatus(live: live, fixAt: nil, now: Date()).ended else { return }
            remembered = (row.id, fix)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("group-live-location")
    }

    private var currentFix: CompanionFix? {
        let locations = CompanionLocations.shared
        if row.fromThisDevice { return locations.ownFix(in: row.ledgerId) }
        return row.senderDeviceId.flatMap { locations.fixes[row.ledgerId]?[$0] }
    }

    private func content(now: Date) -> some View {
        let memory = remembered?.id == row.id ? remembered?.fix : nil
        let fix = GroupLiveStatus.displayFix(current: currentFix, remembered: memory, live: live, now: now)
        let status = GroupLiveStatus(live: live, fixAt: fix?.at, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            GroupMapImage(center: fix.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                          size: CGSize(width: 240, height: 120), persist: false)
                .overlay {
                    if fix != nil { marker(ended: status.ended) }
                }
                .saturation(status.ended ? 0 : 1)
            HStack(spacing: Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.ended ? String(localized: "Live Location Ended") : String(localized: "Live Location"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(status.ended ? .secondary : .primary)
                    Text(status.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if let remaining = status.remainingText {
                    HStack(spacing: 6) {
                        Text(remaining).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(Color.kin)
                        ring(status.progress)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(status.remainingLabel ?? remaining)
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 10)
        }
        .frame(width: 240)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func marker(ended: Bool) -> some View {
        ZStack {
            Circle().fill(Color.kin.opacity(ended ? 0.12 : 0.24)).frame(width: 54, height: 54)
            AvatarView(name: row.sender, avatar: row.avatar, size: 34)
                .background(Color.cardBackground, in: Circle())
                .overlay(Circle().stroke(Color.cardBackground, lineWidth: 2))
        }
    }

    private func ring(_ progress: Double) -> some View {
        ZStack {
            Circle().stroke(Color.kin.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: progress)
                .stroke(Color.kin, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

struct GroupMapPin: View {
    var body: some View {
        Image(musubiGlyph: "mappin", side: 30)
            .foregroundStyle(Color.accentColor)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

struct GroupMapImage: View {
    let center: CLLocationCoordinate2D?
    let size: CGSize
    let persist: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var loaded: (key: GroupMapSnapshot.Key, image: UIImage)?

    var body: some View {
        ZStack {
            Color.kin.opacity(0.14)
            if let image = shownImage {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: key) {
            guard let key else { return }
            if let image = await GroupMapSnapshot.shared.image(for: key) { loaded = (key, image) }
        }
    }

    private var key: GroupMapSnapshot.Key? {
        center.map { GroupMapSnapshot.Key(latitude: $0.latitude, longitude: $0.longitude, size: size, scale: scale, dark: scheme == .dark, persist: persist) }
    }

    private var shownImage: UIImage? {
        guard let key else { return nil }
        if let loaded, loaded.key == key { return loaded.image }
        if let cached = GroupMapSnapshot.shared.memoryCached(key) { return cached }
        return persist ? nil : loaded?.image
    }
}
