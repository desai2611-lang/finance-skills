import CryptoKit
import Foundation
import LocalAuthentication
import SmsParser
import SwiftUI
import VaultSyncKit

extension Notification.Name {
    static let vaultInboxChanged = Notification.Name("vaultInboxChanged")
}

@Observable @MainActor
final class AppModel {
    enum LockState: Equatable {
        case locked
        case unlocking
        case unlocked
        case failed(String)
    }

    enum SyncState: Equatable {
        case idle
        case syncing
        case done(String)
        case failed(String)
    }

    enum IngestResult {
        case added(Txn)
        case duplicate
        case unrecognised
        case rejectedSender
    }

    private(set) var lock: LockState = .locked
    private(set) var data = VaultData()
    private(set) var sync: SyncState = .idle
    private var key: PrivateKeyHandle?
    private var backgroundedAt: Date?
    private var observer: NSObjectProtocol?

    /// Locks if the app stays in the background longer than this.
    private let autoLockAfter: TimeInterval = 30

    init() {
        observer = NotificationCenter.default.addObserver(forName: .vaultInboxChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.drainInbox() }
        }
    }

    // MARK: Lock

    func unlock() async {
        guard lock != .unlocking else { return }
        lock = .unlocking
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            data = DemoData.make()
            reclassify()
            lock = .unlocked
            return
        }
        #endif
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) else {
            lock = .failed(policyError?.localizedDescription ?? "Face ID is not available")
            return
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock your money data")
            let key = try KeyStore.privateKey(context: context)
            data = try Storage.loadStore(with: key) ?? VaultData()
            self.key = key
            lock = .unlocked
            Storage.publishPublicKey()
            Storage.adoptPairingKey()
            retryUnparsed()
            reclassify()
            save()
            drainInbox()
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            lock = .locked
        } catch {
            lock = .failed(error.localizedDescription)
        }
    }

    func lockNow() {
        key = nil
        data = VaultData()
        lock = .locked
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundedAt = Date()
        case .active:
            if let at = backgroundedAt, Date().timeIntervalSince(at) > autoLockAfter { lockNow() }
            backgroundedAt = nil
            if lock == .unlocked { drainInbox() }
        default:
            break
        }
    }

    /// Wipes keys and data. Only path out if Face ID was re-enrolled (old key is gone forever).
    func eraseVault() {
        Storage.eraseEverything()
        lockNow()
    }

    // MARK: Persistence

    private func save() {
        guard lock == .unlocked, key != nil else { return }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-demo") { return }
        #endif
        do { try Storage.saveStore(data) } catch { print("Vault save failed: \(error)") }
    }

    func drainInbox() {
        guard lock == .unlocked, let key else { return }
        let entries = (Storage.takeMacImport() + Storage.drainInbox(with: key)).sorted { $0.receivedAt < $1.receivedAt }
        guard !entries.isEmpty else { return }
        for e in entries {
            _ = ingest(body: e.body, sender: e.sender, receivedAt: e.receivedAt, saveAfter: false)
        }
        reclassify()
        save()
    }

    // MARK: Mac sync

    /// Fetches bank SMS newer than the last sync from the Mac helper on this Wi-Fi.
    func syncFromMac() async {
        guard lock == .unlocked, sync != .syncing else { return }
        sync = .syncing
        Storage.adoptPairingKey()
        guard let syncKey = KeyStore.syncKey() else {
            sync = .failed(SyncError.notPaired.errorDescription ?? "")
            return
        }
        // No cursor (fresh install or full re-sync) pulls the Mac's whole history. Dedupe keys
        // skip SMS already ingested, and applyToAccount ignores balances older than the current one.
        let request = SyncWire.Request(afterRowID: data.syncCursor, since: nil)
        do {
            let reply = try await SyncClient.fetch(request: request, key: syncKey)
            if let error = reply.error { throw SyncError.mac(error) }
            guard lock == .unlocked, let key else {
                sync = .idle
                return
            }
            sync = .done(try apply(reply, key: key))
        } catch {
            sync = .failed(error.localizedDescription)
        }
    }

    /// Forgets the sync cursor and fetches every bank SMS on the Mac again. Duplicates are skipped.
    func resyncFullHistory() async {
        guard lock == .unlocked, sync != .syncing else { return }
        let previous = data.syncCursor
        data.syncCursor = nil
        await syncFromMac()
        if case .failed = sync, data.syncCursor == nil { data.syncCursor = previous }
        save()
    }

    /// Opens every SMS before ingesting any, so a bad reply changes nothing and can be fetched again.
    private func apply(_ reply: SyncWire.Response, key: PrivateKeyHandle) throws -> String {
        let entries = try reply.entries
            .map { try JSONDecoder().decode(SyncWire.Entry.self, from: VaultCrypto.open($0, with: key)) }
            .sorted { $0.receivedAt < $1.receivedAt }
        var added = 0, unrecognised = reply.unreadable
        for e in entries {
            switch ingest(body: e.body, sender: e.sender, receivedAt: e.receivedAt, saveAfter: false) {
            case .added: added += 1
            case .unrecognised: unrecognised += 1
            case .duplicate, .rejectedSender: break
            }
        }
        if let latest = reply.latestRowID { data.syncCursor = max(data.syncCursor ?? 0, latest) }
        data.lastSyncAt = Date()
        reclassify()
        save()
        var summary = added == 0 ? "No new transactions" : "\(added) new transaction\(added == 1 ? "" : "s")"
        if unrecognised > 0 { summary += ", \(unrecognised) not recognised" }
        return summary
    }

    // MARK: Ingest

    /// `sender == nil` means the user pasted the SMS themselves, so the allowlist is skipped.
    @discardableResult
    func ingest(body: String, sender: String?, receivedAt: Date = Date(), saveAfter: Bool = true) -> IngestResult {
        if let sender, !SenderAllowlist.allows(sender) { return .rejectedSender }
        guard let p = SmsParser.parse(body) else {
            if data.unparsed.count >= 50 { data.unparsed.removeFirst() }
            data.unparsed.append(UnparsedSms(body: body, sender: sender ?? "pasted", receivedAt: receivedAt))
            if saveAfter { save() }
            return .unrecognised
        }
        let dedupe = p.reference.map { "\(p.source.rawValue)|\($0)|\(p.direction.rawValue)" } ?? Self.hash(body)
        guard !data.seenKeys.contains(dedupe) else { return .duplicate }
        data.seenKeys.insert(dedupe)

        let txn = Txn(source: p.source, direction: p.direction, amount: p.amount, currency: p.currency,
                      date: p.date ?? receivedAt, counterparty: p.counterparty, reference: p.reference,
                      kind: p.direction == .debit ? .spend : .income, manual: false)
        insert(txn)
        // A pasted SMS may be weeks old, so its own date decides whether it can touch the balance.
        let asOf = sender == nil ? (p.date ?? receivedAt) : receivedAt
        applyToAccount(txn, balanceAfter: p.balanceAfter, limitAfter: p.limitAfter, asOf: asOf)
        if saveAfter {
            reclassify()
            save()
        }
        return .added(txn)
    }

    private static func hash(_ body: String) -> String {
        let normalized = body.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads saved unrecognised SMS again, since an app update may have added their format.
    private func retryUnparsed() {
        let saved = data.unparsed
        data.unparsed = []
        for sms in saved {
            _ = ingest(body: sms.body, sender: sms.sender == "pasted" ? nil : sms.sender, receivedAt: sms.receivedAt, saveAfter: false)
        }
    }

    /// Sorts every transaction into spend, transfer, bill and so on, looking at all of them together
    /// so transfers and card bills don't count as spends. Types picked by the user stay.
    private func reclassify() {
        let entries = data.txns.map(\.ledgerEntry)
        if data.ledgerVersion == nil {
            // Older versions didn't record who chose the type. These can only have come from the user.
            for (i, e) in entries.enumerated() where [.transfer, .billPayment, .refund].contains(data.txns[i].kind)
                && Ledger.base(e, selfNames: data.selfNames) == .spend {
                data.txns[i].kindSetByUser = true
            }
            data.ledgerVersion = 1
        }
        let kinds = Ledger.classify(entries, selfNames: data.selfNames)
        for i in data.txns.indices where !data.txns[i].manual && data.txns[i].kindSetByUser != true {
            if let kind = kinds[data.txns[i].id].flatMap({ Kind(rawValue: $0.rawValue) }) { data.txns[i].kind = kind }
        }
    }

    private func insert(_ txn: Txn) {
        let i = data.txns.firstIndex { $0.date < txn.date } ?? data.txns.endIndex
        data.txns.insert(txn, at: i)
    }

    /// Updates balance / available limit, only for events at or after the last known value, so a
    /// backfilled SMS can't double count or overwrite a newer figure. Equal times count because
    /// date-only SMS share midnight; dedupe stops the same SMS applying twice.
    private func applyToAccount(_ t: Txn, balanceAfter: Decimal?, limitAfter: Decimal?, asOf: Date) {
        var st = data.accounts[t.source] ?? AccountState()
        let signed = t.direction == .debit ? -t.amount : t.amount
        if t.source.isCard {
            guard asOf >= (st.limitAsOf ?? .distantPast) else { return }
            if let limitAfter {
                st.availableLimit = limitAfter
                st.limitAsOf = asOf
            } else if t.currency == "INR", let avl = st.availableLimit {
                st.availableLimit = avl + signed
                st.limitAsOf = asOf
            }
        } else {
            guard asOf >= (st.balanceAsOf ?? .distantPast) else { return }
            if let balanceAfter {
                st.balance = balanceAfter
                st.balanceAsOf = asOf
                st.balanceFromSms = true
            } else if let bal = st.balance {
                st.balance = bal + signed
                st.balanceAsOf = asOf
                st.balanceFromSms = true
            }
        }
        data.accounts[t.source] = st
    }

    // MARK: Edits

    func addManual(source: Source, direction: Direction, amount: Decimal, date: Date, counterparty: String, kind: Kind,
                   category: Category? = nil) {
        var t = Txn(source: source, direction: direction, amount: amount, currency: "INR", date: date,
                    counterparty: counterparty.isEmpty ? nil : counterparty, reference: nil, kind: kind, manual: true)
        t.category = category
        insert(t)
        applyToAccount(t, balanceAfter: nil, limitAfter: nil, asOf: date)
        save()
    }

    func setKind(_ kind: Kind, for id: Txn.ID) {
        guard let i = data.txns.firstIndex(where: { $0.id == id }) else { return }
        data.txns[i].kind = kind
        data.txns[i].kindSetByUser = true
        save()
    }

    func delete(_ id: Txn.ID) {
        data.txns.removeAll { $0.id == id }
        reclassify()
        save()
    }

    func setBalance(_ amount: Decimal, for source: Source) {
        var st = data.accounts[source] ?? AccountState()
        st.balance = amount
        st.balanceAsOf = Date()
        st.balanceFromSms = false
        data.accounts[source] = st
        save()
    }

    func setCard(_ source: Source, creditLimit: Decimal?, availableLimit: Decimal?, statementDay: Int?) {
        var st = data.accounts[source] ?? AccountState()
        st.creditLimit = creditLimit
        if availableLimit != st.availableLimit {
            st.availableLimit = availableLimit
            st.limitAsOf = Date()
        }
        st.statementDay = statementDay
        data.accounts[source] = st
        save()
    }

    func setProfile(name: String, selfNames: String) {
        data.displayName = name.trimmingCharacters(in: .whitespaces)
        data.selfNames = selfNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        reclassify()
        save()
    }

    /// Categories the user typed that are still on a transaction, A to Z.
    var customCategories: [Category] {
        Set(data.txns.compactMap(\.category)).filter { if case .custom = $0 { true } else { false } }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    func setCategory(_ category: Category, for id: Txn.ID) {
        guard let i = data.txns.firstIndex(where: { $0.id == id }) else { return }
        data.txns[i].category = category
        save()
    }

    func setIncluded(_ included: Bool, for source: Source) {
        var map = data.inTotal ?? [:]
        map[source] = included
        data.inTotal = map
        save()
    }

    func toggleHideTotal() {
        data.hideTotal = !hideTotal
        save()
    }

    func clearUnparsed() {
        data.unparsed.removeAll()
        save()
    }

    // MARK: Derived

    func state(_ source: Source) -> AccountState { data.accounts[source] ?? AccountState() }

    nonisolated static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    var calendar: Calendar { Self.calendar }

    nonisolated static func ist(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = calendar.timeZone
        return style
    }

    func cycleStart(_ card: Source) -> Date {
        let today = calendar.startOfDay(for: Date())
        guard let sd = state(card).statementDay else {
            return calendar.date(from: calendar.dateComponents([.year, .month], from: today))!
        }
        var comps = calendar.dateComponents([.year, .month], from: today)
        comps.day = min(sd, 28) + 1
        let thisMonth = calendar.date(from: comps)!
        return thisMonth <= today ? thisMonth : calendar.date(byAdding: .month, value: -1, to: thisMonth)!
    }

    func cycleSpend(_ card: Source) -> Decimal {
        let start = cycleStart(card)
        return data.txns.lazy
            .filter { $0.source == card && $0.kind == .spend && $0.currency == "INR" && $0.date >= start }
            .reduce(0) { $0 + $1.amount }
    }

    var hideTotal: Bool { data.hideTotal ?? false }

    func includedInTotal(_ source: Source) -> Bool { data.inTotal?[source] ?? !source.isCard }

    func outstanding(_ card: Source) -> Decimal? {
        let st = state(card)
        guard let limit = st.creditLimit, let avl = st.availableLimit else { return nil }
        return limit - avl
    }

    /// Included bank balances minus what's owed on included cards.
    var totalBalance: Decimal {
        Source.allCases.filter(includedInTotal).reduce(0) { sum, s in
            s.isCard ? sum - (outstanding(s) ?? 0) : sum + (state(s).balance ?? 0)
        }
    }

    var monthStart: Date { calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))! }

    /// Money in minus money out on a bank account since the 1st.
    func monthNet(_ bank: Source) -> Decimal {
        let start = monthStart
        return data.txns.lazy
            .filter { $0.source == bank && $0.currency == "INR" && $0.date >= start }
            .reduce(0) { $0 + ($1.direction == .credit ? $1.amount : -$1.amount) }
    }

    func recent(_ source: Source, limit: Int = 2) -> [Txn] {
        Array(data.txns.lazy.filter { $0.source == source }.prefix(limit))
    }

    func previousCycleSpend(_ card: Source) -> Decimal {
        let end = cycleStart(card)
        let start = calendar.date(byAdding: .month, value: -1, to: end)!
        return data.txns.lazy
            .filter { $0.source == card && $0.kind == .spend && $0.currency == "INR" && $0.date >= start && $0.date < end }
            .reduce(0) { $0 + $1.amount }
    }

    // MARK: Spend periods

    enum SpendPeriod {
        case week, month
        var component: Calendar.Component { self == .week ? .weekOfYear : .month }
    }

    /// Weeks start on Monday. `offset` 0 is the current week or month, -1 the one before.
    func interval(_ period: SpendPeriod, offset: Int) -> DateInterval {
        var cal = calendar
        cal.firstWeekday = 2
        let current = cal.dateInterval(of: period.component, for: Date())!
        let start = cal.date(byAdding: period.component, value: offset, to: current.start)!
        return cal.dateInterval(of: period.component, for: start)!
    }

    /// What a spend row stands for: a whole category, or one vendor whose category is unknown.
    enum SpendScope: Hashable {
        case category(Category)
        case vendor(String)

        var title: String {
            switch self {
            case .category(let c): c.label
            case .vendor(let name): name
            }
        }

        var category: Category {
            if case .category(let c) = self { c } else { .others }
        }

        func contains(_ t: Txn) -> Bool {
            switch self {
            case .category(let c): t.spendCategory == c
            case .vendor(let name): t.spendCategory == .others && t.vendor.uppercased() == name.uppercased()
            }
        }
    }

    struct SpendGroup: Identifiable {
        let scope: SpendScope
        let amount: Decimal
        /// Vendors in this group, biggest spend first.
        let vendors: [String]
        var id: SpendScope { scope }
    }

    func spendTxns(in range: DateInterval, scope: SpendScope? = nil) -> [Txn] {
        data.txns.filter {
            $0.kind == .spend && $0.currency == "INR" && $0.date >= range.start && $0.date < range.end
                && (scope?.contains($0) ?? true)
        }
    }

    func totalSpend(in range: DateInterval) -> Decimal {
        spendTxns(in: range).reduce(0) { $0 + $1.amount }
    }

    /// Spend per category, largest first. With `splitOther`, uncategorised spends follow as one group per vendor.
    func spendGroups(in range: DateInterval, splitOther: Bool) -> [SpendGroup] {
        let byCategory = Dictionary(grouping: spendTxns(in: range), by: \.spendCategory)
        var groups = byCategory
            .filter { !(splitOther && $0.key == .others) }
            .map { SpendGroup(scope: .category($0.key), amount: Self.sum($0.value), vendors: Self.vendorTotals($0.value).map(\.name)) }
            .sorted { $0.amount > $1.amount }
        if splitOther {
            groups += Self.vendorTotals(byCategory[.others] ?? [])
                .map { SpendGroup(scope: .vendor($0.name), amount: $0.amount, vendors: [$0.name]) }
        }
        return groups
    }

    /// Bank and card debits of one non-spend type, e.g. transfers left out of a month's total.
    func debits(of kind: Kind, in range: DateInterval) -> [Txn] {
        data.txns.filter {
            $0.kind == kind && $0.direction == .debit && $0.currency == "INR" && $0.date >= range.start && $0.date < range.end
        }
    }

    /// Every card bill payment, newest first, with the bank and card SMS joined.
    /// Joined before filtering by month, so a pair either side of month end still counts once.
    private var allCardPayments: [CardPayment] {
        Ledger.cardPayments(data.txns.filter { $0.kind == .billPayment }.map(\.ledgerEntry))
    }

    /// Card bill payments made during `range`.
    func cardPayments(paidIn range: DateInterval) -> [CardPayment] {
        allCardPayments.filter { $0.date >= range.start && $0.date < range.end }
    }

    /// Card bill payments for bills of the month starting at `month`, whenever they were paid.
    func cardPayments(billedIn month: Date) -> [CardPayment] {
        let chosen = Dictionary(uniqueKeysWithValues: data.txns.compactMap { t in t.billMonth.map { (t.id, $0) } })
        return allCardPayments.filter { p in
            (p.entryIDs.lazy.compactMap { chosen[$0] }.first ?? monthStart(p.date, offset: -1)) == month
        }
    }

    /// The bill month in use for a transaction, including one chosen on the other SMS of the same payment.
    func billMonth(for t: Txn) -> Date {
        let ids = allCardPayments.first { $0.entryIDs.contains(t.id) }?.entryIDs ?? [t.id]
        return data.txns.first { ids.contains($0.id) && $0.billMonth != nil }?.billMonth ?? monthStart(t.date, offset: -1)
    }

    func setBillMonth(_ month: Date, for id: Txn.ID) {
        let ids = allCardPayments.first { $0.entryIDs.contains(id) }?.entryIDs ?? [id]
        for i in data.txns.indices where ids.contains(data.txns[i].id) { data.txns[i].billMonth = month }
        save()
    }

    func monthStart(_ date: Date, offset: Int) -> Date {
        calendar.date(byAdding: .month, value: offset, to: calendar.dateInterval(of: .month, for: date)!.start)!
    }

    func txn(_ id: Txn.ID) -> Txn? { data.txns.first { $0.id == id } }

    /// Running total of spends on all cards, one point per day from the start of `range` to today.
    func cardTrend(in range: DateInterval) -> [CardPoint] {
        let byDay = Dictionary(grouping: spendTxns(in: range).filter(\.source.isCard)) { calendar.startOfDay(for: $0.date) }
        var points: [CardPoint] = []
        var total: Decimal = 0
        var day = range.start
        while day < range.end, day <= Date() {
            total += Self.sum(byDay[day] ?? [])
            points.append(CardPoint(date: day, total: total))
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return points
    }

    /// Spends in other currencies, which can't be added to a rupee total.
    func foreignSpend(in range: DateInterval, cardsOnly: Bool = false) -> [(currency: String, amount: Decimal)] {
        let txns = data.txns.filter {
            (!cardsOnly || $0.source.isCard) && $0.kind == .spend && $0.currency != "INR" && $0.date >= range.start && $0.date < range.end
        }
        return Dictionary(grouping: txns, by: \.currency).map { ($0.key, Self.sum($0.value)) }.sorted { $0.0 < $1.0 }
    }

    private static func sum(_ txns: [Txn]) -> Decimal { txns.reduce(0) { $0 + $1.amount } }

    private static func vendorTotals(_ txns: [Txn]) -> [(name: String, amount: Decimal)] {
        Dictionary(grouping: txns) { $0.vendor.uppercased() }.values
            .map { (name: $0[0].vendor, amount: sum($0)) }
            .sorted { ($1.amount, $0.name) < ($0.amount, $1.name) }
    }
}

extension Txn {
    var ledgerEntry: LedgerEntry {
        LedgerEntry(id: id, source: source, direction: direction, amount: amount, currency: currency, date: date,
                    counterparty: counterparty, reference: reference)
    }
}
