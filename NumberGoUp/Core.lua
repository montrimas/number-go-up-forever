-- Number Go Up: tracking
-- Records what you get done in each play session and keeps it in
-- SavedVariables (NumberGoUpDB). UI.lua shows it in game.
--
-- WoW: Forever runs on the modern client (interface 16001):
--  * The combat log is closed to addons, so kills are counted from the
--    "X dies, you gain N experience" chat line.
--  * Chat text can be a secret value inside instances; chat handlers skip
--    those, so some dungeon kills may be missed. XP, gold, level, gear and
--    professions use regular APIs and are always recorded.

local ADDON_NAME, ns = ...

local DB_VERSION = 2
local MAX_SESSIONS_PER_CHAR = 2000
local TICK_SECONDS = 30
-- version from the .toc, e.g. "0.5.0"
do
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local ok, v = pcall(get, ADDON_NAME, "Version")
  ns.VERSION = ok and type(v) == "string" and v or "?"
end

-- settings with defaults (changed on the Settings page)
local function setting(key, default)
  local st = NumberGoUpDB and NumberGoUpDB.settings
  local v = st and st[key]
  if v == nil then return default end
  return v
end
-- logins closer together than this are one run
function ns.RunGap() return setting("runGapMinutes", 20) * 60 end
-- grouped at least this long counts as playing together
function ns.TogetherSeconds() return setting("togetherMinutes", 60) * 60 end

local char, session
local xpState -- { level, xp, max } last seen, for XP deltas
local listeners = {}

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------

local function isSecret(v)
  return issecretvalue ~= nil and v ~= nil and issecretvalue(v)
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g = pcall(fn, ...)
  if not ok or isSecret(a) then return nil end
  return a, b, c, d, e, f, g
end
ns.safe = safe

local function now() return time() end

---------------------------------------------------------------------------
-- full names
-- Forever characters have a surname ("Balys Sruoga"). UnitName() gives only
-- the first name, but chat senders, whispers and addon messages use the full
-- one. Collect full names wherever they show up and use them everywhere.
---------------------------------------------------------------------------

local fullByGuid, fullByFirst = {}, {} -- fullByFirst[first] = full, or false if two people share it

local function hasSurname(n) return type(n) == "string" and n:find(" ", 1, true) ~= nil end
local function firstOf(n) return type(n) == "string" and n:match("^(%S+)") or n end

local function noRealm(n)
  if Ambiguate then
    local ok, r = pcall(Ambiguate, n, "none")
    if ok and type(r) == "string" then return r end
  end
  return n
end

function ns.LearnName(full, guid)
  if type(full) ~= "string" or isSecret(full) or (guid ~= nil and isSecret(guid)) then return end
  full = noRealm(full)
  if not hasSurname(full) then return end
  if type(guid) == "string" and guid ~= "" then fullByGuid[guid] = full end
  local first = firstOf(full)
  if fullByFirst[first] == nil then fullByFirst[first] = full
  elseif fullByFirst[first] and fullByFirst[first] ~= full then fullByFirst[first] = false end
end

-- "Vincas" -> "Vincas Kudirka" when we've seen exactly one Vincas with a surname
function ns.NormalizeName(name)
  if type(name) ~= "string" or hasSurname(name) then return name end
  return fullByFirst[name] or name
end

local function fromLists(guid)
  if not guid then return nil end
  if GetNumGuildMembers then
    for i = 1, safe(GetNumGuildMembers) or 0 do
      local r = { pcall(GetGuildRosterInfo, i) }
      if r[1] and r[18] == guid and not isSecret(r[2]) then return r[2] end
    end
  end
  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, safe(C_FriendList.GetNumFriends) or 0 do
      local info = safe(C_FriendList.GetFriendInfoByIndex, i)
      if type(info) == "table" and info.guid == guid then return info.name end
    end
  end
end

-- full name of a unit ("player", "party1", "target"), or its first name if
-- the surname can't be found
function ns.FullName(unit)
  local short = safe(UnitName, unit)
  if not short or short == UNKNOWNOBJECT then return nil end
  if hasSurname(short) then return short end
  local guid = safe(UnitGUID, unit)
  if guid and fullByGuid[guid] then return fullByGuid[guid] end
  local tries = {
    function() return GetUnitName and GetUnitName(unit, true) end,
    function() return guid and GetPlayerInfoByGUID and select(6, GetPlayerInfoByGUID(guid)) end,
    function() return fromLists(guid) end,
  }
  for _, try in ipairs(tries) do
    local ok, n = pcall(try)
    if ok and type(n) == "string" and not isSecret(n) then
      n = noRealm(n)
      if hasSurname(n) and firstOf(n) == short then
        ns.LearnName(n, guid)
        return n
      end
    end
  end
  return fullByFirst[short] or short
end

local function inc(tbl, key, by) tbl[key] = (tbl[key] or 0) + (by or 1) end

local function changed()
  for _, fn in ipairs(listeners) do pcall(fn) end
end

function ns.OnChange(fn) listeners[#listeners + 1] = fn end
ns.Changed = changed

-- Turn a Blizzard format string into a Lua pattern. Returns the pattern and,
-- for positional strings like "%2$s has fled from %1$s", which argument each
-- capture holds. cut = keep only the text up to the first number, so variants
-- with extra suffixes (rested bonus, group bonus) still match.
local function compile(fmt, cut)
  if type(fmt) ~= "string" then return nil end
  local order, n = {}, 0
  local body = fmt
  if cut then
    local i = body:find("%%%d?%$?d")
    if i then body = body:sub(1, (body:find("d", i, true))) end
  end
  body = body:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")
  -- after escaping, a positional "%1$s" reads "%1%$s"
  body = body:gsub("%%(%d?)%%?%$?([sd])", function(pos, kind)
    n = n + 1
    order[n] = tonumber(pos) or n
    return kind == "d" and "(%d+)" or "(.-)"
  end)
  return "^" .. body .. (cut and "" or "$"), order
end

local function compileAll(names, cut)
  local out = {}
  for _, name in ipairs(names) do
    local p, order = compile(_G[name], cut)
    if p then out[#out + 1] = { p = p, order = order } end
  end
  return out
end

-- returns the captured values ordered by argument number
local function matchAny(list, msg)
  for _, c in ipairs(list) do
    local caps = { msg:match(c.p) }
    if caps[1] then
      local args = {}
      for i, pos in ipairs(c.order) do args[pos] = caps[i] end
      return args
    end
  end
end

local XP_KILL = compileAll({
  "COMBATLOG_XPGAIN_FIRSTPERSON",
  "COMBATLOG_XPGAIN_EXHAUSTION1", "COMBATLOG_XPGAIN_EXHAUSTION2",
  "COMBATLOG_XPGAIN_EXHAUSTION4", "COMBATLOG_XPGAIN_EXHAUSTION5",
}, true)

-- arg 1 is the winner, arg 2 the loser
local DUEL = {}
for _, fmt in ipairs({
  _G.DUEL_WINNER_KNOCKOUT or "%1$s has defeated %2$s in a duel",
  _G.DUEL_WINNER_RETREAT or "%2$s has fled from %1$s in a duel",
}) do
  local p, order = compile(fmt, false)
  DUEL[#DUEL + 1] = { p = p, order = order }
end

-- "Vincas dies, honorable kill Rank: Scout (Estimated Honor Points: 12)"; arg 1 is the victim
local HONOR = {}
for _, fmt in ipairs({
  _G.COMBATLOG_HONORGAIN or "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)",
  _G.COMBATLOG_HONORGAIN_NO_RANK or "%s dies, honorable kill (%d Honor Points)",
}) do
  local p, order = compile(fmt, true)
  if p then HONOR[#HONOR + 1] = { p = p, order = order } end
end

local function coinPattern(fmt)
  local p = compile(fmt, false)
  return p and p:sub(2, -2) -- amounts sit mid-sentence, so no anchors
end
local COIN = {
  { coinPattern(GOLD_AMOUNT), 10000 },
  { coinPattern(SILVER_AMOUNT), 100 },
  { coinPattern(COPPER_AMOUNT), 1 },
}

local function parseCoins(text)
  local total = 0
  for _, c in ipairs(COIN) do
    local n = c[1] and text:match(c[1])
    if n then total = total + tonumber(n) * c[2] end
  end
  return total
end

local function sameName(a, b)
  if not a or not b then return false end
  a, b = a:gsub("%-[^%s]*$", ""), b:gsub("%-[^%s]*$", "") -- drop "-Realm"
  return a == b
end

---------------------------------------------------------------------------
-- snapshots
---------------------------------------------------------------------------

local function readXP()
  local lvl = safe(UnitLevel, "player")
  local xp = safe(UnitXP, "player")
  local max = safe(UnitXPMax, "player")
  if not (lvl and xp and max) then return nil end
  return lvl, xp, max
end

local function readProfessions()
  local out = {}
  if GetNumSkillLines and GetSkillLineInfo then
    for i = 1, safe(GetNumSkillLines) or 0 do
      local name, isHeader, _, rank, _, _, maxRank = safe(GetSkillLineInfo, i)
      if name and not isHeader and rank then out[name] = { rank, maxRank } end
    end
  end
  if next(out) == nil and GetProfessions and GetProfessionInfo then
    local a, b, c, d, e = safe(GetProfessions)
    for _, idx in pairs({ a, b, c, d, e }) do
      local name, _, rank, maxRank = safe(GetProfessionInfo, idx)
      if name and rank then out[name] = { rank, maxRank } end
    end
  end
  return out
end

local function readGear()
  local out = {}
  for slot = 1, 19 do
    local link = safe(GetInventoryItemLink, "player", slot)
    if link then out[slot] = link end
  end
  return out
end

local function readZone()
  local z = safe(GetRealZoneText)
  if type(z) == "string" and z ~= "" then return z end
end

-- names of the other players in your party/raid
local function readGroup()
  local out = {}
  local raid = safe(IsInRaid)
  local n = safe(GetNumGroupMembers) or 0
  if n == 0 then return out end
  local prefix, count = raid and "raid" or "party", raid and n or math.min(4, n)
  for i = 1, count do
    local unit = prefix .. i
    local name = ns.FullName(unit)
    if name and not safe(UnitIsUnit, unit, "player") then out[#out + 1] = name end
  end
  return out
end

-- "party" or "raid" when inside a dungeon/raid instance
local function readInstance()
  local inInstance, kind = safe(IsInInstance)
  if inInstance and (kind == "party" or kind == "raid") then return kind end
end

-- lifetime honorable kills; a backup count when chat is hidden (battlegrounds)
local function readHK()
  local hk = safe(GetPVPLifetimeStats)
  return type(hk) == "number" and hk or nil
end

local function isEnemyPlayer(unit)
  return safe(UnitExists, unit) and safe(UnitIsPlayer, unit) and safe(UnitCanAttack, "player", unit) and true or false
end

local function readItemLevel()
  if not GetAverageItemLevel then return nil end
  local overall, equipped = safe(GetAverageItemLevel)
  local v = equipped or overall
  if v then return math.floor(v * 10 + 0.5) / 10 end
end

---------------------------------------------------------------------------
-- session lifecycle
---------------------------------------------------------------------------

local function sessionEnd(s) return s.finish or s.lastSeen or s.start end

-- time marked AFK, so "per hour" only counts time you were playing
local function checkAFK()
  local s = session
  if not s then return end
  local afk = safe(UnitIsAFK, "player") == true
  if afk and not s.afkSince then
    s.afkSince = now()
  elseif not afk and s.afkSince then
    s.afkSeconds = (s.afkSeconds or 0) + math.max(0, now() - s.afkSince)
    s.afkSince = nil
  end
end

-- add the time since the last check to the zone you're in
-- also keeps time played per level, and per zone at each level
local function accrueZone(s)
  local t = now()
  if s.zoneSince and t > s.zoneSince then
    local d = t - s.zoneSince
    local lvl = s.levelNow or s.endLevel or s.startLevel
    if s.zoneNow then
      s.zones = s.zones or {}
      inc(s.zones, s.zoneNow, d)
    end
    if lvl then
      if not s.levelPlay or not s.levelTrackFrom then
        s.levelPlay, s.levelTrackFrom = s.levelPlay or {}, s.levelTrackFrom or s.zoneSince
      end
      inc(s.levelPlay, lvl, d)
      if s.zoneNow then
        s.levelZones = s.levelZones or {}
        s.levelZones[lvl] = s.levelZones[lvl] or {}
        inc(s.levelZones[lvl], s.zoneNow, d)
      end
    end
  end
  s.zoneSince = t
end

-- add the time since the last check to everyone you were grouped with,
-- and keep the current dungeon visit up to date
local function accrueGroup(s)
  local t = now()
  if s.groupNow and s.groupSince and t > s.groupSince then
    s.group = s.group or {}
    for _, name in ipairs(s.groupNow) do inc(s.group, name, t - s.groupSince) end
  end
  s.groupSince = t
  s.groupNow = readGroup()
  local d = s.dungeonNow and s.dungeons and s.dungeons[s.dungeonNow]
  if d then
    d.finish = t
    for _, name in ipairs(s.groupNow) do d.with[name] = true end
  end
end

-- entering or leaving a dungeon
-- bag contents: itemID -> { n, link, quality }
local function readBags()
  local out = {}
  local C = C_Container
  for bag = 0, 4 do
    local slots = (C and C.GetContainerNumSlots and safe(C.GetContainerNumSlots, bag))
      or (GetContainerNumSlots and safe(GetContainerNumSlots, bag)) or 0
    for slot = 1, slots do
      local id, n, q, link
      if C and C.GetContainerItemInfo then
        local info = safe(C.GetContainerItemInfo, bag, slot)
        if type(info) == "table" then id, n, q, link = info.itemID, info.stackCount, info.quality, info.hyperlink end
      elseif GetContainerItemInfo then
        local _, count, _, quality, _, _, l, _, _, itemID = GetContainerItemInfo(bag, slot)
        id, n, q, link = itemID, count, quality, l
      end
      if id then
        local e = out[id] or { n = 0, link = link, quality = q }
        e.n = e.n + (n or 1)
        out[id] = e
      end
    end
  end
  return out
end

local function bagCounts()
  local c = {}
  for id, e in pairs(readBags()) do c[id] = e.n end
  return c
end

-- green or better items that are new in your bags since you entered, plus gear you put on
local function dungeonLoot(s, d)
  if not d.bagStart then return end
  local loot = {}
  for id, e in pairs(readBags()) do
    local gained = e.n - (d.bagStart[id] or 0)
    if gained > 0 and (e.quality or 0) >= 2 and e.link then loot[#loot + 1] = { link = e.link, n = gained } end
  end
  for _, g in ipairs(s.gearChanges or {}) do
    if g.new and g.t and g.t >= d.start and g.t <= (d.finish or now()) then loot[#loot + 1] = { link = g.new, n = 1, worn = true } end
  end
  d.loot = loot
end

local function currentDungeon(s)
  return s and s.dungeonNow and s.dungeons and s.dungeons[s.dungeonNow]
end
ns.CurrentDungeon = function() return currentDungeon(session) end

---------------------------------------------------------------------------
-- battlegrounds: one entry per match, with your line from the scoreboard
---------------------------------------------------------------------------

local FACTION_INDEX = { Horde = 0, Alliance = 1 }

local function num(v) if type(v) == "number" and not isSecret(v) then return v end end
local function str(v) if type(v) == "string" and not isSecret(v) and v ~= "" then return v end end

local function inBattleground()
  local inInstance, kind = safe(IsInInstance)
  return inInstance and kind == "pvp"
end

local function bgName()
  return str((safe(GetInstanceInfo))) or readZone()
end

local function currentBG(s) return s and s.bgNow and s.bgs and s.bgs[s.bgNow] end

-- follow the game's honor counter; what it gains inside a battleground is
-- kept apart (hkBG) so world PvP numbers don't include battleground kills
local function trackHK()
  local s = session
  if not s or not s.hkStart then return end
  local hk = readHK()
  if not hk or hk < s.hkStart then return end
  if s.hkLast and hk > s.hkLast and inBattleground() then s.hkBG = (s.hkBG or 0) + (hk - s.hkLast) end
  s.hkLast = hk
  s.hkKills = hk - s.hkStart
end

-- honorable kills outside battlegrounds this session
local function worldHK(s) return math.max(0, (s.hkKills or 0) - (s.hkBG or 0)) end
ns.CurrentBG = function() return currentBG(session) end

-- every line of the scoreboard: name, faction, KB, HK, deaths, honor, damage, healing, objectives
local function scoreRows()
  local n = num(safe(GetNumBattlefieldScores)) or 0
  local rows = {}
  local statNames = {}
  if C_PvP and C_PvP.GetMatchPVPStatColumns then
    local cols = safe(C_PvP.GetMatchPVPStatColumns)
    for _, c in ipairs(type(cols) == "table" and cols or {}) do
      if type(c) == "table" and c.pvpStatID then statNames[c.pvpStatID] = str(c.name) end
    end
  end
  for i = 1, math.min(n, 80) do
    local r
    local info = C_PvP and C_PvP.GetScoreInfo and safe(C_PvP.GetScoreInfo, i)
    if type(info) == "table" then
      r = { name = str(info.name), guid = str(info.guid), kb = num(info.killingBlows), hk = num(info.honorableKills),
        deaths = num(info.deaths), honor = num(info.honorGained), faction = num(info.faction),
        class = str(info.classToken), damage = num(info.damageDone), healing = num(info.healingDone), stats = {} }
      for k, st in ipairs(type(info.stats) == "table" and info.stats or {}) do
        local v = num(st.pvpStatValue)
        local label = str(st.name) or statNames[st.pvpStatID] or ("Objective " .. k)
        if v then r.stats[label] = v end
      end
    elseif GetBattlefieldScore then
      -- older API: name, KB, HK, deaths, honor, faction, then race/class (classic has a rank first)
      local name, kb, hk, deaths, honor, faction, a7, a8, a9, a10, a11, a12 = safe(GetBattlefieldScore, i)
      if name then
        local token, dmg, heal = a9, a10, a11
        if type(a10) == "string" then token, dmg, heal = a10, a11, a12 end
        r = { name = str(name), kb = num(kb), hk = num(hk), deaths = num(deaths), honor = num(honor),
          faction = num(faction), class = str(token), damage = num(dmg), healing = num(heal), stats = {} }
        local nStats = num(safe(GetNumBattlefieldStats)) or 0
        for k = 1, nStats do
          local v = num(safe(GetBattlefieldStatData, i, k))
          local label = str((safe(GetBattlefieldStatInfo, k))) or ("Objective " .. k)
          if v then r.stats[label] = v end
        end
      end
    end
    if r and r.name then rows[#rows + 1] = r end
  end
  return rows
end

local function isMe(r)
  local guid = safe(UnitGUID, "player")
  if r.guid and guid then return r.guid == guid end
  local me = safe(UnitName, "player")
  if not me or not r.name then return false end
  local first = r.name:match("^([^%s%-]+)")
  return r.name == me or first == me or r.name == ns.FullName("player")
end

-- read the scoreboard into the current match: your line, both teams, top players
local function readScore(b)
  local rows = scoreRows()
  if #rows == 0 then return end
  local mine
  for _, r in ipairs(rows) do if isMe(r) then mine = r end end
  if not mine then return end
  -- a read where the game hid the numbers: keep what we had
  if not (mine.kb or mine.hk or mine.honor or mine.damage) then return end
  b.faction = mine.faction or b.faction
  -- numbers only go up during a match: keep the highest seen
  local old = b.me or {}
  local function hi(a, c) if a and c then return math.max(a, c) end return a or c end
  local stats = old.stats or {}
  for k, v in pairs(mine.stats or {}) do stats[k] = hi(stats[k], v) end
  b.me = { kb = hi(old.kb, mine.kb), hk = hi(old.hk, mine.hk), deaths = hi(old.deaths, mine.deaths),
    honor = hi(old.honor, mine.honor), damage = hi(old.damage, mine.damage), healing = hi(old.healing, mine.healing),
    stats = stats }
  local teams = { [0] = { n = 0, kb = 0, hk = 0, deaths = 0 }, [1] = { n = 0, kb = 0, hk = 0, deaths = 0 } }
  for _, r in ipairs(rows) do
    local t = teams[r.faction or -1]
    if t then
      t.n, t.kb, t.hk, t.deaths = t.n + 1, t.kb + (r.kb or 0), t.hk + (r.hk or 0), t.deaths + (r.deaths or 0)
      if not t.top or (r.kb or 0) > (t.top.kb or 0) then t.top = { name = ns.NormalizeName(r.name), kb = r.kb, class = r.class } end
    end
  end
  if (teams[0].kb + teams[0].hk + teams[1].kb + teams[1].hk) > 0 or not b.teams then b.teams = teams end
  -- where you placed on your team by killing blows and honorable kills
  local kbRank, hkRank = 1, 1
  for _, r in ipairs(rows) do
    if r ~= mine and r.faction == mine.faction then
      if (r.kb or 0) > (mine.kb or 0) then kbRank = kbRank + 1 end
      if (r.hk or 0) > (mine.hk or 0) then hkRank = hkRank + 1 end
    end
  end
  b.kbRank, b.hkRank = kbRank, hkRank
end

-- who won: 0 Horde, 1 Alliance (nil while it's still going)
-- who won: 0 Horde, 1 Alliance, nil while it's still going. The game can
-- answer "Horde" before a match has even started, so a winner only counts
-- once the match state says it's over (or, without that, after 3 minutes).
local function matchOver(b)
  if C_PvP and C_PvP.GetActiveMatchState and Enum and Enum.PvPMatchState then
    local st = num(safe(C_PvP.GetActiveMatchState))
    local E = Enum.PvPMatchState
    return st ~= nil and (st == E.Complete or st == E.PostRound)
  end
  return b and b.start and now() - b.start >= 180
end

local function readWinner(b)
  if not matchOver(b) then return end
  local w = num(safe(GetBattlefieldWinner))
  if w == nil and C_PvP and C_PvP.GetActiveMatchWinner then w = num(safe(C_PvP.GetActiveMatchWinner)) end
  if w == 0 or w == 1 then return w end
end

-- the battleground's reputation, Horde faction first (with known faction IDs)
local BG_REP = {
  warsong = { { "Warsong Outriders", 889 }, { "Silverwing Sentinels", 890 } },
  arathi = { { "The Defilers", 510 }, { "League of Arathor", 509 } },
  alterac = { { "Frostwolf Clan", 729 }, { "Stormpike Guard", 730 } },
  darkspear = { { "Darkspear Raiders" }, { "Theramore Expeditionary Force" } },
}
local repIDs = {} -- faction name -> ID, found by name when we don't know it
local repMiss = {} -- faction name -> when a lookup by name last failed

-- your standing with a faction: total reputation and the standing's name
local function readFaction(name, id)
  id = id or repIDs[name]
  if not id and repMiss[name] and GetTime() - repMiss[name] < 60 then return end
  if not id then
    -- look it up by name in the reputation list
    local n = num(C_Reputation and C_Reputation.GetNumFactions and safe(C_Reputation.GetNumFactions))
      or num(safe(GetNumFactions)) or 0
    for i = 1, math.min(n, 400) do
      local fname, fid
      local data = C_Reputation and C_Reputation.GetFactionDataByIndex and safe(C_Reputation.GetFactionDataByIndex, i)
      if type(data) == "table" then
        fname, fid = data.name, data.factionID
      else
        local nm, _, _, _, _, _, _, _, _, _, _, _, _, factionID = safe(GetFactionInfo, i)
        fname, fid = nm, factionID
      end
      if fname == name and fid then id = fid; repIDs[name] = fid; break end
    end
    if not id then repMiss[name] = GetTime() end
  end
  if not id then return end
  local data = C_Reputation and C_Reputation.GetFactionDataByID and safe(C_Reputation.GetFactionDataByID, id)
  if type(data) == "table" then
    local v = num(data.currentStanding)
    if v then return v, num(data.reaction) end
  end
  local nm, _, standingID, _, _, barValue = safe(GetFactionInfoByID, id)
  if nm then return num(barValue), num(standingID) end
end

local function bgKey(name)
  local low = (name or ""):lower()
  for key in pairs(BG_REP) do if low:find(key, 1, true) then return key end end
end

-- note where the battleground's reputation stands now
local function readRep(b)
  local pair = BG_REP[bgKey(b.name) or ""]
  if not pair then return end
  local horde = (b.faction or FACTION_INDEX[(safe(UnitFactionGroup, "player"))]) ~= 1
  local f = horde and pair[1] or pair[2]
  local v, reaction = readFaction(f[1], f[2])
  if not v then return end
  b.rep = b.rep or { name = f[1], start = v }
  b.rep.now, b.rep.reaction = v, reaction or b.rep.reaction
end

local function myFaction(b)
  if b and b.faction then return b.faction end
  return FACTION_INDEX[(safe(UnitFactionGroup, "player"))]
end

local function finishBG(s, b, winner)
  readRep(b)
  if b.result == "win" or b.result == "loss" then return end
  if winner == nil then winner = readWinner(b) end
  readScore(b)
  if winner ~= nil then
    b.result = (winner == myFaction(b)) and "win" or "loss"
    b.ended = now()
  end
end

local function requestScores()
  if C_PvP and C_PvP.RequestBattlefieldScoreData then pcall(C_PvP.RequestBattlefieldScoreData)
  elseif RequestBattlefieldScoreData then pcall(RequestBattlefieldScoreData) end
end

local function checkBG(s)
  local b = currentBG(s)
  local inBG = inBattleground()
  local name = inBG and bgName()
  if b and (not inBG or b.name ~= name) then
    readRep(b)
    finishBG(s, b)
    b.finish = b.ended or now()
    if not b.result then b.result = "left" end
    s.bgNow, b = nil, nil
  end
  if inBG and name and not b then
    s.bgs = s.bgs or {}
    s.bgs[#s.bgs + 1] = { name = name, start = now(), finish = now(), xp = 0, money = 0, deaths = 0,
      hkStart = readHK(), faction = FACTION_INDEX[(safe(UnitFactionGroup, "player"))], with = {}, checked = 1 }
    s.bgNow = #s.bgs
    readRep(s.bgs[s.bgNow])
    requestScores()
  end
  b = currentBG(s)
  if inBG then trackHK() end
  if b then
    readRep(b)
    b.finish = b.ended or now()
    local hk = readHK()
    if hk and b.hkStart and hk >= b.hkStart then b.hkGained = hk - b.hkStart end
    for _, n in ipairs(s.groupNow or {}) do if ns.IsTrackedFriend and ns.IsTrackedFriend(n) then b.with[n] = true end end
  end
end
ns.CheckBG = function() if session then checkBG(session) end end

local function checkInstance(s)
  checkBG(s)
  local kind = readInstance()
  local zone = readZone()
  local d = s.dungeonNow and s.dungeons and s.dungeons[s.dungeonNow]
  if d and (not kind or d.name ~= zone) then
    d.finish = now()
    dungeonLoot(s, d)
    d.bagStart = nil
    s.dungeonNow, d = nil, nil
  end
  if kind and zone and not d then
    s.dungeons = s.dungeons or {}
    s.dungeons[#s.dungeons + 1] = { name = zone, kind = kind, start = now(), finish = now(), with = {},
      xp = 0, money = 0, deaths = 0, bosses = {}, loot = {}, bagStart = bagCounts() }
    s.dungeonNow = #s.dungeons
  end
  accrueGroup(s)
end

-- atLogout: the client returns 0 for XP, money and item level while logging
-- out, so keep the last good values instead of reading them then
local function updateEnd(atLogout)
  local s = session
  if not s then return end
  accrueZone(s)
  if not atLogout and currentDungeon(s) then dungeonLoot(s, currentDungeon(s)) end
  if not atLogout then
    accrueGroup(s)
    local lvl, xp, max = readXP()
    if lvl and max and max > 0 then s.endLevel, s.endXP, s.endXPMax = lvl, xp, max end
    local money = safe(GetMoney)
    if money and (money > 0 or (s.endMoney or 0) == 0) then s.endMoney = money end
    local rested = safe(GetXPExhaustion)
    if rested or not s.endRested then s.endRested = rested or 0 end
    local ilvl = readItemLevel()
    if ilvl and ilvl > 0 then s.endIlvl = ilvl end
    local hk = readHK()
    if hk and s.hkStart and hk >= s.hkStart then s.hkKills = hk - s.hkStart end
  end
  s.lastSeen = now()
end

local function newSession()
  local lvl, xp, max = readXP()
  local s = {
    start = now(), lastSeen = now(), reloads = 0,
    startLevel = lvl, startXP = xp, startXPMax = max,
    endLevel = lvl, endXP = xp, endXPMax = max,
    startRested = safe(GetXPExhaustion) or 0,
    startMoney = safe(GetMoney) or 0,
    startIlvl = readItemLevel(),
    xpGained = 0, xpFromKills = 0, xpFromQuests = 0,
    moneyFromQuests = 0, moneyLooted = 0,
    kills = 0, deaths = 0, quests = 0, duelsWon = 0, duelsLost = 0,
    pvpKills = 0, pvpDeaths = 0, victims = {}, killers = {}, hkStart = readHK(), pvpSplit = 1,
    mobs = {}, duels = {}, levels = {}, gearChanges = {}, zones = {},
    zoneNow = readZone(), zoneSince = now(), levelPlay = {}, levelZones = {}, levelTrackFrom = now(),
    group = {}, groupNow = readGroup(), groupSince = now(), dungeons = {},
    profStart = readProfessions(),
    gearNow = readGear(),
  }
  s.endMoney = s.startMoney
  s.profEnd = s.profStart
  return s
end

local function ensureChar()
  local name = safe(UnitName, "player")
  if not name then return false end
  local realm = safe(GetRealmName) or ""
  local key = realm ~= "" and (name .. "-" .. realm) or name
  local chars = NumberGoUpDB.characters
  chars[key] = chars[key] or { sessions = {} }
  char = chars[key]
  char.name, char.realm = name, realm
  local className, classFile = safe(UnitClass, "player")
  char.class, char.classFile = className or char.class, classFile or char.classFile
  char.race = safe(UnitRace, "player") or char.race
  local full = ns.FullName("player")
  if hasSurname(full) then char.fullName = full end
  return true
end

local function startOrResume(isReload)
  if not ensureChar() then return end
  local sessions = char.sessions
  local last = sessions[#sessions]
  local fresh = false
  if isReload and last then
    -- /reload fires PLAYER_LOGOUT too; keep counting the same session
    last.finish, last.crashed = nil, nil
    last.reloads = (last.reloads or 0) + 1
    last.zoneNow, last.zoneSince = readZone() or last.zoneNow, now()
    last.levelNow = safe(UnitLevel, "player") or last.levelNow
    last.groupNow, last.groupSince = readGroup(), now()
    last.hkStart = last.hkStart or readHK()
    session = last
  else
    if last and not last.finish then
      last.finish, last.crashed = last.lastSeen or last.start, true
    end
    session = newSession()
    sessions[#sessions + 1] = session
    while #sessions > MAX_SESSIONS_PER_CHAR do table.remove(sessions, 1) end
    fresh = last and session.start - sessionEnd(last) >= ns.RunGap()
  end
  local lvl, xp, max = readXP()
  if lvl then xpState = { lvl, xp, max } end
  checkInstance(session)
  updateEnd()
  changed()
  if fresh and ns.OnFreshRun then ns.OnFreshRun() end
end

local function finishSession(atLogout)
  if not session then return end
  updateEnd(atLogout)
  if not atLogout then
    local prof = readProfessions()
    if next(prof) then session.profEnd = prof end
  end
  session.finish = now()
end

-- earlier versions saved zeros at logout; fill those from the next session's
-- start (or the session's own start) so old runs show sensible numbers
-- sessions from before battleground kills were kept apart: use the fight
-- log (and battleground visits) to move them out of the world PvP counts
local function splitBGKills(s)
  if s.pvpSplit then return end
  s.pvpSplit = 1
  local kills, honorable, deaths = 0, 0, 0
  for _, f in ipairs(s.fights or {}) do
    if f.bg then
      local name = f.name and ns.NormalizeName(f.name)
      if f.kind == "kill" then
        kills = kills + 1
        if f.honorable then honorable = honorable + 1 end
        if name and s.victims and s.victims[f.name] then
          s.victims[f.name] = s.victims[f.name] - 1
          if s.victims[f.name] <= 0 then s.victims[f.name] = nil end
        end
      elseif f.kind == "death" then
        deaths = deaths + 1
        if s.killers and s.killers[f.name] then
          s.killers[f.name] = s.killers[f.name] - 1
          if s.killers[f.name] <= 0 then s.killers[f.name] = nil end
        end
      end
    end
  end
  local hkInBGs = 0
  for _, b in ipairs(s.bgs or {}) do hkInBGs = hkInBGs + (b.hkGained or 0) end
  s.pvpKills = math.max(0, (s.pvpKills or 0) - kills)
  if s.honorNamed then s.honorNamed = math.max(0, s.honorNamed - honorable) end
  if s.greyKills then s.greyKills = math.max(0, s.greyKills - (kills - honorable)) end
  s.pvpDeaths = math.max(0, (s.pvpDeaths or 0) - deaths)
  s.bgKills = (s.bgKills or 0) + kills
  s.bgDeaths = (s.bgDeaths or 0) + deaths
  s.hkBG = math.max(s.hkBG or 0, honorable, hkInBGs)
end

-- 1.1.0 took the game's early "Horde" answer as the result: those matches
-- "ended" a second after starting. Their result and length aren't known.
local function repairBGs(s)
  for _, b in ipairs(s.bgs or {}) do
    -- a match flagged earlier that then got a real end keeps its length
    if b.noTime and b.ended and b.start and b.ended - b.start >= 90 then b.noTime = nil end
    if not b.checked then
      b.checked = 1
      if b.ended and b.start and b.ended - b.start < 90 then
        b.result, b.ended, b.noTime = "unknown", nil, true
      end
      if b.me and not (b.me.kb or b.me.hk or b.me.honor or b.me.damage) then b.me = nil end
      local t = b.teams
      if t and t[0] and t[1] and (t[0].kb + t[0].hk + t[1].kb + t[1].hk) == 0 then b.teams = nil end
      if b.with then
        local keep = {}
        for n in pairs(b.with) do if ns.IsTrackedFriend and ns.IsTrackedFriend(n) then keep[n] = true end end
        b.with = keep
      end
    end
  end
end

local function repairSessions(list)
  for i, s in ipairs(list) do
    splitBGKills(s)
    repairBGs(s)
    local nxt = list[i + 1]
    if (s.endXPMax or 0) == 0 and (s.startXPMax or 0) > 0 then
      local src = (nxt and (nxt.startXPMax or 0) > 0) and nxt or s
      s.endLevel, s.endXP, s.endXPMax = src.startLevel, src.startXP, src.startXPMax
    end
    if (s.endMoney or 0) == 0 and (s.startMoney or 0) > 0 then
      s.endMoney = nxt and nxt.startMoney or s.startMoney
    end
    if (s.endIlvl or 0) == 0 then s.endIlvl = s.startIlvl end
    if type(s.profEnd) ~= "table" or next(s.profEnd) == nil then
      s.profEnd = (nxt and nxt.profStart) or s.profStart or {}
    end
  end
end

---------------------------------------------------------------------------
-- runs: sessions merged when you log back in quickly
---------------------------------------------------------------------------

-- true when session b starts a new run after session a
local function splits(a, b)
  if b.mergePrev then return false end -- joined by hand
  return b.newRun or b.start - sessionEnd(a) >= ns.RunGap()
end

local function mergeRun(list, first, last)
  local a, z = list[first], list[last]
  local r = {
    start = a.start, finish = sessionEnd(z), live = (z == session), crashed = false,
    logins = last - first + 1, playSeconds = 0, afkSeconds = 0, reloads = 0,
    startLevel = a.startLevel, startXP = a.startXP, startXPMax = a.startXPMax,
    endLevel = z.endLevel, endXP = z.endXP, endXPMax = z.endXPMax,
    startMoney = a.startMoney or 0, endMoney = z.endMoney or 0,
    endRested = z.endRested or 0, startIlvl = a.startIlvl, endIlvl = z.endIlvl,
    xpGained = 0, xpFromKills = 0, xpFromQuests = 0, moneyFromQuests = 0, moneyLooted = 0,
    kills = 0, deaths = 0, quests = 0, duelsWon = 0, duelsLost = 0,
    pvpKills = 0, pvpDeaths = 0, victims = {}, killers = {}, bgKills = 0, bgDeaths = 0,
    mobs = {}, duels = {}, levels = {}, gearChanges = {}, zones = {}, group = {}, dungeons = {},
    profStart = a.profStart or {}, profEnd = z.profEnd or {},
    first = first, last = last,
  }
  if r.live then r.finish = now() end
  for i = first, last do
    local s = list[i]
    local stop = (s == session) and now() or sessionEnd(s)
    r.playSeconds = r.playSeconds + math.max(0, stop - s.start)
    local afk = s.afkSeconds or 0
    if s.afkSince then afk = afk + math.max(0, stop - s.afkSince) end
    r.afkSeconds = r.afkSeconds + math.min(afk, math.max(0, stop - s.start))
    for _, k in ipairs({ "reloads", "xpGained", "xpFromKills", "xpFromQuests", "moneyFromQuests",
                         "moneyLooted", "kills", "deaths", "quests", "duelsWon", "duelsLost" }) do
      r[k] = r[k] + (s[k] or 0)
    end
    for mob, n in pairs(s.mobs or {}) do inc(r.mobs, mob, n) end
    -- named kills from chat, or the honor counter if it saw more (hidden chat)
    -- world PvP only; battleground kills and deaths are counted apart
    local honorable = s.honorNamed or ((s.pvpKills or 0) - (s.greyKills or 0))
    r.pvpKills = r.pvpKills + math.max(honorable, worldHK(s)) + (s.greyKills or 0)
    r.pvpDeaths = r.pvpDeaths + (s.pvpDeaths or 0)
    r.bgKills = r.bgKills + math.max(s.bgKills or 0, s.hkBG or 0)
    r.bgDeaths = r.bgDeaths + (s.bgDeaths or 0)
    for name, n in pairs(s.victims or {}) do inc(r.victims, ns.NormalizeName(name), n) end
    r.fights = r.fights or {}
    for _, f in ipairs(s.fights or {}) do if not f.bg then r.fights[#r.fights + 1] = f end end
    for name, n in pairs(s.killers or {}) do inc(r.killers, ns.NormalizeName(name), n) end
    for zone, n in pairs(s.zones or {}) do inc(r.zones, zone, n) end
    if s == session and s.zoneNow and s.zoneSince then inc(r.zones, s.zoneNow, math.max(0, now() - s.zoneSince)) end
    if s.note and s.note ~= "" then r.note = s.note end
    for name, n in pairs(s.group or {}) do inc(r.group, ns.NormalizeName(name), n) end
    if s == session and s.groupNow and s.groupSince then
      for _, name in ipairs(s.groupNow) do inc(r.group, ns.NormalizeName(name), math.max(0, now() - s.groupSince)) end
    end
    for _, d in ipairs(s.dungeons or {}) do r.dungeons[#r.dungeons + 1] = d end
    for _, k in ipairs({ "duels", "levels", "gearChanges" }) do
      for _, v in ipairs(s[k] or {}) do r[k][#r[k] + 1] = v end
    end
    if ns.MergeExtra then ns.MergeExtra(r, s) end -- other modules add their own fields
    if s.crashed then r.crashed = true end
  end
  return r
end

---------------------------------------------------------------------------
-- profiles: which characters' runs the window adds up. Runs are always
-- recorded per character; a profile only picks whose runs you see.
--   "char"    just the character you're on (default)
--   "account" every character on this account
--   "p1"...   your own named profiles, a set of characters
---------------------------------------------------------------------------

local function profilesDB()
  NumberGoUpDB.profiles = NumberGoUpDB.profiles or {}
  return NumberGoUpDB.profiles
end

local function charLabel(c)
  return (c.fullName or c.name or "?") .. ((c.realm and c.realm ~= "") and (" - " .. c.realm) or "")
end

-- every character that has data, sorted by name: { key, char, label }
function ns.CharacterList()
  local out = {}
  for key, c in pairs(NumberGoUpDB and NumberGoUpDB.characters or {}) do
    if type(c) == "table" and type(c.sessions) == "table" then
      out[#out + 1] = { key = key, char = c, label = charLabel(c), current = (c == char) }
    end
  end
  table.sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
  return out
end

function ns.ActiveProfile()
  local id = char and char.profile or "char"
  if id ~= "char" and id ~= "account" and not profilesDB()[id] then id = "char" end
  return id
end

-- { { id, name, custom } } built-ins first, then your own by name
function ns.Profiles()
  local out = {
    { id = "char", name = "This character" },
    { id = "account", name = "Whole account" },
  }
  local custom = {}
  for id, pr in pairs(profilesDB()) do custom[#custom + 1] = { id = id, name = pr.name or id, custom = true } end
  table.sort(custom, function(a, b) return a.name:lower() < b.name:lower() end)
  for _, pr in ipairs(custom) do out[#out + 1] = pr end
  return out
end

function ns.GetProfile(id) return profilesDB()[id] end

function ns.ProfileName(id)
  id = id or ns.ActiveProfile()
  if id == "char" then return "This character" end
  if id == "account" then return "Whole account" end
  local pr = profilesDB()[id]
  return pr and pr.name or "This character"
end

function ns.SetProfile(id)
  if not char then return end
  if id ~= "account" and not profilesDB()[id] then id = "char" end
  char.profile = (id ~= "char") and id or nil
  changed()
end

-- a new profile with the character you're on, picked for this character
function ns.NewProfile(name)
  if not char then return end
  local db = profilesDB()
  NumberGoUpDB.nextProfile = (NumberGoUpDB.nextProfile or 0) + 1
  local id = "p" .. NumberGoUpDB.nextProfile
  while db[id] do NumberGoUpDB.nextProfile = NumberGoUpDB.nextProfile + 1; id = "p" .. NumberGoUpDB.nextProfile end
  local n = 0
  for _ in pairs(db) do n = n + 1 end
  local chars = {}
  for key, c in pairs(NumberGoUpDB.characters) do if c == char then chars[key] = true end end
  db[id] = { name = name or ("Profile " .. (n + 1)), chars = chars, created = now() }
  ns.SetProfile(id)
  return id
end

function ns.RenameProfile(id, name)
  local pr = profilesDB()[id]
  name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 32)
  if pr and name ~= "" then pr.name = name; changed() end
end

function ns.SetProfileChar(id, key, on)
  local pr = profilesDB()[id]
  if not pr then return end
  pr.chars = pr.chars or {}
  pr.chars[key] = on and true or nil
  changed()
end

function ns.DeleteProfile(id)
  local db = profilesDB()
  if not db[id] then return end
  db[id] = nil
  for _, c in pairs(NumberGoUpDB.characters) do
    if type(c) == "table" and c.profile == id then c.profile = nil end
  end
  changed()
end

-- the character records the active profile adds up (the one you're on first)
function ns.ProfileChars(id)
  if not char then return {} end
  id = id or ns.ActiveProfile()
  if id == "char" then return { char } end
  local out = { char }
  local pr = profilesDB()[id]
  for key, c in pairs(NumberGoUpDB.characters) do
    if c ~= char and type(c) == "table" and type(c.sessions) == "table" and #c.sessions > 0
       and (id == "account" or (pr and pr.chars and pr.chars[key])) then
      out[#out + 1] = c
    end
  end
  -- a custom profile without the current character: leave it out
  if pr and id ~= "account" then
    local mine = false
    for key in pairs(pr.chars or {}) do if NumberGoUpDB.characters[key] == char then mine = true end end
    if not mine then table.remove(out, 1) end
  end
  return out
end

-- more than one character in view: the UI names whose run is whose
function ns.IsMultiProfile()
  local n = 0
  for _, c in ipairs(ns.ProfileChars()) do if #c.sessions > 0 then n = n + 1 end end
  return n > 1
end

-- runs of one character, oldest first
local function charRuns(owner, onlyLast)
  local list = owner.sessions
  local runs, groupStart = {}, 1
  local from = 1
  if onlyLast then
    from = #list
    while from > 1 and not splits(list[from - 1], list[from]) do from = from - 1 end
    groupStart = from
  end
  for i = from, #list do
    local nxt = list[i + 1]
    if not nxt or splits(list[i], nxt) then
      local r = mergeRun(list, groupStart, i)
      r.owner, r.ownerName = owner, owner.fullName or owner.name
      runs[#runs + 1] = r
      groupStart = i + 1
    end
  end
  return runs
end

-- runs in the active profile, oldest first. onlyLast or scope "char" = just
-- the character you're on (what friends see, the login summary, the minimap)
function ns.GetRuns(onlyLast, scope)
  if not char then return {} end
  if onlyLast or scope == "char" then return charRuns(char, onlyLast) end
  local owners = ns.ProfileChars()
  if #owners == 1 and owners[1] == char then return charRuns(char) end
  local all = {}
  for _, owner in ipairs(owners) do
    for _, r in ipairs(charRuns(owner)) do all[#all + 1] = r end
  end
  table.sort(all, function(a, b)
    if a.start ~= b.start then return a.start < b.start end
    return tostring(a.ownerName) < tostring(b.ownerName)
  end)
  return all
end

-- the run "This run" means: the live one, else the newest
function ns.LiveIndex(runs)
  for i = #runs, 1, -1 do if runs[i].live then return i end end
  return #runs
end

-- the run before this one by the same character, and its index in runs
function ns.PreviousOwnRun(runs, index)
  local r = runs[index]
  if not r then return end
  for j = index - 1, 1, -1 do
    if runs[j].owner == r.owner then return runs[j], j end
  end
end

-- gold at the start and end of the profile: summed over its characters
function ns.ProfileMoney(runs)
  local firstOf, lastOf = {}, {}
  for _, r in ipairs(runs) do
    local o = r.owner or char
    firstOf[o] = firstOf[o] or r
    lastOf[o] = r
  end
  local a, z = 0, 0
  for o, r in pairs(firstOf) do a = a + (r.startMoney or 0); z = z + (lastOf[o].endMoney or 0) end
  return a, z
end

-- every session in the active profile, each with its character
local function profileSessions()
  local out = {}
  for _, c in ipairs(ns.ProfileChars()) do
    for _, s in ipairs(c.sessions) do out[#out + 1] = s end
  end
  if #out > 0 and #ns.ProfileChars() > 1 then
    table.sort(out, function(a, b) return (a.start or 0) < (b.start or 0) end)
  end
  return out
end

function ns.GetCharacter() return char end

-- join a run with the one before it (same character)
function ns.MergeWithPrevious(run)
  local owner = run and (run.owner or char)
  if not owner or not run.first or run.first <= 1 then return false end
  local s = owner.sessions[run.first]
  s.mergePrev, s.newRun = true, nil
  changed()
  return true
end

-- one note per run, kept on the run's last session
function ns.SetNote(run, text)
  local owner = run and (run.owner or char)
  if not owner or not run.first then return end
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 120)
  for i = run.first, run.last do
    local s = owner.sessions[i]
    if s then s.note = nil end
  end
  local s = owner.sessions[run.last]
  if s and text ~= "" then s.note = text end
  changed()
end

-- players you were grouped with for at least minSeconds, most time first
function ns.PlayedWith(run, minSeconds)
  local out = {}
  for name, sec in pairs(run.group or {}) do
    if sec >= (minSeconds or ns.TogetherSeconds()) then out[#out + 1] = { name = name, sec = sec } end
  end
  table.sort(out, function(a, b) return a.sec > b.sec end)
  return out
end

-- every logged fight, oldest first
function ns.AllFights()
  if not char then return {} end
  -- sessions are in time order and so are their fights; keep that order
  local out = {}
  for _, s in ipairs(profileSessions()) do
    -- world PvP: battleground fights have their own page
    for _, f in ipairs(s.fights or {}) do if not f.bg then out[#out + 1] = f end end
  end
  return out
end

function ns.LifetimeHK() return readHK() end

-- battleground matches over all sessions, oldest first. Coming back into the
-- same battleground within 5 minutes (a disconnect) continues the match.
function ns.BGGames()
  if not char then return {} end
  local all = {}
  for _, s in ipairs(profileSessions()) do
    for _, b in ipairs(s.bgs or {}) do all[#all + 1] = { b = b, live = (s == session and currentBG(s) == b) } end
  end
  table.sort(all, function(a, b) return a.b.start < b.b.start end)
  local games = {}
  for _, v in ipairs(all) do
    local b, last = v.b, games[#games]
    if last and last.name == b.name and (last.result == "left" or last.result == nil) and not last.noTime
       and b.start - last.finish < 5 * 60 then
      last.finish = math.max(last.finish, v.live and now() or (b.finish or b.start))
      last.result, last.ended = b.result or (v.live and "playing" or "left"), b.ended
      last.xp, last.money, last.deaths = last.xp + (b.xp or 0), last.money + (b.money or 0), last.deaths + (b.deaths or 0)
      last.hkGained = (last.hkGained or 0) + (b.hkGained or 0)
      if b.me then last.me, last.teams, last.kbRank, last.hkRank, last.faction = b.me, b.teams, b.kbRank, b.hkRank, b.faction end
      if b.rep then
        last.rep = last.rep or { name = b.rep.name, start = b.rep.start }
        last.rep.now, last.rep.reaction = b.rep.now, b.rep.reaction
      end
      for n in pairs(b.with or {}) do last.with[ns.NormalizeName(n)] = true end
      last.live = v.live or nil
    else
      local g = {}
      for k, x in pairs(b) do g[k] = x end
      g.with = {}
      for n in pairs(b.with or {}) do g.with[ns.NormalizeName(n)] = true end
      g.xp, g.money, g.deaths = b.xp or 0, b.money or 0, b.deaths or 0
      if b.rep then g.rep = { name = b.rep.name, start = b.rep.start, now = b.rep.now, reaction = b.rep.reaction } end
      g.finish = v.live and now() or (b.finish or b.start)
      g.live = v.live or nil
      if not g.result then g.result = v.live and "playing" or "left" end
      games[#games + 1] = g
    end
  end
  return games
end

-- dungeon runs over all sessions, oldest first. Going back in within 20 min
-- (after a wipe or a corpse run) counts as the same run.
function ns.DungeonRuns()
  if not char then return {} end
  local visits = {}
  for _, s in ipairs(profileSessions()) do
    for _, d in ipairs(s.dungeons or {}) do visits[#visits + 1] = { d = d, live = (s == session and currentDungeon(s) == d) } end
  end
  table.sort(visits, function(a, b) return a.d.start < b.d.start end)
  local runs = {}
  for _, v in ipairs(visits) do
    local d, last = v.d, runs[#runs]
    if not (last and last.name == d.name and d.start - last.finish < 20 * 60) then
      last = { name = d.name, kind = d.kind, start = d.start, finish = d.finish or d.start, visits = 0,
               xp = 0, money = 0, deaths = 0, bosses = {}, loot = {}, with = {}, tracked = false }
      runs[#runs + 1] = last
    end
    last.visits = last.visits + 1
    last.finish = math.max(last.finish, v.live and now() or (d.finish or d.start))
    last.live = v.live or nil
    if d.xp then last.tracked = true end
    last.xp, last.money, last.deaths = last.xp + (d.xp or 0), last.money + (d.money or 0), last.deaths + (d.deaths or 0)
    for _, b in ipairs(d.bosses or {}) do
      local dup = false
      for _, x in ipairs(last.bosses) do if x == b then dup = true end end
      if not dup then last.bosses[#last.bosses + 1] = b end
    end
    for _, l in ipairs(d.loot or {}) do last.loot[#last.loot + 1] = l end
    for n in pairs(d.with or {}) do last.with[ns.NormalizeName(n)] = true end
  end
  return runs
end

-- time played at each level and where, oldest level first.
-- Sessions from before this was tracked are estimated from their zones and
-- level-up times (marked estimated = true).
function ns.LevelTimeline()
  if not char then return {} end
  local by = {}
  local function lv(n)
    by[n] = by[n] or { level = n, play = 0, zones = {} }
    return by[n]
  end
  for _, s in ipairs(profileSessions()) do
    local stop = (s == session) and now() or sessionEnd(s)
    for _, l in ipairs(s.levels or {}) do
      local e = lv(l.level)
      if not e.reached or l.t < e.reached then e.reached = l.t end
    end
    -- estimate a stretch [from, to) of a session: split at level-ups, zones in proportion
    local function estimate(from, to, zones)
      local total = math.max(0, to - from)
      if total <= 0 then return end
      local cuts, prevT, prevL = {}, from, s.startLevel
      for _, l in ipairs(s.levels or {}) do
        if l.t <= from then prevL = l.level
        elseif l.t < to then
          cuts[#cuts + 1] = { level = prevL, sec = l.t - prevT }
          prevT, prevL = l.t, l.level
        end
      end
      cuts[#cuts + 1] = { level = prevL, sec = math.max(0, to - prevT) }
      local zoneTotal = 0
      for _, sec in pairs(zones) do zoneTotal = zoneTotal + sec end
      for _, c in ipairs(cuts) do
        if c.level then
          local e = lv(c.level)
          e.play, e.estimated = e.play + c.sec, true
          if zoneTotal > 0 then
            for z, sec in pairs(zones) do inc(e.zones, z, sec * c.sec / total) end
          end
        end
      end
    end

    local tracked = s.levelPlay and next(s.levelPlay) and s.levelTrackFrom
    local from = tracked and s.levelTrackFrom or stop
    if from - s.start > 60 then
      -- before tracking: zones not yet counted per level
      local left = {}
      for z, sec in pairs(s.zones or {}) do left[z] = sec end
      for _, zs in pairs(s.levelZones or {}) do
        for z, sec in pairs(zs) do left[z] = math.max(0, (left[z] or 0) - sec) end
      end
      estimate(s.start, from, left)
    end
    if tracked then
      for n, sec in pairs(s.levelPlay) do lv(n).play = lv(n).play + sec end
      for n, zs in pairs(s.levelZones or {}) do
        for z, sec in pairs(zs) do inc(lv(n).zones, z, sec) end
      end
      if s == session and s.zoneSince and now() > s.zoneSince then -- time since the last tick
        local n, d = s.levelNow or s.endLevel, now() - s.zoneSince
        if n then
          lv(n).play = lv(n).play + d
          if s.zoneNow then inc(lv(n).zones, s.zoneNow, d) end
        end
      end
    end
  end
  local out = {}
  for _, e in pairs(by) do if e.play > 0 or e.reached then out[#out + 1] = e end end
  table.sort(out, function(a, b) return a.level < b.level end)
  return out
end

-- personal bests ------------------------------------------------------------

ns.BESTS = {
  { key = "xph", label = "Best XP/hour", short = "XP/hour",
    value = function(r)
      local active = r.playSeconds - (r.afkSeconds or 0)
      if active >= 30 * 60 then return r.xpGained / (active / 3600) end
    end },
  { key = "xp", label = "Most XP", short = "most XP", value = function(r) return r.xpGained end },
  { key = "gold", label = "Most gold", short = "most gold", value = function(r) return r.endMoney - r.startMoney end },
  { key = "kills", label = "Most mobs killed", short = "most mobs", value = function(r) return r.kills end },
  { key = "long", label = "Longest run", short = "longest run", value = function(r) return r.playSeconds end },
}

-- record holders among runs[1..upto]: { key = { index, value } }
function ns.GetBests(runs, upto)
  local out = {}
  for _, b in ipairs(ns.BESTS) do
    for i = 1, upto or #runs do
      local v = b.value(runs[i])
      if v and v > 0 and (not out[b.key] or v > out[b.key].value) then out[b.key] = { index = i, value = v } end
    end
  end
  return out
end

-- records that run i set when it happened (beat every run before it)
function ns.NewBests(runs, i)
  local list = {}
  if i <= 1 then return list end
  local before = ns.GetBests(runs, i - 1)
  for _, b in ipairs(ns.BESTS) do
    local v = b.value(runs[i])
    local prev = before[b.key]
    if v and v > 0 and (not prev or v > prev.value) then list[#list + 1] = b end
  end
  return list
end
function ns.GetSession() return session end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------

local H = {}

-- Number Go Up used to be called Forever Run Log. If that addon is still
-- installed, its saved data is loaded before ours (addons load in name order),
-- so copy it over once, then turn the old addon off for the next login.
local OLD_ADDON = "ForeverRunLog"

local function deepCopy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[deepCopy(k)] = deepCopy(v) end
  return out
end

local function migrateFromOldAddon()
  local old = rawget(_G, "ForeverRunLogDB")
  if NumberGoUpDB ~= nil or type(old) ~= "table" then return false end
  -- a copy, not the same table: the old addon is still running this session
  NumberGoUpDB = deepCopy(old)
  NumberGoUpDB.migratedFrom = { addon = OLD_ADDON, version = old.settings and old.settings.whatsNewSeen, t = now() }
  return true
end

local function disableOldAddon()
  local A = C_AddOns or {}
  local isLoaded = A.IsAddOnLoaded or IsAddOnLoaded
  local disable = A.DisableAddOn or DisableAddOn
  local ok, loaded = pcall(isLoaded or function() end, OLD_ADDON)
  if ok and loaded and disable then
    pcall(disable, OLD_ADDON) -- takes effect on the next login or /reload
    return true
  end
  return false
end

function H.ADDON_LOADED(name)
  if name ~= ADDON_NAME then return end
  local fresh = NumberGoUpDB == nil
  local migrated = migrateFromOldAddon()
  if migrated then fresh = false end
  local oldRunning = disableOldAddon()
  NumberGoUpDB = NumberGoUpDB or {}
  NumberGoUpDB.version = DB_VERSION
  NumberGoUpDB.characters = NumberGoUpDB.characters or {}
  NumberGoUpDB.settings = NumberGoUpDB.settings or {}
  for _, c in pairs(NumberGoUpDB.characters) do
    if type(c.sessions) == "table" then pcall(repairSessions, c.sessions) end
  end
  if fresh then
    -- new users get one welcome tip, not the history of what's new
    NumberGoUpDB.settings.welcomePending = true
    NumberGoUpDB.settings.whatsNewSeen = ns.VERSION
  end
  if migrated or oldRunning then
    C_Timer.After(6, function()
      print("|cff66bbffNumber Go Up|r: " .. (migrated and "copied your runs, friends and settings from Forever Run Log. " or "") ..
        "Forever Run Log is turned off from your next login; you can delete its ForeverRunLog folder in Interface\\AddOns.")
    end)
  end
  NumberGoUpDB.debug = NumberGoUpDB.debug or {}
  NumberGoUpDB.debug.badEvents = (ns.BadEvents and #ns.BadEvents > 0) and ns.BadEvents or nil
  if ns.OnLoaded then ns.OnLoaded() end
end

-- battleground scoreboard and match end
function H.UPDATE_FACTION()
  local b = currentBG(session)
  if b then readRep(b) end
end

local lastScoreRead = 0
function H.UPDATE_BATTLEFIELD_SCORE()
  local b = currentBG(session)
  if not b then return end
  -- the scoreboard can update every second while it's open; read it every
  -- 10 seconds at most, and always once the match is over
  local w = readWinner(b)
  if w == nil and GetTime() - lastScoreRead < 10 then return end
  lastScoreRead = GetTime()
  readScore(b)
  if w ~= nil then finishBG(session, b, w) end
  changed()
end

function H.PVP_MATCH_COMPLETE(winner)
  local b = currentBG(session)
  if not b then return end
  winner = num(winner)
  finishBG(session, b, (winner == 0 or winner == 1) and winner or nil)
  requestScores()
  changed()
end

function H.UPDATE_BATTLEFIELD_STATUS()
  local b = currentBG(session)
  if b and readWinner(b) ~= nil then finishBG(session, b); requestScores(); changed() end
end

function H.PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
  if isInitialLogin or isReloadingUi or not session then
    startOrResume(isReloadingUi and not isInitialLogin)
  else
    H.ZONE_CHANGED_NEW_AREA()
  end
  checkAFK()
end

function H.PLAYER_FLAGS_CHANGED(unit)
  if unit == "player" then checkAFK(); changed() end
end

function H.ZONE_CHANGED_NEW_AREA()
  if not session then return end
  accrueZone(session)
  session.zoneNow = readZone() or session.zoneNow
  checkInstance(session)
  changed()
end

function H.GROUP_ROSTER_UPDATE()
  if not session then return end
  accrueGroup(session)
  changed()
end

function H.PLAYER_LOGOUT() finishSession(true) end

function H.PLAYER_XP_UPDATE(unit)
  if (unit and unit ~= "player") or not session then return end
  local lvl, xp, max = readXP()
  if not lvl then return end
  if xpState then
    local d = 0
    if lvl == xpState[1] then d = xp - xpState[2]
    elseif lvl > xpState[1] then d = (xpState[3] - xpState[2]) + xp end
    if d > 0 then
      session.xpGained = session.xpGained + d
      local dg = currentDungeon(session)
      if dg then dg.xp = (dg.xp or 0) + d end
      local bg = currentBG(session)
      if bg then bg.xp = (bg.xp or 0) + d end
    end
  end
  xpState = { lvl, xp, max }
  if session.levelNow and lvl ~= session.levelNow then accrueZone(session) end
  session.levelNow = lvl
  session.endLevel, session.endXP, session.endXPMax = lvl, xp, max
  changed()
end

function H.PLAYER_LEVEL_UP(level)
  if not session or isSecret(level) then return end
  accrueZone(session) -- time so far belongs to the old level
  session.levelNow = level
  session.levels[#session.levels + 1] = { level = level, t = now() }
  changed()
end

function H.QUEST_TURNED_IN(questID, xpReward, moneyReward)
  if not session then return end
  xpReward = (not isSecret(xpReward) and xpReward) or 0
  moneyReward = (not isSecret(moneyReward) and moneyReward) or 0
  session.quests = session.quests + 1
  session.xpFromQuests = session.xpFromQuests + xpReward
  session.moneyFromQuests = session.moneyFromQuests + moneyReward
  changed()
end

function H.CHAT_MSG_COMBAT_XP_GAIN(msg)
  if not session or not msg or isSecret(msg) then return end
  local args = matchAny(XP_KILL, msg)
  if args and args[1] and args[2] then
    session.kills = session.kills + 1
    session.xpFromKills = session.xpFromKills + tonumber(args[2])
    inc(session.mobs, args[1])
    changed()
  end
end

function H.CHAT_MSG_SYSTEM(msg)
  if not session or not msg or isSecret(msg) then return end
  local args = matchAny(DUEL, msg)
  if not args then return end
  local me = safe(UnitName, "player")
  local winner, loser = args[1], args[2]
  local won
  if sameName(winner, me) then won = true elseif sameName(loser, me) then won = false else return end
  local opponent = won and loser or winner
  if won then session.duelsWon = session.duelsWon + 1 else session.duelsLost = session.duelsLost + 1 end
  session.duels[#session.duels + 1] = { opp = opponent, won = won, t = now() }
  changed()
end

-- one kill per player per 30 s, whichever signal sees it first
-- honorable kills also move the honor counter; no-honor ones (low-level
-- players) don't, so they're kept apart: total = max(named honorable, counter) + no-honor
-- who a player is, read from a unit we can see (target, nameplate)
local function unitInfo(unit)
  if not unit then return {} end
  local _, classFile = safe(UnitClass, unit)
  local level = safe(UnitLevel, unit)
  return {
    class = classFile, level = (type(level) == "number" and level > 0) and level or nil,
    race = safe(UnitRace, unit), guild = safe(GetGuildInfo, unit),
  }
end

-- a visible unit for this player name, if any
local function findUnit(name)
  local first = firstOf(name)
  local function same(u)
    local n = safe(UnitName, u)
    return n and (n == name or n == first or firstOf(n) == first)
  end
  if isEnemyPlayer("target") and same("target") then return "target" end
  for i = 1, 40 do
    local u = "nameplate" .. i
    if isEnemyPlayer(u) and same(u) then return u end
  end
end

-- one entry in the fight log
local function logFight(kind, name, unit, extra, info)
  local s = session
  s.fights = s.fights or {}
  local f = unit and unitInfo(unit) or {}
  if not unit and info then for k, v in pairs(info) do f[k] = v end end
  f.t, f.kind, f.name = now(), kind, name
  f.zone, f.myLevel = readZone(), safe(UnitLevel, "player")
  local _, inst = safe(IsInInstance)
  if inst == "pvp" or inst == "arena" then f.bg = true end
  if s.groupNow and #s.groupNow > 0 then
    f.with = {}
    for i, n in ipairs(s.groupNow) do f.with[i] = n end
  end
  for k, v in pairs(extra or {}) do f[k] = v end
  s.fights[#s.fights + 1] = f
  if ns.OnFight then pcall(ns.OnFight, f) end
  return f
end

-- killed someone who killed you in the last 10 minutes?
local function isRevenge(name)
  local first = firstOf(name)
  for _, s in ipairs(char.sessions) do
    for i = #(s.fights or {}), 1, -1 do
      local f = s.fights[i]
      if now() - f.t > 600 then break end
      if f.kind == "death" and f.name and firstOf(f.name) == first then return true end
    end
  end
  return false
end

local recentKill = {}
local function countPvpKill(name, honorable, info, guessed)
  if not session or not name then return end
  local unknown = name == "?"
  if not unknown then
    name = ns.NormalizeName(name)
    local k = firstOf(name):lower()
    if recentKill[k] and now() - recentKill[k] < 30 then return end
    recentKill[k] = now()
  end
  trackHK()
  if inBattleground() then
    -- battleground kills: their own count, kept out of world PvP
    session.bgKills = (session.bgKills or 0) + 1
    logFight("kill", name, not unknown and findUnit(name) or nil, { honorable = honorable or nil }, info)
    changed()
    return
  end
  if honorable == nil then -- seen via target: honorable if the counter moved past what we've named
    honorable = worldHK(session) > (session.honorNamed or 0)
  end
  if honorable then session.honorNamed = (session.honorNamed or 0) + 1
  else session.greyKills = (session.greyKills or 0) + 1 end
  session.pvpKills = (session.pvpKills or 0) + 1
  session.victims = session.victims or {}
  if not unknown then inc(session.victims, name) end
  local unit = not unknown and findUnit(name) or nil
  logFight("kill", name, unit, {
    honorable = honorable or nil, revenge = (not unknown and isRevenge(name)) or nil, guessed = guessed or nil,
  }, info)
  changed()
end

---------------------------------------------------------------------------
-- enemy players seen lately (target, mouseover, nameplates), so a kill the
-- honor counter shows but chat didn't name can still get a name
---------------------------------------------------------------------------

local seenEnemies = {} -- lower first name -> { name, info, t, dead }

local function noteEnemy(unit)
  if not isEnemyPlayer(unit) then return end
  local name = ns.FullName(unit)
  if type(name) ~= "string" or isSecret(name) or name == "" then return end
  local k = firstOf(name):lower()
  local e = seenEnemies[k] or {}
  e.name, e.info, e.t = name, unitInfo(unit), now()
  local dead = safe(UnitIsDeadOrGhost, unit)
  if dead == true then e.dead = now() end
  seenEnemies[k] = e
end

-- who an unnamed honorable kill most likely was: an enemy that just died,
-- else the one you were fighting most recently
local function pickVictim()
  local best, bestScore
  for k, e in pairs(seenEnemies) do
    local age = now() - e.t
    if age > 120 then
      seenEnemies[k] = nil
    elseif not (recentKill[k] and now() - recentKill[k] < 30) then
      local score = (e.dead and now() - e.dead <= 20) and (1000 - age) or (age <= 30 and (500 - age) or nil)
      if score and (not bestScore or score > bestScore) then best, bestScore = e, score end
    end
  end
  return best
end

-- the honor counter went up more than chat told us: count the rest
local function checkKills()
  if not session or not session.hkStart then return end
  trackHK()
  if inBattleground() then return end -- the scoreboard has battleground kills
  local missing = worldHK(session) - (session.honorNamed or 0)
  for _ = 1, math.min(missing, 10) do
    local e = pickVictim()
    if e then
      countPvpKill(e.name, true, e.info, true)
    else
      countPvpKill("?", true, nil, true)
    end
  end
end
ns.CheckKills = checkKills

local function checkSoon() if C_Timer and C_Timer.After then C_Timer.After(1.5, checkKills) else checkKills() end end

-- inside a battleground the scoreboard covers kills, so none of this runs there
local function inBGNow() return session and session.bgNow ~= nil end
function H.PLAYER_TARGET_CHANGED() if not inBGNow() then noteEnemy("target") end end
function H.UPDATE_MOUSEOVER_UNIT() if not inBGNow() then noteEnemy("mouseover") end end
function H.NAME_PLATE_UNIT_ADDED(unit)
  if not inBGNow() and type(unit) == "string" and not isSecret(unit) then noteEnemy(unit) end
end
function H.NAME_PLATE_UNIT_REMOVED(unit)
  if not inBGNow() and type(unit) == "string" and not isSecret(unit) then noteEnemy(unit) end
end
function H.UNIT_HEALTH(unit)
  if inBGNow() then return end
  if unit ~= "target" and unit ~= "focus" and not (type(unit) == "string" and unit:find("^nameplate")) then return end
  if safe(UnitIsDeadOrGhost, unit) == true then noteEnemy(unit) end
end

-- what the honor chat line looked like, for when it doesn't match
local function noteHonorLine(kind, msg)
  if not NumberGoUpDB then return end
  NumberGoUpDB.debug = NumberGoUpDB.debug or {}
  local d = NumberGoUpDB.debug
  d.honor = d.honor or {}
  d.honor[kind] = (d.honor[kind] or 0) + 1
  if kind == "unmatched" and type(msg) == "string" then
    d.honor.lines = d.honor.lines or {}
    table.insert(d.honor.lines, 1, msg:sub(1, 200))
    d.honor.lines[6] = nil
  end
end

function H.CHAT_MSG_COMBAT_HONOR_GAIN(msg)
  if not session or not msg then return end
  if isSecret(msg) then
    if not inBGNow() then noteHonorLine("secret"); checkSoon() end
    return
  end
  local args = matchAny(HONOR, msg)
  if not (args and args[1]) then
    -- bonus honor ("You have been awarded 1 Honor.") isn't a kill
    if not inBGNow() and not msg:find("^You have been awarded") then noteHonorLine("unmatched", msg); checkSoon() end
    return
  end
  noteHonorLine("matched")
  local name = ns.NormalizeName(args[1])
  -- the counter beat chat to it and we guessed: put the right name on that kill
  trackHK()
  if not inBattleground() and worldHK(session) <= (session.honorNamed or 0) then
    for i = #(session.fights or {}), 1, -1 do
      local f = session.fights[i]
      if now() - f.t > 30 then break end
      if f.kind == "kill" and f.guessed then
        if f.name ~= "?" and session.victims[f.name] then
          session.victims[f.name] = session.victims[f.name] - 1
          if session.victims[f.name] <= 0 then session.victims[f.name] = nil end
        end
        f.name, f.guessed = name, nil
        inc(session.victims, name)
        recentKill[firstOf(name):lower()] = now()
        changed()
        return
      end
    end
  end
  countPvpKill(name, true)
end

-- low-level players give no honor message; if the enemy player you were
-- fighting is dead when combat ends, count it
function H.PLAYER_REGEN_ENABLED()
  if not session then return end
  checkSoon()
  if not isEnemyPlayer("target") then return end
  if not safe(UnitIsDeadOrGhost, "target") then return end
  C_Timer.After(2, function()
    -- the counter didn't move (no honor): a low-level kill
    if isEnemyPlayer("target") and safe(UnitIsDeadOrGhost, "target") then countPvpKill(ns.FullName("target")) end
  end)
end

-- boss kills inside a dungeon
local function bossKilled(name)
  local dg = currentDungeon(session)
  if not dg or type(name) ~= "string" or isSecret(name) then return end
  dg.bosses = dg.bosses or {}
  for _, b in ipairs(dg.bosses) do if b == name then return end end
  dg.bosses[#dg.bosses + 1] = name
  changed()
end
function H.ENCOUNTER_END(_, name, _, _, success) if success == 1 or success == true then bossKilled(name) end end
function H.BOSS_KILL(_, name) bossKilled(name) end

function H.PLAYER_PVP_KILLS_CHANGED()
  if not session then return end
  trackHK()
  changed()
  checkSoon()
end

local function learnFromChat(_, sender, _, _, _, _, _, _, _, _, _, guid) ns.LearnName(sender, guid) end
for _, e in ipairs({ "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
                     "CHAT_MSG_RAID_LEADER", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER",
                     "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_CHANNEL", "CHAT_MSG_EMOTE" }) do
  H[e] = learnFromChat
end

function H.CHAT_MSG_MONEY(msg)
  if not session or not msg or isSecret(msg) then return end
  local c = parseCoins(msg)
  if c > 0 then session.moneyLooted = session.moneyLooted + c; changed() end
end

function H.PLAYER_MONEY()
  if not session then return end
  session.endMoney = safe(GetMoney) or session.endMoney
  changed()
end

-- the game doesn't tell addons who killed you; guess from your target and
-- from enemy players whose target is you
local function guessKiller()
  if isEnemyPlayer("target") then return ns.FullName("target"), "target" end
  for i = 1, 40 do
    local u = "nameplate" .. i
    if isEnemyPlayer(u) and safe(UnitIsUnit, u .. "target", "player") then return ns.FullName(u), u end
  end
  local _, kind = safe(IsInInstance)
  if kind == "pvp" or kind == "arena" then return "?" end -- battleground: someone did
end

function H.PLAYER_DEAD()
  if not session then return end
  session.deaths = session.deaths + 1
  local dg = currentDungeon(session)
  if dg then dg.deaths = (dg.deaths or 0) + 1 end
  local bg = currentBG(session)
  if bg then bg.deaths = (bg.deaths or 0) + 1 end
  local killer, unit = guessKiller()
  if killer and (bg or inBattleground()) then
    session.bgDeaths = (session.bgDeaths or 0) + 1
    logFight("death", killer, unit)
  elseif killer then
    session.pvpDeaths = (session.pvpDeaths or 0) + 1
    session.killers = session.killers or {}
    inc(session.killers, killer)
    logFight("death", killer, unit)
  end
  changed()
end

function H.PLAYER_EQUIPMENT_CHANGED(slot)
  if not session or isSecret(slot) or type(slot) ~= "number" then return end
  session.gearNow = session.gearNow or readGear()
  local old = session.gearNow[slot]
  local new = safe(GetInventoryItemLink, "player", slot)
  if new == old then return end
  session.gearNow[slot] = new
  session.gearChanges[#session.gearChanges + 1] = { slot = slot, old = old, new = new, t = now() }
  session.endIlvl = readItemLevel() or session.endIlvl
  changed()
end

function H.SKILL_LINES_CHANGED()
  if not session then return end
  local prof = readProfessions()
  if not next(prof) then return end
  session.profEnd = prof
  changed()
end
H.TRADE_SKILL_LIST_UPDATE = H.SKILL_LINES_CHANGED

---------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local badEvents = {}
for event in pairs(H) do
  if not pcall(frame.RegisterEvent, frame, event) then badEvents[#badEvents + 1] = event end
end
ns.BadEvents = badEvents
frame:SetScript("OnEvent", function(_, event, ...)
  local ok, err = pcall(H[event], ...)
  if not ok and NumberGoUpDB then
    NumberGoUpDB.lastError = tostring(err) .. " (" .. event .. ")"
  end
end)

if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(TICK_SECONDS, function()
    updateEnd(); pcall(checkKills); pcall(checkAFK)
    if session and currentBG(session) then pcall(checkBG, session); requestScores() end
  end)
end

function ns.NewRun()
  if not char then return end
  finishSession()
  session = newSession()
  session.newRun = true
  char.sessions[#char.sessions + 1] = session
  changed()
end
