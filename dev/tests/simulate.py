"""Run the addon against a fake WoW API for a few play sessions.

Each login gets a fresh Lua state (like the real game), and the
SavedVariables text is carried between them, so the save/load round trip is
tested too. Checks the recorded numbers, then opens the in-game window on
the last (live) session and prints what each tab shows.

    pip install lupa
    python tests/simulate.py
"""
import datetime as dt
import os
import random
import re
import sys

from lupa import luajit21 as lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))  # repo root (tests live in dev/tests)
TOC = os.path.join(ROOT, "NumberGoUp", "NumberGoUp.toc")
ADDON_FILES = [l.strip() for l in open(TOC, encoding="utf-8") if l.strip().endswith(".lua")]
ADDON = [(f, open(os.path.join(ROOT, "NumberGoUp", f), encoding="utf-8").read()) for f in ADDON_FILES]
TOC_VERSION = next(l.split(":", 1)[1].strip() for l in open(TOC, encoding="utf-8") if l.startswith("## Version"))
MOCK = open(os.path.join(HERE, "mock_wow.lua"), encoding="utf-8").read().replace("__TOC_VERSION__", TOC_VERSION)
HELPERS = open(os.path.join(HERE, "sim_helpers.lua"), encoding="utf-8").read()

saved = {"db": "", "state": ""}


def run(script):
    """One client lifetime: load SV + addon, run the script, write SV back."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(MOCK)
    lua.execute(HELPERS)
    if saved["state"]:
        lua.execute(saved["state"])
    if saved["db"]:
        lua.execute(saved["db"])
    load = lua.eval('function(src, name, ns) assert(loadstring(src, name))("NumberGoUp", ns) end')
    ns = lua.table()
    for name, src in ADDON:
        load(src, name, ns)
    lua.execute(script)
    saved["db"] = lua.eval('SerializeSV("NumberGoUpDB", NumberGoUpDB)')
    saved["state"] = lua.eval('SerializeSV("STATE", STATE)')
    err = lua.eval("NumberGoUpDB.lastError")
    if err:
        sys.exit("addon error: " + err)
    return lua


def epoch(y, m, d, hh, mm):
    tz = dt.timezone(dt.timedelta(hours=2))
    return int(dt.datetime(y, m, d, hh, mm, tzinfo=tz).timestamp())


ZONES = {
    "Stranglethorn Vale": {
        "mobs": [("Bloodsail Swashbuckler", 420), ("Skullsplitter Hunter", 440), ("Elder Mistvale Gorilla", 460), ("Jungle Stalker", 410)],
        "quests": [(574, "Special Forces", 3100, 1800), (195, "Raptor Mastery", 3300, 2400), (608, "The Bloodsail Buccaneers", 3600, 3500), (1116, "Dream Dust in the Swamp", 2900, 1500)],
    },
    "Desolace": {
        "mobs": [("Burning Blade Augur", 450), ("Magram Pack Runner", 470), ("Gelkis Earthcaller", 480), ("Scorpashi Venomlash", 455)],
        "quests": [(1365, "Khan Dez'hepah", 3700, 3000), (1371, "Gelkis Alliance", 3500, 2600), (1484, "The Burning of Spirits", 3800, 3200)],
    },
    "Badlands": {
        "mobs": [("Dustbelcher Brute", 520), ("Shadowforge Surveyor", 530), ("Scalding Whelp", 510)],
        "quests": [(705, "Pearl Diving", 4100, 3800), (710, "Study of the Elements: Rock", 4300, 4100), (793, "Broken Alliances", 4500, 4400)],
    },
    "Tanaris": {
        "mobs": [("Wastewander Bandit", 560), ("Sandfury Hideskinner", 590), ("Thistleshrub Rootshaper", 575)],
        "quests": [(1690, "Wastewander Justice", 4800, 5200), (2605, "The Thirsty Goblin", 4600, 4800), (8365, "Pirate Hats Ahoy!", 5100, 6000)],
    },
}



def session_script(rng, zones, hours, quests_n, extra=""):
    lines = []
    minutes = int(hours * 60)
    t = 0
    qi = 0
    for z in zones:
        lines.append(f'Zone("{z}")')
        zone = ZONES[z]
        for q in zone["quests"]:
            lines.append(f'AcceptQuest({q[0]}, "{q[1]}")')
    per_zone = minutes // len(zones)
    for zi, z in enumerate(zones):
        zone = ZONES[z]
        lines.append(f'Zone("{z}")')
        for _ in range(per_zone // 3):
            mob, xp = rng.choice(zone["mobs"])
            lines.append(f'Kill("{mob}", {xp + rng.randint(-20, 20)})')
            if rng.random() < 0.55:
                lines.append(f"LootMoney({rng.randint(30, 900)})")
            if rng.random() < 0.08:
                lines.append("SkillUp(1)")
            if rng.random() < 0.06:
                lines.append("SkillUp(2)")
            lines.append("Wait(180)")
        for q in zone["quests"][: max(1, quests_n // len(zones))]:
            lines.append(f"TurnIn({q[0]}, {q[2]}, {q[3]})")
            lines.append("Wait(60)")
    lines.append(extra)
    return "\n".join(lines)


def main():
    rng = random.Random(7)
    start_state = f"""
STATE.now = {epoch(2026, 11, 23, 18, 40)}
STATE.level = 41; STATE.xp = 31000; STATE.money = 412337
STATE.profs = {{ {{ "Leatherworking", 196, 225 }}, {{ "Skinning", 221, 225 }} }}
STATE.gear = {{
  [1] = Item(9861, 2, "Ironhide Helm of the Monkey"),
  [5] = Item(15350, 2, "Ironhide Breastplate of the Monkey"),
  [16] = Item(7472, 2, "Brutal War Axe of the Wolf"),
}}
"""
    saved["state"] = ""
    lua = lupa.LuaRuntime()
    lua.execute(MOCK); lua.execute(HELPERS); lua.execute(start_state)
    saved["state"] = lua.eval('SerializeSV("STATE", STATE)')

    # Mon 23 Nov: STV
    run("Login()\n" + session_script(rng, ["Stranglethorn Vale"], 2.2, 4,
        'Die()\nSpend(28000)\nEquip(10, Item(9842, 2, "Glimmering Mail Gauntlets of the Monkey"))\nDuel("Vadzis", true)\nDuel("Vadzis", false)\nOtherDuel("Justas", "Robis")') + "\nLogout()")

    # Wed 25 Nov: STV -> Desolace
    run(f"STATE.now = {epoch(2026, 11, 25, 19, 5)}\nSTATE.rested = 24000\nLogin()\n" + session_script(rng, ["Stranglethorn Vale", "Desolace"], 3.0, 5,
        'Equip(6, Item(9872, 2, "Tracker\'s Belt of the Tiger"))\nSpend(51000)') + "\nLogout()")

    # Fri 27 Nov: short one, crashed (no PLAYER_LOGOUT) -> closed from lastSeen next login
    run(f"STATE.now = {epoch(2026, 11, 27, 21, 30)}\nLogin()\n" + session_script(rng, ["Desolace"], 0.9, 2, ""))

    # Sun 29 Nov: Badlands + Zul'Farrak + Tanaris, with a /reload in the middle
    run(f"STATE.now = {epoch(2026, 11, 29, 17, 50)}\nSTATE.rested = 30000\nLogin()\n" + session_script(rng, ["Badlands"], 1.6, 3,
        'Die()') + "\nLogout()")
    run("Wait(20)\nLogin(true)\n" + """
Group({ "Justas", "Vadzis" })
BagAdd(4306, "|cffffffff|Hitem:4306::::::::44:::::::|h[Silk Cloth]|h|r", 1, 20)
Dungeon("Zul'Farrak")
for i = 1, 12 do Kill("Sandfury Shadowcaster", 610, true); Wait(60) end
Die()
LeaveDungeon("Tanaris")   -- corpse run
Wait(240)
Dungeon("Zul'Farrak")
for i = 1, 13 do Kill("Sandfury Shadowcaster", 610, true); Wait(60) end
Kill("Gahz'rilla", 1900, true)
Boss("Gahz'rilla")
BagAdd(9243, "|cff0070dd|Hitem:9243::::::::44:::::::|h[Shriveled Heart]|h|r", 3, 1)
BagAdd(4306, "|cffffffff|Hitem:4306::::::::44:::::::|h[Silk Cloth]|h|r", 1, 5)
Equip(5, Item(9469, 3, "Gahz'rilla Scale Armor", true))
Equip(5, Item(9469, 3, "Gahz'rilla Scale Armor", true))
LootMoney(45210)
Wait(300)
LeaveDungeon("Tanaris")
Group({ "Justas" })
""" + session_script(rng, ["Tanaris"], 1.2, 3, 'Spend(19000)\nDuel("Justas", true, true)\nDuel("Justas", true)\nDuel("Robis", false, true)\nGroup({})') + "\nLogout()")

    # Mon 30 Nov: live session, window open
    live = run(f"STATE.now = {epoch(2026, 11, 30, 19, 0)}\nLogin()\n" + session_script(rng, ["Tanaris"], 0.8, 2,
        'SkillUp(1, 3)\nEquip(1, Item(10504, 3, "Green Lens of Nature\'s Wrath", true))\nDuel("Vadzis", true)\n'
        'HonorKill("Elwynn Gankster")\nWait(60)\nDieTo("Elwynn Gankster")\nWait(120)\nHonorKill("Elwynn Gankster")\nGreyKill("Lowbie Pally")\n'
        'Group({ "Vincas Kudirka" })\nHonorKill("Mage Guy", false, "Mage", 44)\nGroup({})\n'
        'HonorKill("Hidden One", true)\nDieTo("Rogue Stabber")\nDie()\n'
        'for i = 1, 12 do Kill("Sandscarab " .. i, 100) end\n'
        'STATE.itemClass = { [4304] = 7, [2772] = 7 }; STATE.itemSell = { [4304] = 150, [2772] = 125 }; STATE.ahPrice = { [4304] = 900 }\n'
        'Loot("|cffffffff|Hitem:4304::::::::44:::::::|h[Thick Leather]|h|r", 4)\n'
        'Loot("|cffffffff|Hitem:2772::::::::44:::::::|h[Iron Ore]|h|r")\n'
        'Loot("|cff1eff00|Hitem:9999::::::::44:::::::|h[Some Sword]|h|r")\n'
        'AtVendor(function() SellToVendor(23456); BuyFromVendor(1200); RepairAll(5321) end)\n'
        'Train(9000)\nFly(1450)\nAuctionSaleMail("Thick Leather", 42000)') + """
SlashCmdList.NUMBERGOUP("")
""")

    out_dir = os.path.join(HERE, "out")
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, "NumberGoUp.lua")
    with open(path, "w", encoding="utf-8") as f:
        f.write(saved["db"])

    # ---- checks -------------------------------------------------------
    lua = lupa.LuaRuntime()
    lua.execute(saved["db"])
    db = lua.globals().NumberGoUpDB
    c = db.characters["Balys Sruoga-Forever-EU"]
    s = c.sessions
    n = len(list(s.keys()))
    assert n == 5, f"expected 5 sessions (reload continues one), got {n}"
    assert s[3].crashed, "crashed session should be closed from lastSeen"
    assert s[3]["finish"] == s[3].lastSeen
    lv = s[5]
    # named: 3 honorable + 1 no-honor; the honor counter also saw 1 hidden kill,
    # which is logged too, as "?" (nobody seen)
    assert lv.pvpKills == 5 and lv.honorNamed == 4 and lv.greyKills == 1 and lv.hkKills == 4, \
        (lv.pvpKills, lv.honorNamed, lv.greyKills, lv.hkKills)
    kinds = [(f.kind, f.name, f["class"], f.revenge) for f in lv.fights.values()]
    assert kinds == [("kill", "Elwynn Gankster", "ROGUE", None), ("death", "Elwynn Gankster", "ROGUE", None),
                     ("kill", "Elwynn Gankster", "ROGUE", True), ("kill", "Lowbie Pally", "PALADIN", None),
                     ("kill", "Mage Guy", "MAGE", None), ("kill", "?", None, None),
                     ("death", "Rogue Stabber", "ROGUE", None)], kinds
    assert dict(lv.victims.items()) == {"Elwynn Gankster": 2, "Lowbie Pally": 1, "Mage Guy": 1}, dict(lv.victims.items())
    assert lv.pvpDeaths == 2 and dict(lv.killers.items()) == {"Rogue Stabber": 1, "Elwynn Gankster": 1}
    zf = s[4]
    assert zf.reloads == 1, "reload should continue the same session"
    assert zf.startLevel < zf.endLevel, "should have levelled"
    for i in range(1, 5):
        x = s[i]
        assert x.xpGained > 0 and x["finish"] > x.start and x.quests > 0
        assert x.endXPMax > 0 and x.endMoney > 0, ("zeros saved at logout", i, x.endXPMax, x.endMoney)
    hidden = 25 * 610 + 1900  # kills inside Zul'Farrak arrive as secret chat
    assert zf.xpGained == zf.xpFromKills + zf.xpFromQuests + hidden, (zf.xpGained, zf.xpFromKills, zf.xpFromQuests)
    assert "Sandfury Shadowcaster" not in list(zf.mobs.keys()), "secret chat must be skipped"
    assert zf.moneyLooted >= 45210
    assert len(list(zf.gearChanges.keys())) == 1, "equipping the same item twice is one change"
    assert (s[1].duelsWon, s[1].duelsLost) == (1, 1), "duels in session 1"
    assert (zf.duelsWon, zf.duelsLost) == (2, 1), ("fled duels", zf.duelsWon, zf.duelsLost)
    assert s[1].profEnd["Leatherworking"][1] >= s[1].profStart["Leatherworking"][1]
    zones = dict(zf.zones.items())
    assert zones.get("Zul'Farrak", 0) >= 25 * 60, zones
    assert "Badlands" in zones and "Tanaris" in zones, zones
    grp = dict(zf.group.items())
    assert grp.get("Justas", 0) > grp.get("Vadzis", 0) >= 30 * 60, grp
    dg = zf.dungeons[1]
    assert dg.name == "Zul'Farrak" and sorted(dg["with"].keys()) == ["Justas", "Vadzis"], dg.name
    assert len(list(zf.dungeons.keys())) == 2, "two visits (died and ran back)"
    d2 = zf.dungeons[2]
    assert dg.deaths == 1 and dg.xp == 12 * 610, (dg.deaths, dg.xp)
    assert list(d2.bosses.values()) == ["Gahz'rilla"], list(d2.bosses.values())
    loot = [l.link for l in d2.loot.values()]
    assert any("Shriveled Heart" in x for x in loot) and not any("Silk Cloth" in x for x in loot), loot
    assert any("Gahz'rilla Scale Armor" in x for x in loot), "gear put on inside counts as loot"
    assert d2.bagStart is None, "bag snapshot dropped after leaving"
    print(f"ok - {n} sessions recorded, numbers check out")

    # ---- what the window shows ----------------------------------------
    g = live.globals()
    frame = g.NumberGoUpFrame
    assert frame.shown, "window should open"
    print("\n[This run]\n" + g.Dump(frame))
    g.Click("History")
    print("\n[History]\n" + g.Dump(frame))
    g.Click("Progress")
    print("\n[Progress]\n" + g.Dump(frame))
    g.Click("History")
    # open the oldest run from the history list
    live.execute("""
      local function find(o)
        if o.kind == "Button" and o.index == 1 and o:IsVisible() then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local row = find(NumberGoUpFrame)
      row.scripts.OnClick(row)
    """)
    print("\n[Oldest run from History]\n" + g.Dump(frame))

    # ---- notes, recap, share --------------------------------------------
    live.execute("""
      SlashCmdList.NUMBERGOUP("note Tanaris pirates with Justas")
      SlashCmdList.NUMBERGOUP("recap")
    """)
    print("\n[Recap /runlog recap]\n" + g.Dump(g.NumberGoUpRecap))
    live.execute('SlashCmdList.NUMBERGOUP("recap last")')
    print("\n[Recap /runlog recap last]\n" + g.Dump(g.NumberGoUpRecap))
    live.execute("""
      SlashCmdList.NUMBERGOUP("share")
      STATE.inGroup = true
      SlashCmdList.NUMBERGOUP("share")
      SlashCmdList.NUMBERGOUP("share last guild")
    """)
    sent = list(g.SENT.values())
    print("\n[Sent to chat]\n" + "\n".join(sent))
    assert sent[0].startswith("GUILD: [Number Go Up] This run so far:"), sent[0]
    assert sent[1].startswith("PARTY: "), sent[1]
    assert sent[2].startswith("GUILD: [Number Go Up] Run on Sun 29 Nov:"), sent[2]
    assert all(len(m) - m.index(":") - 2 <= 255 for m in sent)
    assert "|" not in "".join(sent), "chat text must be plain"
    live.execute('SlashCmdList.NUMBERGOUP("")')  # close
    live.execute('SlashCmdList.NUMBERGOUP("")')  # open on This run
    assert "Tanaris pirates with Justas" == g.NumberGoUpDB.characters["Balys Sruoga-Forever-EU"].sessions[5].note
    g.Click("Progress")
    print("\n[Progress with bests]\n" + g.Dump(frame))
    printed = list(g.PRINTED.values())
    print("\n[Printed]\n" + "\n".join(printed))
    # what's new: someone upgrading from 0.5 gets the tips they missed, newest first
    lg = live.globals()
    # a brand-new user saw the welcome tip on first open
    assert "Welcome to Number Go Up" in lg.Dump(lg.NumberGoUpFrame)
    lg.Click("Got it")
    live.execute("""
      local st = NumberGoUpDB.settings
      st.whatsNewSeen, st.whatsNewVisited, st.whatsNewVisitedFor, st.whatsNewBase, st.welcomePending = "0.5.0", nil, nil, nil, nil
      SlashCmdList.NUMBERGOUP(""); SlashCmdList.NUMBERGOUP("")
    """)
    # one tip per page, newest first: the rename tip takes This run's slot
    known = ["New: Battlegrounds page", "Forever Run Log is now Number Go Up", "New: stats profiles", "New: PvP page",
             "New: Dungeons tab", "New: Economy tab", "New: level timeline"]
    d = lg.Dump(lg.NumberGoUpFrame)
    assert "NEW" in d, d[:300]
    titles = []
    for _ in range(10):
        d = lg.Dump(lg.NumberGoUpFrame)
        titles += [k for k in known if k + " |" in d]
        if "Got it" in d:
            break
        lg.Click("Next")
    assert titles == known, titles
    lg.Click("Got it")
    assert "New: level" not in lg.Dump(lg.NumberGoUpFrame)
    assert lg.NumberGoUpDB.settings.whatsNewSeen == TOC_VERSION
    live.execute('SlashCmdList.NUMBERGOUP(""); SlashCmdList.NUMBERGOUP("")')  # close + reopen: no tour again
    assert "New: " not in lg.Dump(lg.NumberGoUpFrame)
    print("ok - what's new tips")

    # rename: the button turns the title into a text box
    lg.Click("This run")
    lg.Click("Rename")
    live.execute("""
      local function find(o)
        if o.kind == "EditBox" and o:IsVisible() then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local eb = find(NumberGoUpFrame)
      eb:SetText("STV grind with Vincas")
      eb.scripts.OnEnterPressed(eb)
    """)
    d = lg.Dump(lg.NumberGoUpFrame)
    assert "| STV grind with Vincas | Mon 30 Nov" in d and "| Rename |" in d, d[:500]
    lg.Click("History")
    assert "STV grind with Vincas" in lg.Dump(lg.NumberGoUpFrame)
    lg.Click("This run")
    print("ok - rename")

    # corner grip: drag right/down to scale the window up
    live.execute("""
      local f = NumberGoUpFrame
      local scale = 1
      f.GetScale = function() return scale end
      f.SetScale = function(_, v) scale = v end
      f.GetLeft = function() return 200 / scale end
      f.GetTop = function() return 900 / scale end
      f.GetPoint = function() return "TOPLEFT", nil, "BOTTOMLEFT", 200, 900 end
      UIParent.GetEffectiveScale = function() return 1 end
      local cursor = { 1000, 300 }
      GetCursorPosition = function() return cursor[1], cursor[2] end
      local grip
      for _, o in ipairs(f.children) do if o.kind == "Button" and o.scripts.OnMouseDown then grip = o end end
      grip.scripts.OnMouseDown(grip, "LeftButton")
      cursor = { 1000 + 170, 300 - 126 }   -- +20% of 850 x 630
      grip.scripts.OnUpdate(grip, 0.1)
      grip.scripts.OnMouseUp(grip, "LeftButton")
      GRIP_SCALE = NumberGoUpDB.settings.scale
    """)
    assert abs(lg.GRIP_SCALE - 1.2) < 0.01, lg.GRIP_SCALE
    print("ok - corner resize")

    # pvp page
    lg.Click("PvP")
    d = lg.Dump(lg.NumberGoUpFrame)
    print("\n[PvP]\n" + d)
    for want in ["Player kills | 5", "Deaths | 2", "K/D | 2.5", "Best streak | 4", "killed an unknown player", "Rogue | 2 | 2 | 1.0", "Paladin | 1 | all wins",
                 "Mage | 1 | all wins", "Nemesis |", "Favourite victim | Elwynn Gankster  x2", "Rival | Elwynn Gankster  2-1",
                 "Revenge kills | 1", "Kills with friends | 1  most with Vincas Kudirka (1)", "Unnamed kills | 1",
                 "killed Elwynn Gankster 45 revenge", "died to Rogue Stabber 47"]:
        assert want in d, want
    print("ok - pvp page")

    # kill toasts: the most interesting fact wins
    live.execute('HonorKill("Toast Guy", false, "Warlock", 46)')
    t = lg.Dump(lg.NumberGoUpToast)
    assert "First Warlock killed! | Toast Guy  ·  46 Human Warlock" in t, t  # 6th kill: the hidden one counts now
    live.execute('Wait(40); HonorKill("Second Lock", false, "Warlock", 44)')
    t = lg.Dump(lg.NumberGoUpToast)
    assert "5 Humans killed in total" in t and "2 Warlocks so far" in t, t
    live.execute('Wait(40); HonorKill("Toast Guy", false, "Warlock", 46)')
    t = lg.Dump(lg.NumberGoUpToast)
    assert "Kill streak: 3!" in t, t
    live.execute('Wait(40); HonorKill("Toast Guy", false, "Warlock", 46)')
    t = lg.Dump(lg.NumberGoUpToast)
    assert "Toast Guy killed again (3rd time)" in t, t
    live.execute('Wait(40); HonorKill("Gnomey", false, "Mage", 40); STATE.target = nil')
    t = lg.Dump(lg.NumberGoUpToast)
    assert "Kill streak: 5!" in t and "40 Human Mage" in t, t
    live.execute("""
      STATE.target = { name = "Gnomey2", enemy = true, player = true, dead = true, class = "Priest", level = 40, race = "Gnome" }
      Fire("PLAYER_REGEN_ENABLED")
    """)
    t = lg.Dump(lg.NumberGoUpToast)
    assert "First Priest killed!" in t and "40 Gnome Priest" in t, t
    live.execute('DieTo("Toast Guy", "Warlock", 46); Wait(40); DieTo("Toast Guy", "Warlock", 46)')
    assert "Toast Guy has killed you 2 times" in lg.Dump(lg.NumberGoUpToast)
    played = list(lg.SOUNDS_PLAYED.values())
    assert played == [8192] * 12, played  # 11 kill messages (the hidden kill too) + 1 "killed you", PvP warning (Horde)
    live.execute('SlashCmdList.NUMBERGOUP("toasts")')
    assert lg.NumberGoUpDB.settings.noToasts
    live.execute('SlashCmdList.NUMBERGOUP("toasts")')
    print("ok - kill toasts")

    # settings page
    live.execute('SlashCmdList.NUMBERGOUP("settings")')
    d = lg.Dump(lg.NumberGoUpFrame)
    print("\n[Settings]\n" + d)
    assert "Settings | Number Go Up v" in d and "Start a new run after a break of | 20 min" in d, d[:600]
    lg.Click("Test message")
    assert lg.NumberGoUpToast.shown and lg.Dump(lg.NumberGoUpToast) != ""
    lg.Click("Share my progress with friends who track me")
    assert lg.NumberGoUpDB.settings.shareOff
    lg.Click("Share my progress with friends who track me")
    assert not lg.NumberGoUpDB.settings.shareOff
    lg.Click("Show the minimap button")
    assert lg.NumberGoUpDB.settings.hideMinimap
    lg.Click("Show the minimap button")
    lg.Click("Show a summary of your last run in chat when you log in")
    assert lg.NumberGoUpDB.settings.noLoginRecap
    lg.Click("Show a summary of your last run in chat when you log in")
    # choosers: step the run gap and check runs regroup
    live.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "label") and tostring(o.label.text):find("20 min", 1, true) then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local b = find(NumberGoUpFrame)
      b.scripts.OnClick(b, "LeftButton")
    """)
    assert lg.NumberGoUpDB.settings.runGapMinutes == 30
    live.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "label") and tostring(o.label.text):find("PvP warning", 1, true) then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local b = find(NumberGoUpFrame)
      b.scripts.OnClick(b, "LeftButton")
    """)
    # PvP warning -> next is Off -> next wraps to Raid warning
    assert lg.NumberGoUpDB.settings.toastSound == "off", lg.NumberGoUpDB.settings.toastSound
    live.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "label") and tostring(o.label.text):find("Off", 1, true) then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local b = find(NumberGoUpFrame)
      b.scripts.OnClick(b, "LeftButton")   -- raid
      b.scripts.OnClick(b, "LeftButton")   -- flag
    """)
    # Horde flag sound: 8213 refuses to play here, so the next candidate (8212) does
    assert lg.NumberGoUpDB.settings.toastSound == "flag" and list(lg.SOUNDS_PLAYED.values())[-1] == 8212, list(lg.SOUNDS_PLAYED.values())[-3:]
    lg.NumberGoUpDB.settings.runGapMinutes = None
    lg.Click("This run")
    print("ok - settings")

    # dungeons
    lg.Click("Dungeons")
    d = lg.Dump(lg.NumberGoUpFrame)
    print("\n[Dungeons]\n" + d)
    assert "1 dungeon run" in d, d[:500]
    assert "Justas, Vadzis" in d and "Shriveled Heart" in d, d[:900]

    # economy
    lg.Click("This run")
    lg.Click("Economy")
    d = lg.Dump(lg.NumberGoUpFrame)
    print("\n[Economy]\n" + d)
    for want in ["Sold to vendors | 2g 34s", "Auction sales | 4g 20s", "Mail | 50s", "Repairs | 53s 21c",
                 "Bought from vendors | 12s", "Training | 90s", "Flights | 14s 50c",
                 "Thick Leather] | x4  36s", "Iron Ore] | x1  1s 25c vendor"]:
        assert want in d, want
    assert "Some Sword" not in d, "only trade goods count as gathered"
    lg.Click("All time")
    assert "All runs" in lg.Dump(lg.NumberGoUpFrame)
    lg.Click("Run")
    lg.Click("This run")

    # boxes with more lines than fit open a full list
    g.Click("This run")
    frame = g.NumberGoUpFrame
    d = g.Dump(frame)
    m = re.search(r"\+(\d+) more, click to see all", d)
    assert m, "mob box should overflow: " + d[d.find("Mobs killed | "):][:200] + " ... " + d[d.rfind("Mobs killed"):][:300]
    live.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "more") and o:IsVisible() then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local row = find(NumberGoUpFrame)
      row.scripts.OnClick(row)
    """)
    full = g.Dump(g.NumberGoUpList)
    for i in range(1, 13):
        assert f"Sandscarab {i} |" in full, (i, full[:300])
    assert "total" in full or " of " in full
    print("\n[Full list]\n" + full)
    print("ok - full list popup")
    live.execute('SlashCmdList.NUMBERGOUP("new")')
    print("\n[Recap after /runlog new]\n" + g.Dump(g.NumberGoUpRecap))
    err = g.NumberGoUpDB.lastError
    assert not err, err


    friends_test(live)


def new_player(name, script):
    """A second player with their own client and SavedVariables."""
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(MOCK)
    lua.execute(HELPERS)
    lua.execute(f'STATE.name = "{name}"; STATE.now = {epoch(2026, 11, 30, 19, 55)}; STATE.level = 44; STATE.xp = 12000')
    load = lua.eval('function(src, name, ns) assert(loadstring(src, name))("NumberGoUp", ns) end')
    ns = lua.table()
    for fname, src in ADDON:
        load(src, fname, ns)
    lua.execute(script)
    return lua


def route(players, rounds=40):
    """Deliver addon whispers between running clients. Returns undelivered targets."""
    lost = []
    for _ in range(rounds):
        for name, lua in players.items():
            lua.execute("Tick()")
            out = [dict(m.items()) for m in lua.eval("ADDON_OUT").values()]
            lua.execute("ADDON_OUT = {}")
            for m in out:
                assert m["prefix"] == "NumberGoUp" and m["ch"] == "WHISPER"
                dst = players.get(m["target"])
                if dst is None:
                    lost.append(m["target"])
                else:
                    dst.globals().Fire("CHAT_MSG_ADDON", m["prefix"], m["msg"], "WHISPER", name)
    return lost


def friends_test(balys):
    justas = new_player("Justas", """
Login()
Zone("Tanaris")
for i = 1, 30 do Kill("Wastewander Bandit", 560); Wait(90) end
TurnIn(1690, 4800, 5200)
""")
    players = {"Balys Sruoga": balys, "Justas": justas}
    justas.execute('SlashCmdList.NUMBERGOUP("")')
    jd = justas.globals().Dump(justas.globals().NumberGoUpFrame)
    assert "Welcome to Number Go Up" in jd and "New: " not in jd and "NEW" not in jd, jd[:400]
    justas.globals().Click("Got it")
    justas.execute('SlashCmdList.NUMBERGOUP("")')
    g = balys.globals()
    frame = g.NumberGoUpFrame

    # Balys tracks Justas
    balys.execute('SlashCmdList.NUMBERGOUP("add Justas")')
    route(players)
    f = g.NumberGoUpDB.friends["justas"]
    assert f.data, "Balys should have Justas' data"
    assert f.data.level == 44 and f.data.totals.kills == 30, (f.data.level, f.data.totals.kills)
    assert f.data.runs[1].live, "Justas is mid-run"

    # Justas tracks Balys back
    justas.execute('SlashCmdList.NUMBERGOUP("add Balys Sruoga")')
    route(players)
    jb = justas.globals().NumberGoUpDB.friends["balys sruoga"]
    assert jb.data and jb.data.totals.runs == 6, "Justas should get Balys' 6 runs"
    assert jb.data.bests.xp.value == 74933, jb.data.bests.xp.value

    # Justas keeps playing; Balys gets the update pushed without asking
    justas.execute('for i = 1, 6 do Kill("Wastewander Bandit", 560); Wait(30) end; Wait(150)')
    balys.execute("Wait(150)")
    route(players)
    assert g.NumberGoUpDB.friends["justas"].data.totals.kills == 36, g.NumberGoUpDB.friends["justas"].data.totals.kills

    # someone offline: the whisper goes nowhere and the error line is hidden
    balys.execute('SlashCmdList.NUMBERGOUP("add Robis")')
    lost = route(players)
    assert lost == ["Robis"], lost
    hidden = balys.eval('CHAT_FILTERS[1](nil, "CHAT_MSG_SYSTEM", "No player named \'Robis\' is currently playing.")')
    assert hidden, "offline error should be filtered"
    shown = balys.eval('CHAT_FILTERS[1](nil, "CHAT_MSG_SYSTEM", "No player named \'Someone\' is currently playing.")')
    assert not shown, "other errors stay visible"

    # Justas turns sharing off
    justas.execute('SlashCmdList.NUMBERGOUP("sharing")')
    balys.execute('Wait(120); SlashCmdList.NUMBERGOUP("add Justas")')
    route(players)
    assert g.NumberGoUpDB.friends["justas"].declined
    justas.execute('SlashCmdList.NUMBERGOUP("sharing")')
    balys.execute('Wait(120); SlashCmdList.NUMBERGOUP("add Justas")')
    route(players)
    assert not g.NumberGoUpDB.friends["justas"].declined

    balys.execute('Wait(60)')
    balys.execute('SlashCmdList.NUMBERGOUP("friends")')
    print("\n[Friends]\n" + g.Dump(frame))
    balys.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "key") == "justas" and o:IsVisible() then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local row = find(NumberGoUpFrame)
      row.scripts.OnClick(row)
    """)
    print("\n[Friend: Justas]\n" + g.Dump(frame))
    assert "You and Justas" in g.Dump(frame) and "Zul'Farrak" in g.Dump(frame)
    assert f"Number Go Up | v{TOC_VERSION}" in g.Dump(frame) and f"addon v{TOC_VERSION}" in g.Dump(frame)

    balys.execute("""
      STATE.friends = { { "Justas", true, "Rogue", 44 }, { "Robis", false, "Warrior", 40 }, { "Kestas", true, "Mage", 38 } }
      STATE.guildRoster = { { "Vadzis", true, "Shaman", 43 }, { "Balys Sruoga", true, "Shaman", 44 }, { "Ona", false, "Priest", 30 } }
    """)
    g.Click("< Friends")
    g.Click("+ Add friend")
    print("\n[Add friend picker]\n" + g.Dump(frame))
    d = g.Dump(frame)
    assert "Kestas" in d and "Vadzis" in d and "Balys Sruoga  44" not in d
    assert justas.globals().NumberGoUpDB.lastError is None, justas.globals().NumberGoUpDB.lastError
    assert g.NumberGoUpDB.lastError is None, g.NumberGoUpDB.lastError
    print("\nok - friends sync between two clients")

    # Forever surnames: UnitName() gives "Vincas", but whispers and addon
    # messages use "Vincas Kudirka". He added Balys from the group list, so as
    # just "Balys" -- a name whispers can't reach.
    vincas = new_player("Vincas", """
STATE.guildRoster = { { "Vincas Kudirka", true, "Priest", 44, "Player-Vincas" } }
Login(); Zone("Tanaris"); for i = 1, 5 do Kill("Wastewander Bandit", 560); Wait(60) end
""")
    vc = vincas.globals().NumberGoUpDB.characters["Vincas-Forever-EU"]
    assert vc.fullName == "Vincas Kudirka", vc.fullName  # found via guild roster + GUID
    players["Vincas Kudirka"] = vincas
    vincas.execute('SlashCmdList.NUMBERGOUP("add Balys")')
    lost = route(players)
    assert "Balys" in lost, lost
    balys.execute('Wait(30); SlashCmdList.NUMBERGOUP("add Vincas Kudirka")')
    route(players)
    vf = dict(vincas.globals().NumberGoUpDB.friends.items())
    assert list(vf) == ["balys sruoga"], list(vf)
    assert vf["balys sruoga"].data and vf["balys sruoga"].data.totals.runs >= 6, "Vincas should get Balys' data"
    assert g.NumberGoUpDB.friends["vincas kudirka"].data.totals.kills == 5
    # grouped with "Balys" (first name only); a party chat line teaches the full name
    vincas.execute("""
      Group({ "Balys" })
      Fire("CHAT_MSG_PARTY", "inv pls", "Balys Sruoga", "", "", "", "", 0, 0, "", 0, 1, "Player-Balys")
      Group({ "Balys" })
      for i = 1, 35 do Wait(60) end
    """)
    grp = vincas.eval('function() local s = NumberGoUpDB.characters["Vincas-Forever-EU"].sessions; return s[#s].group end')()
    names = dict(grp.items())
    assert names.get("Balys Sruoga", 0) >= 30 * 60, names
    del players["Vincas Kudirka"]
    print("ok - first-name-only friend gets fixed and synced")

    # top-bar buttons act on the run you're looking at
    g.Click("History")
    balys.execute("""
      local function find(o)
        if o.kind == "Button" and rawget(o, "index") == 4 and o:IsVisible() then return o end
        for _, c in ipairs(o.children) do local f = find(c) if f then return f end end
      end
      local row = find(NumberGoUpFrame)
      row.scripts.OnClick(row)
    """)
    d = g.Dump(frame)
    # Justas was grouped 1h40m, Vadzis only for Zul'Farrak (~31 min): under the 1 h bar
    assert "with Justas" in d and "with Justas, Vadzis" not in d, d[:400]
    g.Click("Recap")
    assert "Run recap | Sun 29 Nov" in g.Dump(g.NumberGoUpRecap)
    n = len(list(g.SENT.values()))
    g.Click("Share")
    assert "Run on Sun 29 Nov" in list(g.SENT.values())[n]
    runs_before = len(list(g.NumberGoUpDB.characters["Balys Sruoga-Forever-EU"].sessions.keys()))
    g.Click("New run")
    g.Click("Sure?")
    runs_after = len(list(g.NumberGoUpDB.characters["Balys Sruoga-Forever-EU"].sessions.keys()))
    assert runs_after == runs_before + 1, (runs_before, runs_after)
    def run_count():
        g.Click("History")
        return int(re.search(r"All runs \| (\d+) runs", g.Dump(frame)).group(1))
    before = run_count()
    g.Click("This run")
    g.Click("Merge with previous")
    g.Click("Click again")
    assert run_count() == before - 1, "merge should join two runs"
    print("ok - window buttons")



if __name__ == "__main__":
    main()
