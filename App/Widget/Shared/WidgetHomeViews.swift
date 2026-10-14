import LedgerDomain
import SwiftUI
import WidgetKit

struct WidgetSmallView: View {
    var face: WidgetFace

    var body: some View {
        switch face.state {
        case .locked: WidgetLockedView()
        case .empty: WidgetEmptyView()
        case .protected: WidgetProtectedView(face: face)
        case .ledger: WidgetSummaryView(face: face)
        }
    }
}

struct WidgetMediumView: View {
    var face: WidgetFace
    var shortcuts: [WidgetShortcut]

    var body: some View {
        if face.state == .locked {
            WidgetLockedView()
        } else {
            HStack(spacing: 14) {
                WidgetSmallView(face: face).frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 6) {
                    ForEach(Array(shortcuts.enumerated()), id: \.offset) { index, shortcut in
                        WidgetShortcutButton(shortcut: shortcut, ledgerId: face.state == .ledger ? face.ledgerId : nil, prominent: index == 0)
                    }
                }
                .frame(width: 118)
            }
        }
    }
}

struct WidgetSummaryView: View {
    var face: WidgetFace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(face: face)
            Spacer(minLength: 6)
            if let primary = face.primary { WidgetPrimary(face: face, primary: primary) }
            Spacer(minLength: 6)
            if let secondary = face.secondary {
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    WidgetSecondary(face: face, secondary: secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct WidgetShortcutButton: View {
    var shortcut: WidgetShortcut
    var ledgerId: EntityID?
    var prominent: Bool

    var body: some View {
        Link(destination: shortcut.link(ledgerId: ledgerId).url) {
            HStack(spacing: 8) {
                Image(shortcut.musubi).resizable().scaledToFit().frame(width: 16, height: 16)
                Text(shortcut.title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(prominent ? Color.widgetAccent : Color.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(prominent ? Color.widgetAccent.opacity(0.1) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct WidgetLockedView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nyatabi Pro").font(.subheadline.weight(.semibold))
            Text("Unlock to see today's spending and your next stop")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text("Get Pro").font(.footnote.weight(.semibold)).foregroundStyle(Color.widgetAccent)
        }
        .frame(maxWidth: 110, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WidgetEmptyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image("musubi-edit")
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .frame(width: 40, height: 40)
                .background(Color.widgetAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Spacer(minLength: 0)
            Text("Add your first expense").font(.subheadline.weight(.semibold))
            Text("Create a trip or a daily ledger in Nyatabi").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct WidgetProtectedView: View {
    var face: WidgetFace

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHeader(face: face)
            Spacer(minLength: 0)
            Image(systemName: "lock.fill").font(.title3).foregroundStyle(.secondary)
            Text("Locked").font(.subheadline.weight(.semibold))
            Text("Open Nyatabi to unlock").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
