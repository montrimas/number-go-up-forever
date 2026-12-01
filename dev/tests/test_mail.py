"""Auction sales from the mailbox, however the mail gets collected.

    python dev/tests/test_mail.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_migration_profiles as T  # noqa: E402

MAILS = """{
  { sender = "Auction House", subject = "Auction successful: Thick Leather", money = 42000, invoice = "seller", item = "Thick Leather" },
  { sender = "Vincas Kudirka", subject = "for you", money = 5000 },
  { sender = "Auction House", subject = "Auction successful: Thick Leather", money = 42000, invoice = "seller", item = "Thick Leather" },
  { sender = "Auction House", subject = "Auction successful: Mageweave Cloth", money = 15000, invoice = "seller", item = "Mageweave Cloth" },
  { sender = "Auction House", subject = "Auction successful: Iron Ore", money = 7300, invoice = "seller", item = "Iron Ore" },
}"""


def main():
    for mode in ["click", "openall", "silent"]:
        lua, ns = T.client(None, None, "Balys", 1796200000, "OLD_LOADED = false")
        lua.execute(f'CollectMail({MAILS}, "{mode}")')
        g = lua.globals()
        s = ns.GetSession()
        econ = dict(s.econ or {})
        sold = [a.item for a in (s.ahSold or {}).values()]
        assert econ.get("ahSales") == 42000 * 2 + 15000 + 7300, (mode, econ)
        assert econ.get("mailIn") == 5000, (mode, econ)
        assert sorted(sold) == ["Iron Ore", "Mageweave Cloth", "Thick Leather", "Thick Leather"], (mode, sold)
        assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError
        print(f"ok - mail ({mode}): 4 auction sales, 1 gift")


if __name__ == "__main__":
    main()
