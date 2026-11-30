-- Forever Run Log
-- Records what you achieve in each play session ("run") and stores it in
-- SavedVariables. WoW writes that file when you log out or /reload; the
-- report page in ../report turns it into HTML.
--
-- Notes for WoW: Forever (modern client, interface 16001):
--  * The combat log is closed to addons, so kills are counted from the
--    "X dies, you gain N experience" chat line instead.
--  * Chat text can be a secret value inside instances. Every chat handler
--    skips secret messages, so some kills/loot inside dungeons may be missed.
--    XP, gold, levels, quests, gear and professions come from normal APIs and
--    are always recorded.

local ADDON_NAME = ...

local DB_VERSION = 1
local MAX_SESSIONS_PER_CHAR = 1000
local MAX_LOOT_PER_SESSION = 400
local MAX_EVENTS_PER_SESSION = 1500
local TICK_SECONDS = 30

local charKey, char, session
local xpState -- { level, xp, max } last seen, for XP deltas
local zoneName, zoneSince
local questTitles = {}

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------

local function isSecret(v)
  return issecretvalue ~= nil and v ~= nil and issecretvalue(v)
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g = pcall(fn, ...)
  if not ok then return nil end
  if isSecret(a) then return nil end
  return a, b, c, d, e, f, g
end

local function now() return time() end

local function addEvent(kind, data)
  if not session then return end
  local list = session.events
  if #list >= MAX_EVENTS_PER_SESSION then return end
  data = data or {}
  data.t = now()
  data.k = kind
  list[#list + 1] = data
end

local function inc(tbl, key, by)
  tbl[key] = (tbl[key] or 0) + (by or 1)
end

-- Turn a Blizzard format string ("%s dies, you gain %d experience.") into a
-- Lua pattern. cutAfterNumber keeps only the text up to the first %d, so
-- variants with extra suffixes (rested bonus, group bonus) still match.
local function toPattern(fmt, cutAfterNumber)
  if type(fmt) ~= "string" then return nil end
  fmt = fmt:gsub("%%%d%$", "%%") -- positional args (%1$s) -> %s
  if cutAfterNumber then
    local i = fmt:find("%%d")
    if i then fmt = fmt:sub(1, i + 1) end
  end
  local p = fmt:gsub("([%(%)%.%[%]%*%+%-%?%^%$])", "%%%1")
  p = p:gsub("%%s", "(.-)"):gsub("%%d", "(%%d+)")
  if not cutAfterNumber then p = p .. "$" end
  return "^" .. p
end

local function patterns(names, cut)
  local out = {}
  for _, n in ipairs(names) do
    local p = toPattern(_G[n], cut)
    if p then out[#out + 1] = p end
  end
  return out
end

local XP_KILL = patterns({
  "COMBATLOG_XPGAIN_FIRSTPERSON",
  "COMBATLOG_XPGAIN_EXHAUSTION1", "COMBATLOG_XPGAIN_EXHAUSTION2",
  "COMBATLOG_XPGAIN_EXHAUSTION4", "COMBATLOG_XPGAIN_EXHAUSTION5",
}, true)
-- group/raid lines start the same way; the cut keeps them matching too

local LOOT_MULTI = patterns({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF_MULTIPLE" }, false)
local LOOT_SINGLE = patterns({ "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_CREATED_SELF" }, false)
local LOOT_SOURCE = { "loot", "received", "created" }

local REP_UP = patterns({ "FACTION_STANDING_INCREASED", "FACTION_STANDING_INCREASED_BONUS", "FACTION_STANDING_INCREASED_ACH_BONUS" }, true)
local REP_DOWN = patterns({ "FACTION_STANDING_DECREASED" }, true)

-- amounts sit mid-sentence ("You loot 1 Silver, 20 Copper"), so no anchors
local function coinPattern(fmt)
  local p = toPattern(fmt, false)
  return p and p:sub(2, -2)
end
local COIN = {
  { coinPattern(GOLD_AMOUNT), 10000 },
  { coinPattern(SILVER_AMOUNT), 100 },
  { coinPattern(COPPER_AMOUNT), 1 },
}

local function parseCoins(text)
  local total = 0
  for _, c in ipairs(COIN) do
    if c[1] then
      local n = text:match(c[1])
      if n then total = total + tonumber(n) * c[2] end
    end
  end
  return total
end

local QUALITY_BY_COLOR = {
  ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3,
  ["a335ee"] = 4, ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7,
}

local function itemInfo(link)
  local id = tonumber(link:match("item:(%d+)"))
  local q
  if id and C_Item and C_Item.GetItemQualityByID then q = safe(C_Item.GetItemQualityByID, id) end
  if not q then q = tonumber(link:match("|cnIQ(%d):")) end
  if not q then
    local hex = link:match("|c%x%x(%x%x%x%x%x%x)")
    if hex then q = QUALITY_BY_COLOR[hex:lower()] end
  end
  return id, q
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
    local n = safe(GetNumSkillLines) or 0
    for i = 1, n do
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

local function readItemLevel()
  if not GetAverageItemLevel then return nil end
  local overall, equipped = safe(GetAverageItemLevel)
  local v = equipped or overall
  if v then return math.floor(v * 10 + 0.5) / 10 end
end

local function currentZone()
  local z = safe(GetRealZoneText)
  if z and z ~= "" then return z end
end

---------------------------------------------------------------------------
-- session lifecycle
---------------------------------------------------------------------------

local function flushZone()
  if not session then return end
  local t = now()
  if zoneName and zoneSince then
    inc(session.zones, zoneName, t - zoneSince)
  end
  zoneSince = t
end

local function updateEnd()
  local s = session
  if not s then return end
  local lvl, xp, max = readXP()
  if lvl then s.endLevel, s.endXP, s.endXPMax = lvl, xp, max end
  s.endMoney = safe(GetMoney) or s.endMoney
  s.endRested = safe(GetXPExhaustion) or 0
  s.endIlvl = readItemLevel() or s.endIlvl
  s.lastSeen = now()
end

local function newSession()
  local lvl, xp, max = readXP()
  local s = {
    start = now(),
    lastSeen = now(),
    reloads = 0,
    startLevel = lvl, startXP = xp, startXPMax = max,
    endLevel = lvl, endXP = xp, endXPMax = max,
    startRested = safe(GetXPExhaustion) or 0,
    startMoney = safe(GetMoney) or 0,
    startIlvl = readItemLevel(),
    xpGained = 0, xpFromKills = 0, xpFromQuests = 0,
    moneyFromQuests = 0, moneyLooted = 0,
    kills = 0, deaths = 0,
    mobs = {}, zones = {}, rep = {},
    quests = {}, loot = {}, levels = {}, gearChanges = {}, events = {},
    profStart = readProfessions(),
    gearStart = readGear(),
  }
  s.endMoney = s.startMoney
  s.profEnd = s.profStart
  return s
end

local function closeDangling(c)
  local last = c.sessions[#c.sessions]
  if last and not last.finish then
    last.finish = last.lastSeen or last.start
    last.crashed = true
  end
end

local function prune(c)
  while #c.sessions > MAX_SESSIONS_PER_CHAR do table.remove(c.sessions, 1) end
end

local function ensureChar()
  local name = safe(UnitName, "player")
  local realm = safe(GetRealmName)
  if not name or not realm then return false end
  charKey = name .. "-" .. realm
  ForeverRunLogDB.characters[charKey] = ForeverRunLogDB.characters[charKey] or { sessions = {} }
  char = ForeverRunLogDB.characters[charKey]
  char.name, char.realm = name, realm
  local className, classFile = safe(UnitClass, "player")
  char.class, char.classFile = className or char.class, classFile or char.classFile
  char.race = safe(UnitRace, "player") or char.race
  char.faction = safe(UnitFactionGroup, "player") or char.faction
  return true
end

local function startOrResume(isReload)
  if not ensureChar() then return end
  local last = char.sessions[#char.sessions]
  if isReload and last then
    -- /reload fires PLAYER_LOGOUT too; keep counting the same run
    last.finish = nil
    last.crashed = nil
    last.reloads = (last.reloads or 0) + 1
    session = last
  else
    closeDangling(char)
    session = newSession()
    char.sessions[#char.sessions + 1] = session
    prune(char)
  end
  local lvl, xp, max = readXP()
  if lvl then xpState = { lvl, xp, max } end
  zoneName, zoneSince = currentZone(), now()
  updateEnd()
end

local function finishSession()
  if not session then return end
  flushZone()
  updateEnd()
  session.profEnd = readProfessions()
  session.guild = safe(GetGuildInfo, "player") or session.guild
  session.finish = now()
end

---------------------------------------------------------------------------
-- event handlers
---------------------------------------------------------------------------

local H = {}

function H.ADDON_LOADED(name)
  if name ~= ADDON_NAME then return end
  ForeverRunLogDB = ForeverRunLogDB or {}
  ForeverRunLogDB.version = DB_VERSION
  ForeverRunLogDB.characters = ForeverRunLogDB.characters or {}
end

function H.PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
  if isInitialLogin or isReloadingUi or not session then
    startOrResume(isReloadingUi and not isInitialLogin)
  else
    -- loading screen into/out of an instance
    flushZone()
    zoneName = currentZone() or zoneName
  end
end

function H.PLAYER_LOGOUT()
  finishSession()
end

function H.PLAYER_XP_UPDATE(unit)
  if unit and unit ~= "player" then return end
  if not session then return end
  local lvl, xp, max = readXP()
  if not lvl then return end
  if xpState then
    local d = 0
    if lvl == xpState[1] then
      d = xp - xpState[2]
    elseif lvl > xpState[1] then
      d = (xpState[3] - xpState[2]) + xp
    end
    if d > 0 then session.xpGained = session.xpGained + d end
  end
  xpState = { lvl, xp, max }
  session.endLevel, session.endXP, session.endXPMax = lvl, xp, max
end

function H.PLAYER_LEVEL_UP(level)
  if not session or isSecret(level) then return end
  session.levels[#session.levels + 1] = { level = level, t = now() }
  addEvent("level", { level = level, zone = zoneName })
end

function H.QUEST_ACCEPTED(a, b)
  -- payload is (questID) on modern clients, (logIndex, questID) on old ones
  local questID = b or a
  if isSecret(questID) then return end
  local title = C_QuestLog and safe(C_QuestLog.GetTitleForQuestID, questID)
  if title then questTitles[questID] = title end
end

function H.QUEST_TURNED_IN(questID, xpReward, moneyReward)
  if not session or isSecret(questID) then return end
  xpReward = (not isSecret(xpReward) and xpReward) or 0
  moneyReward = (not isSecret(moneyReward) and moneyReward) or 0
  local title = questTitles[questID]
    or (C_QuestLog and safe(C_QuestLog.GetTitleForQuestID, questID))
  local q = { id = questID, title = title, xp = xpReward, money = moneyReward, t = now(), zone = zoneName }
  session.quests[#session.quests + 1] = q
  session.xpFromQuests = session.xpFromQuests + xpReward
  session.moneyFromQuests = session.moneyFromQuests + moneyReward
  addEvent("quest", { id = questID, title = title, xp = xpReward })
end

function H.CHAT_MSG_COMBAT_XP_GAIN(msg)
  if not session or not msg or isSecret(msg) then return end
  for _, p in ipairs(XP_KILL) do
    local mob, xp = msg:match(p)
    if mob and xp then
      session.kills = session.kills + 1
      session.xpFromKills = session.xpFromKills + tonumber(xp)
      inc(session.mobs, mob)
      return
    end
  end
end

function H.CHAT_MSG_LOOT(msg, _, _, _, playerName2)
  if not session or not msg or isSecret(msg) then return end
  local link, count, source
  for i, p in ipairs(LOOT_MULTI) do
    link, count = msg:match(p)
    if link then source = LOOT_SOURCE[i]; break end
  end
  if not link then
    for i, p in ipairs(LOOT_SINGLE) do
      link = msg:match(p)
      if link then source = LOOT_SOURCE[i]; count = 1; break end
    end
  end
  if not link then return end
  local id, q = itemInfo(link)
  local entry = { link = link, id = id, q = q, n = tonumber(count) or 1, src = source, t = now() }
  if #session.loot < MAX_LOOT_PER_SESSION then
    session.loot[#session.loot + 1] = entry
  end
  if q and q >= 2 then addEvent("loot", { link = link, q = q, n = entry.n }) end
end

function H.CHAT_MSG_MONEY(msg)
  if not session or not msg or isSecret(msg) then return end
  local c = parseCoins(msg)
  if c > 0 then session.moneyLooted = session.moneyLooted + c end
end

function H.CHAT_MSG_COMBAT_FACTION_CHANGE(msg)
  if not session or not msg or isSecret(msg) then return end
  for _, p in ipairs(REP_UP) do
    local f, n = msg:match(p)
    if f and n then inc(session.rep, f, tonumber(n)); return end
  end
  for _, p in ipairs(REP_DOWN) do
    local f, n = msg:match(p)
    if f and n then inc(session.rep, f, -tonumber(n)); return end
  end
end

function H.PLAYER_MONEY()
  if session then session.endMoney = safe(GetMoney) or session.endMoney end
end

function H.PLAYER_DEAD()
  if not session then return end
  session.deaths = session.deaths + 1
  addEvent("death", { zone = zoneName, level = safe(UnitLevel, "player") })
end

function H.ZONE_CHANGED_NEW_AREA()
  if not session then return end
  local z = currentZone()
  if not z or z == zoneName then return end
  flushZone()
  zoneName = z
  addEvent("zone", { zone = z })
end

function H.PLAYER_EQUIPMENT_CHANGED(slot)
  if not session or isSecret(slot) or type(slot) ~= "number" then return end
  local new = safe(GetInventoryItemLink, "player", slot)
  local current = session.gearNow and session.gearNow[slot]
  if current == nil then current = session.gearStart[slot] end
  if new == current then return end
  session.gearNow = session.gearNow or {}
  session.gearNow[slot] = new or false
  local change = { slot = slot, old = current or nil, new = new, t = now() }
  session.gearChanges[#session.gearChanges + 1] = change
  if new then addEvent("gear", { slot = slot, link = new }) end
end

function H.SKILL_LINES_CHANGED()
  if session then session.profEnd = readProfessions() end
end

---------------------------------------------------------------------------
-- slash command: quick summary in chat before you log out
---------------------------------------------------------------------------

local function money(c)
  local sign = c < 0 and "-" or ""
  c = math.abs(c)
  if GetMoneyString then
    local s = safe(GetMoneyString, c, true)
    if s then return sign .. s end
  end
  return string.format("%s%dg %ds %dc", sign, math.floor(c / 10000), math.floor(c / 100) % 100, c % 100)
end

local function duration(sec)
  local h = math.floor(sec / 3600)
  local m = math.floor(sec / 60) % 60
  if h > 0 then return string.format("%dh %02dm", h, m) end
  return string.format("%dm", m)
end

local function printSummary()
  if not session then print("|cff66bbffRunLog|r: no active run yet.") return end
  updateEnd()
  local s = session
  local secs = math.max(1, now() - s.start)
  local hours = secs / 3600
  local p = function(...) print("|cff66bbffRunLog|r:", ...) end
  p(string.format("this run %s, level %s -> %s", duration(secs), tostring(s.startLevel), tostring(s.endLevel)))
  p(string.format("XP %d (%d/h), quests %d, kills %d, deaths %d",
    s.xpGained, math.floor(s.xpGained / hours), #s.quests, s.kills, s.deaths))
  p(string.format("gold %s (quests %s, looted %s)",
    money((s.endMoney or 0) - (s.startMoney or 0)), money(s.moneyFromQuests), money(s.moneyLooted)))
  local green = 0
  for _, l in ipairs(s.loot) do if (l.q or 0) >= 2 then green = green + 1 end end
  p(string.format("items looted %d (%d green or better), gear changes %d", #s.loot, green, #s.gearChanges))
  p("log out (or /reload) to save, then open the report.")
end

SLASH_FOREVERRUNLOG1 = "/runlog"
SlashCmdList.FOREVERRUNLOG = function(arg)
  arg = (arg or ""):lower():match("^%s*(.-)%s*$")
  if arg == "new" and char then
    finishSession()
    session = newSession()
    char.sessions[#char.sessions + 1] = session
    zoneName, zoneSince = currentZone(), now()
    print("|cff66bbffRunLog|r: started a new run.")
  else
    printSummary()
  end
end

---------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
for event in pairs(H) do frame:RegisterEvent(event) end
frame:SetScript("OnEvent", function(_, event, ...)
  local ok, err = pcall(H[event], ...)
  if not ok and ForeverRunLogDB then
    ForeverRunLogDB.lastError = tostring(err) .. " (" .. event .. ")"
  end
end)

if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(TICK_SECONDS, function()
    if session then
      flushZone()
      updateEnd()
    end
  end)
end
