import Foundation
import SmsParser
import SwiftUI
import VaultSyncKit

enum Kind: String, Codable, CaseIterable, Identifiable {
    case spend, income, transfer, billPayment, refund
    /// Money to or from a trading account such as Zerodha.
    case trading
    /// Second SMS about a payment already recorded.
    case duplicate
    /// Large bank debit with no payee in the SMS. Left out of spend until labelled.
    case review

    /// Types a person would pick for a new entry.
    static let manualChoices: [Kind] = [.spend, .income, .transfer, .billPayment, .refund, .trading]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spend: "Spend"
        case .income: "Income"
        case .transfer: "Transfer"
        case .billPayment: "Card bill"
        case .refund: "Refund"
        case .trading: "Trading"
        case .duplicate: "Duplicate"
        case .review: "To check"
        }
    }
}

struct Txn: Codable, Identifiable, Hashable {
    var id = UUID()
    var source: Source
    var direction: Direction
    var amount: Decimal
    var currency: String
    var date: Date
    var counterparty: String?
    var reference: String?
    var kind: Kind
    var manual: Bool
    /// User override; nil means guessed from the merchant name.
    var category: Category?
    /// True once the user picks the type, so automatic sorting leaves it alone.
    var kindSetByUser: Bool?
    /// Start of the month a card bill payment is for. Nil means the month before it was paid.
    var billMonth: Date?
}

struct AccountState: Codable, Equatable {
    // Bank accounts
    var balance: Decimal?
    var balanceAsOf: Date?
    var balanceFromSms = false
    // Cards
    var creditLimit: Decimal?
    var availableLimit: Decimal?
    var limitAsOf: Date?
    /// Day of month the statement is generated; the current cycle starts the day after.
    var statementDay: Int?
}

struct UnparsedSms: Codable, Identifiable, Hashable {
    var id = UUID()
    var body: String
    var sender: String
    var receivedAt: Date
}

struct VaultData: Codable {
    var version = 1
    var displayName = ""
    /// How banks print your own name (e.g. on self-transfers), comma separated in Settings.
    var selfNames: [String] = []
    var accounts: [Source: AccountState] = [:]
    var txns: [Txn] = []
    /// Dedupe keys of ingested SMS (UPI ref, or hash of the body when there is no ref).
    var seenKeys: Set<String> = []
    /// SMS from an allowed sender that no parser understood. Kept so new formats can be added.
    var unparsed: [UnparsedSms] = []
    // Added after v1. Optional so stores saved before they existed still decode.
    /// Whether an account counts in Total Account Balance. Default: banks yes, cards no.
    var inTotal: [Source: Bool]?
    /// Monthly budget per spend category.
    var budgets: [Category: Decimal]?
    var hideTotal: Bool?
    /// Last Messages row synced from the Mac. Nil until the first sync.
    var syncCursor: Int64?
    var lastSyncAt: Date?
    /// Set once transactions saved before `Ledger` existed have been prepared for it.
    var ledgerVersion: Int?
}

extension Source {
    static let banks: [Source] = allCases.filter { !$0.isCard }
    static let cards: [Source] = allCases.filter(\.isCard)

    var shortName: String {
        switch self {
        case .idfc: "IDFC"
        case .standardChartered: "StanChart"
        case .icici: "ICICI"
        case .kotak: "Kotak"
        case .amazonIcici: "Amazon ICICI"
        case .sbiCashback: "SBI Cashback"
        case .axisFlex: "Axis Flex"
        case .kiwiYes: "Kiwi"
        case .jupiterEdge: "Jupiter Edge"
        }
    }

    var initials: String {
        switch self {
        case .idfc: "ID"
        case .standardChartered: "SC"
        case .icici: "IC"
        case .kotak: "KO"
        case .amazonIcici: "AZ"
        case .sbiCashback: "SB"
        case .axisFlex: "AX"
        case .kiwiYes: "KW"
        case .jupiterEdge: "JE"
        }
    }

    var tint: Color {
        switch self {
        case .idfc: Color(red: 0.62, green: 0.13, blue: 0.20)
        case .standardChartered: Color(red: 0.0, green: 0.45, blue: 0.75)
        case .icici: Color(red: 0.86, green: 0.40, blue: 0.10)
        case .kotak: Color(red: 0.85, green: 0.13, blue: 0.17)
        case .amazonIcici: Color(red: 0.93, green: 0.58, blue: 0.08)
        case .sbiCashback: Color(red: 0.13, green: 0.35, blue: 0.70)
        case .axisFlex: Color(red: 0.62, green: 0.10, blue: 0.32)
        case .kiwiYes: Color(red: 0.18, green: 0.58, blue: 0.30)
        case .jupiterEdge: Color(red: 0.93, green: 0.42, blue: 0.22)
        }
    }

    /// Banks that include the balance in (most of) their SMS. Others drift and need checking.
    var smsCarriesBalance: Bool { self == .idfc }
}

/// SMS sender IDs (without operator prefix / -S -T suffix) that may create transactions.
enum SenderAllowlist {
    static func allows(_ sender: String) -> Bool { SenderRules.allows(sender) }
}
