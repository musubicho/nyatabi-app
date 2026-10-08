import Foundation

public struct FormPayment: Hashable, Sendable {
    public static let methods = ["cash", "card", "alipay", "wechat"]

    public var method: String?
    public var cardNetwork: CardNetwork?
    public var cardLast4: String

    public init(_ payment: PaymentDraft?) {
        method = payment?.method
        cardNetwork = payment?.cardNetwork
        cardLast4 = payment?.cardLast4 ?? ""
    }

    public mutating func payerChanged() {
        cardNetwork = nil
        cardLast4 = ""
    }

    public mutating func pick(_ card: PaymentCard) {
        method = "card"
        cardNetwork = card.network
        cardLast4 = card.last4
    }

    public func draft(payer: EntityID, amountMinor: Int64, base: PaymentDraft?) throws -> PaymentDraft {
        guard method == "card" else { return PaymentDraft(payer, amountMinor: amountMinor, method: method) }
        let last4 = cardLast4.trimmingCharacters(in: .whitespaces)
        guard last4.isEmpty || (last4.count == 4 && last4.allSatisfy { $0.isASCII && $0.isNumber }) else { throw DomainError.invalidCard }
        let keepsCashback = base?.participantId == payer && base?.method == "card"
        return PaymentDraft(payer, amountMinor: amountMinor, method: method, cardNetwork: cardNetwork, cardLast4: last4.isEmpty ? nil : last4,
                            cashback: keepsCashback ? base?.cashback : nil)
    }
}
