"""Run ForeverRunLog.lua against the fake WoW API for a few play sessions.

Each login gets a fresh Lua state (like the real game), and the
SavedVariables text is carried between them, so the save/load round trip is
tested too. Writes tests/out/ForeverRunLog.lua (sample data for the report)
and checks the recorded numbers.

    pip install lupa
    python tests/simulate.py
"""
import datetime as dt
import os
import random
import sys

from lupa import luajit21 as lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ADDON = open(os.path.join(ROOT, "ForeverRunLog", "ForeverRunLog.lua"), encoding="utf-8").read()
MOCK = open(os.path.join(HERE, "mock_wow.lua"), encoding="utf-8").read()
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
    lua.eval('function(src) assert(loadstring(src, "ForeverRunLog.lua"))("ForeverRunLog") end')(ADDON)
    lua.execute(script)
    saved["db"] = lua.eval('SerializeSV("ForeverRunLogDB", ForeverRunLogDB)')
    saved["state"] = lua.eval('SerializeSV("STATE", STATE)')
    err = lua.eval("ForeverRunLogDB.lastError")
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

GRAYS = [(4582, "Soft Bushy Tail"), (5115, "Broken Wishbone"), (4889, "Torn Scroll Fragment")]
WHITES = [(4234, "Heavy Leather"), (4304, "Thick Leather"), (8150, "Deeprock Salt"), (3404, "Buzzard Wing")]
GREENS = [(9842, "Glimmering Mail Gauntlets of the Monkey"), (9872, "Tracker's Belt of the Tiger"),
          (15371, "Gothic Shield of the Bear"), (15226, "Embossed Leather Boots of Agility"),
          (9851, "Banded Bracers of Strength"), (7472, "Brutal War Axe of the Wolf")]
BLUES = [(9469, "Gahz'rilla Scale Armor"), (9465, "Digmaster 5000"), (11086, "Jang'thraze the Protector")]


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
            r = rng.random()
            if r < 0.30:
                i = rng.choice(GRAYS); lines.append(f'Loot(Item({i[0]}, 0, "{i[1]}"))')
            elif r < 0.55:
                i = rng.choice(WHITES); lines.append(f'Loot(Item({i[0]}, 1, "{i[1]}"), {rng.randint(1, 3)})')
            elif r < 0.60:
                i = rng.choice(GREENS); lines.append(f'Loot(Item({i[0]}, 2, "{i[1]}", {str(rng.random() < 0.5).lower()}))')
            if rng.random() < 0.08:
                lines.append("SkillUp(1)")
            if rng.random() < 0.06:
                lines.append("SkillUp(2)")
            lines.append("Wait(180)")
        for q in zone["quests"][: max(1, quests_n // len(zones))]:
            lines.append(f"TurnIn({q[0]}, {q[2]}, {q[3]})")
            lines.append('Rep("Orgrimmar", 75)')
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
        'Die()\nSpend(28000)\nEquip(10, Item(9842, 2, "Glimmering Mail Gauntlets of the Monkey"))') + "\nLogout()")

    # Wed 25 Nov: STV -> Desolace
    run(f"STATE.now = {epoch(2026, 11, 25, 19, 5)}\nSTATE.rested = 24000\nLogin()\n" + session_script(rng, ["Stranglethorn Vale", "Desolace"], 3.0, 5,
        'Equip(6, Item(9872, 2, "Tracker\'s Belt of the Tiger"))\nSpend(51000)') + "\nLogout()")

    # Fri 27 Nov: short one, crashed (no PLAYER_LOGOUT) -> closed from lastSeen next login
    run(f"STATE.now = {epoch(2026, 11, 27, 21, 30)}\nLogin()\n" + session_script(rng, ["Desolace"], 0.9, 2, ""))

    # Sun 29 Nov: Badlands + Zul'Farrak + Tanaris, with a /reload in the middle
    run(f"STATE.now = {epoch(2026, 11, 29, 17, 50)}\nSTATE.rested = 30000\nLogin()\n" + session_script(rng, ["Badlands"], 1.6, 3,
        'Die()') + "\nLogout()")
    run("Wait(20)\nLogin(true)\n" + """
Zone("Zul'Farrak")
for i = 1, 25 do Kill("Sandfury Shadowcaster", 610, true); Wait(60) end
Kill("Gahz'rilla", 1900, true)
Loot(Item(9469, 3, "Gahz'rilla Scale Armor", true))
Equip(5, Item(9469, 3, "Gahz'rilla Scale Armor", true))
LootMoney(45210)
Wait(300)
""" + session_script(rng, ["Tanaris"], 1.2, 3, 'Spend(19000)') + "\nLogout()")

    out_dir = os.path.join(HERE, "out")
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, "ForeverRunLog.lua")
    with open(path, "w", encoding="utf-8") as f:
        f.write(saved["db"])

    # ---- checks -------------------------------------------------------
    lua = lupa.LuaRuntime()
    lua.execute(saved["db"])
    db = lua.globals().ForeverRunLogDB
    c = db.characters["Balys Sruoga-Forever-EU"]
    s = c.sessions
    n = len(list(s.keys()))
    assert n == 4, f"expected 4 sessions, got {n}"
    assert s[3].crashed, "crashed session should be closed from lastSeen"
    assert s[3]["finish"] == s[3].lastSeen
    last = s[4]
    assert last.reloads == 1, "reload should continue the same run"
    assert last.startLevel < last.endLevel, "should have levelled"
    # XP accounting: sum of kill + quest xp equals gained xp, minus kills hidden in the instance
    for i in range(1, 5):
        x = s[i]
        assert x.xpGained > 0 and x["finish"] > x.start
        assert len(list(x.quests.keys())) > 0
        first = x.quests[1]
        assert first.title, "quest title should be cached at accept time"
    zf_hidden = 25 * 610 + 1900
    assert last.xpGained == last.xpFromKills + last.xpFromQuests + zf_hidden, (
        last.xpGained, last.xpFromKills, last.xpFromQuests)
    assert "Sandfury Shadowcaster" not in list(last.mobs.keys()), "secret chat must be skipped"
    q = [l.q for l in last.loot.values()]
    assert 3 in q, "modern |cnIQ3: link quality should parse"
    assert last.moneyLooted >= 45210
    assert last.rep["Orgrimmar"] > 0
    assert len(list(last.gearChanges.keys())) == 1
    print(f"ok - {n} sessions, wrote {os.path.relpath(path, ROOT)}")


if __name__ == "__main__":
    main()
