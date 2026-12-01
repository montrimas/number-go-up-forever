"""Player kills when the honor chat line is missing, late or hidden, and kill
messages that count the kills you had before the addon.

    python dev/tests/test_pvp.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_migration_profiles as T  # noqa: E402

ENEMY = 'enemy = true, player = true, race = "Human", guild = "SW Gankers"'


def fresh(hk=148):
    lua, ns = T.client(None, None, "Balys", 1796200000, f"OLD_LOADED = false; STATE.hk = {hk}")
    return lua, ns, lua.globals()


def kills(ns):
    s = ns.GetSession()
    return [(f.name, f["class"]) for f in (s.fights or {}).values() if f.kind == "kill"]


def toast(g):
    return g.Dump(g.NumberGoUpToast) if g.NumberGoUpToast else ""


def main():
    # 1. counter goes up, no chat line; you were targeting them and they died
    lua, ns, g = fresh()
    lua.execute(f"""
      STATE.target = {{ name = "Sexy Explosion", class = "Mage", level = 46, {ENEMY} }}
      Fire("PLAYER_TARGET_CHANGED")
      STATE.target.dead = true
      Fire("UNIT_HEALTH", "target")
      STATE.hk = STATE.hk + 1
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Wait(3)
    """)
    assert kills(ns) == [("Sexy Explosion", "MAGE")], kills(ns)
    # an ordinary kill (149th, had kills before the addon so no "first Mage"): no message
    assert not (g.NumberGoUpToast and g.NumberGoUpToast.shown), toast(g)
    print("ok - kill without honor chat, named from target; ordinary kill gets no message")

    # 2. you switched target before they died; their nameplate showed them dying
    lua.execute(f"""
      Wait(60)
      STATE.target = nil
      STATE.units = {{ nameplate3 = {{ name = "Tank Guy", class = "Warrior", level = 45, {ENEMY} }} }}
      Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
      STATE.units.nameplate3.dead = true
      Fire("UNIT_HEALTH", "nameplate3")
      STATE.units = nil
      STATE.hk = STATE.hk + 1
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Wait(3)
    """)
    assert kills(ns)[-1] == ("Tank Guy", "WARRIOR"), kills(ns)
    print("ok - named from a nameplate")

    # 3. nobody seen at all: still counted and shown
    lua.execute("""
      Wait(200)
      STATE.hk = STATE.hk + 1
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Wait(3)
    """)
    assert kills(ns)[-1] == ("?", None), kills(ns)
    assert "someone" in toast(g), toast(g)
    s = ns.GetSession()
    assert s.hkKills == 3 and s.honorNamed == 3 and s.pvpKills == 3, (s.hkKills, s.honorNamed, s.pvpKills)
    print("ok - unknown victim still counted:", toast(g))
    # two more unknowns right after: the fight log shows one line for the three
    lua.execute("""
      Wait(5); STATE.hk = STATE.hk + 1; Fire("PLAYER_PVP_KILLS_CHANGED"); Wait(3)
      Wait(5); STATE.hk = STATE.hk + 1; Fire("PLAYER_PVP_KILLS_CHANGED"); Wait(3)
      SlashCmdList.NUMBERGOUP("")
    """)
    if "Got it" in g.Dump(g.NumberGoUpFrame):
        g.Click("Got it")
    g.Click("PvP")
    d = g.Dump(g.NumberGoUpFrame)
    assert "killed | 3 unknown players" in d or "killed 3 unknown players" in d, d[d.find("Fight log"):][:400]
    assert "Unnamed kills | 3" in d, d
    lua.execute('NumberGoUpFrame:Hide()')
    print("ok - unknown kills grouped in the fight log")

    # 4. counter first, chat line 3 s later: the guess gets the right name, no double count
    lua.execute(f"""
      Wait(60)
      STATE.target = {{ name = "Wrong Guess", class = "Rogue", level = 44, {ENEMY} }}
      Fire("PLAYER_TARGET_CHANGED")
      STATE.target = nil
      STATE.hk = STATE.hk + 1
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Wait(2)
      Fire("CHAT_MSG_COMBAT_HONOR_GAIN", "Real Victim dies, honorable kill Rank: Scout (Estimated Honor Points: 12)")
      Wait(3)
    """)
    s = ns.GetSession()
    assert kills(ns)[-1][0] == "Real Victim", kills(ns)
    assert s.pvpKills == 6 and s.honorNamed == 6, (s.pvpKills, s.honorNamed)
    assert dict(s.victims) .get("Wrong Guess") is None, dict(s.victims)
    print("ok - late chat line renames the guessed kill")

    # 5. chat line as normal: counted once, no extra from the counter
    lua.execute(f"""
      Wait(60)
      STATE.target = {{ name = "Chat Named", class = "Priest", level = 45, dead = true, {ENEMY} }}
      STATE.hk = STATE.hk + 1
      Fire("CHAT_MSG_COMBAT_HONOR_GAIN", "Chat Named dies, honorable kill Rank: Scout (Estimated Honor Points: 12)")
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Fire("PLAYER_REGEN_ENABLED")
      Wait(5)
      STATE.target = nil
    """)
    s = ns.GetSession()
    assert kills(ns)[-1] == ("Chat Named", "PRIEST") and s.pvpKills == 7, (kills(ns), s.pvpKills)
    print("ok - normal honor line counted once")

    # 6. hidden (secret) chat line: noted for debugging, kill still counted
    lua.execute(f"""
      Wait(60)
      STATE.target = {{ name = "Secret Guy", class = "Druid", level = 45, {ENEMY} }}
      Fire("PLAYER_TARGET_CHANGED")
      STATE.target.dead = true
      Fire("UNIT_HEALTH", "target")
      STATE.hk = STATE.hk + 1
      Fire("CHAT_MSG_COMBAT_HONOR_GAIN", {{ __secret = true }})
      Wait(3)
      Fire("CHAT_MSG_COMBAT_HONOR_GAIN", "Totally different text for Bob")
    """)
    assert kills(ns)[-1] == ("Secret Guy", "DRUID"), kills(ns)
    d = g.NumberGoUpDB.debug.honor
    assert d.secret == 1 and d.unmatched == 1 and d.lines[1] == "Totally different text for Bob", dict(d)
    assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError

    assert ns.LifetimeHK() == 156, ns.LifetimeHK()

    # 7. lifetime milestone: the 250th kill counts the kills from before the addon
    lua, ns, g = fresh(249)
    lua.execute(f"""
      STATE.target = {{ name = "Milestone Guy", class = "Hunter", level = 45, {ENEMY} }}
      Fire("PLAYER_TARGET_CHANGED")
      STATE.target.dead = true
      Fire("UNIT_HEALTH", "target")
      STATE.hk = 250
      Fire("PLAYER_PVP_KILLS_CHANGED")
      Wait(3)
    """)
    assert "250th player kill! | Milestone Guy" in toast(g), toast(g)
    print("ok - lifetime milestone:", toast(g))
    print("ok - secret honor line handled")


if __name__ == "__main__":
    main()
