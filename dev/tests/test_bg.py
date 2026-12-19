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
    for want in ["Battlegrounds", "Matches | 4", "Win rate | 67% | 2-1", "Honor | 770", "Marks of Honor | 7",
                 "Killing blows | 11",
                 "Warsong Gulch | 3 matches", "avg Flags captured 1.0", "Win rate | 67% | 2 won  ·  1 lost",
                 "avg 257  ·  7 marks", "Killing blows | 3.7 | a match  ·  best 6  ·  11 total",
                 "Honorable kills | 19.0", "K/D 1.4", "fastest win 13m",
                 "Arathi Basin | 1 match", "0 won  ·  0 lost  ·  1 left",
                 "Darkspear Islands | Not played yet.", "Alterac Valley | Not played yet."]:
        assert want in d, (want, d[d.find("Battlegrounds"):][:1500])
    assert g2.NumberGoUpDB.lastError is None, g2.NumberGoUpDB.lastError
    print("ok - page:", d[d.find("Matches |"):][:200])

    # 6. while playing: shows as Playing
    lua2.execute("EnterBG('Arathi Basin'); Wait(5)")
    games = list(ns2.BGGames().values())
    assert games[-1].result == "playing" and games[-1].live, games[-1].result
    lua2.execute('NumberGoUpFrame:Hide(); SlashCmdList.NUMBERGOUP("bg")')
    assert "Arathi Basin | 2 matches" in g2.Dump(f)
    print("ok - live match shows as Playing")
    lua2.execute("""
      LeaveBG(); Wait(60)
      EnterBG("Battle for the Darkspear Islands"); Wait(600)
      WINNER = 0; Fire("UPDATE_BATTLEFIELD_SCORE"); Wait(20); LeaveBG(); Wait(30); WINNER = nil
      NumberGoUpFrame:Hide(); SlashCmdList.NUMBERGOUP("bg")
    """)
    d = g2.Dump(f)
    assert "Darkspear Islands | 1 match" in d, d[d.find("Darkspear"):][:300]
    print("ok - 'Battle for the Darkspear Islands' goes in the Darkspear Islands row")


OLD_SESSION = r"""NumberGoUpDB = { version = 3, characters = { ["Balys"] = { name = "Balys", realm = "", fullName = "Balys Sruoga",
  sessions = { { start = 1796000000, finish = 1796003600, startLevel = 40, startXP = 0, startXPMax = 50000,
    endLevel = 40, endXP = 100, endXPMax = 50000, startMoney = 0, endMoney = 0, xpGained = 100, kills = 0,
    deaths = 2, quests = 0, duelsWon = 0, duelsLost = 0,
    pvpKills = 3, honorNamed = 3, hkKills = 3, pvpDeaths = 2, hkStart = 50,
    victims = { ["World Guy"] = 1, ["Bg One"] = 1, ["Bg Two"] = 1 }, killers = { ["Ganker"] = 1, ["?"] = 1 },
    fights = {
      { t = 1796000100, kind = "kill", name = "World Guy", honorable = true },
      { t = 1796000200, kind = "kill", name = "Bg One", honorable = true, bg = true },
      { t = 1796000300, kind = "kill", name = "Bg Two", honorable = true, bg = true },
      { t = 1796000400, kind = "death", name = "Ganker" },
      { t = 1796000500, kind = "death", name = "?", bg = true },
    } } } } }, settings = {} }"""


def split_test():
    lua, ns = T.client(None, None, "Balys", 1796300000, "OLD_LOADED = false; STATE.hk = 100")
    g = lua.globals()
    lua.execute(SCOREBOARD)
    lua.execute("""
      -- world: one named kill, one death
      HonorKill("World Guy", false, "Mage", 40)
      Wait(60)
      STATE.target = { name = "Ganker", class = "Rogue", level = 45, enemy = true, player = true }
      Fire("PLAYER_DEAD"); STATE.target = nil
      Wait(60)
      -- battleground: three honorable kills (one named in chat), one death
      EnterBG("Warsong Gulch"); Wait(60)
      STATE.hk = STATE.hk + 1; Fire("PLAYER_PVP_KILLS_CHANGED"); Wait(3)
      STATE.hk = STATE.hk + 1; Fire("PLAYER_PVP_KILLS_CHANGED"); Wait(3)
      STATE.hk = STATE.hk + 1
      Fire("CHAT_MSG_COMBAT_HONOR_GAIN", "Ally Dude dies, honorable kill Rank: Scout (Estimated Honor Points: 12)")
      Fire("PLAYER_PVP_KILLS_CHANGED"); Wait(3)
      Fire("PLAYER_DEAD")
      Wait(60); LeaveBG(); Wait(60)
    """)
    runs = ns.GetRuns()
    r = runs[ns.LiveIndex(runs)]
    assert r.pvpKills == 1 and r.pvpDeaths == 1, ("world", r.pvpKills, r.pvpDeaths)
    assert r.bgKills == 3 and r.bgDeaths == 1, ("bg", r.bgKills, r.bgDeaths)
    assert [f.name for f in r.fights.values()] == ["World Guy", "Ganker"], [f.name for f in r.fights.values()]
    assert [f.name for f in ns.AllFights().values()] == ["World Guy", "Ganker"]
    s = ns.GetSession()
    assert "Ally Dude" not in dict(s.victims or {}), dict(s.victims)
    t = g.Dump(g.NumberGoUpToast) if g.NumberGoUpToast else ""
    assert "Ally Dude" not in t, t
    lua.execute('SlashCmdList.NUMBERGOUP("")')
    if "Got it" in g.Dump(g.NumberGoUpFrame):
        g.Click("Got it")
    g.Click("History")
    d = g.Dump(g.NumberGoUpFrame)
    assert "1K 1D" in d, d[d.find("History"):][:600]
    g.Click("PvP")
    d = g.Dump(g.NumberGoUpFrame)
    assert "Player kills | 1" in d and "Ally Dude" not in d, d[d.find("PvP |"):][:600]
    lua.execute("NumberGoUpFrame:Hide()")
    print("ok - world PvP: 1 kill, 1 death; battleground: 3 kills, 1 death, kept apart")

    # an old session (before the split) gets its battleground fights moved out
    lua2, ns2 = T.client(None, OLD_SESSION, "Balys", 1796100000, "OLD_LOADED = false; STATE.hk = 53")
    r = ns2.GetRuns()[1]
    assert r.pvpKills == 1 and r.pvpDeaths == 1 and r.bgKills == 2 and r.bgDeaths == 1, \
        (r.pvpKills, r.pvpDeaths, r.bgKills, r.bgDeaths)
    assert sorted(dict(r.victims).keys()) == ["World Guy"] and sorted(dict(r.killers).keys()) == ["Ganker"], \
        (dict(r.victims), dict(r.killers))
    print("ok - old runs: battleground kills and deaths moved out of world PvP")


REP = r"""
-- reputation: REP[id] = { standing, reaction }; Darkspear Raiders only findable by name
REP = { [729] = { 3000, 5 }, [889] = { 100, 4 }, [777001] = { 500, 4 } }
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5, FACTION_STANDING_LABEL6 = "Neutral", "Friendly", "Honored"
C_Reputation = C_Reputation or {}
C_Reputation.GetFactionDataByID = function(id)
  local r = REP[id]; if r then return { factionID = id, currentStanding = r[1], reaction = r[2] } end
end
C_Reputation.GetNumFactions = function() return 2 end
C_Reputation.GetFactionDataByIndex = function(i)
  if i == 1 then return { name = "Orgrimmar", factionID = 76 } end
  if i == 2 then return { name = "Darkspear Raiders", factionID = 777001 } end
end
"""


def rep_test():
    lua, ns = T.client(None, None, "Balys", 1796400000, "OLD_LOADED = false")
    g = lua.globals()
    lua.execute(SCOREBOARD)
    lua.execute(REP)
    lua.execute("""
      EnterBG("Alterac Valley"); Wait(600)
      REP[729][1] = 3300; Fire("UPDATE_FACTION"); Wait(600)
      REP[729][1] = 3450; REP[729][2] = 5
      WINNER = 0; Fire("UPDATE_BATTLEFIELD_SCORE"); Wait(20); LeaveBG(); Wait(30); WINNER = nil
      EnterBG("Alterac Valley"); Wait(900)
      REP[729][1] = 3700
      WINNER = 1; Fire("UPDATE_BATTLEFIELD_SCORE"); Wait(20)
      REP[729][1] = 3720; REP[729][2] = 6
      LeaveBG(); Wait(30); WINNER = nil
      EnterBG("Battle for the Darkspear Islands"); Wait(600)
      REP[777001][1] = 800
      LeaveBG(); Wait(30)
    """)
    games = list(ns.BGGames().values())
    av = [x for x in games if x.name == "Alterac Valley"]
    assert [x.rep.now - x.rep.start for x in av] == [450, 270], [(x.rep.start, x.rep.now) for x in av]
    assert av[0].rep.name == "Frostwolf Clan"
    ds = games[-1]
    assert ds.rep.name == "Darkspear Raiders" and ds.rep.now - ds.rep.start == 300, (ds.rep.name, ds.rep.start, ds.rep.now)
    lua.execute('SlashCmdList.NUMBERGOUP("bg")')
    f = g.NumberGoUpFrame
    if "Got it" in g.Dump(f):
        g.Click("Got it")
    lua.execute('SlashCmdList.NUMBERGOUP("bg")')
    d = g.Dump(f)
    assert "Frostwolf Clan  +720  ·  +360 a match  ·  Honored" in d, d[d.find("Alterac"):][:400]
    assert "Darkspear Raiders  +300" in d, d[d.find("Darkspear Islands"):][:300]
    assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError
    print("ok - Frostwolf Clan +450 and +270 in two AV matches; Darkspear Raiders found by name")


def early_winner_test():
    """What the real game did: 'Horde won' from the start, and reads with the numbers hidden."""
    lua, ns = T.client(None, None, "Balys", 1796500000, "OLD_LOADED = false")
    g = lua.globals()
    lua.execute(SCOREBOARD)
    lua.execute(f"""
      Enum = Enum or {{}}
      Enum.PvPMatchState = {{ Inactive = 0, Waiting = 1, StartUp = 2, Engaged = 3, PostRound = 4, Complete = 5 }}
      MATCH = 1
      C_PvP.GetActiveMatchState = function() return MATCH end
      C_PvP.GetActiveMatchWinner = function() return 0 end
      WINNER = 0
      EnterBG("Alterac Valley")
      Fire("UPDATE_BATTLEFIELD_SCORE"); Fire("UPDATE_BATTLEFIELD_STATUS")
      Wait(120); MATCH = 3
      {wsg_board(kb=4)}
      Fire("UPDATE_BATTLEFIELD_SCORE"); Wait(900)
      -- the numbers hidden for a read: nothing should be lost
      SCORE = {{ {{ name = "Balys", faction = 0 }}, {{ name = "Ally One", faction = 1 }} }}
      Fire("UPDATE_BATTLEFIELD_SCORE"); Wait(600)
      WINNER = 1; MATCH = 5
      {wsg_board(kb=7)}
      SCORE[1].hk = 30
      Fire("UPDATE_BATTLEFIELD_SCORE")
      Wait(40); LeaveBG(); Wait(30)
    """)
    games = list(ns.BGGames().values())
    av = games[-1]
    assert av.result == "loss", av.result
    assert 1600 <= av.finish - av.start <= 1660, av.finish - av.start
    assert av.me.kb == 7 and av.me.hk == 30 and av.me.honor == 310, dict(av.me)
    assert av.teams[0].kb > 0, dict(av.teams[0])
    print("ok - early 'Horde won' ignored until the match is over; a hidden read keeps the numbers")

    # the three broken 1.1.0 records in the real save get repaired
    path = "/mnt/user-data/uploads/WTF/Account/487335017#1/SavedVariables/NumberGoUp.lua"
    if os.path.exists(path):
        lua2, ns2 = T.client(None, open(path, encoding="utf-8").read(), "Balys", 1797271000, "OLD_LOADED = false")
        games = list(ns2.BGGames().values())
        print("   real save:", [(x.result, round(x.finish - x.start)) for x in games])
        # no 1-second "win" or "loss" is left, and nobody but tracked friends in "with"
        assert not [x for x in games if x.result in ("win", "loss") and x.finish - x.start < 90]
        assert all(len(list((x["with"] or {}).keys())) == 0 for x in games)
        T.all_tabs(lua2, "real")
        print("ok - real save: the early 'wins' are now 'result not recorded', raid lists dropped")


if __name__ == "__main__":
    main()
    split_test()
    rep_test()
    early_winner_test()
