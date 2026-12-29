import XCTest
@testable import SmsParser

final class LedgerTests: XCTestCase {
    private let me = ["Asha Rao"]

    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var c = DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    private func e(_ s: Source, _ d: Direction, _ amount: Decimal, _ date: Date, _ who: String? = nil, ref: String? = nil) -> LedgerEntry {
        LedgerEntry(id: UUID(), source: s, direction: d, amount: amount, date: date, counterparty: who, reference: ref)
    }

    private func kinds(_ entries: LedgerEntry...) -> [LedgerKind] {
        let out = Ledger.classify(entries, selfNames: me)
        return entries.map { out[$0.id]! }
    }

    func testOwnAccountTransferByAmount() {
        XCTAssertEqual(kinds(e(.icici, .debit, 25000, at(5, 23, 2), "NEFT", ref: "ICICN1"),
                             e(.idfc, .credit, 25000, at(6, 0, 29))), [.transfer, .transfer])
    }

    func testOwnAccountTransferByReference() {
        XCTAssertEqual(kinds(e(.standardChartered, .debit, 500, at(5, 9), "a/c XX1", ref: "77"),
                             e(.kotak, .credit, 500, at(5), "x@ybl", ref: "77")), [.transfer, .transfer])
    }

    func testDifferentReferencesAreNotATransfer() {
        XCTAssertEqual(kinds(e(.standardChartered, .debit, 500, at(5, 9), "a/c XX1", ref: "77"),
                             e(.kotak, .credit, 500, at(5), "x@ybl", ref: "78")), [.spend, .income])
    }

    func testNamedPayeeStaysSpendDespiteEqualCredit() {
        XCTAssertEqual(kinds(e(.icici, .debit, 5000, at(5), "SHARMA TRADERS", ref: "1"),
                             e(.idfc, .credit, 5000, at(5, 10))), [.spend, .income])
    }

    func testCardBillMatchedToCardPayment() {
        XCTAssertEqual(kinds(e(.idfc, .debit, 2345.67, at(5, 9)),
                             e(.sbiCashback, .credit, 2345.67, at(6, 11), "Bill payment")), [.billPayment, .billPayment])
    }

    func testRefundToCardIsNotABill() {
        XCTAssertEqual(kinds(e(.icici, .debit, 900, at(5), "SHOP", ref: "1"),
                             e(.amazonIcici, .credit, 900, at(5), "Refund: AMAZON")), [.spend, .refund])
    }

    func testOneCreditMatchesOnlyOneDebit() {
        let k = kinds(e(.idfc, .debit, 2000, at(5, 9)), e(.idfc, .debit, 2000, at(5, 18)),
                      e(.sbiCashback, .credit, 2000, at(5, 10), "Bill payment"))
        XCTAssertEqual(k, [.billPayment, .spend, .billPayment])
    }

    func testCardPayees() {
        XCTAssertEqual(kinds(e(.icici, .debit, 700, at(5), "CRED Club")), [.billPayment])
        XCTAssertEqual(kinds(e(.icici, .debit, 700, at(5), "INCREDIBLE FOODS")), [.spend])
    }

    func testZerodhaIsTradingNotSpend() {
        for who in ["ZERODHA BROKING LTD", "Zerodha", "zerodhabroking@hdfcbank", "NEFT/X1/ZERODHA BROKING"] {
            XCTAssertEqual(kinds(e(.icici, .debit, 50000, at(5), who, ref: "1")), [.trading], who)
        }
        XCTAssertEqual(kinds(e(.icici, .credit, 50000, at(5), "ZERODHA BROKING LTD")), [.trading])
    }

    func testCardPaymentsJoinBothSides() {
        let p = Ledger.cardPayments([
            e(.icici, .debit, 2345, at(5, 9), "CRED Club", ref: "1"), e(.sbiCashback, .credit, 2345, at(6), "Bill payment"),
            e(.idfc, .debit, 4950, at(8, 9), "CRED Club", ref: "2"), e(.jupiterEdge, .credit, 5000, at(8, 10), "a/c no. XX1", ref: "3"),
            e(.jupiterEdge, .credit, 5000, at(8, 10), "Bill payment"),
            e(.icici, .debit, 7000, at(10), "CRED Club", ref: "4"),
            e(.sbiCashback, .credit, 900, at(12), "Bill payment"),
        ])
        XCTAssertEqual(p.map(\.amount), [900, 7000, 4950, 2345])
        XCTAssertEqual(p.map(\.card), [.sbiCashback, nil, .jupiterEdge, .sbiCashback])
        XCTAssertEqual(p.map(\.bank), [nil, .icici, .idfc, .icici])
        XCTAssertEqual(p.map(\.entryIDs.count), [1, 1, 2, 2])
    }

    func testEqualPaymentsToTwoCardsAreKept() {
        let p = Ledger.cardPayments([
            e(.icici, .debit, 5000, at(5, 9), "CRED Club", ref: "1"), e(.icici, .debit, 5000, at(5, 9, 5), "CRED Club", ref: "2"),
            e(.sbiCashback, .credit, 5000, at(5, 9, 1), "Bill payment"), e(.axisFlex, .credit, 5000, at(5, 9, 6), "Bill payment"),
        ])
        XCTAssertEqual(p.count, 2)
        XCTAssertEqual(Set(p.map(\.card)), [.sbiCashback, .axisFlex])
    }

    func testCredNames() {
        for who in ["CRED", "CRED Club", "cred.club@axisb", "credclub@icici", "DREAMPLUG TECHNOLOGIES"] {
            XCTAssertEqual(kinds(e(.icici, .debit, 700, at(5), who)), [.billPayment], who)
        }
    }

    func testCardPaymentSms() {
        let cases: [(String, Source)] = [
            ("Dear Customer, Payment of Rs 5,000.00 has been received on your ICICI Bank Credit Card XX1234 through Bharat Bill Payment System on 25-AUG-24.", .amazonIcici),
            ("Payment of INR 5000 has been received towards your Axis Bank Credit Card XX1234 on 25-08-24.", .axisFlex),
            ("We have received payment of INR 5,000.00 for your YES BANK Credit Card ending 1234.", .kiwiYes),
            ("INR 5,000.00 received towards your YES BANK Credit Card X1234 on 18-07-2024. Avl Lmt INR 210,500.25.", .kiwiYes),
            ("Thank you for the payment of INR 5000 towards Axis Bank Credit Card no. XX1234.", .axisFlex),
            ("INR 5000 has been credited to your Axis Bank Flipkart Credit Card XX1234.", .axisFlex),
        ]
        for (sms, source) in cases {
            let t = SmsParser.parse(sms)
            XCTAssertEqual(t?.source, source, sms)
            XCTAssertEqual(t?.direction, .credit)
            XCTAssertEqual(t?.amount, 5000)
        }
        for sms in ["Payment of Rs 5,000.00 for your ICICI Bank Credit Card XX1234 is due on 25-AUG-24. Ignore if payment of Rs 5,000.00 has been received.",
                    "Payment of INR 5000 towards your Axis Bank Credit Card XX1234 failed.",
                    "Cashback of INR 5000 has been credited to your Axis Bank Credit Card XX1234.",
                    "INR 5000 is due on your YES BANK Credit Card X1234. Pay now."] {
            XCTAssertNil(SmsParser.parse(sms), sms)
        }
    }

    func testSelfNames() {
        for who in ["ASHA KUMAR RAO", "RAO ASHA", "asharao@ybl", "NEFT/X1/ASHA KUMAR RAO"] {
            XCTAssertEqual(kinds(e(.icici, .debit, 700, at(5), who)), [.transfer], who)
        }
        XCTAssertEqual(kinds(e(.icici, .debit, 700, at(5), "ASHA SHAH")), [.spend])
    }

    func testTwoSmsForOneCardPayment() {
        XCTAssertEqual(kinds(e(.jupiterEdge, .debit, 360, at(5, 21, 10), nil, ref: "9"),
                             e(.jupiterEdge, .debit, 360, at(5, 21, 11), "DEMO FOODS")), [.duplicate, .spend])
        XCTAssertEqual(kinds(e(.jupiterEdge, .debit, 360, at(5, 21, 10), nil, ref: "9"),
                             e(.jupiterEdge, .debit, 360, at(5, 22, 11), "DEMO FOODS")), [.spend, .spend])
    }

    func testRepeatPurchasesAreKept() {
        XCTAssertEqual(kinds(e(.sbiCashback, .debit, 299, at(5), "DEMO TELECOM"),
                             e(.sbiCashback, .debit, 299, at(5), "DEMO TELECOM")), [.spend, .spend])
        XCTAssertEqual(kinds(e(.jupiterEdge, .debit, 20, at(5, 9, 1), nil, ref: "1"),
                             e(.jupiterEdge, .debit, 20, at(5, 9, 2), nil, ref: "2")), [.spend, .spend])
    }

    func testReversedPayment() {
        XCTAssertEqual(kinds(e(.standardChartered, .debit, 90, at(5, 19), "a/c XX1", ref: "6"),
                             e(.standardChartered, .credit, 90, at(5, 19, 5), "UPI reversal", ref: "6")), [.refund, .refund])
    }

    func testLargeUnnamedDebitNeedsReview() {
        XCTAssertEqual(kinds(e(.idfc, .debit, 18000, at(5, 9))), [.review])
        XCTAssertEqual(kinds(e(.standardChartered, .debit, 210, at(5, 9), "a/c XX1", ref: "1")), [.spend])
        XCTAssertEqual(kinds(e(.icici, .debit, 18000, at(5), "LANDLORD", ref: "1")), [.spend])
        XCTAssertEqual(kinds(e(.sbiCashback, .debit, 18000, at(5), "DEMO STORE")), [.spend])
    }
}
