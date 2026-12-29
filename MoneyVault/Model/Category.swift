import Foundation
import SwiftUI

/// Spend category, guessed from the merchant name unless the user picked or typed one.
enum Category: Hashable, Identifiable {
    case food, groceries, transport, shopping
    case rent, bills, internet, phone, furniture
    case health, travel, entertainment
    case others
    /// A category the user typed.
    case custom(String)

    /// Picker groups, in menu order. Custom categories and `others` follow them.
    static let menuGroups: [[Category]] = [
        [.food, .groceries, .transport, .shopping],
        [.rent, .bills, .internet, .phone, .furniture],
        [.health, .travel, .entertainment],
    ]
    static let builtIn: [Category] = menuGroups.flatMap { $0 } + [.others]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .others: "Other"
        case .custom(let name): name
        default: rawValue.capitalized
        }
    }

    var icon: String {
        switch self {
        case .food: "fork.knife"
        case .groceries: "basket.fill"
        case .transport: "car.fill"
        case .shopping: "bag.fill"
        case .rent: "house.fill"
        case .bills: "doc.text.fill"
        case .internet: "wifi"
        case .phone: "phone.fill"
        case .furniture: "sofa.fill"
        case .health: "cross.case.fill"
        case .travel: "airplane"
        case .entertainment: "ticket.fill"
        case .others: "square.grid.2x2.fill"
        case .custom: "tag.fill"
        }
    }

    var color: Color {
        switch self {
        case .food: Color(light: 0x9E4B17, dark: 0xE6905A)
        case .groceries: Color(light: 0x466624, dark: 0x90BC5E)
        case .transport: Color(light: 0x534A7A, dark: 0xA89CE0)
        case .shopping: Color(light: 0x246478, dark: 0x67B4CE)
        case .rent: Color(light: 0x68483C, dark: 0xC09C8C)
        case .bills: Color(light: 0x0F5A43, dark: 0x5BC49B)
        case .internet: Color(light: 0x34445C, dark: 0x889CB8)
        case .phone: Color(light: 0x744494, dark: 0xC094DC)
        case .furniture: Color(light: 0x746018, dark: 0xCCB05C)
        case .health: Color(light: 0xA4343C, dark: 0xE48088)
        case .travel: Color(light: 0x30549C, dark: 0x78A4E4)
        case .entertainment: Color(light: 0x983868, dark: 0xDC84B0)
        case .others: Color(light: 0x5F635F, dark: 0x959C97)
        case .custom(let name): Self.customColors[Self.colorSlot(name)]
        }
    }

    private static let customColors = [
        Color(light: 0x884C30, dark: 0xD49474), Color(light: 0x686024, dark: 0xB4AC64), Color(light: 0x386448, dark: 0x84B494),
        Color(light: 0x445890, dark: 0x90A4DC), Color(light: 0x744464, dark: 0xC490B4),
    ]

    /// Swift's own hash changes every launch, which would change the colour too.
    private static func colorSlot(_ name: String) -> Int {
        let hash = name.lowercased().utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return Int(hash % UInt32(customColors.count))
    }

    static let nameLimit = 24

    /// Category for a typed name. Reuses a built-in or existing one that differs only in case; blank is `others`.
    static func named(_ typed: String, existing: [Category]) -> Category {
        let name = String(typed.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(nameLimit))
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return .others }
        return (builtIn + existing).first { $0.label.caseInsensitiveCompare(name) == .orderedSame } ?? .custom(name)
    }

    // Checked in order, so "SWIGGY INSTAMART" lands in groceries before food, and "AIRTEL BROADBAND" in internet before phone.
    private static let keywords: [(Category, [String])] = [
        (.groceries, ["INSTAMART", "SWIGGY INST", "BLINKIT", "ZEPTO", "BIGBASKET", "BBNOW", "DMART", "JIOMART", "GROFERS",
                      "NATURES BASKET", "SUPERMARKET", "KIRANA", "MILKBASKET", "COUNTRY DELIGHT", "SWIGGY GENIE"]),
        (.entertainment, ["NETFLIX", "SPOTIFY", "YOUTUBE", "HOTSTAR", "JIOHOTSTAR", "PRIME VIDEO", "BOOKMYSHOW",
                          "PVR", "INOX"]),
        (.internet, ["BROADBAND", "ACT FIBER", "JIOFIBER", "JIO FIBER", "AIRTEL XSTREAM", "HATHWAY"]),
        (.furniture, ["IKEA", "PEPPERFRY", "URBAN LADDER", "URBANLADDER", "WAKEFIT", "FURLENCO", "RENTOMOJO", "HOME CENTRE",
                      "FURNITURE"]),
        (.food, ["SWIGGY", "ZOMATO", "STARBUCKS", "CAFE", "CHAI", "RESTAURANT", "DOMINO", "PIZZA", "MCDONALD",
                 "KFC", "BURGER", "EATCLUB", "BAKERY", "BAKE", "KITCHEN", "DHABA", "BIRYANI", "THIRD WAVE",
                 "BLUE TOKAI", "SUBWAY", "HALDIRAM", "FOOD", "BAR ", "BREW", "COFFEE", "TEA "]),
        (.health, ["APOLLO PHARM", "APOLLO HOSP", "PHARMACY", "PHARMEASY", "NETMEDS", "TATA 1MG", "1MG", "MEDPLUS", "HOSPITAL", "CLINIC"]),
        (.travel, ["IRCTC", "REDBUS", "INDIGO", "AIR INDIA", "AKASA", "MAKEMYTRIP", "GOIBIBO", "CLEARTRIP", "AIRBNB"]),
        (.transport, ["UBER", "OLA", "RAPIDO", "NAMMA YATRI", "METRO", "FUEL", "PETROL", "HPCL", "BPCL", "HINDUSTAN PETROLEUM", "BHARAT PETROLEUM",
                      "IOCL", "INDIAN OIL", "SHELL", "FASTAG", "PARKING"]),
        (.shopping, ["AMAZON", "FLIPKART", "MYNTRA", "AJIO", "NYKAA", "MEESHO", "TATA CLIQ", "CROMA",
                     "RELIANCE DIGITAL", "DECATHLON", "ZARA", "UNIQLO", "H M ", "LIFESTYLE", "WESTSIDE",
                     "APPLE", "SNITCH", "BEWAKOOF"]),
        (.phone, ["AIRTEL", "JIO", "VODAFONE", "RECHARGE"]),
        (.rent, ["RENT"]),
        (.bills, ["BESCOM", "ELECTRIC", "MSEDCL", "TATA POWER", "ADANI", "GOOGLE", "OPENAI", "ANTHROPIC",
                  "CLAUDE", "INSURANCE", "LIC ", "BILLDESK", "URBAN COMP", "URBANCLAP", "SNABBIT", "LAUNDRY"]),
    ]

    static func guess(_ counterparty: String?) -> Category {
        guard let cp = counterparty, !cp.isEmpty else { return .others }
        let text = Vendor.flatten(cp)
        for (category, words) in keywords where words.contains(where: { text.contains(" " + $0) }) {
            return category
        }
        return .others
    }
}

/// Stored as one string: "food" for built-ins (same as earlier versions), "custom:Pets" for typed ones.
extension Category: RawRepresentable, Codable {
    private static let customPrefix = "custom:"

    var rawValue: String {
        switch self {
        case .food: "food"
        case .groceries: "groceries"
        case .transport: "transport"
        case .shopping: "shopping"
        case .rent: "rent"
        case .bills: "bills"
        case .internet: "internet"
        case .phone: "phone"
        case .furniture: "furniture"
        case .health: "health"
        case .travel: "travel"
        case .entertainment: "entertainment"
        case .others: "others"
        case .custom(let name): Self.customPrefix + name
        }
    }

    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.customPrefix) {
            self = .custom(String(rawValue.dropFirst(Self.customPrefix.count)))
        } else if let match = Self.builtIn.first(where: { $0.rawValue == rawValue }) {
            self = match
        } else {
            return nil
        }
    }
}

/// Readable vendor name, so "AMAZON PAY IN E" and "Amazon" count as one vendor.
enum Vendor {
    // Checked in order, so Instamart isn't folded into Swiggy.
    private static let brands: [(keyword: String, name: String)] = [
        ("INSTAMART", "Instamart"), ("SWIGGY INST", "Instamart"), ("SWIGGY", "Swiggy"), ("ZOMATO", "Zomato"), ("BLINKIT", "Blinkit"),
        ("ZEPTO", "Zepto"), ("BIGBASKET", "BigBasket"), ("PRIME VIDEO", "Prime Video"), ("AMAZON", "Amazon"),
        ("FLIPKART", "Flipkart"), ("MYNTRA", "Myntra"), ("UBER", "Uber"), ("RAPIDO", "Rapido"),
        ("AIRTEL", "Airtel"), ("NETFLIX", "Netflix"), ("SPOTIFY", "Spotify"), ("URBAN COMP", "Urban Company"),
    ]

    static func name(_ counterparty: String?) -> String {
        guard let cp = counterparty?.trimmingCharacters(in: .whitespaces), !cp.isEmpty else { return "Unknown vendor" }
        let text = flatten(cp)
        if let brand = brands.first(where: { text.contains(" " + $0.keyword) }) { return brand.name }
        return cp == cp.uppercased() ? cp.capitalized : cp
    }

    /// Pads and flattens punctuation so keywords only match at the start of a word ("OLA" not "COLA").
    static func flatten(_ s: String) -> String {
        " " + String(s.uppercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
    }
}

extension Txn {
    var vendor: String { Vendor.name(counterparty) }
    var spendCategory: Category { category ?? Category.guess(counterparty) }
}
