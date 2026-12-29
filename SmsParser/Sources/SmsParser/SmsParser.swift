import Foundation

public enum Source: String, Codable, Sendable, CaseIterable {
    // Bank accounts
    case idfc = "IDFC FIRST Bank"
    case standardChartered = "Standard Chartered"
    case icici = "ICICI Bank"
    case kotak = "Kotak Mahindra Bank"
    // Credit cards
    case amazonIcici = "Amazon ICICI"
    case sbiCashback = "SBI Cashback"
    case axisFlex = "Axis Flex"
    case kiwiYes = "Kiwi (YES Bank)"
    case jupiterEdge = "Jupiter Edge (CSB)"

    public var isCard: Bool {
        switch self {
        case .amazonIcici, .sbiCashback, .axisFlex, .kiwiYes, .jupiterEdge: true
        default: false
        }
    }
}

public enum Direction: String, Codable, Sendable {
    /// Money out of an account, or a spend on a card.
    case debit
    /// Money into an account, or a bill payment received by a card.
    case credit
}

public struct ParsedTransaction: Equatable, Sendable {
    public let source: Source
    public let direction: Direction
    public let amount: Decimal
    /// nil when the SMS carries no date (bill payments, cashback); use the receive time.
    public let date: Date?
    /// Payee for debits, payer for credits, when the SMS names one.
    public let counterparty: String?
    /// UPI ref / RRN. Used to drop duplicate SMS.
    public let reference: String?
    /// Account balance after this transaction, only when the bank includes it.
    public let balanceAfter: Decimal?
    /// Card available limit after this transaction, only when the issuer includes it.
    public let limitAfter: Decimal?
    /// ISO code of `amount`. Non-INR only for foreign card spends (e.g. USD subscriptions).
    public let currency: String

    init(_ source: Source, _ direction: Direction, _ amount: Decimal, _ date: Date?,
         counterparty: String? = nil, reference: String? = nil,
         balanceAfter: Decimal? = nil, limitAfter: Decimal? = nil, currency: String = "INR") {
        self.source = source
        self.direction = direction
        self.amount = amount
        self.date = date
        self.counterparty = counterparty
        self.reference = reference
        self.balanceAfter = balanceAfter
        self.limitAfter = limitAfter
        self.currency = currency
    }
}

/// Parses bank SMS bodies into transactions. Pure and offline: no I/O, no network.
/// Anything that is not a completed transaction (offers, statements, collect requests,
/// declined txns) returns nil.
public enum SmsParser {
    public static func parse(_ body: String) -> ParsedTransaction? {
        let text = body.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        for rule in rules {
            if let txn = rule(text) { return txn }
        }
        return nil
    }

    private static let rules: [@Sendable (String) -> ParsedTransaction?] = [
        idfcDebit, idfcDebitNewBal, idfcCredit, idfcInterest, idfcImpsCredit, idfcNeftCredit,
        scbDebit, scbCredit, scbReversal, scbAutoPay, scbAtmDebit,
        iciciAccountDebit, iciciUpiCredit, iciciAchCredit, iciciCharge, iciciNeftOut,
        kotakSent, kotakReceived,
        amazonIciciSpend, amazonIciciRefund, sbiCardSpend, sbiCardMandate, sbiCardPayment, sbiCashback,
        axisFlexSpend, kiwiSpend, jupiterUpiSpend, jupiterPaidSpend, jupiterUpiCredit, jupiterPayment,
        cardPaymentReceived,
    ]

    /// Amount: "85.00", "25,000.00", "100,000.00", or bare "450" (Axis).
    private static let amt = #"([\d,]+(?:\.\d{1,2})?)"#
    /// Currency prefix on card spends: "Rs.", "Rs", or an ISO code like "USD".
    private static let cur = #"(Rs\.?|[A-Z]{3})"#

    // MARK: IDFC FIRST Bank

    // "Your A/c XXXXXXXX debited by Rs. 85.00 on 25/01/24; RAVI KUMAR credited.
    //  RRN 100000000001. Available balance Rs. 512.25. Team IDFC FIRST Bank."
    private static func idfcDebit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"debited by Rs\.? ?\#(amt) on (\d{2}/\d{2}/\d{2}); (.+?) credited\. RRN (\d+)\. Available balance Rs\.? ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd/MM/yy")
        else { return nil }
        return .init(.idfc, .debit, amount, date, counterparty: m[3], reference: m[4], balanceAfter: decimal(m[5]))
    }

    // "Your A/C XXXXXXXXXXX is debited by INR 18,000.00 on 17/09/24 08:12.
    //  New Bal :INR 12,500.50. Call us on ... for dispute. Team IDFC FIRST Bank"
    private static func idfcDebitNewBal(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"is debited by INR ?\#(amt) on (\d{2}/\d{2}/\d{2} \d{2}:\d{2})\. New Bal ?: ?INR ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd/MM/yy HH:mm")
        else { return nil }
        return .init(.idfc, .debit, amount, date, balanceAfter: decimal(m[3]))
    }

    // "Your A/C XXXXXXXXXXX is credited with INR 25,000.00 on 17/09/24 00:55.
    //  Your new balance is INR 52,500.50. Team IDFC FIRST Bank"
    private static func idfcCredit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"credited with INR ?\#(amt) on (\d{2}/\d{2}/\d{2} \d{2}:\d{2})\. Your new balance is INR ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd/MM/yy HH:mm")
        else { return nil }
        return .init(.idfc, .credit, amount, date, balanceAfter: decimal(m[3]))
    }

    // "Monthly interest of INR.120.00 earned on your Savings A/c XXXXXX has been credited to
    //  your A/C on 27/07/24. New bal: INR.23,456.00. IDFC FIRST Bank"
    private static func idfcInterest(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"Monthly interest of INR\.? ?\#(amt) earned .+? credited to your A/C on (\d{2}/\d{2}/\d{2})\. New bal: ?INR\.? ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd/MM/yy")
        else { return nil }
        return .init(.idfc, .credit, amount, date, counterparty: "Interest", balanceAfter: decimal(m[3]))
    }

    // "Your a/c no. XXXXXXXXXXX is credited by Rs. 1500.40 on 17-Jun-24 by a/c linked to
    //  mobile XXXXXXXXXXXX (IMPS Ref no 100000000002 ). Team IDFC FIRST Bank"
    private static func idfcImpsCredit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"is credited by Rs\.? ?\#(amt) on (\d{2}-[A-Za-z]{3}-\d{2}) by (.+?) \((?:IMPS|UPI) Ref no (\d+) ?\)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yy")
        else { return nil }
        return .init(.idfc, .credit, amount, date, counterparty: m[3], reference: m[4])
    }

    // "Your A/c XXXXXXXXXXX has been credited with Rs. 25,000.00 on 16-03-2024.
    //  Info: NEFT/ICICN12345678901/ASHA KUMAR RAO. New bal: Rs. 45,100.75. Team IDFC FIRST Bank"
    private static func idfcNeftCredit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("IDFC FIRST"),
              let m = match(#"has been credited with Rs\.? ?\#(amt) on (\d{2}-\d{2}-\d{4})\. Info: ?(.+?)\. ?New bal: ?Rs\.? ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yyyy")
        else { return nil }
        return .init(.idfc, .credit, amount, date, counterparty: m[3], balanceAfter: decimal(m[4]))
    }

    // MARK: Standard Chartered (no balance in UPI SMS)

    // "Your a/c XXXXXX is debited for Rs. 210.00 on 26-05-2024 20:33 and credited to
    //  a/c XX5678 (UPI Ref no 100000000003).Plz call 18002586465 if not done by you."
    private static func scbDebit(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"is debited for Rs\.? ?\#(amt) on (\d{2}-\d{2}-\d{4} \d{2}:\d{2}) and credited to a/c (\S+) \(UPI Ref no (\d+)\)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yyyy HH:mm")
        else { return nil }
        return .init(.standardChartered, .debit, amount, date, counterparty: "a/c \(m[3])", reference: m[4])
    }

    // "Your a/c no. XXXXXXXXXXX is credited for Rs. 40.00 on 18-05-2024 10:22 and
    //  debited from a/c no. XXXXXXXXXXX5678 (UPI Ref no 100000000004)."
    private static func scbCredit(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"is credited for Rs\.? ?\#(amt) on (\d{2}-\d{2}-\d{4} \d{2}:\d{2}) and debited from a/c no\. ?(\S+) \(UPI Ref no (\d+)\)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yyyy HH:mm")
        else { return nil }
        return .init(.standardChartered, .credit, amount, date, counterparty: "a/c \(m[3])", reference: m[4])
    }

    // "Your a/c no. XXXXXXXXXXX is credited for Rs.90.00 on 25-05-2024 14:25 for reversal of
    //  transaction (UPI Ref no 100000000005)."
    private static func scbReversal(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"is credited for Rs\.? ?\#(amt) on (\d{2}-\d{2}-\d{4} \d{2}:\d{2}) for reversal of transaction \(UPI Ref no (\d+)\)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yyyy HH:mm")
        else { return nil }
        return .init(.standardChartered, .credit, amount, date, counterparty: "UPI reversal", reference: m[3])
    }

    // "Your account has been successfully debited with INR 1200.00 on 25-Mar-2024 towards
    //  DEMO INSURANCE LIMITED for MERCHANTMANDATE AutoPay, RRN 100000000006 - StanChart"
    private static func scbAutoPay(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("StanChart"),
              let m = match(#"successfully debited with INR ?\#(amt) on (\d{2}-[A-Za-z]{3}-\d{4}) towards (.+?) for .+?RRN (\d+)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yyyy")
        else { return nil }
        return .init(.standardChartered, .debit, amount, date, counterparty: m[3], reference: m[4])
    }

    // "Your a/c XXXXXX is debited on 19/08/2024 by INR 5,000 towards ATM cash withdrawal.
    //  Avl Bal: INR 98,765.40. Call 18002586465 if not done by you - StanChart"
    private static func scbAtmDebit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("StanChart"),
              let m = match(#"is debited on (\d{2}/\d{2}/\d{4}) by INR ?\#(amt) towards (.+?)\. Avl Bal: ?INR ?\#(amt)"#, s),
              let amount = decimal(m[2]), let date = date(m[1], "dd/MM/yyyy")
        else { return nil }
        return .init(.standardChartered, .debit, amount, date, counterparty: m[3], balanceAfter: decimal(m[4]))
    }

    // MARK: ICICI Bank (account; no balance in UPI SMS)

    // "ICICI Bank Acct XX123 debited for Rs 25000.00 on 17-Sep-24; ASHA RAO credited.
    //  UPI:100000000007. Call 18002662 for dispute. SMS BLOCK 123 to 9000000001."
    private static func iciciAccountDebit(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"ICICI Bank Acct \S+ debited for Rs\.? ?\#(amt) on (\d{2}-[A-Za-z]{3}-\d{2}); (.+?) credited\. UPI:(\d+)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yy")
        else { return nil }
        return .init(.icici, .debit, amount, date, counterparty: m[3], reference: m[4])
    }

    // "Dear Customer, Acct XX123 is credited with Rs 4500.00 on 18-Mar-24 from Demo Buyer.
    //  UPI:100000000008-ICICI Bank."
    private static func iciciUpiCredit(_ s: String) -> ParsedTransaction? {
        guard s.localizedCaseInsensitiveContains("ICICI Bank"),
              let m = match(#"Acct \S+ is credited with Rs\.? ?\#(amt) on (\d{2}-[A-Za-z]{3}-\d{2}) from (.+?)\. UPI:(\d+)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yy")
        else { return nil }
        return .init(.icici, .credit, amount, date, counterparty: m[3], reference: m[4])
    }

    // "ICICI Bank Account XX123 credited:Rs. 60.00 on 13-May-24. Info ACH*DEMO COMPANY LTD*123.
    //  Available Balance is Rs. 34,567.80."
    private static func iciciAchCredit(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"ICICI Bank Account \S+ credited: ?Rs\.? ?\#(amt) on (\d{2}-[A-Za-z]{3}-\d{2})\. Info (.+?)\. Available Balance is Rs\.? ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yy")
        else { return nil }
        return .init(.icici, .credit, amount, date, counterparty: m[3], balanceAfter: decimal(m[4]))
    }

    // "Rs 118.00 debited from ICICI Bank Acc XX123 on 26-01-2024 for not maintaining Min Bal of
    //  Rs 10000. Maintain to avoid charges"
    private static func iciciCharge(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Rs\.? ?\#(amt) debited from ICICI Bank Acc \S+ on (\d{2}-\d{2}-\d{4}) for (.+?)\."#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yyyy")
        else { return nil }
        return .init(.icici, .debit, amount, date, counterparty: "Bank charge: \(m[3])")
    }

    // Outgoing NEFT: "ICICI BANK NEFT Transaction with reference number ICICN12345678901 for
    //  Rs. 25000.00 has been credited to the beneficiary account on 16-03-2024 at 14:14:47"
    private static func iciciNeftOut(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"ICICI BANK NEFT Transaction with reference number (\S+) for Rs\.? ?\#(amt) has been credited to the beneficiary account on (\d{2}-\d{2}-\d{4}) at (\d{2}:\d{2}:\d{2})"#, s),
              let amount = decimal(m[2]), let date = date("\(m[3]) \(m[4])", "dd-MM-yyyy HH:mm:ss")
        else { return nil }
        return .init(.icici, .debit, amount, date, counterparty: "NEFT", reference: m[1])
    }

    // MARK: Kotak Mahindra Bank (no balance in UPI SMS)

    // "Sent Rs.1800.00 from Kotak Bank AC X1234 to someone@ybl on 26-04-24.UPI Ref 100000000009.
    //  Not you, kotak.com/..."
    private static func kotakSent(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Sent Rs\.? ?\#(amt) from Kotak Bank AC \S+ to (\S+) on (\d{2}-\d{2}-\d{2})\. ?UPI Ref:? ?(\d+)"#, s),
              let amount = decimal(m[1]), let date = date(m[3], "dd-MM-yy")
        else { return nil }
        return .init(.kotak, .debit, amount, date, counterparty: m[2], reference: m[4])
    }

    // "Received Rs.700.00 in your Kotak Bank AC X1234 from someone@ybl on 22-05-24.UPI Ref:100000000010."
    private static func kotakReceived(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Received Rs\.? ?\#(amt) in your Kotak Bank AC \S+ from (\S+) on (\d{2}-\d{2}-\d{2})\. ?UPI Ref:? ?(\d+)"#, s),
              let amount = decimal(m[1]), let date = date(m[3], "dd-MM-yy")
        else { return nil }
        return .init(.kotak, .credit, amount, date, counterparty: m[2], reference: m[4])
    }

    // MARK: Credit cards

    // "INR 1,350.00 spent using ICICI Bank Card XX1234 on 24-Aug-24 on DEMO STORE.
    //  Avl Limit: INR 87,654.32. If not you, call 1800 2662/SMS BLOCK 1234 to 9000000001."
    private static func amazonIciciSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"INR ?\#(amt) spent using ICICI Bank Card \S+ on (\d{2}-[A-Za-z]{3}-\d{2}) on (.+?)\. Avl Limit: ?INR ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MMM-yy")
        else { return nil }
        return .init(.amazonIcici, .debit, amount, date, counterparty: m[3], limitAfter: decimal(m[4]))
    }

    // "DEMO GROCERY refund of Rs 95.50 credited to your ICICI Bank Credit Card XX1234 on 16-APR-24."
    private static func amazonIciciRefund(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"(.+?) refund of Rs\.? ?\#(amt) credited to your ICICI Bank Credit Card \S+ on (\d{2}-[A-Za-z]{3}-\d{2})"#, s),
              let amount = decimal(m[2]), let date = date(m[3], "dd-MMM-yy")
        else { return nil }
        return .init(.amazonIcici, .credit, amount, date, counterparty: "Refund: \(m[1])")
    }

    // "Rs.1,899.00 spent on your SBI Credit Card ending 1234 at Demo Shop on 19/01/24.
    //  Trxn. not done by you? Report at https://sbicard.com/Dispute"
    // Foreign: "USD7.50 spent on your SBI Credit Card ending 1234 at DEMO SOFTWARE on 13/02/24. ..."
    private static func sbiCardSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"\#(cur) ?\#(amt) spent on your SBI Credit Card ending \d{4} at (.+?) on (\d{2}/\d{2}/\d{2})\."#, s),
              let amount = decimal(m[2]), let date = date(m[4], "dd/MM/yy")
        else { return nil }
        return .init(.sbiCashback, .debit, amount, date, counterparty: m[3], currency: currency(m[1]))
    }

    // "Transaction of Rs.199.00 at DEMOAPPS against E-mandate (SiHub ID - AB1cdEFG23) registered
    //  by you at merchant has been debited to your SBI Credit Card ending 1234 on 18-03-24. ..."
    // Also "Transaction of USD12.00 at DEMOSUBSCRIPTION against E-mandate ..."
    private static func sbiCardMandate(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Transaction of \#(cur) ?\#(amt) at (.+?) against E-mandate .+? debited to your SBI Credit Card ending \d{4} on (\d{2}-\d{2}-\d{2})"#, s),
              let amount = decimal(m[2]), let date = date(m[4], "dd-MM-yy")
        else { return nil }
        return .init(.sbiCashback, .debit, amount, date, counterparty: m[3], currency: currency(m[1]))
    }

    // "It's Cashback Time! Happy to share that Rs. 310 has been credited to your CASHBACK SBI Card
    //  account for the month of Feb'24 - SBI Card."
    private static func sbiCashback(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Rs\.? ?\#(amt) has been credited to your CASHBACK SBI Card account"#, s),
              let amount = decimal(m[1])
        else { return nil }
        return .init(.sbiCashback, .credit, amount, nil, counterparty: "Cashback")
    }

    // "We have received payment of Rs.2,345.67 via UPI & the same has been credited to
    //  your SBI Credit Card. Your available limit is Rs.187,500.00."
    private static func sbiCardPayment(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"received payment of Rs\.? ?\#(amt) via .+? credited to your SBI Credit Card\. Your available limit is Rs\.? ?\#(amt)"#, s),
              let amount = decimal(m[1])
        else { return nil }
        return .init(.sbiCashback, .credit, amount, nil, counterparty: "Bill payment", limitAfter: decimal(m[2]))
    }

    // Two layouts, both multi-line in the original SMS:
    // "Spent INR 450 using Axis Bank Credit Card no. XX1234 on 19-04-24 09:44:13 IST at
    //  DEMO FOODS. Avl limit: INR 123456.78. Not you? SMS BLOCK 1234 to +919000000002."
    // "Spent INR 165 Axis Bank Card no. XX1234 15-07-24 11:41:41 IST Demo Servic
    //  Avl Limit: INR 112233.44 Not you? SMS BLOCK 1234 to 919000000002"
    private static func axisFlexSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Spent INR ?\#(amt) (?:using )?Axis Bank (?:Credit )?Card no\. ?\S+ (?:on )?(\d{2}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) IST (?:at )?(.+?)\.? Avl limit: ?INR ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[2], "dd-MM-yy HH:mm:ss")
        else { return nil }
        return .init(.axisFlex, .debit, amount, date, counterparty: m[3], limitAfter: decimal(m[4]))
    }

    // "INR 64.50 spent on YES BANK Card X1234 @UPI_DEMOMART 20-09-2024 09:14:37 pm.
    //  Avl Lmt INR 210,500.25. SMS BLKCC 1234 to 9000000003 if not you"
    private static func kiwiSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"INR ?\#(amt) spent on YES BANK Card \S+ @(?:UPI_)?(.+?) (\d{2}-\d{2}-\d{4} \d{2}:\d{2}:\d{2} [ap]m)\. Avl Lmt INR ?\#(amt)"#, s),
              let amount = decimal(m[1]), let date = date(m[3].uppercased(), "dd-MM-yyyy hh:mm:ss a")
        else { return nil }
        return .init(.kiwiYes, .debit, amount, date, counterparty: m[2], limitAfter: decimal(m[4]))
    }

    // Jupiter Edge uses US-style dates. Older SMS say "Edge CSB RuPay" without "Bank".
    // "Rs.55.25 debited to your Edge CSB Bank RuPay Credit Card ending 1234 on 4/13/24, 2:57 PM -
    //  (UPI Ref no.100000000011). To dispute, call ... Thanks for using the Jupiter App."
    private static func jupiterUpiSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Rs\.? ?\#(amt) debited to your Edge CSB (?:Bank )?RuPay Credit Card ending \d{4} on (\d{1,2}/\d{1,2}/\d{2}, \d{1,2}:\d{2} [AP]M) - \(UPI Ref no\. ?(\d+)\)"#, s),
              let amount = decimal(m[1]), let date = date(m[2].uppercased(), "M/d/yy, h:mm a")
        else { return nil }
        return .init(.jupiterEdge, .debit, amount, date, reference: m[3])
    }

    // "₹1234.56 paid from your Edge CSB Bank RuPay Credit Card to DEMO SHOP 000-1234567 US on
    //  2024-09-13T19:53:57.123456+05:30 IST. To raise an issue, call ... Thank you for using Jupiter."
    private static func jupiterPaidSpend(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"(?:₹|Rs\.?) ?\#(amt) paid from your Edge CSB (?:Bank )?RuPay Credit Card to (.+?) on (\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})"#, s),
              let amount = decimal(m[1]), let date = date(m[3], "yyyy-MM-dd'T'HH:mm:ss")
        else { return nil }
        return .init(.jupiterEdge, .debit, amount, date, counterparty: m[2])
    }

    // Refund or UPI bill payment into the card:
    // "Rs 650.00 credited to your Edge CSB Bank RuPay Credit Card ending 1234 from a/c no. XX1234 on
    //  9/17/24, 9:21 PM - (UPI Ref no. 100000000012). Thanks for using the Jupiter app."
    private static func jupiterUpiCredit(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Rs\.? ?\#(amt) credited to your Edge CSB (?:Bank )?RuPay Credit Card ending \d{4} from (.+?) on (\d{1,2}/\d{1,2}/\d{2}, \d{1,2}:\d{2} [AP]M) - \(UPI Ref no\. ?(\d+)\)"#, s),
              let amount = decimal(m[1]), let date = date(m[3].uppercased(), "M/d/yy, h:mm a")
        else { return nil }
        return .init(.jupiterEdge, .credit, amount, date, counterparty: m[2], reference: m[4])
    }

    // "Your payment of Rs 5432.10 for your Edge CSB Bank RuPay Credit Card was successful.
    //  Thanks for using the Jupiter app."
    private static func jupiterPayment(_ s: String) -> ParsedTransaction? {
        guard let m = match(#"Your payment of Rs\.? ?\#(amt) for your Edge CSB (?:Bank )?RuPay Credit Card was successful"#, s),
              let amount = decimal(m[1])
        else { return nil }
        return .init(.jupiterEdge, .credit, amount, nil, counterparty: "Bill payment")
    }

    // Bill payment received by a card, for issuers without a rule above. Wording varies, so this looks
    // for the parts every version has. Written from typical bank wording, not the user's own SMS:
    // "Payment of Rs 5,000.00 has been received on your ICICI Bank Credit Card XX1234 through Bharat Bill
    //  Payment System on 25-AUG-24."
    // "Payment of INR 5000 has been received towards your Axis Bank Credit Card XX1234 on 25-08-24."
    private static func cardPaymentReceived(_ s: String) -> ParsedTransaction? {
        let issuers: [(String, Source)] = [("ICICI Bank", .amazonIcici), ("Axis Bank", .axisFlex), ("YES BANK", .kiwiYes)]
        guard match(#"\b(?:due|overdue|reminder|failed|declined|unsuccessful|not (?:been )?received|will be|request|spent|otp|refund|reversal|cashback|loan|offer|voucher)\b"#, s) == nil,
              let m = match(#"payment of (?:Rs\.?|INR|₹) ?\#(amt) .*?(?:received|credited|successful)"#, s)
                ?? match(#"(?:received|thank you for)(?: your| a| the)?(?: payment(?: of)?)? (?:Rs\.?|INR|₹) ?\#(amt)"#, s)
                ?? match(#"(?:Rs\.?|INR|₹) ?\#(amt) (?:has been |is |was )?(?:successfully )?(?:received|credited|paid) (?:towards|to|for|on|in|against|as)\b"#, s),
              let amount = decimal(m[1]),
              let source = issuers.first(where: { match("\($0.0) (?:[A-Za-z]+ ){0,3}Card", s) != nil })?.1
        else { return nil }
        return .init(source, .credit, amount, nil, counterparty: "Bill payment")
    }

    // MARK: Helpers

    /// Returns capture groups (index 0 = whole match), or nil if no match.
    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let r = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
        else { return nil }
        return (0..<r.numberOfRanges).map { i in
            Range(r.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    private static func decimal(_ s: String) -> Decimal? {
        Decimal(string: s.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func currency(_ prefix: String) -> String {
        prefix.lowercased().hasPrefix("rs") ? "INR" : prefix.uppercased()
    }

    private static func date(_ s: String, _ format: String) -> Date? {
        let f = DateFormatter()
        f.isLenient = true // accepts "OCT" as well as "Oct"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Kolkata")
        f.dateFormat = format
        return f.date(from: s)
    }
}
