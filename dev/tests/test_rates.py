""""Per hour": hidden for the first 15 minutes, and AFK time left out.

    python dev/tests/test_rates.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_migration_profiles as T  # noqa: E402


def page(lua, g, tab):
    lua.execute('if not (NumberGoUpFrame and NumberGoUpFrame:IsShown()) then SlashCmdList.NUMBERGOUP("") end')
    if "Got it" in g.Dump(g.NumberGoUpFrame):
        g.Click("Got it")
    g.Click(tab)
    return g.Dump(g.NumberGoUpFrame)


def main():
    lua, ns = T.client(None, None, "Balys", 1796200000, "OLD_LOADED = false")
    g = lua.globals()
    # 10 minutes in: too early for per hour
    lua.execute("for i = 1, 10 do GainXP(1000); Wait(60) end")
    d = page(lua, g, "This run")
    assert "per hour after 15 min" in d, d[:600]
    assert "~" not in d.split("XP to")[1][:40], "no time-to-level guess yet"
    d = page(lua, g, "Economy")
    assert "per hour after 15 min" in d, d[:600]
    print("ok - no per hour in the first 15 minutes")

    # 10 more minutes playing, then 30 minutes AFK (with a /reload in the middle)
    lua.execute("""
      for i = 1, 10 do GainXP(1000); Wait(60) end
      STATE.afk = true; Fire("PLAYER_FLAGS_CHANGED", "player")
      Wait(900)
      Fire("PLAYER_ENTERING_WORLD", false, true)
      Wait(900)
      STATE.afk = false; Fire("PLAYER_FLAGS_CHANGED", "player")
      Wait(5)
    """)
    runs = ns.GetRuns()
    r = runs[ns.LiveIndex(runs)]
    active = r.playSeconds - r.afkSeconds
    assert 1790 <= r.afkSeconds <= 1810, r.afkSeconds
    assert 1300 <= active <= 1340, active  # 20 min playing + 2 min logging in
    d = page(lua, g, "This run")
    xph = 20000 / (active / 3600)
    want = f"{round(xph):,}".replace(",", ",")
    assert "AFK)" in d and "per hour" in d and "after 15 min" not in d, d[:600]
    print(f"ok - AFK left out: {int(r.playSeconds/60)}m played, {int(r.afkSeconds/60)}m AFK, ~{int(xph)} XP/h")

    # still AFK when the run is read: counts up to now
    lua.execute('STATE.afk = true; Fire("PLAYER_FLAGS_CHANGED", "player"); Wait(600)')
    runs = ns.GetRuns()
    r = runs[ns.LiveIndex(runs)]
    assert 2390 <= r.afkSeconds <= 2410, r.afkSeconds
    assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError
    print("ok - AFK right now counts too")


if __name__ == "__main__":
    main()
