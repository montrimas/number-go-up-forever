-- Forever Run Log: tracking
-- Records what you get done in each play session and keeps it in
-- SavedVariables (ForeverRunLogDB). UI.lua shows it in game.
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
ns.RUN_GAP_SECONDS = 20 * 60 -- logins closer together than this are one run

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

local function inc(tbl, key, by) tbl[key] = (tbl[key] or 0) + (by or 1) end

local function changed()
  for _, fn in ipairs(listeners) do pcall(fn) end
end

function ns.OnChange(fn) listeners[#listeners + 1] = fn end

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

local function readItemLevel()
  if not GetAverageItemLevel then return nil end
  local overall, equipped = safe(GetAverageItemLevel)
  local v = equipped or overall
  if v then return math.floor(v * 10 + 0.5) / 10 end
end

---------------------------------------------------------------------------
-- session lifecycle
---------------------------------------------------------------------------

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
    start = now(), lastSeen = now(), reloads = 0,
    startLevel = lvl, startXP = xp, startXPMax = max,
    endLevel = lvl, endXP = xp, endXPMax = max,
    startRested = safe(GetXPExhaustion) or 0,
    startMoney = safe(GetMoney) or 0,
    startIlvl = readItemLevel(),
    xpGained = 0, xpFromKills = 0, xpFromQuests = 0,
    moneyFromQuests = 0, moneyLooted = 0,
    kills = 0, deaths = 0, quests = 0, duelsWon = 0, duelsLost = 0,
    mobs = {}, duels = {}, levels = {}, gearChanges = {},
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
  local chars = ForeverRunLogDB.characters
  chars[key] = chars[key] or { sessions = {} }
  char = chars[key]
  char.name, char.realm = name, realm
  local className, classFile = safe(UnitClass, "player")
  char.class, char.classFile = className or char.class, classFile or char.classFile
  char.race = safe(UnitRace, "player") or char.race
  return true
end

local function startOrResume(isReload)
  if not ensureChar() then return end
  local sessions = char.sessions
  local last = sessions[#sessions]
  if isReload and last then
    -- /reload fires PLAYER_LOGOUT too; keep counting the same session
    last.finish, last.crashed = nil, nil
    last.reloads = (last.reloads or 0) + 1
    session = last
  else
    if last and not last.finish then
      last.finish, last.crashed = last.lastSeen or last.start, true
    end
    session = newSession()
    sessions[#sessions + 1] = session
    while #sessions > MAX_SESSIONS_PER_CHAR do table.remove(sessions, 1) end
  end
  local lvl, xp, max = readXP()
  if lvl then xpState = { lvl, xp, max } end
  updateEnd()
  changed()
end

local function finishSession()
  if not session then return end
  updateEnd()
  session.profEnd = readProfessions()
  session.finish = now()
end

---------------------------------------------------------------------------
-- runs: sessions merged when you log back in quickly
---------------------------------------------------------------------------

local function sessionEnd(s) return s.finish or s.lastSeen or s.start end

-- true when session b starts a new run after session a
local function splits(a, b)
  return b.newRun or b.start - sessionEnd(a) >= ns.RUN_GAP_SECONDS
end

local function mergeRun(list, first, last)
  local a, z = list[first], list[last]
  local r = {
    start = a.start, finish = sessionEnd(z), live = (z == session), crashed = false,
    logins = last - first + 1, playSeconds = 0, reloads = 0,
    startLevel = a.startLevel, startXP = a.startXP, startXPMax = a.startXPMax,
    endLevel = z.endLevel, endXP = z.endXP, endXPMax = z.endXPMax,
    startMoney = a.startMoney or 0, endMoney = z.endMoney or 0,
    endRested = z.endRested or 0, startIlvl = a.startIlvl, endIlvl = z.endIlvl,
    xpGained = 0, xpFromKills = 0, xpFromQuests = 0, moneyFromQuests = 0, moneyLooted = 0,
    kills = 0, deaths = 0, quests = 0, duelsWon = 0, duelsLost = 0,
    mobs = {}, duels = {}, levels = {}, gearChanges = {},
    profStart = a.profStart or {}, profEnd = z.profEnd or {},
  }
  if r.live then r.finish = now() end
  for i = first, last do
    local s = list[i]
    local stop = (s == session) and now() or sessionEnd(s)
    r.playSeconds = r.playSeconds + math.max(0, stop - s.start)
    for _, k in ipairs({ "reloads", "xpGained", "xpFromKills", "xpFromQuests", "moneyFromQuests",
                         "moneyLooted", "kills", "deaths", "quests", "duelsWon", "duelsLost" }) do
      r[k] = r[k] + (s[k] or 0)
    end
    for mob, n in pairs(s.mobs or {}) do inc(r.mobs, mob, n) end
    for _, k in ipairs({ "duels", "levels", "gearChanges" }) do
      for _, v in ipairs(s[k] or {}) do r[k][#r[k] + 1] = v end
    end
    if s.crashed then r.crashed = true end
  end
  return r
end

-- all runs for the current character, oldest first
function ns.GetRuns(onlyLast)
  if not char then return {} end
  local list = char.sessions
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
      runs[#runs + 1] = mergeRun(list, groupStart, i)
      groupStart = i + 1
    end
  end
  return runs
end

function ns.GetCharacter() return char end
function ns.GetSession() return session end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------

local H = {}

function H.ADDON_LOADED(name)
  if name ~= ADDON_NAME then return end
  ForeverRunLogDB = ForeverRunLogDB or {}
  ForeverRunLogDB.version = DB_VERSION
  ForeverRunLogDB.characters = ForeverRunLogDB.characters or {}
  ForeverRunLogDB.settings = ForeverRunLogDB.settings or {}
  if ns.OnLoaded then ns.OnLoaded() end
end

function H.PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
  if isInitialLogin or isReloadingUi or not session then
    startOrResume(isReloadingUi and not isInitialLogin)
  end
end

function H.PLAYER_LOGOUT() finishSession() end

function H.PLAYER_XP_UPDATE(unit)
  if (unit and unit ~= "player") or not session then return end
  local lvl, xp, max = readXP()
  if not lvl then return end
  if xpState then
    local d = 0
    if lvl == xpState[1] then d = xp - xpState[2]
    elseif lvl > xpState[1] then d = (xpState[3] - xpState[2]) + xp end
    if d > 0 then session.xpGained = session.xpGained + d end
  end
  xpState = { lvl, xp, max }
  session.endLevel, session.endXP, session.endXPMax = lvl, xp, max
  changed()
end

function H.PLAYER_LEVEL_UP(level)
  if not session or isSecret(level) then return end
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

function H.PLAYER_DEAD()
  if not session then return end
  session.deaths = session.deaths + 1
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
  session.profEnd = readProfessions()
  changed()
end
H.TRADE_SKILL_LIST_UPDATE = H.SKILL_LINES_CHANGED

---------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
for event in pairs(H) do pcall(frame.RegisterEvent, frame, event) end
frame:SetScript("OnEvent", function(_, event, ...)
  local ok, err = pcall(H[event], ...)
  if not ok and ForeverRunLogDB then
    ForeverRunLogDB.lastError = tostring(err) .. " (" .. event .. ")"
  end
end)

if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(TICK_SECONDS, function() updateEnd() end)
end

function ns.NewRun()
  if not char then return end
  finishSession()
  session = newSession()
  session.newRun = true
  char.sessions[#char.sessions + 1] = session
  changed()
end
