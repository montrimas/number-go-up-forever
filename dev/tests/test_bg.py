"""Battlegrounds: matches from entering to leaving, the scoreboard, the page.

    python dev/tests/test_bg.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_migration_profiles as T  # noqa: E402

SCOREBOARD = r"""
-- a fake scoreboard: SCORE = { {name=, guid=, faction=, kb=, hk=, deaths=, honor=, ...}, ... }
SCORE, WINNER, REQUESTS = {}, nil, 0
GetInstanceInfo = function() if STATE.instance then return STATE.zone, STATE.instance end return STATE.zone, "none" end
GetNumBattlefieldScores = function() return #SCORE end
C_PvP = C_PvP or {}
C_PvP.RequestBattlefieldScoreData = function() REQUESTS = REQUESTS + 1 end
C_PvP.GetMatchPVPStatColumns = function() return { { pvpStatID = 1, name = "Flags captured" }, { pvpStatID = 2, name = "Flags returned" } } end
C_PvP.GetScoreInfo = function(i)
  local r = SCORE[i]
  if not r then return nil end
  return { name = r.name, guid = "Player-" .. r.name, killingBlows = r.kb, honorableKills = r.hk, deaths = r.deaths,
    honorGained = r.honor, faction = r.faction, classToken = r.class, damageDone = r.dmg, healingDone = r.heal,
    stats = { { pvpStatID = 1, pvpStatValue = r.caps or 0 }, { pvpStatID = 2, pvpStatValue = r.returns or 0 } } }
end
GetBattlefieldWinner = function() return WINNER end
function EnterBG(name) STATE.zone = name; STATE.instance = "pvp"; Fire("ZONE_CHANGED_NEW_AREA") end
function LeaveBG() STATE.zone = "Orgrimmar"; STATE.instance = nil; Fire("ZONE_CHANGED_NEW_AREA") end
"""


def wsg_board(kb=6):
    return f"""SCORE = {{
      {{ name = "Balys", faction = 0, kb = {kb}, hk = 21, deaths = 2, honor = 310, class = "SHAMAN", dmg = 54000, heal = 9000, caps = 1, returns = 2 }},
      {{ name = "Horde Mate", faction = 0, kb = 9, hk = 25, deaths = 1, honor = 330, class = "WARRIOR", dmg = 80000, heal = 0 }},
      {{ name = "Horde Healer", faction = 0, kb = 1, hk = 19, deaths = 0, honor = 300, class = "PRIEST", dmg = 5000, heal = 90000 }},
      {{ name = "Ally One", faction = 1, kb = 4, hk = 10, deaths = 7, honor = 120, class = "ROGUE", dmg = 30000, heal = 0 }},
      {{ name = "Ally Two", faction = 1, kb = 2, hk = 9, deaths = 8, honor = 110, class = "MAGE", dmg = 25000, heal = 0 }},
    }}"""


def main():
    lua, ns = T.client(None, None, "Balys", 1796200000, "OLD_LOADED = false")
    g = lua.globals()
    lua.execute(SCOREBOARD)

    # 1. a won Warsong Gulch: XP, two deaths, scoreboard, Horde wins
    lua.execute(f"""
      EnterBG("Warsong Gulch")
      Wait(60)
      GainXP(1200); Wait(300)
      Fire("PLAYER_DEAD"); Wait(30); Fire("PLAYER_DEAD"); Wait(400)
      {wsg_board()}
      Fire("UPDATE_BATTLEFIELD_SCORE")
      Fire("PVP_MATCH_COMPLETE", 0, 760)
      Wait(40)
      LeaveBG()
      Wait(60)
    """)
    games = list(ns.BGGames().values())
    assert len(games) == 1, len(games)
    w = games[0]
    assert w.name == "Warsong Gulch" and w.result == "win", (w.name, w.result)
    assert w.me.kb == 6 and w.me.hk == 21 and w.me.honor == 310 and w.me.stats["Flags captured"] == 1, dict(w.me)
    assert w.deaths == 2 and w.xp == 1200, (w.deaths, w.xp)
    assert w.kbRank == 2 and w.hkRank == 2, (w.kbRank, w.hkRank)
    assert w.teams[0].n == 3 and w.teams[1].n == 2 and w.teams[0].top.name == "Horde Mate", dict(w.teams[0])
    assert 780 <= w.finish - w.start <= 800, w.finish - w.start  # ends when the match ends, not when you leave
    assert g.REQUESTS >= 1
    print("ok - won WSG: KB 6, HK 21, honor 310, 1 flag, #2 on the team, XP and deaths")

    # 2. Arathi Basin, left before the end
    lua.execute("""
      EnterBG("Arathi Basin"); Wait(200)
      SCORE = {}
      LeaveBG(); Wait(60)
    """)
    games = list(ns.BGGames().values())
    assert games[-1].name == "Arathi Basin" and games[-1].result == "left", games[-1].result
    print("ok - left AB early: counted as left")

    # 3. a lost WSG, winner from GetBattlefieldWinner, older scoreboard API only
    lua.execute(f"""
      local newer = C_PvP.GetScoreInfo
      C_PvP.GetScoreInfo = nil
      SCOREOLD = {{
        {{ "Balys", 2, 15, 4, 150, 0, "Orc", "Shaman", "SHAMAN", 30000, 4000 }},
        {{ "Ally One", 8, 30, 1, 400, 1, "Human", "Rogue", "ROGUE", 70000, 0 }},
      }}
      GetBattlefieldScore = function(i) local r = SCOREOLD[i]; if r then return unpack(r) end end
      GetNumBattlefieldScores = function() return #SCOREOLD end
      EnterBG("Warsong Gulch"); Wait(900)
      WINNER = 1
      Fire("UPDATE_BATTLEFIELD_SCORE")
      Wait(30); LeaveBG(); Wait(60)
      WINNER = nil
      C_PvP.GetScoreInfo = newer
      GetNumBattlefieldScores = function() return #SCORE end
    """)
    games = list(ns.BGGames().values())
    lw = games[-1]
    assert lw.result == "loss" and lw.me.kb == 2 and lw.me.hk == 15 and lw.me.honor == 150, (lw.result, dict(lw.me))
    print("ok - lost WSG read from the older scoreboard API")

    # 4. disconnect mid-match, back within 5 minutes: one match
    lua.execute(f"""
      EnterBG("Warsong Gulch"); Wait(300)
      Fire("PLAYER_LOGOUT")
    """)
    sv = lua.eval('SerializeSV("NumberGoUpDB", NumberGoUpDB)')
    lua2, ns2 = T.client(None, sv, "Balys", 1796200000 + 2700, "OLD_LOADED = false")
    g2 = lua2.globals()
    lua2.execute(SCOREBOARD)
    lua2.execute(f"""
      EnterBG("Warsong Gulch"); Wait(400)
      {wsg_board(kb=3)}
      Fire("UPDATE_BATTLEFIELD_SCORE")
      Fire("PVP_MATCH_COMPLETE", 0, 900)
      Wait(20); LeaveBG(); Wait(30)
    """)
    games = list(ns2.BGGames().values())
    assert len(games) == 4, [(x.name, x.result) for x in games]
    assert games[-1].result == "win" and games[-1].me.kb == 3, (games[-1].result, dict(games[-1].me))
    print("ok - disconnect and back within 5 min: still one match, a win")

    # 5. the page
    lua2.execute('SlashCmdList.NUMBERGOUP("bg")')
    f = g2.NumberGoUpFrame
    if "Got it" in g2.Dump(f):
        g2.Click("Got it")
    lua2.execute('SlashCmdList.NUMBERGOUP("bg")')
    d = g2.Dump(f)
    for want in ["Battlegrounds", "Matches | 4", "Win rate | 67%", "2-1", "Killing blows | 11",
                 "Won  Warsong Gulch", "Lost  Warsong Gulch", "Left  Arathi Basin",
                 "By battleground", "Warsong Gulch | x3", "67% won",
                 "Most killing blows | 6", "Most honor | 310", "Longest win streak | 1", "Fastest win"]:
        assert want in d, (want, d[d.find("Battlegrounds"):][:1500])
    assert g2.NumberGoUpDB.lastError is None, g2.NumberGoUpDB.lastError
    print("ok - page:", d[d.find("Matches |"):][:200])

    # 6. while playing: shows as Playing
    lua2.execute("EnterBG('Arathi Basin'); Wait(5)")
    games = list(ns2.BGGames().values())
    assert games[-1].result == "playing" and games[-1].live, games[-1].result
    lua2.execute('NumberGoUpFrame:Hide(); SlashCmdList.NUMBERGOUP("bg")')
    assert "Playing  Arathi Basin" in g2.Dump(f)
    print("ok - live match shows as Playing")


if __name__ == "__main__":
    main()
