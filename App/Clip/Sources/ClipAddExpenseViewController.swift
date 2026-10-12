import LedgerDomain
import LedgerPersistence
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class ClipExpenseDraft {
    static let categories = ["food", "drinks", "transit", "tickets", "shopping", "convenience", "lodging", "alcohol"]

    let state: ClipTripState
    let me: EntityID
    var amount = ""
    var currency: String
    var category = "food"
    var note = ""
    var error: String?

    init(state: ClipTripState, me: EntityID) {
        self.state = state
        self.me = me
        currency = state.ledger.defaultCurrency
    }

    var currencies: [String] {
        var seen: [String] = []
        for code in [state.ledger.defaultCurrency, state.ledger.settlementCurrency] + state.rows.map(\.currency) where !seen.contains(code) {
            seen.append(code)
        }
        return seen
    }

    var money: Money? { Money(parsing: AmountInput.raw(amount), currency: currency) }

    var eachShare: Money? {
        guard let money, !state.splitParticipants.isEmpty else { return nil }
        return Money(minor: money.minor / Int64(state.splitParticipants.count), currency: currency)
    }

    func save() -> Bool {
        guard let money else { return false }
        let draft = QuickExpense.draft(ledgerId: state.ledger.id, payer: me, participants: state.splitParticipants, amountMinor: money.minor,
                                       currency: currency, category: category, title: note, occurredAt: Date())
        do {
            _ = try ClipServices.store.createExpense(draft)
            return true
        } catch {
            self.error = NetworkFailure.message(error)
            return false
        }
    }
}

final class ClipAddExpenseViewController: UIViewController {
    private let draft: ClipExpenseDraft
    private var saveItem: UIBarButtonItem?

    init(state: ClipTripState, me: EntityID) {
        draft = ClipExpenseDraft(state: state, me: me)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Add Expense")
        view.backgroundColor = .pageBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let save = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.save() })
        navigationItem.rightBarButtonItem = save
        saveItem = save
        let host = UIHostingController(rootView: ClipAddExpenseView(draft: draft) { [weak self] in
            guard let self else { return }
            ClipAccount.offerFullApp(from: self)
        })
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        trackValidity()
    }

    private func trackValidity() {
        withObservationTracking {
            saveItem?.isEnabled = draft.money != nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackValidity() }
        }
    }

    private func save() {
        guard draft.save() else { return }
        dismiss(animated: true)
    }
}

struct ClipAddExpenseView: View {
    @Bindable var draft: ClipExpenseDraft
    var onChangeSplit: () -> Void
    @FocusState private var amountFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.l) {
                HStack(spacing: Spacing.s) {
                    TextField("0", text: Binding(get: { draft.amount }, set: { draft.amount = AmountInput.raw($0) }))
                        .keyboardType(.decimalPad)
                        .focused($amountFocused)
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .fixedSize()
                    Menu {
                        Picker("Currency", selection: $draft.currency) {
                            ForEach(draft.currencies, id: \.self) { Text($0).tag($0) }
                        }
                    } label: {
                        Label(draft.currency, systemImage: "chevron.down").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.capsule(.neutral))
                    .controlSize(.small)
                }
                .padding(.top, Spacing.l)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 4), spacing: Spacing.s) {
                    ForEach(ClipExpenseDraft.categories, id: \.self) { id in
                        categoryChip(id)
                    }
                }

                TextField("Note", text: $draft.note)
                    .padding(.horizontal, Spacing.l)
                    .frame(height: 44)
                    .background(Color.cardBackground, in: Capsule())

                splitCard

                if let error = draft.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, Spacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.pageBackground)
        .onAppear { amountFocused = true }
    }

    private func categoryChip(_ id: String) -> some View {
        let selected = draft.category == id
        return Button { draft.category = id } label: {
            VStack(spacing: Spacing.xs) {
                IconTile(symbol: CategoryStyle.symbol(for: id), color: Color(uiColor: CategoryStyle.color(for: id)))
                Text(CategoryPresets.displayName(for: id) ?? id).font(.caption).foregroundStyle(.primary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var splitCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text("I paid · split evenly among \(draft.state.splitParticipants.count)").font(.body.weight(.medium))
                Spacer()
                if let each = draft.eachShare {
                    Text("Each \(each.formatted)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack {
                Text("Change who paid or how it's split in the full app.").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("Change", action: onChangeSplit).buttonStyle(.capsule(.neutral)).controlSize(.small)
            }
        }
        .padding(Spacing.l)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
