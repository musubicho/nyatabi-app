import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

// The expense form's name field takes a whole line ("鳗鱼饭 3800 我和小明"): after a pause, Apple's on-device model splits it into the
// name, amount and currency, and QuickEntryText's rules set who paid and who shares. Only on a new expense with no amount typed yet,
// and only where the model runs; elsewhere the line stays as the name.
struct SentenceFields {
    var merchant: Binding<String>
    var amount: Binding<String>
    var currency: Binding<String>
    var payer: Binding<EntityID>
    var split: Binding<FormSplit>
    var participants: [Participant]
    var currencies: [String]
    var ledgerId: EntityID
}

private struct SentenceSplitting: ViewModifier {
    let fields: SentenceFields
    let active: Bool
    @State private var task: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.onChange(of: fields.merchant.wrappedValue) { _, line in
            task?.cancel()
            guard active, fields.amount.wrappedValue.isEmpty, QuickEntryModel.isReady, QuickEntryText.looksLikeExpense(line) else { return }
            task = Task {
                try? await Task.sleep(for: .milliseconds(400))
                let me = myId()
                let names = fields.participants.map(\.name)
                let myName = fields.participants.first { $0.id == me }?.name ?? ""
                guard !Task.isCancelled, let entry = try? await QuickEntryModel.read(line, members: names, me: myName), !Task.isCancelled,
                      fields.merchant.wrappedValue == line, fields.amount.wrappedValue.isEmpty else { return }
                apply(entry, me: me)
            }
        }
    }

    private func apply(_ entry: QuickEntryModel.Entry, me: EntityID?) {
        let id = { (person: QuickEntryText.Person) -> EntityID? in
            switch person {
            case .me: me
            case .member(let name): fields.participants.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
            }
        }
        withAnimation(.easeOut(duration: 0.25)) {
            fields.merchant.wrappedValue = entry.merchant
            fields.amount.wrappedValue = NSDecimalNumber(decimal: entry.amount).stringValue
            if let code = entry.currency, fields.currencies.contains(code) { fields.currency.wrappedValue = code }
            if let paid = id(entry.people.payer) { fields.payer.wrappedValue = paid }
            if let consumers = entry.people.consumers?.compactMap(id), !consumers.isEmpty {
                fields.split.wrappedValue = FormSplit(line: nil, payer: fields.payer.wrappedValue, fallback: consumers)
            }
        }
    }

    private func myId() -> EntityID? {
        let store = AppServices.store
        return try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == fields.ledgerId.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
        }
    }
}

extension View {
    func splitsSentence(_ fields: SentenceFields, active: Bool) -> some View {
        modifier(SentenceSplitting(fields: fields, active: active))
    }
}
