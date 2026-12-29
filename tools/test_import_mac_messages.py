import sqlite3
import subprocess
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

import import_mac_messages as imp

ARCHIVE = """
import Foundation
let s = NSAttributedString(string: CommandLine.arguments[1])
FileHandle.standardOutput.write(NSArchiver.archivedData(withRootObject: s))
"""


def typedstream(text: str) -> bytes:
    """A real NSAttributedString archive, the format Messages stores."""
    with tempfile.TemporaryDirectory() as d:
        src = Path(d) / "a.swift"
        src.write_text(ARCHIVE)
        return subprocess.run(["swift", str(src), text], capture_output=True, check=True).stdout


def apple_ns(y, m, d):
    return int((datetime(y, m, d, tzinfo=timezone.utc).timestamp() - imp.APPLE_EPOCH) * 1e9)


class SenderTests(unittest.TestCase):
    def test_allowlist(self):
        self.assertTrue(imp.sender_allowed("VM-SBICRD-S"))
        self.assertFalse(imp.sender_allowed("+919800000000"))
        self.assertFalse(imp.sender_allowed("sbicrd@example.com"))
        self.assertFalse(imp.sender_allowed("AD-SWIGGY-S"))


class DecodeTests(unittest.TestCase):
    def test_real_archives(self):
        short = "Rs.10 debited ₹"
        long = "Rs.500 debited " + "x" * 300
        self.assertEqual(imp.decode_attributed_body(typedstream(short)), short)
        self.assertEqual(imp.decode_attributed_body(typedstream(long)), long)

    def test_garbage(self):
        self.assertIsNone(imp.decode_attributed_body(b"not an archive"))
        self.assertIsNone(imp.decode_attributed_body(b"NSString+\x50short"))


class ReadTests(unittest.TestCase):
    def test_filters_and_order(self):
        with tempfile.TemporaryDirectory() as d:
            db = Path(d) / "chat.db"
            con = sqlite3.connect(db)
            con.execute("CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT)")
            con.execute("CREATE TABLE message (handle_id INT, text TEXT, attributedBody BLOB, "
                        "date INT, is_from_me INT)")
            con.executemany("INSERT INTO handle VALUES (?,?)",
                            [(1, "VM-KOTAKB-S"), (2, "+919800000000")])
            blob = typedstream("INR 20 credited")
            con.executemany("INSERT INTO message VALUES (?,?,?,?,?)", [
                (1, "Rs 30 later", None, apple_ns(2026, 11, 2), 0),
                (1, None, blob, apple_ns(2026, 11, 1), 0),
                (1, "Rs 1 too old", None, apple_ns(2026, 1, 1), 0),
                (1, "OTP is 1234", None, apple_ns(2026, 11, 3), 0),
                (1, "Rs 2 sent by me", None, apple_ns(2026, 11, 3), 1),
                (1, None, b"junk", apple_ns(2026, 11, 3), 0),
                (2, "Rs 3 from a friend", None, apple_ns(2026, 11, 3), 0),
            ])
            con.commit()
            con.close()
            entries, counts, unreadable = imp.read_bank_sms(
                db, datetime(2026, 10, 24, tzinfo=timezone.utc))
        self.assertEqual([e["body"] for e in entries], ["INR 20 credited", "Rs 30 later"])
        self.assertEqual(entries[0]["receivedAt"], "2026-11-01T00:00:00Z")
        self.assertEqual(counts, {"VM-KOTAKB-S": 2})
        self.assertEqual(unreadable, 1)

    def test_missing_tables_raise_sqlite_error(self):
        with tempfile.TemporaryDirectory() as d:
            db = Path(d) / "empty.db"
            sqlite3.connect(db).close()
            with self.assertRaises(sqlite3.Error):
                imp.read_bank_sms(db, datetime(2026, 1, 1, tzinfo=timezone.utc))


if __name__ == "__main__":
    unittest.main()
