import Charts
import SwiftUI

struct MonthlyView: View {
    @Environment(AppModel.self) private var model
    @State private var offset = 0

    var body: some View {
        let range = model.interval(.month, offset: offset)
        let groups = model.spendGroups(in: range, splitOther: false)
        let total = model.totalSpend(in: range)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MonthStepper(title: title(range), offset: $offset)
                    Text(Money.format(total, decimals: false))
                        .font(.system(size: 40, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Theme.ink)
                        .padding(.top, 12)
                    comparison(range, total)
                    if groups.isEmpty {
                        Text("No spends in this month").font(.subheadline).foregroundStyle(Theme.muted).padding(.vertical, 20)
                    } else {
                        chart(groups).padding(.vertical, 20)
                    }
                    ForEach(groups) { group in
                        Hairline()
                        NavigationLink { SpendListView(scope: group.scope, range: range, period: "in \(title(range))") } label: {
                            SpendGroupRow(group: group, total: total)
                        }
                        .buttonStyle(.plain)
                    }
                    RepaymentRow(range: range)
                    ForeignSpendNote(range: range)
                    LeftOutSection(range: range, period: "in \(title(range))",
                                   kinds: [.review, .trading, .transfer, .duplicate, .refund])
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.page.ignoresSafeArea())
            .navigationTitle("Monthly")
        }
    }

    /// The current month is partial, so it's compared with last month up to the same point.
    @ViewBuilder private func comparison(_ range: DateInterval, _ total: Decimal) -> some View {
        let prior = model.interval(.month, offset: offset - 1)
        let priorRange = offset == 0
            ? DateInterval(start: prior.start, end: min(prior.end, prior.start + Date().timeIntervalSince(range.start)))
            : prior
        let previous = model.totalSpend(in: priorRange)
        if previous > 0, total != previous {
            let more = total > previous
            Label("\(Money.format(abs(total - previous), decimals: false)) \(more ? "more" : "less") than \(offset == 0 ? "this point last month" : "the month before")",
                  systemImage: more ? "arrow.up" : "arrow.down")
                .font(.footnote.weight(.medium))
                .foregroundStyle(more ? Theme.red : Theme.accent)
                .padding(.top, 4)
        }
    }

    /// One bar split by category, in the same order as the rows below.
    private func chart(_ groups: [AppModel.SpendGroup]) -> some View {
        Chart(groups) { group in
            BarMark(x: .value("Spend", NSDecimalNumber(decimal: group.amount).doubleValue), stacking: .normalized)
                .foregroundStyle(group.scope.category.color)
        }
        .chartXAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
    }

    private func title(_ range: DateInterval) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = model.calendar.timeZone
        return range.start.formatted(style)
    }
}

struct MonthStepper: View {
    let title: String
    /// 0 is the current month, -1 the one before.
    @Binding var offset: Int

    var body: some View {
        HStack {
            Button { offset -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Spacer()
            Button { offset += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("Next month")
            .disabled(offset >= 0)
        }
        .fontWeight(.semibold)
        .tint(Theme.accent)
    }
}
