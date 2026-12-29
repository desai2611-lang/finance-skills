import SmsParser
import SwiftUI
import UIKit

struct AddTransactionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source = .sbiCashback
    @State private var direction: Direction = .debit
    @State private var amount = ""
    @State private var counterparty = ""
    @State private var date = Date()
    @State private var kind: Kind = .spend
    /// Nil until picked, so the category follows the "Paid to" name.
    @State private var category: Category?
    @State private var newCategory = ""
    @State private var pasteResult: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: pasteSms) {
                        Label("Paste a bank SMS", systemImage: "doc.on.clipboard")
                    }
                } footer: {
                    Text(pasteResult ?? "Copy a bank or card SMS, then tap. Or enter it by hand below.")
                }
                Section {
                    Picker("", selection: $direction) {
                        Text("Money out").tag(Direction.debit)
                        Text("Money in").tag(Direction.credit)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    TextField("Amount (₹)", text: $amount).keyboardType(.decimalPad)
                    TextField(direction == .debit ? "Paid to" : "Received from", text: $counterparty)
                    DatePicker("When", selection: $date, in: ...Date())
                }
                Section {
                    Picker("Account", selection: $source) {
                        Section("Cards") { ForEach(Source.cards, id: \.self) { Text($0.shortName).tag($0) } }
                        Section("Banks") { ForEach(Source.banks, id: \.self) { Text($0.shortName).tag($0) } }
                    }
                    Picker("Type", selection: $kind) {
                        ForEach(Kind.manualChoices) { Text($0.label).tag($0) }
                    }
                    if kind == .spend {
                        CategoryPicker(category: Binding(get: { category ?? Category.guess(counterparty) }, set: { category = $0 }),
                                       newName: $newCategory)
                    }
                } footer: {
                    Text("Manual entries also adjust the account's balance or available limit.")
                }
            }
            .navigationTitle("Add expense")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: direction) { _, d in
                kind = d == .debit ? .spend : (source.isCard ? .refund : .income)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = Money.parse(amount), value > 0 else { return }
                        model.addManual(source: source, direction: direction, amount: value, date: date,
                                        counterparty: counterparty, kind: kind, category: chosenCategory)
                        dismiss()
                    }
                    .disabled((Money.parse(amount) ?? 0) <= 0)
                }
            }
        }
    }

    private var chosenCategory: Category? {
        guard kind == .spend else { return nil }
        guard (category ?? Category.guess(counterparty)) == .others else { return category }
        let named = Category.named(newCategory, existing: model.customCategories)
        return named == .others ? category : named
    }

    private func pasteSms() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            pasteResult = "Clipboard is empty."
            return
        }
        switch model.ingest(body: text, sender: nil) {
        case .added: dismiss()
        case .duplicate: pasteResult = "Already saved."
        case .unrecognised: pasteResult = "Format not recognised. Saved under Settings → Unrecognised SMS."
        case .rejectedSender: pasteResult = "Unknown sender."
        }
    }
}
