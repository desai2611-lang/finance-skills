import Foundation

/// What a transaction means for spending. Raw values match the app's `Kind`.
public enum LedgerKind: String, Sendable {
    case spend, income, transfer, billPayment, refund
    /// Money to or from a trading account.
    case trading
    /// A second SMS about a payment already recorded.
    case duplicate
    /// A large bank debit whose SMS doesn't say who was paid. Not counted until the user labels it.
    case review
}

public struct LedgerEntry: Sendable {
    public let id: UUID
    public let source: Source
    public let direction: Direction
    public let amount: Decimal
    public let currency: String
    public let date: Date
    public let counterparty: String?
    public let reference: String?

    public init(id: UUID, source: Source, direction: Direction, amount: Decimal, currency: String = "INR",
                date: Date, counterparty: String? = nil, reference: String? = nil) {
        self.id = id
        self.source = source
        self.direction = direction
        self.amount = amount
        self.currency = currency
        self.date = date
        self.counterparty = counterparty
        self.reference = reference
    }
}

/// One card bill payment, joined from the bank's SMS and the card's SMS when both exist.
public struct CardPayment: Identifiable, Sendable, Equatable {
    /// The bank debit, or the card credit when no bank SMS was found.
    public let id: UUID
    /// nil when only the bank's SMS exists: it names CRED, not the card.
    public let card: Source?
    public let bank: Source?
    public let amount: Decimal
    public let date: Date
    /// Every SMS behind this payment: the bank's, the card's, or both.
    public let entryIDs: [UUID]
}

/// Decides which transactions are real spends by looking at all of them together. One SMS often
/// can't tell a purchase from a card bill payment or a move between the user's own accounts.
public enum Ledger {
    /// Unnamed bank debits from this amount up are held for review instead of counted as spend.
    public static let reviewThreshold: Decimal = 10_000

    /// Classifies one transaction from its own details.
    public static func base(_ e: LedgerEntry, selfNames: [String]) -> LedgerKind {
        let payee = flatten(e.counterparty ?? "")
        if tradingPayees.contains(where: { payee.contains(" " + $0) }) { return .trading }
        if e.source.isCard {
            if e.direction == .debit { return .spend }
            return payee.hasPrefix(" REFUND") || payee == " CASHBACK " ? .refund : .billPayment
        }
        if isSelf(payee, selfNames) { return .transfer }
        if e.direction == .debit { return cardBillPayees.contains { payee.contains(" " + $0) } ? .billPayment : .spend }
        return payee == " UPI REVERSAL " ? .refund : .income
    }

    public static func classify(_ entries: [LedgerEntry], selfNames: [String]) -> [UUID: LedgerKind] {
        var kinds: [UUID: LedgerKind] = [:]
        for e in entries { kinds[e.id] = base(e, selfNames: selfNames) }
        let groups = Dictionary(grouping: entries) { "\($0.currency)|\($0.amount)" }
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted { $0.date < $1.date }
            markDuplicates(sorted, &kinds)
            matchPairs(sorted, &kinds)
        }
        for e in entries where kinds[e.id] == .spend && !e.source.isCard && isUnnamed(e) && e.amount >= reviewThreshold {
            kinds[e.id] = .review
        }
        return kinds
    }

    /// Joins the two sides of each bill payment so it counts once. `entries` must be bill payments only.
    public static func cardPayments(_ entries: [LedgerEntry]) -> [CardPayment] {
        let sorted = entries.filter { $0.currency == "INR" }.sorted { $0.date < $1.date }
        var debits = sorted.filter { !$0.source.isCard && $0.direction == .debit }
        var credits: [LedgerEntry] = []
        for c in sorted where c.source.isCard && c.direction == .credit {
            // Some cards send two SMS per payment.
            let repeated = credits.contains {
                $0.source == c.source && $0.amount == c.amount && ($0.reference == nil || c.reference == nil)
                    && $0.counterparty != c.counterparty && abs(dayGap($0.date, c.date)) <= 1
            }
            if !repeated { credits.append(c) }
        }
        var payments: [CardPayment] = []
        // Exact amounts first, then up to 2% less from the bank, for a CRED discount.
        for tolerance in [Decimal(0), Decimal(2) / 100] {
            for c in credits {
                let match = debits
                    .filter { $0.amount <= c.amount && c.amount - $0.amount <= c.amount * tolerance && (-1...3).contains(dayGap($0.date, c.date)) }
                    .min { abs($0.date.timeIntervalSince(c.date)) < abs($1.date.timeIntervalSince(c.date)) }
                guard let match else { continue }
                debits.removeAll { $0.id == match.id }
                credits.removeAll { $0.id == c.id }
                payments.append(CardPayment(id: match.id, card: c.source, bank: match.source, amount: match.amount, date: match.date,
                                            entryIDs: [match.id, c.id]))
            }
        }
        payments += debits.map { CardPayment(id: $0.id, card: nil, bank: $0.source, amount: $0.amount, date: $0.date, entryIDs: [$0.id]) }
        payments += credits.map { CardPayment(id: $0.id, card: $0.source, bank: nil, amount: $0.amount, date: $0.date, entryIDs: [$0.id]) }
        return payments.sorted { $0.date > $1.date }
    }

    // MARK: Rules. Every group shares one amount and currency.

    /// Two SMS for one payment: same account and moment, each missing details the other has.
    private static func markDuplicates(_ group: [LedgerEntry], _ kinds: inout [UUID: LedgerKind]) {
        for (i, a) in group.enumerated() where kinds[a.id] != .duplicate {
            for b in group.dropFirst(i + 1) where kinds[b.id] != .duplicate {
                guard a.source == b.source, a.direction == b.direction,
                      a.reference == nil || b.reference == nil,
                      (a.counterparty == nil) != (b.counterparty == nil),
                      sameMoment(a.date, b.date) else { continue }
                // Keep the one that names the vendor.
                let extra = a.counterparty == nil ? a : b
                kinds[extra.id] = .duplicate
                if extra.id == a.id { break }
            }
        }
    }

    /// Pairs each bank debit with the credit it caused: a reversal, a card bill payment, or
    /// money arriving in another of the user's accounts.
    private static func matchPairs(_ group: [LedgerEntry], _ kinds: inout [UUID: LedgerKind]) {
        var used: Set<UUID> = []
        let debits = group.filter { !$0.source.isCard && $0.direction == .debit && kinds[$0.id] != .duplicate }
        let credits = group.filter { $0.direction == .credit && kinds[$0.id] != .duplicate }
        // Shared references first: they are certain, so they mustn't lose a credit to a guess.
        for byReference in [true, false] {
            for d in debits where !used.contains(d.id) {
                let match = credits
                    .filter { !used.contains($0.id) && (byReference ? sharesReference(d, $0) : looksLinked(d, $0, kinds)) }
                    .min { abs($0.date.timeIntervalSince(d.date)) < abs($1.date.timeIntervalSince(d.date)) }
                guard let match else { continue }
                used.formUnion([d.id, match.id])
                let kind: LedgerKind = match.source == d.source ? .refund : match.source.isCard ? .billPayment : .transfer
                kinds[d.id] = kind
                kinds[match.id] = kind
            }
        }
    }

    private static func sharesReference(_ a: LedgerEntry, _ b: LedgerEntry) -> Bool {
        a.reference != nil && a.reference == b.reference
    }

    private static func looksLinked(_ debit: LedgerEntry, _ credit: LedgerEntry, _ kinds: [UUID: LedgerKind]) -> Bool {
        guard debit.source != credit.source, debit.reference == nil || credit.reference == nil else { return false }
        let days = dayGap(debit.date, credit.date)
        if credit.source.isCard { return kinds[credit.id] == .billPayment && (-1...3).contains(days) }
        // A named payee is someone else, even if the same amount came in elsewhere that day.
        return (isUnnamed(debit) || kinds[debit.id] == .transfer) && (-1...1).contains(days)
    }

    // MARK: Helpers

    private static let tradingPayees = ["ZERODHA"]

    private static let cardBillPayees = ["SBI CARD", "SBICARD", "CRED ", "CREDCLUB", "DREAMPLUG", "CSB", "JUPITER", "KIWI", "YES BANK",
                                         "AXIS BANK CARD", "AXIS BANK CREDIT", "ICICI BANK CREDIT",
                                         "CREDIT CARD", "CC PAYMENT"]

    /// The SMS gave no payee, or only an account number or payment method.
    static func isUnnamed(_ e: LedgerEntry) -> Bool {
        guard let cp = e.counterparty?.trimmingCharacters(in: .whitespaces), !cp.isEmpty else { return true }
        return cp.uppercased() == "NEFT" || cp.lowercased().hasPrefix("a/c ")
    }

    /// Matches "RAO ASHA K", "ASHA KUMAR RAO" and "asharao@ybl" for "Asha Rao".
    /// A single word is too common to identify anyone, so it needs an exact match.
    private static func isSelf(_ payee: String, _ names: [String]) -> Bool {
        let joined = payee.filter { $0 != " " }
        let words = Set(payee.split(separator: " "))
        return names.contains { name in
            let parts = flatten(name).split(separator: " ")
            guard parts.count > 1 else { return !parts.isEmpty && joined == parts[0] }
            return parts.allSatisfy(words.contains) || joined.contains(parts.joined())
        }
    }

    private static func flatten(_ s: String) -> String {
        let text = String(s.uppercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
        return " " + text.split(separator: " ").joined(separator: " ") + " "
    }

    private static func dayGap(_ from: Date, _ to: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? .max
    }

    /// Within 10 minutes, or the same day when either SMS carries only a date.
    private static func sameMoment(_ a: Date, _ b: Date) -> Bool {
        let dateOnly = [a, b].contains { calendar.startOfDay(for: $0) == $0 }
        return dateOnly ? calendar.isDate(a, inSameDayAs: b) : abs(a.timeIntervalSince(b)) <= 600
    }

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()
}
