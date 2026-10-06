import LedgerDomain
import SwiftUI

struct ExpenseSplitCard: View {
    @Binding var split: FormSplit
    @Binding var exactAmounts: [EntityID: String]
    var participants: [Participant]
    var order: [EntityID]
    var total: Money?
    var exactRemaining: Money?
    var onAddGuest: () -> Void

    private var names: [EntityID: String] { Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) }) }
    private var present: [Participant] { participants.filter { split.present.contains($0.id) } }
    private var consumers: [ConsumerDraft]? { split.consumers(order: order) }

    var body: some View {
        FormCard(title: split.mode == .treat ? String(localized: "Present") : String(localized: "Shared By"), onAddGuest: onAddGuest) {
            Picker("Split Method", selection: Binding(get: { split.mode }, set: { split.setMode($0, order: order) })) {
                Text("Evenly").tag(FormSplit.Mode.even)
                Text("By Amount").tag(FormSplit.Mode.exact)
                Text("Treat").tag(FormSplit.Mode.treat)
            }
            .pickerStyle(.segmented)
            Text(hint).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            if split.mode == .exact {
                ForEach(participants) { participant in
                    HStack(spacing: Spacing.s) {
                        AvatarView(name: participant.name, avatar: participant.avatar, size: 28, isGuest: participant.isGuest)
                        Text(participant.name).accessibilityLabel(participant.isGuest ? String(localized: "\(participant.name), guest") : participant.name)
                        Spacer()
                        TextField("0", text: Binding(get: { exactAmounts[participant.id] ?? "" }, set: { exactAmounts[participant.id] = $0 }))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                            .frame(width: 96).padding(.vertical, 5).padding(.horizontal, 8)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            } else {
                PeoplePicker(participants: participants, selected: split.present, dimsUnselected: true, captions: captions) { id in
                    split.toggle(id, order: order)
                }
            }
            if split.mode == .treat, !present.isEmpty { treatRows }
        }
    }

    private var treatRows: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Text("Treated by")
                Spacer()
                Menu {
                    Picker("Treated by", selection: Binding(get: { split.treater }, set: { split.pickTreater($0) })) {
                        ForEach(present) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(names[split.treater] ?? "")
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: 44)
            Divider()
            HStack(alignment: .center, spacing: Spacing.s) {
                Text("Treating")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(present.filter { $0.id != split.treater }) { person in treatedChip(person) }
                    }
                }
                .defaultScrollAnchor(.trailing)
            }
            .frame(minHeight: 44)
        }
    }

    private func treatedChip(_ person: Participant) -> some View {
        let on = split.treated.contains(person.id)
        return Button { split.toggleTreated(person.id) } label: {
            Text(person.name).lineLimit(1)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 12).frame(height: 34)
                .foregroundStyle(on ? Color.accentColor : Color(uiColor: .secondaryLabel))
                .background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var captions: [EntityID: String] {
        guard split.mode == .treat, let total, total.minor > 0, let consumers else { return [:] }
        let shares = SplitAllocator.allocate(amount: total.minor, weights: Dictionary(uniqueKeysWithValues: consumers.map { ($0.participantId, $0.weight) }))
        return shares.mapValues { Money(minor: $0, currency: total.currency).formatted }
    }

    private var hint: String {
        switch split.mode {
        case .exact:
            guard let remaining = exactRemaining else { return String(localized: "Split by amount") }
            return remaining.minor == 0 ? String(localized: "All assigned") : remaining.minor > 0 ? String(localized: "\(remaining.formatted) left") : String(localized: "\(Money(minor: -remaining.minor, currency: remaining.currency).formatted) over")
        case .treat:
            guard !split.present.isEmpty else { return String(localized: "Choose at least one person") }
            guard let consumers else { return String(localized: "Choose who is being treated") }
            return TreatText.line(consumers, names: names) ?? ""
        case .even:
            let count = split.present.count
            guard count > 0 else { return String(localized: "Choose at least one person") }
            guard let consumers, TreatShape(consumers) == .none else { return String(localized: "Shared by \(count)") }
            guard let total, total.minor > 0 else { return String(localized: "Split evenly by \(count)") }
            return String(localized: "Split evenly by \(count) · \(Money(minor: total.minor / Int64(count), currency: total.currency).formatted) each")
        }
    }
}
