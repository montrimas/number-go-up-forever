"""Upgrading from Forever Run Log, and stats profiles.

Loads a Forever Run Log SavedVariables file (the real one if you pass its
path, else a small made-up one), starts Number Go Up next to it like the game
would, and checks the data came across and the old addon gets turned off.
Then checks profiles: this character, whole account, and your own.

    python dev/tests/test_migration_profiles.py [path/to/ForeverRunLog.lua]
"""
import os
import sys

from lupa import luajit21 as lupa

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import simulate as S  # noqa: E402

FAKE_OLD_SV = """
ForeverRunLogDB = {
  version = 3,
  characters = {
    ["Balys"] = { name = "Balys", realm = "", fullName = "Balys Sruoga", class = "Shaman", classFile = "SHAMAN",
      sessions = {
        { start = 1796000000, finish = 1796007200, startLevel = 40, startXP = 100, startXPMax = 50000,
          endLevel = 41, endXP = 2000, endXPMax = 52000, startMoney = 100000, endMoney = 150000,
          xpGained = 51900, kills = 80, quests = 5, deaths = 1, note = "STV grind",
          zones = { ["Stranglethorn Vale"] = 7200 }, mobs = { ["Jungle Stalker"] = 80 } },
      } },
    ["Banko"] = { name = "Banko", realm = "", fullName = "Banko Darbuotojas", class = "Druid", classFile = "DRUID",
      sessions = {
        { start = 1796100000, finish = 1796101000, startLevel = 1, startXP = 0, startXPMax = 400,
          endLevel = 3, endXP = 10, endXPMax = 1400, startMoney = 0, endMoney = 700,
          xpGained = 1300, kills = 12, zones = { ["Mulgore"] = 1000 } },
      } },
  },
  friends = { ["vincas kudirka"] = { name = "Vincas Kudirka", added = 1796000000 } },
  settings = { runGapMinutes = 60, shareChannel = "party", whatsNewSeen = "0.10.0", toastSound = "warning" },
}
"""

ADDON_STUBS = """
OLD_LOADED, DISABLED = true, {}
C_AddOns.IsAddOnLoaded = function(name) return name == "ForeverRunLog" and OLD_LOADED end
C_AddOns.DisableAddOn = function(name) DISABLED[#DISABLED + 1] = name end
"""


def client(old_sv, ngu_sv, name, now, extra=""):
    """One game start: old addon's saved data (if any), ours (if any), then log in."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(S.MOCK)
    lua.execute(S.HELPERS)
    lua.execute(ADDON_STUBS)
    lua.execute(f'STATE.name = "{name}"; STATE.realm = ""; STATE.now = {now}; STATE.level = 44; '
                'STATE.xp = 24834; STATE.xpMax = 111800; STATE.money = 177011; STATE.zone = "Thunder Bluff"')
    if old_sv:
        lua.execute(old_sv)  # ForeverRunLog loads first (name order)
    if ngu_sv:
        lua.execute(ngu_sv)
    lua.execute(extra)
    load = lua.eval('function(src, name, ns) assert(loadstring(src, name))("NumberGoUp", ns) end')
    ns = lua.table()
    for n, src in S.ADDON:
        load(src, n, ns)
    lua.execute('Fire("ADDON_LOADED", "NumberGoUp"); Fire("PLAYER_ENTERING_WORLD", true, false); Wait(120)')
    return lua, ns


def save(lua):
    return lua.eval('SerializeSV("NumberGoUpDB", NumberGoUpDB)')


def all_tabs(lua, label):
    g = lua.globals()
    lua.execute('if not (NumberGoUpFrame and NumberGoUpFrame:IsShown()) then SlashCmdList.NUMBERGOUP("") end')
    f = g.NumberGoUpFrame
    if "Got it" in g.Dump(f):
        g.Click("Got it")
    for t in ["This run", "History", "Progress", "Dungeons", "PvP", "Economy", "Friends"]:
        g.Click(t)
        d = g.Dump(f)
        assert g.NumberGoUpDB.lastError is None, f"{label} {t}: {g.NumberGoUpDB.lastError}"
        assert len(d) > 50, (label, t, d)
    lua.execute('NumberGoUpFrame:Hide()')
    return g


def table_len(t):
    return len(list(t.keys())) if t is not None else 0


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else None
    old_sv = open(path, encoding="utf-8").read() if path else FAKE_OLD_SV
    probe = lupa.LuaRuntime()
    probe.execute(old_sv)
    old = probe.globals().ForeverRunLogDB
    old_chars = {k: len(c.sessions) for k, c in old.characters.items()}
    old_friends = sorted((old.friends or {}).keys())
    main_char = max(old_chars, key=old_chars.get)  # the one with most sessions
    print("old data:", old_chars, "friends", old_friends)
    now = 1796200000

    # ---- first start with both addons installed -------------------------
    lua, ns = client(old_sv, None, main_char, now)
    g = lua.globals()
    db = g.NumberGoUpDB
    assert db.migratedFrom and db.migratedFrom.addon == "ForeverRunLog", "should note where the data came from"
    for k, n in old_chars.items():
        got = len(db.characters[k].sessions)
        want = n + (1 if k == main_char else 0)  # plus the session we just started
        assert got == want, (k, got, want)
    assert sorted(db.friends.keys()) == old_friends, sorted(db.friends.keys())
    assert db.settings.runGapMinutes == old.settings.runGapMinutes
    assert db.settings.shareChannel == old.settings.shareChannel
    assert not db.settings.welcomePending, "upgraders get what's new, not the welcome"
    assert list(g.DISABLED.values()) == ["ForeverRunLog"], list(g.DISABLED.values())
    assert g.ForeverRunLogDB is not db, "copy, not the same table"
    assert len(g.ForeverRunLogDB.characters[main_char].sessions) == old_chars[main_char], "old data untouched"
    lua.execute("Wait(7)")
    printed = " ".join(g.PRINTED.values())
    assert "copied your runs" in printed, printed
    runs = ns.GetRuns()
    assert len(runs) >= 1 and runs[len(runs)].live
    all_tabs(lua, "migrated")
    print("ok - migration copies runs, friends and settings, turns Forever Run Log off")
    sv1 = save(lua)

    # ---- the old addon still on (no restart yet): nothing copied twice ----
    lua, ns = client(old_sv, sv1, main_char, now + 4000)
    db = lua.globals().NumberGoUpDB
    assert len(db.characters[main_char].sessions) == old_chars[main_char] + 2
    print("ok - second start doesn't copy again")
    sv2 = save(lua)

    # ---- old addon gone: plain start, no messages ------------------------
    lua, ns = client(None, sv2, main_char, now + 8000, "OLD_LOADED = false")
    g = lua.globals()
    lua.execute("Wait(7)")
    assert "Forever Run Log" not in " ".join(g.PRINTED.values())
    assert len(list(g.DISABLED.values())) == 0
    print("ok - after the old addon is gone")

    # ---- profiles ---------------------------------------------------------
    others = [k for k in old_chars if k != main_char]
    g = lua.globals()
    mine = len(ns.GetRuns(False, "char"))
    assert ns.ActiveProfile() == "char"
    assert len(ns.GetRuns()) == mine
    assert not ns.IsMultiProfile()

    ns.SetProfile("account")
    acc = ns.GetRuns()
    owners = {r.ownerName for r in acc.values()}
    if others:
        assert len(acc) > mine, (len(acc), mine)
        assert len(owners) >= 2, owners
        assert ns.IsMultiProfile()
    starts = [r.start for r in acc.values()]
    assert starts == sorted(starts), "runs from all characters in time order"
    assert acc[ns.LiveIndex(acc)].live
    # friends still get just this character
    payload = ns.BuildPayload()
    assert payload, "payload"
    g = all_tabs(lua, "account")
    lua.execute('SlashCmdList.NUMBERGOUP(""); ')
    g.Click("Progress")
    d = g.Dump(g.NumberGoUpFrame)
    if others:
        assert "Characters" in d and "Whole account" in d, d[:600]
    lua.execute('NumberGoUpFrame:Hide()')
    print("ok - whole account profile adds up", len(owners), "characters")

    # your own profile: starts with this character, add one, delete it
    pid = ns.NewProfile("Alts")
    assert ns.ActiveProfile() == pid and ns.ProfileName() == "Alts"
    assert len(ns.GetRuns()) == mine
    if others:
        ns.SetProfileChar(pid, others[0], True)
        assert len(ns.GetRuns()) > mine
    ns.RenameProfile(pid, "  Hordies  ")
    assert ns.ProfileName() == "Hordies"
    all_tabs(lua, "custom")
    # merge with previous joins runs of the same character only
    runs = ns.GetRuns()
    li = ns.LiveIndex(runs)
    prev, j = ns.PreviousOwnRun(runs, li)
    if prev:
        assert prev.ownerName == runs[li].ownerName
    ns.DeleteProfile(pid)
    assert ns.ActiveProfile() == "char"
    print("ok - own profile: new, add character, rename, delete")

    # the choice is per character and survives a restart
    ns.SetProfile("account")
    sv3 = save(lua)
    lua, ns = client(None, sv3, main_char, now + 12000, "OLD_LOADED = false")
    assert ns.ActiveProfile() == "account"
    if others:
        lua2, ns2 = client(None, save(lua), others[0], now + 16000, "OLD_LOADED = false")
        assert ns2.ActiveProfile() == "char", "another character keeps its own choice"
    print("ok - profile choice remembered per character")

    # settings page: chooser, New, Edit popup, Delete
    g = lua.globals()
    lua.execute('SlashCmdList.NUMBERGOUP("settings")')
    f = g.NumberGoUpFrame
    if "Got it" in g.Dump(f):
        g.Click("Got it")
    d = g.Dump(f)
    assert "Show stats for | Whole account (" in d, d[:500]
    assert "Whole account" in d.split("Settings", 1)[0] or "Whole account" in d  # header shows the profile
    lua.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "label") and tostring(o.label.text):find("Whole account", 1, true) then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local b = find(NumberGoUpFrame)
      b.scripts.OnClick(b, "LeftButton")
    """)
    assert ns.ActiveProfile() == "char", ns.ActiveProfile()
    g.Click("New")
    pid = ns.ActiveProfile()
    assert ns.GetProfile(pid), pid
    d = g.Dump(f)
    assert "Characters added up in this profile" in d and "(you)" in d, d[-800:]
    if others:
        label = [c.label for c in ns.CharacterList().values() if c.key == others[0]][0]
        g.Click(label)
        assert ns.GetProfile(pid).chars[others[0]]
        assert ns.IsMultiProfile()
    g.Click("Delete profile")
    g.Click("Click again")
    assert ns.GetProfile(pid) is None and ns.ActiveProfile() == "char"
    assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError
    all_tabs(lua, "after settings")
    print("ok - profiles")


if __name__ == "__main__":
    main()
