#!/usr/bin/env python3
"""Copy bank SMS from this Mac's Messages database into Vault on the iPhone.

Privacy: reads only allowlisted bank senders, sends them to the phone with devicectl and
contacts no other service. Output is limited to counts and bank sender IDs; message text is
never printed. Run it in your own terminal, not through an AI agent or a logging tool.
"""
import argparse
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

DB_PATH = Path.home() / "Library/Messages/chat.db"
BUNDLE_ID = "com.jd.moneyvault"
DESTINATION = "tmp/sms-import.json"  # tmp is excluded from device backups
XCODE = "/Applications/Xcode.app/Contents/Developer"
APPLE_EPOCH = 978307200
# Keep in step with SenderAllowlist in MoneyVault/Model/Models.swift.
SENDER_CORES = ("IDFCFB", "SCBANK", "ICICIT", "ICICIB", "KOTAKB", "SBICRD", "MYSBIC",
                "AXISBK", "YESBNK", "JTEDGE")
# Same filter as the Shortcuts automation. Drops OTP and other messages with no amount.
KEYWORDS = re.compile(r"Rs|INR|₹|USD")


def sender_allowed(sender: str) -> bool:
    s = sender.upper()
    if "@" in s or not s[:1].isalpha():
        return False
    return any(core in s for core in SENDER_CORES)


def decode_attributed_body(blob: bytes) -> str | None:
    """Pull the plain string out of an NSAttributedString typedstream."""
    marker = blob.find(b"NSString")
    if marker < 0:
        return None
    plus = blob.find(b"+", marker)
    if plus < 0 or plus + 1 >= len(blob):
        return None
    i = plus + 1
    size = blob[i]
    i += 1
    if size == 0x81:
        size = int.from_bytes(blob[i:i + 2], "little")
        i += 2
    elif size == 0x82:
        size = int.from_bytes(blob[i:i + 4], "little")
        i += 4
    raw = blob[i:i + size]
    if len(raw) != size:
        return None
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return None


def read_bank_sms(db_path: Path, since: datetime) -> tuple[list[dict], dict[str, int], int]:
    """Returns (entries oldest first, entries per sender, messages with no readable text)."""
    since_ns = int((since.timestamp() - APPLE_EPOCH) * 1_000_000_000)
    con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        senders = [(rowid, handle) for rowid, handle in con.execute("SELECT ROWID, id FROM handle")
                   if sender_allowed(handle)]
        by_rowid = dict(senders)
        rows = []
        if senders:
            marks = ",".join("?" * len(senders))
            rows = con.execute(
                f"SELECT handle_id, text, attributedBody, date FROM message "
                f"WHERE is_from_me = 0 AND date >= ? AND handle_id IN ({marks}) ORDER BY date",
                [since_ns, *by_rowid]).fetchall()
    finally:
        con.close()

    entries, counts, unreadable = [], {}, 0
    for handle_id, text, blob, date_ns in rows:
        body = text or (decode_attributed_body(blob) if blob else None)
        if not body:
            unreadable += 1
            continue
        if not KEYWORDS.search(body):
            continue
        sender = by_rowid[handle_id]
        when = datetime.fromtimestamp(date_ns / 1_000_000_000 + APPLE_EPOCH, timezone.utc)
        entries.append({"body": body, "sender": sender,
                        "receivedAt": when.strftime("%Y-%m-%dT%H:%M:%SZ")})
        counts[sender] = counts.get(sender, 0) + 1
    return entries, counts, unreadable


def devicectl(*args: str) -> None:
    env = {**os.environ, "DEVELOPER_DIR": XCODE}
    done = subprocess.run(["xcrun", "devicectl", *args], env=env, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(f"devicectl {args[1]} failed, is the iPhone unlocked and connected?")


def send_to_phone(entries: list[dict], phone_id: str) -> None:
    fd, path = tempfile.mkstemp(suffix=".json")  # readable only by this user
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(entries, f, ensure_ascii=False)
        devicectl("device", "copy", "to", "--device", phone_id, "--source", path,
                  "--destination", DESTINATION, "--domain-type", "appDataContainer",
                  "--domain-identifier", BUNDLE_ID)
    finally:
        os.unlink(path)
    devicectl("device", "process", "launch", "--device", phone_id, BUNDLE_ID)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--since", default="2026-01-01", help="first day to import, YYYY-MM-DD")
    parser.add_argument("--send", action="store_true", help="send to the iPhone; default only counts")
    parser.add_argument("--phone", help="iPhone ID from: xcrun devicectl list devices")
    args = parser.parse_args()
    if args.send and not args.phone:
        parser.error("--send needs --phone")
    since = datetime.strptime(args.since, "%Y-%m-%d").astimezone()

    try:
        entries, counts, unreadable = read_bank_sms(DB_PATH, since)
    except sqlite3.Error as e:
        print(f"Could not read Messages: {e}. Does this terminal have Full Disk Access?")
        return 1

    for sender, n in sorted(counts.items()):
        print(f"{sender}: {n}")
    print(f"Total: {len(entries)} bank SMS since {args.since}. No readable text: {unreadable}.")
    if not args.send:
        print("Counted only. Nothing sent. Add --send to import.")
        return 0
    if not entries:
        return 0
    try:
        send_to_phone(entries, args.phone)
    except (RuntimeError, OSError) as e:
        print(e)
        return 1
    print("Sent. Unlock Vault with Face ID to finish the import.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
