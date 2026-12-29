# Vault

An iPhone app that reads your bank SMS and keeps track of your money. Your data stays on your own devices: there is no server and no account.

## What it does

- **Home:** total balance, card spending this month, and this week's spending by category
- **Monthly:** spending by category for each month
- **Card bills:** credit card payments, grouped by bill month
- **Settings:** account balances, all transactions, manual entries and unrecognised SMS

Transfers between your own accounts, card bill payments, refunds and trading deposits are not counted as spending.

## Supported banks and cards (India)

- **Banks:** IDFC FIRST, Standard Chartered, ICICI, Kotak
- **Cards:** Amazon ICICI, SBI Cashback, Axis Flex, Kiwi (YES Bank), Jupiter Edge (CSB)

To add another, write a rule in `SmsParser/Sources/SmsParser/SmsParser.swift` and allow its sender ID in `SenderRules`.

## How SMS get in

iOS apps can't read your messages directly. Vault gets them from your Mac, which needs Messages syncing from your iPhone. A small Mac helper, `vault-sync`, reads messages from known bank senders and sends them, encrypted, to the app over your local Wi-Fi when you tap Sync.

The app stores its data encrypted, unlocks with Face ID and is left out of device backups.

## Setup

You need a Mac with Xcode and an iPhone on iOS 18 or later.

1. Open `MoneyVault.xcodeproj`, choose your own signing team, and change the bundle ID `com.jd.moneyvault` to your own. Change it in `SmsParser/Sources/vault-sync/main.swift` and `tools/import_mac_messages.py` too.
2. Run the app on your iPhone and unlock it once.
3. In Settings → Your name, enter your name as your bank prints it, so transfers to yourself are recognised.
4. Connect the iPhone by USB, find its ID, and install the helper:

   ```bash
   xcrun devicectl list devices
   ./tools/install_vault_sync.sh PHONE_ID
   ```

5. Give the installed helper Full Disk Access in System Settings. It is at `~/Library/Application Support/VaultSync/vault-sync`.
6. Tap Sync in the app.

To try the app with made-up data, run it in the simulator with the `-demo` launch argument.

## Tests

```bash
swift test --package-path SmsParser
python3 tools/test_import_mac_messages.py
```

All names, amounts and references in the tests and demo data are made up.

## License

MIT. See [LICENSE](LICENSE).
