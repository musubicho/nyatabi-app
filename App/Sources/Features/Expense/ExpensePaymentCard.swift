import LedgerDomain
import SwiftUI

enum PaymentMethodLabel {
    static func name(_ method: String) -> String {
        switch method {
        case "cash": String(localized: "Cash")
        case "card": String(localized: "Credit Card")
        case "alipay": String(localized: "Alipay")
        case "wechat": String(localized: "WeChat Pay")
        default: method
        }
    }
}

extension CardNetwork {
    var label: String {
        switch self {
        case .visa: "Visa"
        case .mastercard: "Mastercard"
        case .amex: "Amex"
        case .jcb: "JCB"
        case .unionpay: String(localized: "UnionPay")
        }
    }

    var imageName: String { "card-\(rawValue)" }
}

struct CardBrandMark: View {
    var network: CardNetwork?
    var height: CGFloat = 16

    var body: some View {
        if let network {
            Image(network.imageName)
                .resizable()
                .scaledToFit()
                .frame(height: height)
                .accessibilityLabel(network.label)
        }
    }
}

struct CardSummaryText: View {
    var network: CardNetwork?
    var last4: String?

    var body: some View {
        HStack(spacing: Spacing.xs) {
            CardBrandMark(network: network, height: 13)
            if let last4 { Text(verbatim: "•• \(last4)").monospacedDigit() }
        }
    }
}

struct ExpensePaymentCard: View {
    @Binding var payment: FormPayment
    var recent: [PaymentCard]
    var payerName: String

    var body: some View {
        FormCard {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    ForEach(FormPayment.methods, id: \.self) { method in
                        chip(PaymentMethodLabel.name(method), on: payment.method == method) {
                            payment.method = payment.method == method ? nil : method
                        }
                    }
                }
            }
            .scrollClipDisabled()
            if payment.method == "card" {
                if !recent.isEmpty {
                    Divider()
                    Text("Recently used by \(payerName)").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.s) {
                            ForEach(recent, id: \.self) { card in
                                let on = payment.cardNetwork == card.network && payment.cardLast4 == card.last4
                                chip(on: on, label: {
                                    CardSummaryText(network: card.network, last4: card.last4)
                                }, action: { payment.pick(card) })
                                .accessibilityLabel([card.network?.label, String(localized: "ending in \(card.last4)")].compactMap { $0 }.joined(separator: " "))
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                Divider()
                Text("Card Network").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.s) {
                        ForEach(CardNetwork.allCases, id: \.self) { network in
                            chip(network.label, on: payment.cardNetwork == network) {
                                payment.cardNetwork = payment.cardNetwork == network ? nil : network
                            }
                        }
                    }
                }
                .scrollClipDisabled()
                Divider()
                HStack {
                    Text("Last 4 Digits")
                    Spacer()
                    TextField(text: $payment.cardLast4, prompt: Text(verbatim: "1234")) { Text("Last 4 Digits") }
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(maxWidth: 120)
                        .onChange(of: payment.cardLast4) { _, new in
                            let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(4))
                            if digits != new { payment.cardLast4 = digits }
                        }
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        chip(on: on, label: { Text(title).lineLimit(1) }, action: action)
    }

    private func chip(on: Bool, @ViewBuilder label: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label()
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 12).frame(height: 34)
                .foregroundStyle(on ? Color.accentColor : Color(uiColor: .label))
                .background(on ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct IncludedTaxCard: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            FormCard {
                HStack {
                    Text("Tax Included")
                    Spacer()
                    TextField("0", text: $text)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(maxWidth: 140)
                }
                .frame(minHeight: 44)
            }
            Text("Already part of the amount; shown for reference only.")
                .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)).padding(.horizontal, 14)
        }
    }
}
