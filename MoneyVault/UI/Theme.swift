import SmsParser
import SwiftUI
import UIKit

/// "Ledger Paper": flat page, hairlines, one pine accent. Every colour has a light and dark value.
enum Theme {
    static let page = Color(light: 0xFFFFFF, dark: 0x0D0F0E)
    static let canvas = Color(light: 0xF4F4F2, dark: 0x0D0F0E)
    static let surface = Color(light: 0xFFFFFF, dark: 0x171A18)
    static let line = Color(light: 0xE0E2DF, dark: 0x2A2F2C)
    static let ink = Color(light: 0x111211, dark: 0xF2F4F2)
    static let muted = Color(light: 0x525552, dark: 0xA5ACA7)
    static let accent = Color(light: 0x0F5A43, dark: 0x5BC49B)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x0D0F0E)
    static let accentSoft = Color(light: 0xE4EFEA, dark: 0x1B2D26)
    static let red = Color(light: 0xB42318, dark: 0xFF7A70)
    static let redSoft = Color(light: 0xFBE9E7, dark: 0x371D1B)
    static let warning = Color(light: 0x8A5A00, dark: 0xE8B04B)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum Money {
    private static func formatter(_ currency: String, decimals: Bool = true) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = Locale(identifier: currency == "INR" ? "en_IN" : "en_US")
        f.numberStyle = .currency
        f.currencyCode = currency
        f.maximumFractionDigits = decimals ? 2 : 0
        f.minimumFractionDigits = decimals ? 2 : 0
        return f
    }

    static func format(_ d: Decimal, _ currency: String = "INR", decimals: Bool = true) -> String {
        formatter(currency, decimals: decimals).string(from: d as NSDecimalNumber) ?? "\(d)"
    }

    /// Compact for chart labels: ₹950, ₹7.5k, ₹20k, ₹1.5L
    static func short(_ d: Decimal) -> String {
        let v = NSDecimalNumber(decimal: d).doubleValue
        let (value, unit) = v >= 100_000 ? (v / 100_000, "L") : v >= 1_000 ? (v / 1_000, "k") : (v, "")
        return "₹" + value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) + unit
    }

    static func parse(_ s: String) -> Decimal? {
        let cleaned = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₹", with: "")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Rounded-square bank / card icon in the account's tint.
struct SourceIcon: View {
    let source: Source
    var size: CGFloat = 52

    var body: some View {
        Image(systemName: source.isCard ? "creditcard.fill" : "building.columns.fill")
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(source.tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(source.tint.opacity(0.12)))
    }
}

/// Merchant avatar: category colour with the merchant's first letter.
struct MerchantIcon: View {
    let name: String
    let category: Category
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let letter = name.first(where: \.isLetter) {
                Text(String(letter).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            } else {
                Image(systemName: category.icon).font(.system(size: size * 0.38, weight: .semibold))
            }
        }
        .foregroundStyle(category.color)
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(category.color.opacity(0.12)))
    }
}

/// "↑ ₹320.00 this month" pill.
struct TrendPill: View {
    let amount: Decimal
    let suffix: String
    /// Whether an increase is good news (balances) or bad news (card spend).
    var upIsGood = true

    var body: some View {
        let up = amount >= 0
        let good = up == upIsGood
        HStack(spacing: 6) {
            Image(systemName: up ? "arrow.up" : "arrow.down").font(.caption.weight(.bold))
            Text("\(Text(Money.format(abs(amount), decimals: false)).fontWeight(.semibold)) \(suffix)")
        }
        .font(.subheadline)
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(good ? Theme.accent : Theme.red)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(good ? Theme.accentSoft : Theme.redSoft))
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.warning

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

extension View {
    func card(_ color: Color = Theme.surface, radius: CGFloat = 12) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color)
            .strokeBorder(Theme.line))
    }
}
