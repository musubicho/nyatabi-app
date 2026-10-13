import StoreKit
import SwiftUI

enum PaywallPage: Hashable, Identifiable {
    case pro, images, chat

    var id: Self { self }

    func stillWanted(isPro: Bool) -> Bool { self != .pro || !isPro }

    func crossSell(lobeHub: Bool) -> PaywallPage? {
        switch self {
        case .pro: lobeHub ? nil : .chat
        case .images, .chat: .pro
        }
    }
}

enum PaywallContext: Equatable {
    case settings(PaywallPage)
    case chatQuota(pro: Bool, resetsAt: Date?)
    case imageQuota(pro: Bool, resetsAt: Date?)
    case ledgerLimit
    case export
    case trackExport
    case trailStyle
    case recapWatermark
    case backup
    case placeSearch

    var page: PaywallPage {
        switch self {
        case .settings(let page): page
        case .chatQuota: .chat
        case .imageQuota: .images
        case .ledgerLimit, .export, .trackExport, .trailStyle, .recapWatermark, .backup, .placeSearch: .pro
        }
    }

    func unlocks(_ bought: PaywallPage) -> Bool { bought == page || bought == .pro }
}

enum PaywallLinks {
    static var terms: URL { url("terms", language: Bundle.main.preferredLocalizations.first ?? "en") }
    static var privacy: URL { url("privacy", language: Bundle.main.preferredLocalizations.first ?? "en") }

    static func url(_ page: String, language: String) -> URL {
        let prefix = language == "zh-Hans" ? "zh-Hans/" : language.hasPrefix("ja") ? "ja/" : ""
        guard let url = URL(string: "https://nyatabi.app/\(prefix)\(page)") else { preconditionFailure("invalid paywall page \(page)") }
        return url
    }
}

struct PaywallNotice: Equatable {
    var text: String
    var isError: Bool
    var blocksBuying = false
}

struct PaywallBar: View {
    var title: String
    var busy: Bool
    var enabled: Bool
    var terms: String?
    var notice: PaywallNotice?
    var onRetry: (() -> Void)?
    var onRestore: () -> Void
    var action: () -> Void

    var body: some View {
        VStack(spacing: Spacing.s) {
            if let notice {
                HStack(spacing: Spacing.s) {
                    Text(notice.text).foregroundStyle(notice.isError ? Color.red : Color.secondary)
                    if let onRetry { Button("Retry", action: onRetry).fontWeight(.semibold) }
                }
                .font(.footnote)
                .multilineTextAlignment(.center)
            }
            ReceiptPrimaryButton(title: title, id: "paywall-buy", busy: busy, action: action)
                .disabled(!enabled || busy)
            if let terms {
                Text(terms).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: Spacing.l) {
                Button("Restore Purchases", action: onRestore)
                Link("Terms of Use", destination: PaywallLinks.terms)
                Link("Privacy Policy", destination: PaywallLinks.privacy)
            }
            .font(.caption)
            .frame(minHeight: 32)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.m)
    }
}

struct PaywallContextCard: View {
    var context: PaywallContext

    var body: some View {
        if let content {
            HStack(alignment: .top, spacing: Spacing.m) {
                IconTile(symbol: content.symbol, color: .accentColor)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(content.title).font(.body.weight(.semibold))
                    Text(content.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.l)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private var content: (symbol: String, title: String, detail: String)? {
        switch context {
        case .settings:
            return nil
        case .chatQuota(let pro, let resetsAt):
            let day = resetsAt.map { $0.formatted(.dateTime.month().day()) } ?? ""
            return ("bubble.left", pro ? String(localized: "AI quota for this period is used up") : String(localized: "This month's free AI quota is used up"),
                    String(localized: "Resets on \(day). Buy a pack to keep chatting now."))
        case .imageQuota(let pro, let resetsAt):
            let time = resetsAt.map { $0.formatted(.dateTime.month().day().hour().minute()) } ?? ""
            return ("viewfinder", pro ? String(localized: "Photo recognitions for this period are used up") : String(localized: "Today's free photo recognitions are used up"),
                    String(localized: "Resets \(time). The photo is saved, and you can still record it by hand."))
        case .ledgerLimit:
            return ("book.closed", String(localized: "Ledger limit reached"),
                    String(localized: "The free plan allows 2 active ledgers you created. Upgrade to Pro to make room for the next trip."))
        case .export:
            return ("tablecells", String(localized: "Excel export needs Pro"), String(localized: "Export a ledger as a spreadsheet when the trip ends."))
        case .trackExport:
            return ("point.bottomleft.forward.to.point.topright.scurvepath", String(localized: "Track export needs Pro"),
                    String(localized: "Save this trip's route as GPX or CSV for maps and fitness apps."))
        case .trailStyle:
            return ("scribble.variable", String(localized: "More replay styles come with Pro"),
                    String(localized: "Time gradient, glow, comet trail and a camera that rides along."))
        case .recapWatermark:
            return ("film", String(localized: "Pro removes the recap watermark"),
                    String(localized: "Recap videos you make leave out the mascot badge."))
        case .backup:
            return ("icloud.and.arrow.up", String(localized: "iCloud Backup needs Pro"), String(localized: "Back up this iPhone and restore on a new one"))
        case .placeSearch:
            return ("mappin", String(localized: "Strict place filters need Pro"),
                    String(localized: "Pro filters nearby places by rating, reviews and opening hours, with 100 enhanced searches each period."))
        }
    }
}

struct PaywallStamp: View {
    var text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        Text(text)
            .font(.system(.title3, design: .serif, weight: .black))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s)
            .overlay(RoundedRectangle(cornerRadius: Spacing.s, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 3))
            .rotationEffect(.degrees(-12))
            .scaleEffect(landed || reduceMotion ? 1 : 1.8)
            .opacity(landed ? 0.92 : 0)
            .padding(Spacing.l)
            .onAppear { withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.3)) { landed = true } }
            .accessibilityLabel(text)
            .accessibilityIdentifier("paywall-stamp")
    }
}

struct CrossSellLink: View {
    var target: PaywallPage
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            let link = Text("\(Text(offer).fontWeight(.semibold)) \(Text(Image(systemName: "chevron.right")).font(.caption.weight(.bold)))")
            Text("\(Text(question).foregroundStyle(Color.secondary)) \(link)")
                .font(.subheadline)
                .foregroundStyle(Color.accentColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
                .accessibilityLabel(Text("\(Text(question)) \(Text(offer))"))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("billing-show-\(target)")
    }

    private var question: LocalizedStringKey {
        switch target {
        case .pro: "Want more member benefits?"
        case .images: "Just need a few more recognitions?"
        case .chat: "Just want to chat a bit more?"
        }
    }

    private var offer: LocalizedStringKey {
        switch target {
        case .pro: "See Pro subscription"
        case .images: "Buy recognitions once"
        case .chat: "Buy chat AI once"
        }
    }
}

struct PaywallSignIn: View {
    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.l) {
                Text("Sign in so your purchase stays with your account").font(.headline).multilineTextAlignment(.center)
                LoginButtons(fill: .cardBackground, height: 50)
                Text("Your ledgers and saved records are kept").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle("Sign In")
        .navigationBarTitleDisplayMode(.inline)
        .lobeHubVerificationSheet()
    }
}

private func isYearly(_ product: Product) -> Bool {
    product.subscription?.subscriptionPeriod.unit == .year
}

struct PlanStub: View {
    var yearly: Bool
    var price: String
    var perMonth: String
    var isSelected: Bool

    var body: some View {
        Ticket(stroke: isSelected ? Color.accentColor : Color.kin.opacity(0.2), radius: 18) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(yearly ? "YEARLY" : "MONTHLY").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.kin)
                Text(yearly ? "Yearly" : "Monthly").font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price).font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                    Text(yearly ? "/year" : "/month").font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, Spacing.s)
            }
            .padding(Spacing.m + 2)
        } content: {
            Text(yearly ? "\(perMonth)/month" : "Renews monthly; cancel anytime")
                .font(.caption).foregroundStyle(.secondary)
                .padding(Spacing.m + 2)
        }
        .foregroundStyle(Color.primary)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Text(verbatim: "选").font(.system(size: 16, weight: .black, design: .serif))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                    .rotationEffect(.degrees(-14))
                    .opacity(0.9)
                    .padding(Spacing.s + 2)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            if yearly {
                Text("Best value").font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.cardBackground)
                    .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                    .background(Color.kin, in: Capsule())
                    .offset(x: Spacing.m + 2, y: -10)
            }
        }
        .shadow(color: Color.accentColor.opacity(isSelected ? 0.14 : 0), radius: 12, y: 6)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: isSelected)
    }
}

struct ActiveProStub: View {
    var expiresAt: Date?
    var onManage: () -> Void

    var body: some View {
        Ticket(stroke: Color.kin.opacity(0.2), radius: 18) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(verbatim: "ACTIVE").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.kin)
                Text("Nyatabi Pro is active").font(.headline)
                if let expiresAt {
                    Text("Renews or ends on \(expiresAt.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.trailing, 44)
            .padding(Spacing.m + 2)
        } content: {
            Button(action: onManage) {
                HStack(spacing: Spacing.xs) {
                    Text("Manage Subscription").fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, Spacing.m + 2)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.primary)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "checkmark").font(.system(size: 15, weight: .black))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                .rotationEffect(.degrees(-14))
                .opacity(0.9)
                .padding(Spacing.s + 2)
                .accessibilityHidden(true)
        }
    }
}

extension PlanStub {
    init(product: Product, isSelected: Bool) {
        self.init(yearly: isYearly(product), price: product.displayPrice,
                  perMonth: (product.price / 12).formatted(product.priceFormatStyle), isSelected: isSelected)
    }
}
