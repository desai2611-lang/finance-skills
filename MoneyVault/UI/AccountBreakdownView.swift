import SmsParser
import SwiftUI

struct AccountBreakdownView: View {
    @Environment(AppModel.self) private var model
    @State private var editingBank: Source?
    @State private var editingCard: Source?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Switches choose what counts in the total balance. A card that's on subtracts what you owe on it.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                ForEach(Source.banks) { bank in
                    AccountCard(source: bank) { editingBank = bank }
                }
                ForEach(Source.cards) { card in
                    AccountCard(source: card) { editingCard = card }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Account balances")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $editingBank) { BalanceEditor(bank: $0) }
        .sheet(item: $editingCard) { CardEditor(card: $0) }
    }
}

extension Source: @retroactive Identifiable {
    public var id: String { rawValue }
}

struct AccountCard: View {
    @Environment(AppModel.self) private var model
    let source: Source
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                SourceIcon(source: source, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.rawValue).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 4)
                Toggle("Include in total", isOn: Binding(
                    get: { model.includedInTotal(source) },
                    set: { model.setIncluded($0, for: source) }))
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            Button(action: edit) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 8) {
                        amount
                        pill
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                }
                .padding(.leading, 70)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Text("Recent activity").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                NavigationLink("See all") { ActivityView(source: source) }
                    .font(.subheadline)
                    .tint(Theme.accent)
            }
            .padding(.top, 6)
            let recent = model.recent(source)
            if recent.isEmpty {
                Text("Nothing yet").font(.subheadline).foregroundStyle(Theme.muted)
            }
            ForEach(recent) { t in
                Divider()
                TxnRow(txn: t, showSource: false)
            }
        }
        .padding(18)
        .card()
    }

    private var subtitle: String {
        let st = model.state(source)
        if source.isCard {
            let spent = Money.format(model.cycleSpend(source), decimals: false)
            if let avl = st.availableLimit { return "\(spent) this cycle · Avl \(Money.format(avl, decimals: false))" }
            return "\(spent) spent this cycle"
        }
        guard let asOf = st.balanceAsOf else { return "Savings · tap › to set balance" }
        let when = asOf.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
        return "\(st.balanceFromSms ? "SMS" : "Set by you") · \(when)"
    }

    @ViewBuilder private var amount: some View {
        let value: Decimal? = source.isCard ? model.outstanding(source).map { -$0 } : model.state(source).balance
        if let value {
            Text(Money.format(value))
                .font(.system(size: 32, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text(source.isCard ? "Set limit" : "Set balance")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder private var pill: some View {
        if source.isCard {
            let diff = model.cycleSpend(source) - model.previousCycleSpend(source)
            if diff != 0 {
                TrendPill(amount: diff, suffix: diff > 0 ? "more than last cycle" : "less than last cycle", upIsGood: false)
            }
        } else {
            let st = model.state(source)
            let stale = st.balanceAsOf.map { Date().timeIntervalSince($0) > 10 * 86_400 } ?? false
            VStack(alignment: .leading, spacing: 8) {
                let net = model.monthNet(source)
                if net != 0 { TrendPill(amount: net, suffix: "this month") }
                if stale && !source.smsCarriesBalance { Chip(text: "Check bank app") }
            }
        }
    }
}

struct BalanceEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bank: Source
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Balance", text: $text).keyboardType(.decimalPad)
                } header: {
                    Text("Current balance in \(bank.rawValue)")
                } footer: {
                    Text(bank.smsCarriesBalance
                         ? "IDFC SMS include the balance, so this corrects itself on the next transaction."
                         : "\(bank.shortName) UPI SMS don't include the balance. Vault adds and subtracts from this number. Check it against the bank app every week or two.")
                }
            }
            .navigationTitle(bank.shortName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let d = Money.parse(text) { model.setBalance(d, for: bank) }
                        dismiss()
                    }
                    .disabled(Money.parse(text) == nil)
                }
            }
            .onAppear { text = model.state(bank).balance.map { "\($0)" } ?? "" }
        }
        .presentationDetents([.medium])
    }
}

struct CardEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let card: Source
    @State private var limit = ""
    @State private var available = ""
    @State private var statementDay = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Total credit limit", text: $limit).keyboardType(.decimalPad)
                    TextField("Available limit right now", text: $available).keyboardType(.decimalPad)
                } footer: {
                    Text("Most card SMS include the available limit, so it updates itself. Total limit is only used to show outstanding.")
                }
                Section {
                    Picker("Statement day", selection: $statementDay) {
                        Text("Not set (calendar month)").tag(0)
                        ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
                    }
                } footer: {
                    Text("The day your bill is generated. \"This cycle\" spend starts the day after.")
                }
            }
            .navigationTitle(card.shortName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setCard(card, creditLimit: Money.parse(limit), availableLimit: Money.parse(available),
                                      statementDay: statementDay == 0 ? nil : statementDay)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let st = model.state(card)
                limit = st.creditLimit.map { "\($0)" } ?? ""
                available = st.availableLimit.map { "\($0)" } ?? ""
                statementDay = st.statementDay ?? 0
            }
        }
    }
}
