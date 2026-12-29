import XCTest
@testable import SmsParser

/// Fixtures follow real bank SMS layouts; names, amounts, balances and references are made up.
final class SmsParserTests: XCTestCase {
    private func ist(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        var c = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    private func dec(_ s: String) -> Decimal { Decimal(string: s)! }

    // MARK: IDFC

    func testIdfcDebit() throws {
        let sms = "Your A/c XXXXXXXX debited by Rs. 85.00 on 25/01/24; RAVI KUMAR credited. RRN 100000000001. Available balance Rs. 512.25. Team IDFC FIRST Bank."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .idfc)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("85.00"))
        XCTAssertEqual(t.date, ist(2024, 1, 25))
        XCTAssertEqual(t.counterparty, "RAVI KUMAR")
        XCTAssertEqual(t.reference, "100000000001")
        XCTAssertEqual(t.balanceAfter, dec("512.25"))
    }

    func testIdfcDebitNewBal() throws {
        let sms = "Your A/C XXXXXXXXXXX is debited by INR 18,000.00 on 17/09/24 08:12. New Bal :INR 12,500.50. Call us on 180010888 for dispute. Team IDFC FIRST Bank"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .idfc)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("18000.00"))
        XCTAssertEqual(t.date, ist(2024, 9, 17, 8, 12))
        XCTAssertEqual(t.balanceAfter, dec("12500.50"))
    }

    func testIdfcCredit() throws {
        let sms = "Your A/C XXXXXXXXXXX is credited with INR 25,000.00 on 17/09/24 00:55. Your new balance is INR 52,500.50. Team IDFC FIRST Bank"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .idfc)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("25000.00"))
        XCTAssertEqual(t.date, ist(2024, 9, 17, 0, 55))
        XCTAssertEqual(t.balanceAfter, dec("52500.50"))
    }

    // MARK: Standard Chartered

    func testScbDebit() throws {
        let sms = "Your a/c XXXXXX is debited for Rs. 210.00 on 26-05-2024 20:33 and credited to a/c XX5678 (UPI Ref no 100000000003).Plz call 18002586465 if not done by you."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .standardChartered)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("210.00"))
        XCTAssertEqual(t.date, ist(2024, 5, 26, 20, 33))
        XCTAssertEqual(t.counterparty, "a/c XX5678")
        XCTAssertEqual(t.reference, "100000000003")
        XCTAssertNil(t.balanceAfter)
    }

    func testScbCredit() throws {
        let sms = "Your a/c no. XXXXXXXXXXX is credited for Rs. 40.00 on 18-05-2024 10:22 and debited from a/c no. XXXXXXXXXXX5678 (UPI Ref no 100000000004)."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .standardChartered)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("40.00"))
        XCTAssertEqual(t.date, ist(2024, 5, 18, 10, 22))
        XCTAssertEqual(t.reference, "100000000004")
    }

    // MARK: ICICI account

    func testIciciAccountDebit() throws {
        let sms = "ICICI Bank Acct XX123 debited for Rs 140.00 on 27-Aug-24; RAVI KUMAR credited. UPI:100000000013. Call 18002662 for dispute. SMS BLOCK 123 to 9000000001."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .icici)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("140.00"))
        XCTAssertEqual(t.date, ist(2024, 8, 27))
        XCTAssertEqual(t.counterparty, "RAVI KUMAR")
        XCTAssertEqual(t.reference, "100000000013")
    }

    // MARK: Kotak

    func testKotakSent() throws {
        let sms = "Sent Rs.321.50 from Kotak Bank AC X1234 to merchant@ybl on 22-05-24.UPI Ref 100000000010. Not you, kotak.com/KBANKT/Fraud"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .kotak)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("321.50"))
        XCTAssertEqual(t.date, ist(2024, 5, 22))
        XCTAssertEqual(t.counterparty, "merchant@ybl")
        XCTAssertEqual(t.reference, "100000000010")
    }

    func testKotakReceived() throws {
        let sms = "Received Rs.700.00 in your Kotak Bank AC X1234 from friend@okicici on 22-05-24.UPI Ref:100000000014."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .kotak)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("700.00"))
        XCTAssertEqual(t.counterparty, "friend@okicici")
        XCTAssertEqual(t.reference, "100000000014")
    }

    // MARK: Cards

    func testAmazonIciciSpend() throws {
        let sms = "INR 1,350.00 spent using ICICI Bank Card XX1234 on 24-Aug-24 on DEMO STORE. Avl Limit: INR 87,654.32. If not you, call 1800 2662/SMS BLOCK 1234 to 9000000001."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .amazonIcici)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("1350.00"))
        XCTAssertEqual(t.date, ist(2024, 8, 24))
        XCTAssertEqual(t.counterparty, "DEMO STORE")
        XCTAssertEqual(t.limitAfter, dec("87654.32"))
    }

    func testSbiCardSpend() throws {
        let sms = "Rs.1,899.00 spent on your SBI Credit Card ending 1234 at Demo Shop on 19/01/24. Trxn. not done by you? Report at https://sbicard.com/Dispute"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .sbiCashback)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("1899.00"))
        XCTAssertEqual(t.date, ist(2024, 1, 19))
        XCTAssertEqual(t.counterparty, "Demo Shop")
    }

    func testSbiCardPayment() throws {
        let sms = "We have received payment of Rs.2,345.67 via UPI & the same has been credited to your SBI Credit Card. Your available limit is Rs.187,500.00."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .sbiCashback)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("2345.67"))
        XCTAssertEqual(t.limitAfter, dec("187500.00"))
    }

    func testAxisFlexSpendLongLayout() throws {
        let sms = "Spent INR 450 \nusing Axis Bank Credit Card no. XX1234 on 19-04-24 09:44:13 IST at \nDEMO FOODS. \nAvl limit: INR 123456.78. Not you? SMS BLOCK 1234 to +919000000002."
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .axisFlex)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("450"))
        XCTAssertEqual(t.date, ist(2024, 4, 19, 9, 44, 13))
        XCTAssertEqual(t.counterparty, "DEMO FOODS")
        XCTAssertEqual(t.limitAfter, dec("123456.78"))
    }

    func testAxisFlexSpendShortLayout() throws {
        let sms = "Spent INR 165\nAxis Bank Card no. XX1234\n15-07-24 11:41:41 IST\nDemo Servic\nAvl Limit: INR 112233.44\nNot you? SMS BLOCK 1234 to 919000000002"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .axisFlex)
        XCTAssertEqual(t.amount, dec("165"))
        XCTAssertEqual(t.date, ist(2024, 7, 15, 11, 41, 41))
        XCTAssertEqual(t.counterparty, "Demo Servic")
        XCTAssertEqual(t.limitAfter, dec("112233.44"))
    }

    func testKiwiSpend() throws {
        let sms = "INR 64.50 spent on YES BANK Card X1234 @UPI_DEMOMART 20-09-2024 09:14:37 pm. Avl Lmt INR 210,500.25. SMS BLKCC 1234 to 9000000003 if not you"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.source, .kiwiYes)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("64.50"))
        XCTAssertEqual(t.date, ist(2024, 9, 20, 21, 14, 37))
        XCTAssertEqual(t.counterparty, "DEMOMART")
        XCTAssertEqual(t.limitAfter, dec("210500.25"))
    }

    func testKiwiSpendMorningWithSpaceInMerchant() throws {
        let sms = "INR 130.00 spent on YES BANK Card X1234 @UPI_CITY CAFE 20-09-2024 11:24:44 am. Avl Lmt INR 210,574.00. SMS BLKCC 1234 to 9000000003 if not you"
        let t = try XCTUnwrap(SmsParser.parse(sms))
        XCTAssertEqual(t.date, ist(2024, 9, 20, 11, 24, 44))
        XCTAssertEqual(t.counterparty, "CITY CAFE")
    }

    // MARK: Jupiter Edge (CSB)

    func testJupiterUpiSpend() throws {
        let t = try XCTUnwrap(SmsParser.parse("Rs.55.25 debited to your Edge CSB Bank RuPay Credit Card ending 1234 on 4/13/24, 2:57 PM - (UPI Ref no.100000000011). To dispute, call 18001234567. Thanks for using the Jupiter App."))
        XCTAssertEqual(t.source, .jupiterEdge)
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("55.25"))
        XCTAssertEqual(t.date, ist(2024, 4, 13, 14, 57))
        XCTAssertEqual(t.reference, "100000000011")
    }

    func testJupiterUpiSpendOldLayout() throws {
        let t = try XCTUnwrap(SmsParser.parse("Rs 199.00 debited to your Edge CSB RuPay Credit Card ending 1234 on 4/3/24, 4:51 PM - (UPI Ref no. 100000000015). To dispute, call 18001234567. Thanks for using the Jupiter app."))
        XCTAssertEqual(t.amount, dec("199.00"))
        XCTAssertEqual(t.date, ist(2024, 4, 3, 16, 51))
    }

    func testJupiterPaidSpend() throws {
        let t = try XCTUnwrap(SmsParser.parse("₹1234.56 paid from your Edge CSB Bank RuPay Credit Card to DEMO SHOP 000-1234567 US on 2024-09-13T19:53:57.123456+05:30 IST. To raise an issue, call 18001234567. Thank you for using Jupiter."))
        XCTAssertEqual(t.source, .jupiterEdge)
        XCTAssertEqual(t.amount, dec("1234.56"))
        XCTAssertEqual(t.date, ist(2024, 9, 13, 19, 53, 57))
        XCTAssertEqual(t.counterparty, "DEMO SHOP 000-1234567 US")
    }

    func testJupiterUpiCredit() throws {
        let t = try XCTUnwrap(SmsParser.parse("Rs 650.00 credited to your Edge CSB Bank RuPay Credit Card ending 1234 from a/c no. XX1234 on 9/17/24, 9:21 PM - (UPI Ref no. 100000000012). Thanks for using the Jupiter app."))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.date, ist(2024, 9, 17, 21, 21))
    }

    func testJupiterPayment() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your payment of Rs 5432.10 for your Edge CSB Bank RuPay Credit Card was successful. Thanks for using the Jupiter app."))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("5432.10"))
    }

    // MARK: Less common formats (found by running over full SMS history)

    func testIdfcInterest() throws {
        let t = try XCTUnwrap(SmsParser.parse("Monthly interest of INR.120.00 earned on your Savings A/c XX1234 has been credited to your A/C on 27/07/24. New bal: INR.23,456.00. IDFC FIRST Bank"))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("120.00"))
        XCTAssertEqual(t.date, ist(2024, 7, 27))
        XCTAssertEqual(t.balanceAfter, dec("23456.00"))
    }

    func testIdfcImpsCredit() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your a/c no. XXXXXXX1234 is credited by Rs. 1500.40 on 17-Jun-24 by a/c linked to mobile 9XXXXXX123 (IMPS Ref no 100000000002 ). Team IDFC FIRST Bank"))
        XCTAssertEqual(t.source, .idfc)
        XCTAssertEqual(t.amount, dec("1500.40"))
        XCTAssertEqual(t.date, ist(2024, 6, 17))
        XCTAssertEqual(t.reference, "100000000002")
    }

    func testIdfcNeftCredit() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your A/c XXXXXXX1234 has been credited with Rs. 25,000.00 on 16-03-2024. Info: NEFT/ICICN12345678901/ASHA KUMAR RAO.\nNew bal: Rs. 45,100.75. Team IDFC FIRST Bank"))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.date, ist(2024, 3, 16))
        XCTAssertEqual(t.balanceAfter, dec("45100.75"))
    }

    func testScbReversal() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your a/c no. XXXXXXX1234 is credited for Rs.90.00 on 25-05-2024 14:25 for reversal of transaction (UPI Ref no 100000000005)."))
        XCTAssertEqual(t.source, .standardChartered)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("90.00"))
    }

    func testScbAutoPay() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your account has been successfully debited with INR 1200.00 on 25-Mar-2024 towards DEMO INSURANCE LIMITED for MERCHANTMANDATE AutoPay, RRN 100000000006 - StanChart"))
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.date, ist(2024, 3, 25))
        XCTAssertEqual(t.counterparty, "DEMO INSURANCE LIMITED")
    }

    func testScbAtm() throws {
        let t = try XCTUnwrap(SmsParser.parse("Your a/c XX1234 is debited on 19/08/2024 by INR 5,000 towards ATM cash withdrawal. Avl Bal: INR 98,765.40. Call 18002586465 if not done by you - StanChart"))
        XCTAssertEqual(t.amount, dec("5000"))
        XCTAssertEqual(t.date, ist(2024, 8, 19))
        XCTAssertEqual(t.counterparty, "ATM cash withdrawal")
        XCTAssertEqual(t.balanceAfter, dec("98765.40"))
    }

    func testIciciUpiCredit() throws {
        let t = try XCTUnwrap(SmsParser.parse("Dear Customer, Acct XX123 is credited with Rs 4500.00 on 18-Mar-24 from Demo Buyer. UPI:100000000008-ICICI Bank."))
        XCTAssertEqual(t.source, .icici)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.counterparty, "Demo Buyer")
        XCTAssertEqual(t.date, ist(2024, 3, 18))
    }

    func testIciciAchCredit() throws {
        let t = try XCTUnwrap(SmsParser.parse("ICICI Bank Account XX123 credited:Rs. 60.00 on 13-May-24. Info ACH*DEMO COMPANY LTD*1234567. Available Balance is Rs. 34,567.80."))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.balanceAfter, dec("34567.80"))
    }

    func testIciciCharge() throws {
        let t = try XCTUnwrap(SmsParser.parse("Rs 118.00 debited from ICICI Bank Acc XX1234 on 26-01-2024 for not maintaining Min Bal of Rs 10000. Maintain to avoid charges"))
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.amount, dec("118.00"))
        XCTAssertEqual(t.date, ist(2024, 1, 26))
    }

    func testIciciNeftOut() throws {
        let t = try XCTUnwrap(SmsParser.parse("ICICI BANK NEFT Transaction with reference number ICICN12345678901 for Rs. 25000.00 has been credited to the beneficiary account on 16-03-2024 at 14:14:47"))
        XCTAssertEqual(t.direction, .debit)
        XCTAssertEqual(t.date, ist(2024, 3, 16, 14, 14, 47))
        XCTAssertEqual(t.reference, "ICICN12345678901")
    }

    func testAmazonIciciRefund() throws {
        let t = try XCTUnwrap(SmsParser.parse("DEMO GROCERY refund of Rs 95.50 credited to your ICICI Bank Credit Card XX1234 on 16-APR-24."))
        XCTAssertEqual(t.source, .amazonIcici)
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.date, ist(2024, 4, 16))
    }

    func testSbiCardUsdSpend() throws {
        let t = try XCTUnwrap(SmsParser.parse("USD7.50 spent on your SBI Credit Card ending 1234 at DEMO SOFTWARE on 13/02/24. Trxn. not done by you? Report at https://sbicard.com/Dispute"))
        XCTAssertEqual(t.amount, dec("7.50"))
        XCTAssertEqual(t.currency, "USD")
        XCTAssertEqual(t.counterparty, "DEMO SOFTWARE")
    }

    func testSbiCardMandate() throws {
        let t = try XCTUnwrap(SmsParser.parse("Transaction of Rs.999.00 at DEMOSTORE against E-mandate (SiHub ID - AB1cdEFG23) registered by you at merchant has been debited to your SBI Credit Card ending 1234 on 13-06-24. To manage E-mandate, click: https://sbicard.com/x"))
        XCTAssertEqual(t.amount, dec("999.00"))
        XCTAssertEqual(t.currency, "INR")
        XCTAssertEqual(t.date, ist(2024, 6, 13))
        let usd = try XCTUnwrap(SmsParser.parse("Transaction of USD12.00 at DEMOSUBSCRIPTION against E-mandate (SiHub ID - AB1cdEFG23) registered by you at merchant has been debited to your SBI Credit Card ending 1234 on 20-05-24."))
        XCTAssertEqual(usd.currency, "USD")
    }

    func testSbiCashback() throws {
        let t = try XCTUnwrap(SmsParser.parse("It's Cashback Time! Happy to share that Rs. 310 has been credited to your CASHBACK SBI Card account for the month of Feb'24 - SBI Card."))
        XCTAssertEqual(t.direction, .credit)
        XCTAssertEqual(t.amount, dec("310"))
    }

    // MARK: Must be ignored

    func testIgnoresNonTransactions() {
        let ignored = [
            "Your OTP for login is 123456. Do not share. Team IDFC FIRST Bank",
            "Demo Store has requested money from you on Google Pay. On approving the request, INR 250.00 will be debited from your A/c - Axis Bank",
            "Dear Customer, You have received a UPI-Mandate collect request from DEMO MEDIA for Rs.999.00. Login into Google Pay application to authorize. -SBI",
            "Txn of INR 500.00 on IDFC FIRST Bank Credit Card XX1234 at DEMO FUEL declined, as Domestic/Contactless transactions are disabled.",
            "ICICI Bank Credit Card XX1234 Statement is sent to us*****@example.com. Total of Rs 7,890.00 or minimum of Rs 1,500.00 is due by 22-APR-24.",
            "Manage spends effectively by increasing the limit on ICICI Bank Credit Card XX1234 from Rs90000 to Rs100000.",
            "Funds of INR 100,000.00 on YES BANK Credit Card ending 1234 are available and require consent to continue disbursement.",
            "Your UPI transaction of Rs 350.75 via your Edge CSB Bank RuPay Credit Card failed on DEMO FOODS. Need help? Call 18001234567. Thanks for using the Jupiter app.",
            "Your Edge CSB Bank RuPay Credit Card bill for Rs.4321.50  has been generated. Tap here to track your spends and pay instantly. Thanks for using the Jupiter app.",
            "Hey there, this is a reminder to pay your Edge CSB Bank RuPay Credit Card bill of Rs. 5432.10/- by Feb 15, 2024 to avoid any late payment charges and interest.",
        ]
        for sms in ignored {
            XCTAssertNil(SmsParser.parse(sms), sms)
        }
    }
}
