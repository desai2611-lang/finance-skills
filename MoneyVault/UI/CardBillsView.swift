import Charts
import SmsParser
import SwiftUI

/// Credit card bills by the month they are for. A bill is usually paid the month after.
struct CardBillsView: View {
    @Environment(AppModel.self) private var model
    @State private var offset = -1
    @State private var selected: Txn?

    var body: some View {
        let range = model.interval(.month, offset: offset)
        let payments = model.cardPayments(billedIn: range.start)
        let total = payments.reduce(Decimal.zero) { $0 + $1.amount }
        let monthTitle = Self.monthYear(range.start)
        let trend = Self.sixMonthTrend(endingAt: offset, using: model)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    MonthStepper(title: monthTitle, offset: $offset)

                    CardBillsTotalHeader(total: total, count: payments.count)

                    CardBillsTrendChart(points: trend)

                    Hairline()

                    CardBillsList(payments: payments) { payment in
                        selected = model.txn(payment.id)
                    }

                    LeftOutSection(
                        range: model.interval(.month, offset: offset + 1),
                        period: "paid in \(Self.monthYear(range.end))",
                        kinds: [.review],
                        heading: "Could be card bills"
                    )
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.page.ignoresSafeArea())
            .navigationTitle("Card bills")
            .navigationBarTitleDisplayMode(.large)
            .sheet(item: $selected) { txn in
                TxnDetailView(txn: txn)
            }
        }
    }

    private static func monthYear(_ date: Date) -> String {
        date.formatted(AppModel.ist(.dateTime.month(.wide).year()))
    }

    private static func sixMonthTrend(endingAt offset: Int, using model: AppModel) -> [MonthlyBillTotal] {
        ((offset - 5)...offset).map { monthOffset in
            let interval = model.interval(.month, offset: monthOffset)
            let total = model.cardPayments(billedIn: interval.start).reduce(Decimal.zero) { $0 + $1.amount }
            return MonthlyBillTotal(
                offset: monthOffset,
                label: interval.start.formatted(AppModel.ist(.dateTime.month(.abbreviated))),
                fullLabel: monthYear(interval.start),
                total: total,
                isSelected: monthOffset == offset
            )
        }
    }
}

private struct MonthlyBillTotal: Identifiable {
    let offset: Int
    let label: String
    let fullLabel: String
    let total: Decimal
    let isSelected: Bool

    var id: Int { offset }
    var doubleValue: Double { NSDecimalNumber(decimal: total).doubleValue }
}

private struct CardBillsTotalHeader: View {
    let total: Decimal
    let count: Int

    private var countText: String {
        count == 1 ? "1 payment" : "\(count) payments"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Money.format(total, decimals: false))
                .font(.system(size: 40, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(countText)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Total card bills paid")
        .accessibilityValue("\(Money.format(total, decimals: false)), \(countText)")
    }
}

private struct CardBillsTrendChart: View {
    let points: [MonthlyBillTotal]

    private var maxTotal: Double {
        points.map(\.doubleValue).max() ?? 0
    }

    var body: some View {
        Chart(points) { item in
            BarMark(
                x: .value("Month", item.label),
                y: .value("Total", item.doubleValue)
            )
            .foregroundStyle(item.isSelected ? Theme.accent : Theme.accent.opacity(0.3))
            .cornerRadius(4)
            .annotation(position: .top, spacing: 4) {
                if item.total > 0 {
                    Text(Money.short(item.total))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(item.isSelected ? Theme.ink : Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityLabel(item.fullLabel)
            .accessibilityValue(item.total > 0 ? Money.format(item.total, decimals: false) : "No payments")
        }
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...(maxTotal > 0 ? maxTotal * 1.28 : 1))
        .chartXAxis {
            AxisMarks(values: .automatic) { value in
                AxisValueLabel {
                    if let label = value.as(String.self) {
                        let isSelected = points.first(where: { $0.label == label })?.isSelected ?? false
                        Text(label)
                            .font(.caption2.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
                    }
                }
            }
        }
        .frame(height: 120)
        .accessibilityLabel("Card bill totals for the last 6 months")
    }
}

private struct CardBillsList: View {
    let payments: [CardPayment]
    let onSelect: (CardPayment) -> Void

    var body: some View {
        if payments.isEmpty {
            Text("No card bill payments for this month yet.")
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .accessibilityLabel("No card bill payments recorded for this month")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(payments.enumerated()), id: \.element.id) { index, payment in
                    if index > 0 {
                        Hairline()
                    }
                    CardBillRow(payment: payment) {
                        onSelect(payment)
                    }
                }
            }
        }
    }
}

private struct CardBillRow: View {
    let payment: CardPayment
    let action: () -> Void

    private var title: String {
        payment.card?.shortName ?? "Card not named in SMS"
    }

    private var caption: String {
        let day = payment.date.formatted(AppModel.ist(.dateTime.day().month(.abbreviated)))
        if let bank = payment.bank {
            return "Paid \(day) · from \(bank.shortName)"
        }
        return "Paid \(day)"
    }

    private var amountText: String {
        Money.format(payment.amount, decimals: false)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CardBillIcon(card: payment.card)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)

                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(amountText)
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(caption), \(amountText)")
        .accessibilityHint("Opens transaction details")
    }
}

/// Repayments in the month they were paid. Listed with the categories but kept out of the total,
/// because the card spends they pay for are already in it.
struct RepaymentRow: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval

    var body: some View {
        let payments = model.cardPayments(paidIn: range)
        if !payments.isEmpty {
            Hairline()
            NavigationLink { RepaymentListView(range: range) } label: {
                HStack(spacing: 12) {
                    CardBillIcon(card: nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Credit card repayment").font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Not added to total").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    Text(Money.format(payments.reduce(0) { $0 + $1.amount }, decimals: false))
                        .font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct RepaymentListView: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval
    @State private var selected: Txn?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardBillsList(payments: model.cardPayments(paidIn: range)) { selected = model.txn($0.id) }
                Text("These pay for card spends that are already counted, so adding them would count the same money twice.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Theme.page.ignoresSafeArea())
        .navigationTitle("Credit card repayment")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { TxnDetailView(txn: $0) }
    }
}

private struct CardBillIcon: View {
    let card: Source?

    var body: some View {
        Group {
            if let card {
                SourceIcon(source: card, size: 36)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(Theme.muted)

                    Image(systemName: "creditcard")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Theme.muted)
                }
                .frame(width: 36, height: 36)
            }
        }
        .accessibilityHidden(true)
    }
}
