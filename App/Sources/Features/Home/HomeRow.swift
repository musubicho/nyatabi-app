import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct HomeRow: Identifiable {
    enum Tone { case owe, receive, neutral, warning }
    struct Face: Hashable { var name: String; var avatar: String? }
    struct Share: Hashable { var category: String; var amount: Money; var isRest = false }
    struct Spend: Hashable { var merchant: String; var amount: Money }

    var ledger: Ledger
    var members: Int
    var total: Money
    var status: String
    var tone: Tone
    var net: Money?
    var today: Money
    var todayCount = 0
    var faces: [Face] = []
    var expenseCount: Int
    var firstAt: Date?
    var lastAt: Date?
    var lastActivity: Date?
    var isReadOnly = false
    var isMembershipReadOnly = false
    var isOwner = true
    var plans: [Plan] = []
    var open = false
    var openItems = 0
    var month = Money(minor: 0, currency: "")
    var year = Money(minor: 0, currency: "")
    var myShare: Money?
    var monthShares: [Share] = []
    var todayItems: [Spend] = []
    var id: EntityID { ledger.id }
    var spend: SpendFigure? { SpendFigure.headline(isTrip: ledger.isTrip, total: total, month: month, year: year) }

    // ledgerId: only that ledger's row, so one card does not total every ledger.
    static func fetchAll(_ db: Database, actorId: EntityID, now: Date = Date(), ledgerId: EntityID? = nil) throws -> [HomeRow] {
        var ledgers = Ledger.filter(Column("deletedAt") == nil)
        if let ledgerId { ledgers = ledgers.filter(key: ledgerId.description) }
        return try ledgers.order(Column("createdAt").desc).fetchAll(db).map { ledger -> HomeRow in
            var calendar = Calendar.current
            calendar.timeZone = HomePicker.zone(of: ledger)
            let dayStart = calendar.startOfDay(for: now)
            let today = dayStart..<(calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400))
            let stats = try LedgerStore.fetchStats(db, ledgerId: ledger.id)
            let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledger.id)
            let me = try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == actorId.description).fetchOne(db)?.participantId
            let net = settlement.rows.first { $0.participantId == me }?.net
            let incomplete = !stats.missingRates.isEmpty || !settlement.missingRates.isEmpty
            let status: String
            let tone: Tone
            if incomplete { status = String(localized: "Exchange rate missing"); tone = .warning }
            else if let net, net.minor != 0 {
                status = net.minor > 0 ? String(localized: "You're owed \(Money(minor: abs(net.minor), currency: net.currency).formatted)") : String(localized: "You owe \(Money(minor: abs(net.minor), currency: net.currency).formatted)")
                tone = net.minor > 0 ? .receive : .owe
            } else { status = stats.categories.isEmpty ? String(localized: "No expenses yet") : String(localized: "Settled up"); tone = .neutral }
            let people = try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil && Column("isGuest") == false).order(Column("createdAt")).fetchAll(db)
            let activity = try Row.fetchOne(db, sql: """
                    SELECT COUNT(*) AS count, MIN(occurredAt) AS first, MAX(COALESCE(endsAt, occurredAt)) AS last, MAX(createdAt) AS touched
                    FROM expense WHERE ledgerId = ? AND deletedAt IS NULL
                    """, arguments: [ledger.id.description])
            var row = HomeRow(
                ledger: ledger,
                members: people.count,
                total: Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency),
                status: status, tone: tone, net: net,
                today: Money(minor: 0, currency: stats.currency),
                faces: people.map { .init(name: $0.name, avatar: $0.avatar) },
                expenseCount: activity?["count"] ?? 0,
                firstAt: activity?["first"], lastAt: activity?["last"],
                lastActivity: activity?["touched"],
                isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id),
                isMembershipReadOnly: try LedgerStore.isLedgerMembershipReadOnly(db, ledgerId: ledger.id),
                isOwner: try LedgerStore.isOwner(db, ledgerId: ledger.id)
            )
            row.myShare = stats.people.first { $0.participantId == me }?.total
            guard ledger.archivedAt == nil else { return row }
            let todayStats = try LedgerStore.fetchStats(db, ledgerId: ledger.id, in: today)
            row.today.minor = todayStats.categories.reduce(0) { $0 + $1.total.minor }
            row.todayCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM expense WHERE ledgerId = ? AND deletedAt IS NULL AND occurredAt >= ? AND occurredAt < ?",
                                              arguments: [ledger.id.description, today.lowerBound, today.upperBound]) ?? 0
            if ledger.isTrip {
                row.plans = try LedgerStore.fetchPlans(db, ledgerId: ledger.id)
                row.openItems = try LedgerStore.openReceiptCount(db, ledgerId: ledger.id)
                row.open = incomplete || (net?.minor ?? 0) != 0 || row.openItems > 0
            } else {
                let zone = HomePicker.zone(of: ledger)
                let monthStats = try LedgerStore.fetchStats(db, ledgerId: ledger.id, in: LedgerMonth(now, in: zone).range(in: zone))
                row.month = Money(minor: monthStats.categories.reduce(0) { $0 + $1.total.minor }, currency: monthStats.currency)
                row.monthShares = shares(monthStats.categories.map { ($0.name, $0.total) })
                if row.month.minor == 0, let year = calendar.dateInterval(of: .year, for: now) {
                    let yearStats = try LedgerStore.fetchStats(db, ledgerId: ledger.id, in: year.start..<year.end)
                    row.year = Money(minor: yearStats.categories.reduce(0) { $0 + $1.total.minor }, currency: yearStats.currency)
                }
                row.todayItems = try Row.fetchAll(db, sql: """
                        SELECT e.merchant, e.currency, SUM(l.amountMinor) AS minor FROM expense e JOIN expenseLine l ON l.expenseId = e.id
                        WHERE e.ledgerId = ? AND e.deletedAt IS NULL AND e.occurredAt >= ? AND e.occurredAt < ?
                        GROUP BY e.id ORDER BY e.occurredAt DESC LIMIT 3
                        """, arguments: [ledger.id.description, today.lowerBound, today.upperBound])
                    .map { Spend(merchant: $0["merchant"], amount: Money(minor: $0["minor"], currency: $0["currency"])) }
            }
            return row
        }.sorted { ($0.lastActivity ?? $0.ledger.createdAt) > ($1.lastActivity ?? $1.ledger.createdAt) }
    }

    static func shares(_ totals: [(category: String, amount: Money)]) -> [Share] {
        let spent = totals.filter { $0.amount.minor > 0 }.sorted { $0.amount.minor > $1.amount.minor }
        var top = spent.prefix(3).map { Share(category: $0.category, amount: $0.amount) }
        let rest = spent.dropFirst(3).reduce(0) { $0 + $1.amount.minor }
        guard rest > 0, let currency = top.first?.amount.currency else { return top }
        if let other = top.firstIndex(where: { $0.category == CategoryPresets.other }) {
            top[other].amount.minor += rest
            top[other].isRest = true
        } else {
            top.append(Share(category: CategoryPresets.other, amount: Money(minor: rest, currency: currency), isRest: true))
        }
        return top
    }
}

struct HomeRowView: View {
    var row: HomeRow

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image("cover-" + LedgerCovers.cover(type: row.ledger.type, name: row.ledger.name))
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .saturation(isArchived ? 0 : 1)
                .opacity(isArchived ? 0.6 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.ledger.name).font(.body.weight(.semibold)).lineLimit(1)
                Group {
                    if LedgerAccess.shared.isLocked(row.id) {
                        HStack(spacing: 3) {
                            Image(systemName: "lock.fill").imageScale(.small)
                            Text("Locked")
                        }
                    } else if let balance {
                        // People and balance first, so a long date range truncates instead of the balance.
                        Text(verbatim: people + " · ") + Text(verbatim: balance).foregroundStyle(statusColor) + Text(verbatim: dates.map { " · " + $0 } ?? "")
                    } else {
                        Text(meta)
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            if LedgerAccess.shared.isLocked(row.id) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            } else if isArchived {
                Text(row.total.formatted).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                SettledStamp(size: 30)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    if let spend = row.spend {
                        Text(spend.amount.formatted)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                        Text(spend.period.label).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(row.status).font(.subheadline).foregroundStyle(statusColor)
                    }
                }
                .lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
    }

    private var isArchived: Bool { row.ledger.archivedAt != nil }

    private var people: String { String(localized: "\(row.members) people") }

    private var dates: String? {
        guard let first = row.firstAt, let last = row.lastAt else { return nil }
        return Calendar.current.isDate(first, inSameDayAs: last) ? ExpenseDates.day(first) : ExpenseDates.range(first, last)
    }

    private var meta: String {
        var parts = [people] + [dates].compactMap { $0 }
        if row.expenseCount > 0 { parts.append(String(localized: "\(row.expenseCount) expenses")) }
        return parts.joined(separator: " · ")
    }

    // The balance rides in the subtitle once the right side shows spending; a one-person ledger has nothing to settle.
    private var balance: String? {
        guard !isArchived, row.spend != nil else { return nil }
        if row.tone == .warning { return row.status }
        return row.members > 1 ? row.status : nil
    }

    private var statusColor: Color { row.tone.tint }
}

extension HomeRow.Tone {
    var tint: Color {
        switch self {
        case .owe: .accentColor
        case .receive: .matcha
        case .warning: .orange
        case .neutral: .secondary
        }
    }

    var uiColor: UIColor {
        switch self {
        case .owe: .accent
        case .receive: .matcha
        case .warning: .systemOrange
        case .neutral: .secondaryLabel
        }
    }
}

