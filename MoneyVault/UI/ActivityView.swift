import SmsParser
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    var source: Source?
    @State private var filter: Kind?
    @State private var selected: Txn?

    private var days: [(day: Date, txns: [Txn])] {
        let txns = model.data.txns.filter { (source == nil || $0.source == source) && (filter == nil || $0.kind == filter) }
        let groups = Dictionary(grouping: txns) { model.calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                filters
                if days.isEmpty {
                    Text("Nothing yet. Bank SMS land here after you tap Sync on Home, or paste one from Settings → Add expense.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 40)
                }
                ForEach(days, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(group.day, format: .dateTime.weekday(.wide).day().month())
                            Spacer()
                            let spent = group.txns.filter { $0.kind == .spend && $0.currency == "INR" }.reduce(Decimal(0)) { $0 + $1.amount }
                            if spent > 0 { Text("Spent \(Money.format(spent, decimals: false))") }
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6)
                        VStack(spacing: 0) {
                            ForEach(group.txns) { t in
                                Button { selected = t } label: { TxnRow(txn: t, showSource: source == nil) }
                                    .buttonStyle(.plain)
                                if t.id != group.txns.last?.id {
                                    Divider().padding(.leading, 62)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .card()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(source?.shortName ?? "All transactions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $selected) { TxnDetailView(txn: $0) }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(Kind.allCases) { chip($0.label, $0) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ label: String, _ kind: Kind?) -> some View {
        Button { filter = kind } label: {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(filter == kind ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(Capsule().fill(filter == kind ? Theme.accent : Theme.surface))
        }
    }
}

/// Icon, name, time, signed amount.
struct TxnRow: View {
    let txn: Txn
    var showSource = true

    var body: some View {
        let credit = txn.direction == .credit
        HStack(spacing: 12) {
            if txn.kind == .spend {
                MerchantIcon(name: txn.vendor, category: txn.spendCategory, size: 42)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(credit ? Theme.accent : Theme.accent)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(credit ? Theme.accentSoft : Theme.accentSoft))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(txn.kind == .spend || txn.counterparty != nil ? txn.vendor : txn.kind.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            Text((credit ? "+" : "−") + Money.format(txn.amount, txn.currency))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(credit ? Theme.accent : Theme.ink)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch txn.kind {
        case .income: "leaf.fill"
        case .transfer: "arrow.right"
        case .billPayment: "creditcard"
        case .refund: "arrow.uturn.backward"
        case .trading: "chart.line.uptrend.xyaxis"
        case .duplicate: "doc.on.doc"
        case .review: "questionmark"
        case .spend: "arrow.up.right"
        }
    }

    private var detail: String {
        let when = Calendar.current.isDateInToday(txn.date)
            ? "Today, " + txn.date.formatted(date: .omitted, time: .shortened)
            : txn.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        var parts = [when]
        if showSource { parts.append(txn.source.shortName) }
        if txn.kind != .spend { parts.append(txn.kind.label) }
        if txn.manual { parts.append("manual") }
        return parts.joined(separator: " · ")
    }
}

struct TxnDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let txn: Txn
    @State private var kind: Kind
    @State private var category: Category
    @State private var newCategory = ""
    @State private var billMonth: Date?
    @State private var confirmDelete = false

    init(txn: Txn) {
        self.txn = txn
        _kind = State(initialValue: txn.kind)
        _category = State(initialValue: txn.spendCategory)
    }

    /// The month it was paid and the three before, plus the current choice if it's older.
    private var billMonths: [Date] {
        let recent = (0...3).map { model.monthStart(txn.date, offset: -$0) }
        let current = model.billMonth(for: txn)
        return recent.contains(current) ? recent : recent + [current]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Money.format(txn.amount, txn.currency))
                            .font(.system(size: 32, weight: .bold))
                            .monospacedDigit()
                        Text(txn.counterparty ?? "—").foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 4)
                }
                Section("Details") {
                    LabeledContent("Account", value: txn.source.rawValue)
                    LabeledContent("Date", value: txn.date.formatted(date: .abbreviated, time: .shortened))
                    if txn.currency != "INR" { LabeledContent("Currency", value: txn.currency) }
                    if let ref = txn.reference { LabeledContent("Reference", value: ref) }
                    LabeledContent("Added", value: txn.manual ? "Manually" : "From SMS")
                }
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.label).tag($0) }
                    }
                    if kind == .spend {
                        CategoryPicker(category: $category, newName: $newCategory)
                    }
                    if kind == .billPayment {
                        Picker("Bill for", selection: Binding(get: { billMonth ?? model.billMonth(for: txn) }, set: { billMonth = $0 })) {
                            ForEach(billMonths, id: \.self) { Text($0.formatted(AppModel.ist(.dateTime.month(.wide).year()))).tag($0) }
                        }
                    }
                } footer: {
                    Text("Only Spend counts toward weekly, monthly and card spend. Mark self-transfers and card bill payments so they don't inflate it.")
                }
                Section {
                    Button("Delete transaction", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Deleting doesn't change the account balance. Fix it in Account balances if needed.")
                }
            }
            .navigationTitle("Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if kind != txn.kind { model.setKind(kind, for: txn.id) }
                        let category = category == .others ? Category.named(newCategory, existing: model.customCategories) : category
                        if category != txn.spendCategory { model.setCategory(category, for: txn.id) }
                        if kind == .billPayment, let billMonth { model.setBillMonth(billMonth, for: txn.id) }
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Delete this transaction?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    model.delete(txn.id)
                    dismiss()
                }
            }
        }
    }
}
