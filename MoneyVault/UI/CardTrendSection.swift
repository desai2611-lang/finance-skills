import Charts
import SwiftUI

struct CardPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let total: Decimal
}

/// Running total of card spends this month, all cards together. The line stops at today.
struct CardTrendSection: View {
    let points: [CardPoint]
    let range: DateInterval
    let total: Decimal
    /// Spends in other currencies that the rupee line leaves out, e.g. "$20.00".
    var excluded: String?

    private var calendar: Calendar { AppModel.calendar }

    private var sortedPoints: [CardPoint] {
        points.sorted { $0.date < $1.date }
    }

    private var isEmpty: Bool {
        sortedPoints.isEmpty || total <= 0
    }

    private var monthName: String {
        range.start.formatted(AppModel.ist(.dateTime.month(.wide)))
    }

    private var startDay: Date {
        calendar.startOfDay(for: range.start)
    }

    private var lastDay: Date {
        let rawEnd = range.end
        let isStartOfFirst =
            calendar.isDate(rawEnd, equalTo: calendar.startOfDay(for: rawEnd), toGranularity: .second)
            && calendar.component(.day, from: rawEnd) == 1
            && rawEnd > range.start
        let adjusted = isStartOfFirst
            ? (calendar.date(byAdding: .day, value: -1, to: rawEnd) ?? rawEnd)
            : rawEnd
        return max(startDay, calendar.startOfDay(for: adjusted))
    }

    private var xDomainEnd: Date {
        let endOfLastDay = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: lastDay) ?? lastDay
        if let latest = sortedPoints.last?.date, latest > endOfLastDay {
            return latest
        }
        return endOfLastDay
    }

    private var xTicks: [Date] {
        let totalDays = max(0, calendar.dateComponents([.day], from: startDay, to: lastDay).day ?? 0)
        guard totalDays > 0 else { return [startDay] }

        var dates: [Date] = []
        for step in 0...3 {
            let offset = Int((Double(totalDays) * Double(step) / 3.0).rounded())
            if let date = calendar.date(byAdding: .day, value: offset, to: startDay),
               !dates.contains(where: { calendar.isDate($0, inSameDayAs: date) }) {
                dates.append(date)
            }
        }
        return dates
    }

    private var yTicks: [Double] {
        let maxData = sortedPoints.map { doubleValue($0.total) }.max() ?? 0
        let maxRaw = max(doubleValue(total), maxData)
        let rawStep = max(maxRaw, 1) / 2.0
        let magnitude = pow(10.0, floor(log10(rawStep)))
        let normalized = rawStep / magnitude
        let factor: Double = switch normalized {
        case ...1: 1
        case ...2: 2
        case ...2.5: 2.5
        case ...5: 5
        default: 10
        }
        let step = max(1, factor * magnitude)
        return [0, step, step * 2]
    }

    private var yMax: Double {
        yTicks.last ?? 1
    }

    private var chartAccessibilityLabel: String {
        guard !isEmpty, let first = sortedPoints.first, let last = sortedPoints.last else {
            return "No card spends recorded in \(monthName)."
        }
        let startDate = first.date.formatted(AppModel.ist(.dateTime.day().month(.wide)))
        let endDate = last.date.formatted(AppModel.ist(.dateTime.day().month(.wide)))
        return "Cumulative card spend in \(monthName), rising from \(Money.format(first.total, decimals: false)) on \(startDate) to \(Money.format(last.total, decimals: false)) on \(endDate)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Card spends")
                        .font(.title3.bold())
                        .foregroundStyle(Theme.ink)
                    Text("All cards · \(monthName)" + (excluded.map { " · excludes \($0)" } ?? ""))
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                }

                Spacer(minLength: 8)

                Text(Money.format(total, decimals: false))
                    .font(.title3.bold())
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
            }

            if isEmpty {
                emptyState
            } else {
                chartView
            }
        }
    }

    private var chartView: some View {
        Chart {
            ForEach(sortedPoints) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Spend", doubleValue(point.total))
                )
                .interpolationMethod(.linear)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Theme.accent)
            }

            if let latest = sortedPoints.last {
                PointMark(
                    x: .value("Date", latest.date),
                    y: .value("Spend", doubleValue(latest.total))
                )
                .symbolSize(44)
                .foregroundStyle(Theme.accent)
            }
        }
        .chartXScale(domain: startDay...xDomainEnd)
        .chartYScale(domain: 0...yMax)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: xTicks) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel(anchor: xLabelAnchor(for: date)) {
                        Text(date.formatted(AppModel.ist(.dateTime.day().month(.abbreviated))))
                            .font(.caption2)
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: yTicks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.line)
                if let amount = value.as(Double.self) {
                    AxisValueLabel {
                        Text(Money.short(Decimal(amount)))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    private var emptyState: some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(Theme.line)
                .frame(height: 0.5)

            Text("No card spends yet in \(monthName)")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    private func xLabelAnchor(for date: Date) -> UnitPoint {
        if let first = xTicks.first, calendar.isDate(date, inSameDayAs: first) {
            return .topLeading
        }
        if let last = xTicks.last, calendar.isDate(date, inSameDayAs: last) {
            return .topTrailing
        }
        return .top
    }

    private func doubleValue(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}
