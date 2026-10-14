import LedgerDomain
import SwiftUI
import WidgetKit

struct WidgetRectangularView: View {
    var face: WidgetFace

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch face.state {
            case .locked:
                Text("Nyatabi Pro").font(.headline)
                Text("Unlock lock screen info").foregroundStyle(.secondary)
            case .empty:
                Text("Nyatabi").font(.headline)
                Text("Add your first expense").foregroundStyle(.secondary)
            case .protected:
                Label(face.name, systemImage: "lock.fill").font(.headline)
                Text("Locked").foregroundStyle(.secondary)
            case .ledger:
                content
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch face.primary {
        case .plan(let plan):
            Label {
                Text(verbatim: "\(WidgetText.time(plan, today: face.today)) \(plan.title)")
            } icon: {
                Image(systemName: PlanStyle.symbol(for: plan.kind))
            }
            .font(.headline)
            if let route = plan.route { Text(route).foregroundStyle(.secondary) }
            WidgetText.relative(plan.start).foregroundStyle(.secondary)
        case .spend(let label, let money):
            caption(WidgetText.spendLabel(label, short: true))
            Text(verbatim: WidgetText.amount(money, face)).font(.system(.title3, design: .rounded, weight: .bold)).privacySensitive()
        case .balance(let net):
            caption(Text(net.minor < 0 ? "You owe" : "You're owed"))
            Text(verbatim: WidgetText.amount(Money(minor: abs(net.minor), currency: net.currency), face))
                .font(.system(.title3, design: .rounded, weight: .bold)).privacySensitive()
        case .countdown(let days):
            Text(face.name).font(.headline)
            Text("Leaving in \(days) days").foregroundStyle(.secondary)
        case nil:
            Text(face.name).font(.headline)
        }
    }

    private func caption(_ label: Text) -> some View {
        Text("\(face.name) · \(label)").foregroundStyle(.secondary)
    }
}

struct WidgetInlineView: View {
    var face: WidgetFace

    var body: some View {
        switch face.state {
        case .locked: Text("Nyatabi Pro")
        case .empty: Text("Nyatabi")
        case .protected: Label(face.name, systemImage: "lock.fill")
        case .ledger: Text(line)
        }
    }

    private var line: String {
        var parts = [face.name]
        if case .day(let day, _) = face.header { parts[0] = String(localized: "\(face.name) Day \(day)") }
        switch face.primary {
        case .spend(let label, let money):
            let amount = WidgetText.amount(money, face)
            switch label {
            case .today: parts.append(String(localized: "Today \(amount)"))
            case .month: parts.append(String(localized: "This month \(amount)"))
            case .recorded, .trip: parts.append(amount)
            }
        case .balance(let net):
            let amount = WidgetText.amount(Money(minor: abs(net.minor), currency: net.currency), face)
            parts.append(net.minor < 0 ? String(localized: "You owe \(amount)") : String(localized: "You're owed \(amount)"))
        case .plan(let plan):
            parts.append("\(WidgetText.time(plan, today: face.today)) \(plan.title)")
        case .countdown(let days):
            parts.append(String(localized: "Leaving in \(days) days"))
        case nil:
            break
        }
        return parts.joined(separator: " · ")
    }
}

struct WidgetCircularView: View {
    var shortcut: WidgetShortcut

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: shortcut.symbol).font(.system(size: 22, weight: .semibold))
        }
        .accessibilityLabel(Text(shortcut.title))
    }
}
