import SwiftUI

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

/// Category row (icon tile), or a vendor row (dashed tile) when the category is unknown.
struct SpendGroupRow: View {
    let group: AppModel.SpendGroup
    let total: Decimal

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(group.scope.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(caption).font(.footnote).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Money.format(group.amount, decimals: false)).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(share).font(.footnote).foregroundStyle(Theme.muted)
            }
            .monospacedDigit()
            .fixedSize()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let color = group.scope.category.color
        switch group.scope {
        case .category(let c):
            Image(systemName: c.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(shape.fill(color.opacity(0.12)))
        case .vendor:
            Image(systemName: "storefront")
                .font(.system(size: 14))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .overlay(shape.strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
    }

    private var caption: String {
        if case .vendor = group.scope { return "Vendor · no category" }
        let shown = group.vendors.prefix(2).joined(separator: ", ")
        return group.vendors.count > 2 ? "\(shown) +\(group.vendors.count - 2)" : shown
    }

    private var share: String {
        guard total > 0 else { return "" }
        let percent = NSDecimalNumber(decimal: group.amount / total * 100).doubleValue
        return percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }
}

/// Other-currency spends aren't in rupee totals, so say so.
struct ForeignSpendNote: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval

    var body: some View {
        let foreign = model.foreignSpend(in: range)
        if !foreign.isEmpty {
            Hairline()
            Text("Not in total: " + foreign.map { Money.format($0.amount, $0.currency) }.joined(separator: ", "))
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .padding(.top, 12)
        }
    }
}

/// Transactions behind one row. Tap one to change its category.
struct SpendListView: View {
    @Environment(AppModel.self) private var model
    let scope: AppModel.SpendScope
    let range: DateInterval
    let period: String
    @State private var selected: Txn?

    var body: some View {
        let txns = model.spendTxns(in: range, scope: scope)
        List {
            Section {
                ForEach(txns) { t in
                    Button { selected = t } label: { TxnRow(txn: t) }.buttonStyle(.plain)
                }
            } header: {
                Text("\(Money.format(txns.reduce(0) { $0 + $1.amount }, decimals: false)) \(period)")
            } footer: {
                Text("Tap a transaction to change its category.")
            }
        }
        .navigationTitle(scope.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $selected) { TxnDetailView(txn: $0) }
    }
}

/// Money out that isn't counted as spend, so every total can be checked. Shows nothing when there's none.
struct LeftOutSection: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval
    let period: String
    let kinds: [Kind]
    var heading = "Not counted as spend"

    var body: some View {
        let rows = kinds.map { (kind: $0, txns: model.debits(of: $0, in: range)) }.filter { !$0.txns.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(heading).font(.headline).foregroundStyle(Theme.ink).padding(.bottom, 12)
                ForEach(rows, id: \.kind) { row in
                    Hairline()
                    NavigationLink { LeftOutListView(kind: row.kind, range: range, period: period) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.kind.leftOutTitle).font(.callout.weight(.semibold))
                                    .foregroundStyle(row.kind == .review ? Theme.warning : Theme.ink)
                                Text(row.kind.leftOutReason).font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 8)
                            Text(Money.format(row.txns.reduce(0) { $0 + $1.amount }, decimals: false))
                                .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 28)
        }
    }
}

struct LeftOutListView: View {
    @Environment(AppModel.self) private var model
    let kind: Kind
    let range: DateInterval
    let period: String
    @State private var selected: Txn?

    var body: some View {
        let txns = model.debits(of: kind, in: range)
        List {
            Section {
                ForEach(txns) { t in
                    Button { selected = t } label: { TxnRow(txn: t) }.buttonStyle(.plain)
                }
            } header: {
                Text("\(Money.format(txns.reduce(0) { $0 + $1.amount }, decimals: false)) \(period)")
            } footer: {
                Text("If one of these is a real spend, tap it and set Type to Spend." + (kind == .review ? " If it paid a card bill, choose Card bill." : ""))
            }
        }
        .navigationTitle(kind.leftOutTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $selected) { TxnDetailView(txn: $0) }
    }
}

private extension Kind {
    var leftOutTitle: String {
        switch self {
        case .review: "To check"
        case .transfer: "Own transfers"
        case .billPayment: "Card bill payments"
        case .trading: "Trading"
        case .duplicate: "Duplicate SMS"
        case .refund: "Reversed payments"
        case .spend, .income: label
        }
    }

    var leftOutReason: String {
        switch self {
        case .review: "Large bank payments, payee not in SMS"
        case .transfer: "Between your own accounts"
        case .billPayment: "Card spends are already counted"
        case .trading: "Sent to Zerodha"
        case .duplicate: "Same payment, second SMS"
        case .refund: "Money came back"
        case .spend, .income: ""
        }
    }
}

/// Form rows for a spend's category. Picking Other shows a field to type a new one.
struct CategoryPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var category: Category
    @Binding var newName: String

    var body: some View {
        Picker("Category", selection: $category) {
            ForEach(Category.menuGroups, id: \.self) { group in
                Section { options(group) }
            }
            if !model.customCategories.isEmpty {
                Section { options(model.customCategories) }
            }
            Section { options([.others]) }
        }
        if category == .others {
            TextField("Type a category, e.g. Pets", text: $newName)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onChange(of: newName) { _, name in
                    if name.count > Category.nameLimit { newName = String(name.prefix(Category.nameLimit)) }
                }
        }
    }

    private func options(_ categories: [Category]) -> some View {
        ForEach(categories) { Label($0.label, systemImage: $0.icon).tag($0) }
    }
}
