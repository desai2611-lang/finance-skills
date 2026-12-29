import SwiftUI

/// Total balance, card spends this month, then this week's spend.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showBreakdown = false
    #if targetEnvironment(simulator)
    @State private var showSpends = ProcessInfo.processInfo.arguments.contains("-spends")
    #endif

    init() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-breakdown") { _showBreakdown = State(initialValue: true) }
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    balance
                    cards
                    week
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }
            .refreshable { await model.syncFromMac() }
            .background(Theme.page.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showBreakdown) { AccountBreakdownView() }
            #if targetEnvironment(simulator)
            .navigationDestination(isPresented: $showSpends) {
                SpendListView(scope: .category(.food), range: model.interval(.week, offset: 0), period: "this week")
            }
            #endif
        }
    }

    // MARK: Balance

    private var balance: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button { showBreakdown = true } label: {
                    HStack(spacing: 6) {
                        Text("Total balance")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Shows each account's balance")
                Spacer()
                Button { model.toggleHideTotal() } label: {
                    Image(systemName: model.hideTotal ? "eye.slash" : "eye")
                        .foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(model.hideTotal ? "Show balance" : "Hide balance")
            }
            Button { showBreakdown = true } label: {
                amount
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            Button { Task { await model.syncFromMac() } } label: {
                HStack(spacing: 6) {
                    if model.sync == .syncing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").foregroundStyle(Theme.accent)
                    }
                    SyncStatusText()
                }
                .font(.footnote)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(model.sync == .syncing)
            .accessibilityHint("Syncs bank SMS from your Mac")
        }
        .buttonStyle(.plain)
    }

    /// Rupees large, paise small.
    private var amount: Text {
        guard !model.hideTotal else {
            return Text("₹ ••••••").font(.system(size: 43, weight: .bold)).foregroundStyle(Theme.ink)
        }
        let parts = Money.format(model.totalBalance).split(separator: ".", maxSplits: 1)
        let rupees = Text(String(parts[0])).font(.system(size: 43, weight: .bold)).foregroundStyle(Theme.ink)
        let paise = Text(parts.count > 1 ? "." + parts[1] : "").font(.system(size: 26)).foregroundStyle(Theme.muted)
        return Text("\(rupees)\(paise)")
    }

    // MARK: Cards

    private var cards: some View {
        let month = model.interval(.month, offset: 0)
        let points = model.cardTrend(in: month)
        let foreign = model.foreignSpend(in: month, cardsOnly: true).map { Money.format($0.amount, $0.currency) }
        return CardTrendSection(points: points, range: month, total: points.last?.total ?? 0,
                                excluded: foreign.isEmpty ? nil : foreign.joined(separator: ", "))
    }

    // MARK: Week

    private var week: some View {
        let range = model.interval(.week, offset: 0)
        let groups = model.spendGroups(in: range, splitOther: true)
        let total = model.totalSpend(in: range)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(.title3.weight(.bold))
                    Text(dates(range)).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(Money.format(total, decimals: false)).font(.title3.weight(.bold)).monospacedDigit()
            }
            .foregroundStyle(Theme.ink)
            .padding(.bottom, 12)
            if groups.isEmpty {
                Hairline()
                Text("No spends yet this week").font(.subheadline).foregroundStyle(Theme.muted).padding(.vertical, 20)
            }
            ForEach(groups) { group in
                Hairline()
                NavigationLink { SpendListView(scope: group.scope, range: range, period: "this week") } label: {
                    SpendGroupRow(group: group, total: total)
                }
                .buttonStyle(.plain)
            }
            ForeignSpendNote(range: range)
            LeftOutSection(range: range, period: "this week", kinds: [.review])
        }
    }

    private func dates(_ range: DateInterval) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        style.timeZone = model.calendar.timeZone
        return "\(range.start.formatted(style)) – \(range.end.addingTimeInterval(-1).formatted(style))"
    }
}

/// Last sync time, progress, result or error.
struct SyncStatusText: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.sync {
        case .idle:
            if let at = model.data.lastSyncAt {
                Text("Synced \(at.formatted(.relative(presentation: .numeric)))").foregroundStyle(Theme.muted)
            } else {
                Text("Sync from Mac").foregroundStyle(Theme.muted)
            }
        case .syncing: Text("Syncing from your Mac…").foregroundStyle(Theme.muted)
        case .done(let summary): Text(summary).foregroundStyle(Theme.muted)
        case .failed(let message): Text(message).foregroundStyle(Theme.red).multilineTextAlignment(.leading)
        }
    }
}
