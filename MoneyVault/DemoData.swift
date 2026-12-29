#if targetEnvironment(simulator)
import Foundation
import SmsParser

/// Fake data for simulator screenshots (launch with -demo). Never compiled into device builds.
enum DemoData {
    static func make() -> VaultData {
        var d = VaultData()
        d.displayName = "Asha"
        let now = Date()
        func ago(_ days: Int, _ hours: Int = 0) -> Date {
            now.addingTimeInterval(-Double(days * 86_400 + hours * 3_600))
        }
        let spends: [(Source, String, Int, Int)] = [
            (.axisFlex, "SWIGGY", 639, 0), (.kiwiYes, "DEMO CAFE", 269, 0), (.jupiterEdge, "UBER", 300, 0),
            (.jupiterEdge, "UBER", 209, 0), (.kiwiYes, "BLINKIT", 510, 0), (.sbiCashback, "AIRTEL", 250, 0),
            (.axisFlex, "SWIGGY", 139, 0), (.kiwiYes, "LAUNDRY SHOP", 110, 1), (.jupiterEdge, "ZOMATO", 420, 1),
            (.sbiCashback, "Myntra", 1825, 1), (.kiwiYes, "LAUNDRY SHOP", 390, 1),
            (.amazonIcici, "AMAZON", 2120, 2), (.jupiterEdge, "UBER", 300, 3),
            (.axisFlex, "DEMO SERVICES", 209, 4), (.sbiCashback, "Swiggy", 729, 5),
            (.jupiterEdge, "BLINKIT", 689, 6), (.kiwiYes, "DEMO TEA HOUSE", 120, 8),
            (.sbiCashback, "AMAZON", 1140, 9), (.axisFlex, "ZEPTO", 800, 10),
            (.jupiterEdge, "SWIGGY", 270, 11), (.amazonIcici, "AMAZON", 1240, 12),
            (.kiwiYes, "DEMO TRADERS", 335, 0), (.kiwiYes, "DEMO TRADERS", 220, 9),
            (.sbiCashback, "AMAZON", 4670, 32), (.axisFlex, "SWIGGY", 1300, 36), (.sbiCashback, "AIRTEL", 11859, 40),
        ]
        for (src, who, amt, day) in spends {
            d.txns.append(Txn(source: src, direction: .debit, amount: Decimal(amt), currency: "INR", date: ago(day, 2),
                              counterparty: who, reference: nil, kind: .spend, manual: false))
        }
        d.txns.append(Txn(source: .idfc, direction: .credit, amount: 25000, currency: "INR", date: ago(7),
                          counterparty: nil, reference: nil, kind: .income, manual: false))
        d.txns.append(Txn(source: .icici, direction: .debit, amount: 2345.67, currency: "INR", date: ago(8),
                          counterparty: "SBI Card", reference: nil, kind: .billPayment, manual: false))
        let bank: [(Source, Direction, Decimal, String, Kind, Int)] = [
            (.idfc, .credit, 12.5, "Interest", .income, 20), (.icici, .credit, 70000, "SALARY ACME", .income, 1),
            (.standardChartered, .debit, 15000, "RENT", .spend, 1), (.kotak, .credit, 500, "ASHA RAO", .transfer, 3),
            (.icici, .debit, 1000, "KOTAK", .transfer, 3),
        ]
        for (src, dir, amt, who, kind, day) in bank {
            d.txns.append(Txn(source: src, direction: dir, amount: amt, currency: "INR", date: ago(day, 1),
                              counterparty: who, reference: nil, kind: kind, manual: false))
        }
        d.txns.append(Txn(source: .sbiCashback, direction: .debit, amount: 15, currency: "USD", date: ago(1, 1),
                          counterparty: "DEMO SOFTWARE", reference: nil, kind: .spend, manual: false))
        // Money out that must not count as spend: own transfer, card bill, unnamed large debit.
        let moves: [(Source, Direction, Decimal, String?, Int)] = [
            (.icici, .debit, 25000, "NEFT", 7), (.idfc, .debit, 2345.67, nil, 4), (.sbiCashback, .credit, 2345.67, "Bill payment", 4),
            (.idfc, .debit, 18000, nil, 1), (.icici, .debit, 6400, "CRED Club", 6), (.icici, .debit, 7300, "CRED Club", 38),
            (.jupiterEdge, .credit, 7300, "Bill payment", 38), (.icici, .debit, 8800, "CRED Club", 70),
        ]
        for (src, dir, amt, who, day) in moves {
            d.txns.append(Txn(source: src, direction: dir, amount: amt, currency: "INR", date: ago(day, 1),
                              counterparty: who, reference: nil, kind: .spend, manual: false))
        }
        d.lastSyncAt = now.addingTimeInterval(-600)
        d.txns.sort { $0.date > $1.date }
        d.accounts = [
            .idfc: AccountState(balance: 12500.50, balanceAsOf: ago(0, 3), balanceFromSms: true),
            .standardChartered: AccountState(balance: 98765.40, balanceAsOf: ago(14), balanceFromSms: false),
            .icici: AccountState(balance: 34567.80, balanceAsOf: ago(2), balanceFromSms: true),
            .kotak: AccountState(balance: 9900, balanceAsOf: ago(3), balanceFromSms: false),
            .amazonIcici: AccountState(creditLimit: 100000, availableLimit: 87654.32, statementDay: 5),
            .sbiCashback: AccountState(creditLimit: 200000, availableLimit: 187500, statementDay: 12),
            .axisFlex: AccountState(creditLimit: 150000, availableLimit: 123456.78, statementDay: 15),
            .kiwiYes: AccountState(creditLimit: 250000, availableLimit: 210500.25, statementDay: 20),
            .jupiterEdge: AccountState(creditLimit: 50000, availableLimit: 36500, statementDay: 25),
        ]
        return d
    }
}
#endif
